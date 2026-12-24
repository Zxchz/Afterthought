import Foundation

extension Store {
  /// A question's title: whole words only, so a long one never stops mid-word.
  static func shortTitle(_ prompt: String) -> String {
    guard prompt.count > 80 else { return prompt }
    let cut = prompt.prefix(80)
    return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
  }

  func thread(_ id: String?) -> [Message] { messages.filter { $0.conversation == id } }

  /// Sends one user message and streams Memo's reply into the same conversation.
  @discardableResult
  func send(_ text: String, in conversationID: String?, about person: String? = nil) -> String {
    let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
    var convo = conversations.first { $0.id == conversationID }
      ?? Conversation(title: Self.shortTitle(prompt), person: person)
    convo.updated = Date()
    guard put(convo) else { return convo.id }
    let history = thread(convo.id)
    var user = Message(conversation: convo.id, role: .user, text: prompt)
    user.provider = provider.chatLabel
    guard put(user) else { return convo.id }
    let reply = Message(conversation: convo.id, role: .assistant, text: "", created: Date().addingTimeInterval(0.001))
    thinking = reply.id
    pending = reply
    drafts[reply.id] = ""
    responseTask = Task { await respond(prompt, history: history, reply: reply) }
    return convo.id
  }

  private func respond(_ prompt: String, history: [Message], reply: Message) async {
    guard !Task.isCancelled, canProcess, thinking == reply.id else { return }
    var reply = reply
    let p = provider
    let small = p.kind == .onDevice
    if localReply(prompt, history: history, into: &reply) { finish(reply); return }
    let shared = ConversationIntent.contextAllowed(local: !p.kind.leavesDevice, sharing: p.shareContext)
    let person = conversations.first { $0.id == reply.conversation }?.person
    // Asked on someone's page, a question is about them even when it doesn't say so.
    let about = person.flatMap { PeopleIndex.mentions($0, in: prompt) ? nil : $0 }
    // No model, or one that isn't allowed to see the library: show the closest moments themselves.
    // A model that sees nothing would only say it found nothing.
    if !modelReady || !shared {
      let found = await retrieve(about.map { $0 + " " + prompt } ?? prompt, budget: 4_000, question: prompt)
      guard canProcess, !Task.isCancelled, thinking == reply.id, provider == p else { return }
      let answer = PlainAnswer.make(prompt, found: found)
      reply.citations = answer.used.map(\.citation)
      reply.text = answer.text
      finish(reply)
      return
    }
    var context = [Context]()
    var moments = false
    let prefetched = await prefetch(prompt)
    guard canProcess, !Task.isCancelled, thinking == reply.id, provider == p else { return }
    let previousIDs = Set(history.map(\.id))
    let live = thread(reply.conversation).filter { previousIDs.contains($0.id) }
    let recent = ConversationIntent.recent(live, small: small)
    // "Add my dinner on Friday to my calendar" is looked up as the dinner, not the calendar.
    let change = PlainAnswer.asksForChange(prompt)
    let expanded = change ? AppRequest.subject(prompt) : MemoRecall.query(prompt, history: live)
    let query = about.map { $0 + " " + expanded } ?? expanded
    let related = MemoRecall.olderOwnerTurns(live, query: query, small: small).map { turn in
      Context(id: turn.id, kind: "chat", text: String(turn.text.prefix(small ? 340 : 700)),
              label: "Earlier in this chat", detail: "Owner message · " + turn.created.formatted(date: .abbreviated, time: .shortened))
    }
    let references: [Context]
    if MemoRecall.followsUp(prompt), let last = live.last(where: { $0.role == .assistant }), !last.failed {
      references = last.citations.prefix(3).compactMap { self.context($0.id) }
    } else {
      references = []
    }
    let total = Store.evidenceBudget(p.kind)
    let evidence = await retrieve(query, budget: total * 3 / 4, question: prompt, rephrase: true)
    let matched = evidence.contexts
    guard canProcess, !Task.isCancelled, thinking == reply.id, provider == p else { return }
    let focused = person.map { focus(on: $0, budget: small ? 450 : 2_400) } ?? []
    let candidates = prefetched + Array(references.prefix(1)) + focused + matched + related
      + references + (Evidence.wantsProfile(prompt) ? profile(limit: small ? 2 : 4, excluding: []) : [])
    var remaining = total
    var seen = Set<String>()
    for candidate in candidates {
      let cost = candidate.detail.utf8.count + candidate.text.utf8.count + 40
      guard remaining >= cost, seen.insert(candidate.id).inserted else { continue }
      context.append(candidate)
      remaining -= cost
    }
    guard canProcess, !Task.isCancelled, thinking == reply.id, provider == p else { return }
    let tools = toolset(for: prompt, limit: small ? 4 : 16)
    // The on-device model garbles who said what, so it retells only gists, days and advice. For
    // anything else the words themselves are the answer.
    if small, !context.contains(where: { $0.kind == "app" }), !change, !(evidence.solid && PlainAnswer.retells(prompt)) {
      let answer = PlainAnswer.make(prompt, found: evidence)
      reply.citations = answer.used.map(\.citation)
      reply.text = answer.text
      finish(reply)
      return
    }
    #if DEBUG
    debugContext[reply.id] = context
    #endif
    let turns: [Turn] = recent.map {
      Turn(role: $0.role == .user ? .user : .assistant, text: String($0.text.prefix(small ? 360 : 1000)))
    }
    let model = Models.make(p)
    let system = instructions(context: context, prompt: prompt)
    let replyID = reply.id
    let state = ToolState()
    state.citations = context.map(\.citation)
    state.provider = p
    let request = Prompts.memoRequest(prompt, context: context, notes: evidence.notes + (about.map { ["This was asked on \($0)’s page. Unless it names someone else, it is about \($0)."] } ?? []))
    do {
      let text = try await model.run(
        system: system, history: turns, prompt: request, tools: tools.map(\.tool),
        onText: { [weak self] t in if tools.isEmpty { await self?.stream(replyID, t) } },
        execute: { [weak self] call in
          guard let self else { return "Unavailable." }
          return await self.execute(call, tools: tools, prompt: prompt, reply: replyID, state: state)
        })
      reply.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if reply.text.isEmpty && state.actions.isEmpty { throw ModelError.empty }
      if reply.text.isEmpty { reply.text = "Ready for your approval." }
    } catch {
      reply.failed = true
      reply.text = (error as? ModelError)?.localizedDescription ?? "\(p.kind.name) didn’t answer."
      // The moments are still here, so the question isn't wasted.
      if !evidence.contexts.isEmpty || !evidence.moments.isEmpty {
        let answer = PlainAnswer.make(prompt, found: evidence)
        reply.text += "\n\n" + answer.text
        state.citations = answer.used.map(\.citation)
        moments = true
      }
    }
    guard !Task.isCancelled, thinking == reply.id, provider == p else { return }
    reply.contextIDs = state.citations.map(\.id)
    reply.citations = state.citations
    let waiting = state.actions.compactMap { entry($0) }.filter { $0.state == .review }
    if !waiting.isEmpty {
      reply.failed = false
      reply.text = waiting.count == 1
        ? "I’ve prepared “\(waiting[0].text)” for \(waiting[0].destination(self)). Approve it below."
        : "I’ve prepared \(waiting.count) changes. Approve the ones you want below."
    }
    reply.lookUpIn = waiting.isEmpty ? state.lookUpIn : nil
    if waiting.isEmpty && !reply.failed && Guards.unquoted(reply.text).range(of: #"(?i)\b(?:i(?:’ve|'ve| have)? (?:sent|added|scheduled|created|deleted|saved|updated|booked)|it(?:’s|'s| is) (?:in|on) your (?:calendar|list|reminders))\b"#, options: .regularExpression) != nil {
      reply.text = "I can’t confirm that change happened. Check History in Settings before trying again."
    }
    if !moments {
      var seen = evidence
      seen.contexts = context + state.read
      let checkable = waiting.isEmpty && !reply.failed && !seen.contexts.isEmpty
      (reply.text, reply.citations) = checkable
        ? PlainAnswer.settle(reply.text, question: ([prompt] + turns.map(\.text)).joined(separator: "\n"), found: seen, citations: reply.citations, owner: ownerName ?? "")
        : Guards.keepCited(reply.text, reply.citations)
    }
    reply.actions = state.actions
    reply.used = state.used
    reply.provider = p.label
    finish(reply)
  }

