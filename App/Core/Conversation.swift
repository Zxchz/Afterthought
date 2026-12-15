import Foundation

/// Only narrow owner utterances take a local shortcut. Every external effect still needs policy.
nonisolated enum ConversationIntent {
  static func direct(_ prompt: String, alias: String) -> Intent? {
    Parse.intent(prompt, phrase: alias) ?? Parse.intent(alias + ", " + prompt, phrase: alias)
  }

  /// Review-only drafting accepts ordinary reminder titles that are ineligible for automation.
  static func reminder(_ prompt: String) -> Entry? {
    let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let prefix = p.range(of: #"(?i)^(?:please )?remind me to +"#, options: .regularExpression),
      !p.hasSuffix("?"), p.count < 240 else { return nil }
    let body = String(p[prefix.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    guard body.count > 2 else { return nil }
    let title = body.prefix(1).uppercased() + body.dropFirst()
    var draft = Entry(kind: .action, text: title, state: .review)
    var fields = ["title": title]
    draft.connector = "apple"
    draft.tool = "create_reminder"
    if let date = Guards.spokenDate(body),
       body.range(of: #"(?i)\b(\d{1,2}(:\d\d)?\s*(am|pm)|\d{1,2}:\d{2}|noon|midnight)\b"#, options: .regularExpression) != nil {
      fields["due"] = ISO8601DateFormatter().string(from: date)
      draft.due = date
    } else if body.range(of: #"(?i)\b(today|tomorrow|tonight|next|later|at|by|morning|afternoon|evening|\w+day|week|month|hours?|minutes?)\b"#, options: .regularExpression) != nil {
      draft.reason = "No time set. Edit to choose a deadline."
    }
    draft.arguments = Guards.json(fields)
    return draft
  }

  static func correction(_ prompt: String) -> String? {
    let prefixes = ["actually, ", "correction: ", "change that to ", "update that to "]
    guard let prefix = prefixes.first(where: { prompt.lowercased().hasPrefix($0) }),
      !prompt.hasSuffix("?"), prompt.count <= 280 else { return nil }
    let body = String(prompt.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    guard body.count >= 3 else { return nil }
    return Extract.secondPerson(body)
  }

  static func inventory(_ prompt: String) -> Bool {
    let words = prompt.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
    return ["what do you remember about me", "what do you know about me", "show my memories", "list my memories"].contains(words)
  }

  static func rule(_ prompt: String, alias: String) -> Rule? {
    let p = prompt.lowercased()
    guard p.hasPrefix("whenever i ask") || p.hasPrefix("every time i ask") || p.hasPrefix("set up hands-free"),
      !p.contains("?"), !p.contains("don't"), !p.contains("not ") else { return nil }
    let choices = Rule.Target.allCases.filter { p.contains($0.word) }
    guard choices.count == 1, let target = choices.first else { return nil }
    var rule = Rule(name: "Add to " + target.label)
    rule.target = target
    rule.phrase = alias
    rule.mode = .review
    rule.sources = [.chat]
    return rule
  }

  static func contextAllowed(local: Bool, sharing: Bool) -> Bool { local || sharing }

  /// Keep only complete conversational pairs. Re-fetch facts instead of replaying stale answers.
  static func recent(_ history: [Message], small: Bool) -> [Message] {
    var pairs = [Message]()
    var question: Message?
    for turn in history.suffix(small ? 4 : 10) {
      if turn.role == .user { question = turn; continue }
      defer { question = nil }
      guard let question, !turn.failed, !turn.text.isEmpty, turn.actions.isEmpty,
        turn.citations.isEmpty, turn.used.isEmpty, turn.contextIDs?.isEmpty != false, turn.provider != nil,
        explicitSearch(question.text) == nil, Guards.explicitFact(question.text) == nil else { continue }
      pairs.append(contentsOf: [question, turn])
    }
    return pairs
  }

  enum Scope: String { case library, notes, recordings, memories }

  static func search(_ prompt: String) -> (scope: Scope, query: String)? {
    guard let prefix = prompt.range(of: #"(?i)^(?:search|find in) (?:my )?(?:library|recordings|notes|memories)(?: for)?[: ]+"#, options: .regularExpression),
          let scope = prompt[prefix].lowercased().split(whereSeparator: { !$0.isLetter })
            .compactMap({ Scope(rawValue: String($0)) }).first else { return nil }
    let query = String(prompt[prefix.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    return query.isEmpty ? nil : (scope, query)
  }

  static func explicitSearch(_ prompt: String) -> String? { search(prompt)?.query }

  static func data(_ text: String) -> String {
    text.replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
  }
}
