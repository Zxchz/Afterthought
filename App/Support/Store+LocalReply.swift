import Foundation

extension Store {
  /// Local operations stay available even when there is no model or network.
  func localReply(_ prompt: String, history: [Message], into reply: inout Message) -> Bool {
    // "Who is Sam?" can come straight from confirmed memories. "Who said…" or "who was at…" asks
    // what happened, which only the recordings can answer.
    if PeopleIndex.key(prompt).hasPrefix("who "), !Store.asksAboutEvents(prompt) {
      let wanted = PeopleIndex.terms(prompt)
      let matches = memories.filter {
        $0.status == .confirmed && $0.subject != nil && !wanted.isEmpty
          && wanted.isSubset(of: PeopleIndex.terms($0.searchable ?? $0.text))
      }.prefix(5)
      if !matches.isEmpty {
        reply.citations = matches.compactMap { context($0.id)?.citation }
        reply.text = matches.enumerated().map { i, m in
          let name = m.subject ?? ""
          let prefix = PeopleIndex.mentions(name, in: m.text) ? "" : name + " — "
          return prefix + m.text + " [\(i + 1)]"
        }.joined(separator: "\n")
        return true
      }
    }
    if let (scope, query) = ConversationIntent.search(prompt) {
      if scope == .chats {
        let cited = messages.reversed().filter {
          $0.role == .user && $0.text.localizedCaseInsensitiveContains(query)
            && ConversationIntent.explicitSearch($0.text) == nil
        }.prefix(6)
        reply.citations = cited.map { turn in
          Citation(id: turn.id, label: "Owner message", detail: turn.created.formatted(date: .abbreviated, time: .shortened), kind: "chat")
        }
        reply.text = cited.enumerated().map {
          "“" + String($0.element.text.prefix(300)) + "” [\($0.offset + 1)]"
        }.joined(separator: "\n\n")
        if cited.isEmpty { reply.text = "No earlier messages you wrote contain “\(query)”." }
        return true
      }
      if scope == .memories {
        let facts = memories.filter { $0.status == .confirmed && $0.text.localizedCaseInsensitiveContains(query) }
          .sorted { $0.updated > $1.updated }.prefix(5)
        reply.citations = facts.compactMap { context($0.id)?.citation }
        reply.text = facts.enumerated().map { "• \($0.element.text) [\($0.offset + 1)]" }.joined(separator: "\n")
        if facts.isEmpty { reply.text = "No confirmed memories contain “\(query)”." }
        return true
      }
      let lines = rows.filter { e in
        guard e.text.localizedCaseInsensitiveContains(query) else { return false }
        if scope == .recordings { return e.kind == .span }
        if scope == .notes { return e.kind == .note }
        return e.kind == .span || e.kind == .note
      }.prefix(5)
      reply.citations = lines.compactMap { context($0.id)?.citation }
      reply.text = lines.enumerated().map { index, e in
        "“" + String(e.text.prefix(300)) + "” [\(index + 1)]"
      }.joined(separator: "\n\n")
      if lines.isEmpty { reply.text = "No exact matches for “\(query)” in the selected text." }
      return true
    }
    if let fact = Guards.explicitFact(prompt),
       !fact.lowercased().hasPrefix("to "), !fact.lowercased().hasPrefix("when ") {
      let value = Extract.secondPerson(fact)
      if let m = remember(value, source: SourceRef(quote: prompt, label: "Chat"), confirmed: true) {
        reply.used = [m.id]
        reply.text = m.text
      } else { reply.text = "I couldn’t save that memory." }
      return true
    }
    if ConversationIntent.inventory(prompt) {
      let facts = memories.filter { $0.status == .confirmed && $0.subject == nil }.sorted { $0.updated > $1.updated }
      let selection = facts.prefix(6)
      reply.citations = selection.compactMap { context($0.id)?.citation }
      reply.text = selection.enumerated().map { "• \($0.element.text) [\($0.offset + 1)]" }.joined(separator: "\n")
      if facts.isEmpty { reply.text = "You haven’t confirmed any memories yet. Say “Remember that…” to save one." }
      if facts.count > 6 { reply.text += "\nThese are your six most recent confirmed memories." }
      return true
    }
    if let correction = ConversationIntent.correction(prompt),
       let previous = history.last, previous.role == .assistant {
      let ids = Set(previous.used + previous.citations.filter { $0.kind == "memory" }.map(\.id))
      let candidates = memories.filter { ids.contains($0.id) }
      if candidates.count == 1, let m = candidates.first {
        var action = Entry(kind: .action, text: correction, state: .review)
        action.connector = "memory"
        action.tool = "update"
        action.original = m.text
        action.arguments = Store.json(["id": m.id, "text": correction, "reason": "Corrected in chat"])
        return offer(action, reply: &reply, message: "Replace the previous memory?")
      } else if candidates.count > 1 {
        reply.text = "Which memory should change? Open the matching source to edit it."
        reply.citations = candidates.compactMap { context($0.id)?.citation }
        return true
      }
    }
    if let rule = ConversationIntent.rule(prompt, alias: alias),
       let data = try? JSONEncoder().encode(rule) {
      var action = Entry(kind: .action, text: rule.name, state: .review)
      action.connector = "rules"
      action.tool = "create"
      action.arguments = String(decoding: data, as: UTF8.self)
      return offer(action, reply: &reply, message: "Start with approval for each request. You can test the phrase in Automations.")
    }
    if let draft = ConversationIntent.reminder(prompt) {
      return offer(draft, reply: &reply, message: "Review this reminder before I add it.")
    }
    if let intent = ConversationIntent.direct(prompt, alias: alias) {
      return offer(action(for: intent, rule: nil), reply: &reply, message: "Check the details before I save it.")
    }
    return false
  }

  private func offer(_ action: Entry, reply: inout Message, message: String) -> Bool {
    if commit([action]) {
      reply.actions = [action.id]
      reply.text = message
    } else { reply.text = "I couldn’t save the proposal. Nothing was sent." }
    return true
  }
}

extension Context {
  var citation: Citation { Citation(id: id, label: label, detail: detail, kind: kind) }
}

extension Store {
  static func asksAboutEvents(_ prompt: String) -> Bool {
    let lower = prompt.lowercased()
    return ["said", "say", "told", "tell", "asked", "talked", "mentioned", "was at", "were at", "was in",
            "called", "texted", "today", "yesterday", "tonight", "last ", "class", "lecture", "meeting",
            "recording", "conversation", "ago"].contains { lower.contains($0) }
  }
}