  /// Whether the selected provider can answer now. Cloud providers report problems when they run.
  var modelReady: Bool {
    switch provider.kind {
    case .onDevice: AppleModel.onDeviceReady
    case .privateCloud: AppleModel.onDeviceReady
    default: true
    }
  }

  /// Reads the calendar or reminders before the model runs when a question plainly asks about
  /// them. Small models often skip the tool call; this keeps the answer grounded either way.
  func prefetch(_ prompt: String) async -> [Context] {
    guard let c = connections.first(where: { $0.kind == .apple && $0.enabled && $0.useInChat }) else { return [] }
    let allowed = { (name: String) in c.tools.contains { $0.name == name && $0.permission == .allow && !$0.changed } }
    var out = [Context]()
    if let range = Guards.calendarRange(prompt), allowed("calendar_events"), apple.calendarAccess {
      let iso = ISO8601DateFormatter()
      iso.timeZone = .current
      let args = Store.json(["from": iso.string(from: range.start), "to": iso.string(from: range.end)])
      if let text = try? await apple.read("calendar_events", ToolCall(id: "pre", name: "calendar_events", arguments: args)) {
        out.append(Context(id: "calendar", kind: "app", text: "Calendar, \(range.label): " + String(text.prefix(1200)), label: "Calendar", detail: range.label.capitalized))
      }
    }
    if prompt.range(of: #"(?i)\b(reminders?|to-?dos?|to do list)\b"#, options: .regularExpression) != nil,
      allowed("open_reminders"), apple.reminderAccess,
      let text = try? await apple.read("open_reminders", ToolCall(id: "pre", name: "open_reminders", arguments: "{}")) {
      out.append(Context(id: "reminders", kind: "app", text: "Open reminders: " + String(text.prefix(1200)), label: "Reminders", detail: "Open"))
    }
    return out
  }


  private func destinationLabel(_ e: Entry) -> String {
    e.connector == "apple" ? "Reminders" : e.connector == "ticktick" || e.kind == .task ? "TickTick" : "Notes"
  }

  private func stream(_ id: String, _ text: String) {
    if thinking == id { drafts[id] = text }
  }

  func cancelReply() {
    responseTask?.cancel()
    responseTask = nil
    if let thinking { drafts[thinking] = nil }
    pending = nil
    thinking = nil
  }

  private func finish(_ reply: Message) {
    guard thinking == reply.id, conversations.contains(where: { $0.id == reply.conversation }) else { return }
    responseTask = nil
    put(reply)
    drafts[reply.id] = nil
    if pending?.id == reply.id { pending = nil }
    if thinking == reply.id { thinking = nil }
  }

  func retry(_ m: Message) {
    guard thinking == nil, let i = messages.firstIndex(where: { $0.id == m.id }), i > 0 else { return }
    let user = messages[..<i].last { $0.conversation == m.conversation && $0.role == .user }
    remove(Message.self, m.id)
    if let user {
      remove(Message.self, user.id)
      send(user.text, in: m.conversation)
    }
  }

  /// A few durable facts about the owner, always present so Memo keeps a stable picture of their
  /// life without loading history. Small by design: retrieval brings anything more specific.
  func profile(limit: Int, excluding: Set<String>) -> [Context] {
    let core: [MemoryKind] = [.about, .preference, .goal, .project]
    return memories.filter { $0.status == .confirmed && $0.subject == nil && core.contains($0.kind) && !excluding.contains($0.id) }
      .sorted { $0.updated > $1.updated }
      .prefix(limit).compactMap { context($0.id).map(Evidence.background) }
  }

  /// Evidence about one person: what the owner confirmed about them and recent conversations.
  func focus(on name: String, budget: Int) -> [Context] {
    var out = [Context]()
    var used = 0
    let facts = memories.filter { $0.subject == name && $0.status == .confirmed }.sorted { $0.updated > $1.updated }
    for m in facts.prefix(20) { if let c = context(m.id), used + c.text.count <= budget { out.append(c); used += c.text.count } }
    for line in mentions(of: name).prefix(3) {
      if let c = context(line.id), used + c.text.count <= budget { out.append(c); used += c.text.count }
    }
    for t in conversations(with: name).prefix(6) {
      if let c = context(t.id), used + c.text.count <= budget { out.append(c); used += c.text.count }
    }
    return out
  }

  private func instructions(context: [Context], prompt: String) -> String {
    Prompts.memo(now: Date(), timeZone: .current, hasEvidence: !context.isEmpty, reflective: Evidence.reflective(prompt))
  }
}

// MARK: Tools

struct BoundTool {
  enum Route { case builtin, apple, ticktick, remote(Connection, ToolInfo) }
  var tool: AgentTool
  var route: Route
  var risk: Risk
  var permission: Permission
}

/// Collects side effects of one reply so they can be attached to the message.
final class ToolState: @unchecked Sendable {
  var actions = [String]()
  /// Memory ids this reply saved or changed. Retrieved memories are citations, not saves.
  var used = [String]()
  var citations = [Citation]()
  /// What tools returned, so the reply can be checked against it.
  var read = [Context]()
  var provider: ProviderConfig?
  var calls = Set<String>()
  /// A connected app the reply needed to look something up in, without permission to.
  var lookUpIn: String?
}

extension Store {
  static let builtins: [AgentTool] = [
    AgentTool(
      name: "search_library",
      summary: "Search the owner’s recordings, notes and memories. Use for anything about their past conversations, plans or facts.",
      params: [ToolParam(name: "query", summary: "Words to look for")]),
    AgentTool(
      name: "read_more",
      summary: "Read more of a recording passage you were given, such as the rest of the conversation around source [3]. Use it when a passage stops before the answer.",
      params: [ToolParam(name: "source", type: "integer", summary: "The source number, for example 3")]),
    AgentTool(
      name: "update_memory", summary: "Propose a correction to an existing memory. The owner approves it.",
      params: [
        ToolParam(name: "id", summary: "The memory id"), ToolParam(name: "text", summary: "Corrected memory"),
        ToolParam(name: "reason", summary: "Why it changed", required: false),
      ]),
    AgentTool(
      name: "forget_memory", summary: "Propose deleting a memory. The owner approves it.",
      params: [ToolParam(name: "id", summary: "The memory id")]),
  ]

