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
    let window = Array(history.suffix(small ? 4 : 10))
    let lastAnswer = window.lastIndex { $0.role == .assistant }
    for (index, turn) in window.enumerated() {
      if turn.role == .user { question = turn; continue }
      defer { question = nil }
      guard let question, !turn.failed, !turn.text.isEmpty, turn.actions.isEmpty, turn.provider != nil,
        explicitSearch(question.text) == nil, Guards.explicitFact(question.text) == nil else { continue }
      let grounded = !turn.citations.isEmpty || !turn.used.isEmpty || turn.contextIDs?.isEmpty == false
      if grounded {
        // Only the latest grounded answer, so "Why?" has something to refer to. Its markers point
        // at an earlier evidence list, so they go; the evidence itself is retrieved again.
        guard index == lastAnswer else { continue }
        var plain = turn
        plain.text = turn.text.replacingOccurrences(of: #"\s?\[\d+\]"#, with: "", options: .regularExpression)
        pairs.append(contentsOf: [question, plain])
      } else {
        pairs.append(contentsOf: [question, turn])
      }
    }
    return pairs
  }

  enum Scope: String { case library, notes, recordings, memories, chats }

  static func search(_ prompt: String) -> (scope: Scope, query: String)? {
    guard let prefix = prompt.range(of: #"(?i)^(?:search|find in) (?:my )?(?:library|recordings|notes|memories|chats)(?: for)?[: ]+"#, options: .regularExpression),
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

/// Selects live records for a bounded prompt. Older assistant replies never become evidence.
nonisolated enum MemoRecall {
  static func followsUp(_ question: String) -> Bool {
    let text = question.lowercased()
    let terms = Vault.terms(question).count
    if terms <= 7, text.range(of: #"\b(that|it|those|them|he|she|they|his|her|their|previous|earlier|the same)\b"#, options: .regularExpression) != nil { return true }
    // "Why?", "And Priya?", "What about Tuesday?"
    return terms <= 4 && text.range(of: #"^\s*(why|how come|and\b|what about|how about|what else|who else|when\b|where\b|really)"#, options: .regularExpression) != nil
  }

  static func query(_ prompt: String, history: [Message]) -> String {
    guard followsUp(prompt),
          let previous = history.last(where: { $0.role == .user }) else { return prompt }
    // Current words take priority under FTS's term cap.
    return prompt + " " + Vault.terms(previous.text).prefix(6).joined(separator: " ")
  }

  static func olderOwnerTurns(_ history: [Message], query: String, small: Bool) -> [Message] {
    let words = Set(Vault.terms(query))
    guard !words.isEmpty else { return [] }
    return history.dropLast(small ? 4 : 10).reversed().compactMap { turn -> (Message, Int)? in
      guard turn.role == .user, Guards.explicitFact(turn.text) == nil,
            ConversationIntent.explicitSearch(turn.text) == nil else { return nil }
      let matches = words.intersection(Vault.terms(turn.text)).count
      return matches > 0 ? (turn, matches) : nil
    }.sorted {
      $0.1 == $1.1 ? $0.0.created > $1.0.created : $0.1 > $1.1
    }.prefix(small ? 2 : 4).map(\.0)
  }

  /// Quotations cover bounded windows across the timeline, with explicit gaps.
  static func recordingEvidence(_ lines: [String], budget: Int) -> (text: String, indices: Set<Int>) {
    let full = lines.joined(separator: "\n")
    if full.utf8.count <= budget { return (full, Set(lines.indices)) }
    guard !lines.isEmpty else { return ("", []) }
    let sections = min(lines.count, budget >= 10_000 ? 10 : 5)
    let omission = "[Transcript omitted]\n"
    let allowance = max(0, budget / sections - omission.utf8.count - 1)
    var chosen = [Int]()
    for part in 0..<sections {
      let low = part * lines.count / sections
      let high = (part + 1) * lines.count / sections
      let middle = part == 0 ? low : part == sections - 1 ? high - 1 : (low + high) / 2
      var left = middle
      var right = middle
      var used = lines[middle].utf8.count + 1
      guard used <= allowance else { continue }
      while left > low || right + 1 < high {
        let growLeft = left > low && (right + 1 == high || middle - left < right - middle)
        let next = growLeft ? left - 1 : right + 1
        let cost = lines[next].utf8.count + 1
        guard used + cost <= allowance else { break }
        used += cost
        if growLeft { left = next } else { right = next }
      }
      chosen.append(contentsOf: left...right)
    }
    var last: Int?
    let text = chosen.map { index in
      defer { last = index }
      return (last == index - 1 || (last == nil && index == 0) ? "" : omission) + lines[index]
    }.joined(separator: "\n")
    return (text, Set(chosen))
  }

  /// Deterministic time coverage for the bounded semantic scan. Lexical search covers all rows.
  static func distributed<T>(_ items: [T], limit: Int) -> [T] {
    guard limit > 0 else { return [] }
    guard items.count > limit else { return items }
    guard limit > 1 else { return Array(items.prefix(1)) }
    return (0..<limit).map { items[$0 * (items.count - 1) / (limit - 1)] }
  }
}