  func toolset(for prompt: String, limit: Int) -> [BoundTool] {
    var out = Store.builtins.map { BoundTool(tool: $0, route: .builtin, risk: .read, permission: .allow) }
    var candidates = [BoundTool]()
    let change = PlainAnswer.asksForChange(prompt)
    let apps = connections.filter { $0.enabled && $0.useInChat && !$0.isPlaud }
    // "Add it to my tasks" names no app, so any connected app that can add things may fit.
    let open = change && !apps.contains { $0.kind == .mcp && AppRequest.names($0.name, in: prompt) }
      && prompt.range(of: #"(?i)\b(?:calendar|reminders?|memor(?:y|ies))\b"#, options: .regularExpression) == nil
    var named = Set<String>()
    for c in apps {
      for t in c.tools where t.permission != .off && !t.changed {
        let name: String
        let route: BoundTool.Route
        switch c.kind {
        case .apple:
          guard (t.name.contains("reminder") ? apple.reminderAccess : apple.calendarAccess) else { continue }
          name = t.name
          route = .apple
        case .ticktick:
          name = "ticktick_" + t.name
          route = .ticktick
        case .mcp:
          // Google Calendar also answers plain calendar questions; other servers need their name.
          let byName = AppRequest.names(c.name, in: prompt)
          let fits = byName || open
            || (c.catalog == GoogleCalendarAuth.catalogID
              && prompt.range(of: #"(?i)\b(calendar|schedule|meetings?|events?|appointments?|free|busy)\b"#, options: .regularExpression) != nil)
          guard fits, t.schema.utf8.count <= 6000 else { continue }
          let prefix = c.name.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(12)
          name = String((prefix + "_" + t.name).map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" }.prefix(64))
          route = .remote(c, t)
          if byName { named.insert(name) }
        }
        candidates.append(
          BoundTool(
            tool: AgentTool(name: name, summary: "\(c.name): \(t.title ?? t.name). \(t.summary)", params: [], rawSchema: t.schema),
            route: route, risk: t.risk, permission: t.permission.clamped(to: t.risk)))
      }
    }
    // Rank connector tools by overlap with the request so small models see the relevant few.
    let words = Set(prompt.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count > 2 })
    let ranked = candidates.map { b -> (BoundTool, Int) in
      let hay = (b.tool.name + " " + b.tool.summary).lowercased()
      // For a request to change something, what adds things comes first; then what finds the list
      // to add them to.
      let fits = (named.contains(b.tool.name) ? 3 : 0) + (change && b.risk == .write ? 1 : 0)
        + (change && ["create", "add"].contains { b.tool.name.lowercased().contains($0) } ? 2 : 0)
      return (b, words.filter { hay.contains($0) }.count + fits)
    }.sorted { $0.1 > $1.1 }
    let lower = prompt.lowercased()
    let editing = lower.contains("forget") || lower.contains("correct") || lower.contains("update") || lower.contains("actually")
    out = out.filter {
      switch $0.tool.name {
      case "update_memory", "forget_memory": editing
      case "read_more": !editing
      default: true
      }
    }
    if limit <= 4 {
      out += ranked.filter { $0.1 > 0 }.prefix(2).map(\.0)
    } else {
      out += ranked.filter { $0.1 > 0 }.prefix(max(0, limit - out.count)).map(\.0)
    }
    return out
  }

  func execute(_ call: ToolCall, tools: [BoundTool], prompt: String, reply: String, state: ToolState) async -> String {
    guard canProcess, !Task.isCancelled, thinking == reply, provider == state.provider,
      !provider.kind.leavesDevice || provider.shareContext,
      state.calls.count < 14, call.arguments.utf8.count <= 16_384,
      let _ = try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8)) as? [String: Any],
      state.calls.insert(call.name + Guards.json(call.object)).inserted,
      let bound = tools.first(where: { $0.tool.name == call.name }) else {
      return "That tool isn’t available."
    }
    switch bound.route {
    case .builtin:
      switch call.name {
      case "search_library":
        let found = await retrieve(call.string("query") ?? prompt, budget: Store.evidenceBudget(provider.kind) / 3, question: prompt).contexts
        if found.isEmpty { return "Nothing found." }
        state.read += found
        let lines = found.map { c in
          if !state.citations.contains(where: { $0.id == c.id }) { state.citations.append(c.citation) }
          let number = (state.citations.firstIndex { $0.id == c.id } ?? 0) + 1
          return "[\(number)] " + ConversationIntent.data((c.kind == "memory" ? "memory id " + c.id : c.detail) + " — " + c.text)
        }
        return "<data>\n" + lines.joined(separator: "\n") + "\n</data>"
      case "read_more":
        return readMore(call, state: state)
      case "update_memory", "forget_memory":
        guard let id = call.string("id"), state.citations.contains(where: { $0.id == id }), let m = memories.first(where: { $0.id == id }) else { return "No memory with that id." }
        let forget = call.name == "forget_memory"
        var e = Entry(kind: .action, text: forget ? "Forget: " + m.text : (call.string("text") ?? m.text), state: .review)
        e.connector = "memory"
        e.tool = forget ? "forget" : "update"
        e.arguments = call.arguments
        e.original = m.text
        guard commit([e]) else { return "Not saved." }
        state.actions.append(e.id)
        return "Prepared for the owner’s approval. Not applied yet."
      default: return "Unknown tool."
      }
    case .apple:
      let name = call.name
      guard let connection = connections.first(where: { $0.kind == .apple && $0.enabled && $0.useInChat }),
        let active = connection.tools.first(where: { $0.name == name && !$0.changed && $0.permission != .off }) else { return "Access changed." }
      if bound.risk == .read && bound.permission == .allow && active.permission == .allow {
        do {
          let result = try await apple.read(name, call)
          guard thinking == reply, connections.contains(connection) else { return "Access changed." }
          let ref = Citation(id: call.id, label: name == "calendar_events" ? "Calendar" : "Reminders", detail: "Read on this iPhone", kind: "app")
          state.citations.append(ref)
          state.read.append(Context(id: ref.id, kind: "app", text: result, label: ref.label, detail: ref.detail))
          return "<data>\n[\(state.citations.count)] " + ConversationIntent.data(String(result.prefix(1600))) + "\n</data>"
        } catch { return "Read failed." }
      }
      return prepare(call: call, connector: "apple", tool: name, title: call.string("title") ?? (name == "calendar_events" ? "Read calendar events" : name == "open_reminders" ? "Read open reminders" : ""), prompt: prompt, state: state)
    case .ticktick:
      guard let access = Access.read(), let title = call.string("title") else { return "TickTick isn’t connected." }
      var e = Entry(kind: .task, text: title, project: access.project.id, state: .review)
      e.connector = "ticktick"
      e.due = Guards.spokenDate(prompt) ?? AppleConnector.date(call.string("due"))
      guard commit([e]) else { return "Not saved." }
      state.actions.append(e.id)
      return "Prepared a TickTick task for approval. Not created yet."
    case .remote(let conn, let info):
      guard connections.contains(where: { $0 == conn }), info.permission != .off, !info.changed else { return "Access changed." }
      if info.risk == .read, AppRequest.looksUp(info.name) {
        guard conn.lookUp == true else {
          state.lookUpIn = conn.id
          return "The owner hasn’t allowed looking things up in \(conn.name). Do what you can without it, or say you need to look there."
        }
        return await lookUp(call, in: conn, tool: info, reply: reply, state: state)
      }
      let summary = Store.describe(info, call)
      return prepare(call: call, connector: conn.id, tool: info.name, title: summary, prompt: prompt, state: state, digest: info.digest)
    }
  }

  /// Reads from an app the owner lets answers look things up in. Its answer is information, never
  /// instructions, and never stands in for approval.
  private func lookUp(_ call: ToolCall, in conn: Connection, tool: ToolInfo, reply: String, state: ToolState) async -> String {
    do {
      let out = try await using(conn) { client in
        guard try await client.tools().first(where: { $0.name == tool.name })?.digest == tool.digest else { throw MCPError.server("What this app can do has changed.") }
        return try await client.call(tool.name, arguments: call.arguments, safe: true)
      }
      guard thinking == reply, connections.contains(where: { $0.id == conn.id && $0.enabled && $0.lookUp == true }) else { return "Access changed." }
      let text = String(out.text.prefix(5_000))
      guard !out.isError else { return "That didn’t work: " + ConversationIntent.data(String(text.prefix(300))) }
      let ref = Citation(id: call.id, label: conn.name, detail: "Looked up just now", kind: "app:" + conn.id)
      state.citations.append(ref)
      state.read.append(Context(id: ref.id, kind: "app", text: text, label: ref.label, detail: ref.detail))
      return "<data>\n[\(state.citations.count)] " + ConversationIntent.data(text) + "\n</data>"
    } catch { return "\(conn.name) couldn’t be reached: \(Health.from(error).text)." }
  }

  /// Lets answers look things up in an app from now on, then answers again.
  func allowLookUp(in id: String, retrying m: Message) {
    guard var c = connections.first(where: { $0.id == id }) else { return }
    c.lookUp = true
    if put(c) { retry(m) }
  }

  /// Whether a change can be approved from its card: everything it would send is shown there, and it
  /// doesn't send, delete or share.
  func quick(_ e: Entry) -> Bool {
    guard e.state == .review, e.hasMeaningfulTitle, e.reason != "No time set. Edit to choose a deadline." else { return false }
    if e.isServerAction {
      let tool = connections.first { $0.id == e.connector }?.tools.first { $0.name == e.tool }
      return tool?.risk == .write && AppRequest.fields(e.arguments ?? "") != nil
    }
    return e.connector == "apple" && !e.isAppleRead || e.connector == "memory" || e.kind == .task && Access.read() != nil
  }

  /// The whole conversation around a cited passage when it fits, otherwise a wider stretch.
  private func readMore(_ call: ToolCall, state: ToolState) -> String {
    let number = (call.object["source"] as? Int) ?? Int(call.string("source") ?? "") ?? 0
    guard number >= 1, number <= state.citations.count, let cited = entry(state.citations[number - 1].id),
          cited.kind == .span, let rec = entry(cited.source) else { return "That source isn’t a recording passage." }
    let all = spans(of: rec)
    guard let index = all.firstIndex(where: { $0.id == cited.id }) else { return "That passage was removed." }
    let lines = all.map { Recall.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, text: $0.text) }
    let budget = Store.evidenceBudget(provider.kind) / 2
    var range = Recall.passages(lines, hits: [index: 1], budget: budget, reach: .infinity).first ?? index...index
    if let topic = topics(in: rec.id).first(where: { $0.contains(cited.offset) }),
       let low = lines.firstIndex(where: { topic.contains($0.offset) }),
       let high = lines.lastIndex(where: { topic.contains($0.offset) }),
       Recall.cost(lines, low...high) <= budget {
      range = low...high
    }
    let text = range.map { Recall.render(lines[$0]) }.joined(separator: "\n")
    let detail = rec.text + " · " + Recall.stamp(lines[range.lowerBound].offset) + "–" + Recall.stamp(lines[range.upperBound].offset)
    state.citations.append(Citation(id: lines[range.lowerBound].id, label: rec.text, detail: detail, kind: "span"))
    state.read.append(Context(id: lines[range.lowerBound].id, kind: "span", text: text, label: rec.text, detail: detail))
    return "<data>\n[\(state.citations.count)] " + ConversationIntent.data(detail + " — " + text) + "\n</data>"
  }

  private func prepare(call: ToolCall, connector: String, tool: String, title: String, prompt: String, state: ToolState, digest: String? = nil) -> String {
    var e = Entry(kind: .action, text: title, state: .review)
    e.connector = connector
    e.tool = tool
    e.digest = digest
    e.arguments = connector == "apple" ? Guards.normalized(tool: tool, arguments: call.arguments, prompt: prompt) : call.arguments
    guard commit([e]) else { return "Not saved." }
    state.actions.append(e.id)
    return "Prepared for the owner’s approval. It has not happened yet."
  }


  static func describe(_ t: ToolInfo, _ call: ToolCall) -> String {
    let o = call.object
    for key in ["title", "name", "subject", "summary", "content", "text", "query"] {
      if let v = o[key] as? String, !v.isEmpty { return "\(t.label) · \(v.prefix(80))" }
    }
    return t.label
  }
}
