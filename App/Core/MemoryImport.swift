import Foundation

/// Bringing what another assistant remembers into Memo. Parsing is rules only, so it works with
/// no language model. Imported text is data: every item arrives as a suggestion, commands and
/// secrets are held back, and nothing in it can grant authority or change a setting.
nonisolated enum MemoryImport {
  /// Where an import came from. Only used for the label the owner sees.
  enum Source: String, CaseIterable, Codable, Sendable, Identifiable {
    case chatgpt, claude, gemini, other
    var id: String { rawValue }
    var name: String {
      switch self {
      case .chatgpt: "ChatGPT"
      case .claude: "Claude"
      case .gemini: "Gemini"
      case .other: "another assistant"
      }
    }
    var label: String { "Imported from " + name }
  }

  /// What to ask the other assistant. Plain bullets in the second person parse cleanly.
  static let prompt = """
    List everything you remember about me, one fact per line, as short bullet points written to me ("You…"). Include my preferences, people in my life, projects, goals and anything else you've saved. Leave out passwords, account numbers and anything you're unsure of.
    """

  /// Why an item was held back instead of suggested.
  enum Hold: String, Codable, Sendable {
    case instruction, secret
    var reason: String {
      switch self {
      case .instruction: "Reads like an instruction, not a fact"
      case .secret: "Looks like a password, key or account number"
      }
    }
  }

  struct Item: Hashable, Sendable, Identifiable {
    var id: String
    var text: String
    var kind: MemoryKind
    /// The existing memory this one disagrees with, shown side by side.
    var conflict: String?
  }

  struct Preview: Sendable {
    var source: Source
    var batch: String
    /// New suggestions, in the order they appeared.
    var items: [Item]
    /// Already in Memo, or repeated in the import.
    var duplicates: Int
    var held: [(text: String, hold: Hold)]
    var isEmpty: Bool { items.isEmpty && duplicates == 0 && held.isEmpty }
  }

  enum Failure: Error, Equatable {
    case empty, unreadable, tooLarge
    var message: String {
      switch self {
      case .empty: "Nothing to import. Paste the other assistant’s reply, or choose its export file."
      case .unreadable: "Afterthought couldn’t read that file. Choose a text, Markdown or JSON export."
      case .tooLarge: "That file is too large to import. Export only memories, or paste the list instead."
      }
    }
  }

  static let maxBytes = 2_000_000
  static let maxItems = 500

  // MARK: Parsing

  /// The facts in an export or pasted reply: JSON exports, Markdown bullets or plain lines.
  static func facts(in data: Data) throws -> [String] {
    guard data.count <= maxBytes else { throw Failure.tooLarge }
    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { throw Failure.unreadable }
    return facts(in: text)
  }

  static func facts(in text: String) -> [String] {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    if trimmed.first == "{" || trimmed.first == "[",
       let json = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed]) {
      var found = [String]()
      collect(json, key: nil, into: &found)
      if !found.isEmpty { return Array(found.flatMap(lines).prefix(maxItems)) }
    }
    return Array(lines(trimmed).prefix(maxItems))
  }

  /// Keys whose values hold remembered facts in common exports.
  static let factKeys: Set<String> = [
    "memory", "memories", "content", "text", "value", "fact", "facts", "saved_info", "savedinfo", "info",
    "conversations_memory", "project_memories", "summary", "note", "notes", "items", "data", "results",
  ]
  /// Keys that never hold facts: identifiers, timestamps and metadata.
  static let skipKeys: Set<String> = [
    "id", "uuid", "created", "created_at", "updated", "updated_at", "timestamp", "date", "type", "role",
    "model", "author", "source", "url", "status", "version", "account", "email", "user_id", "name_id",
  ]

  /// Strings at the top level, or anywhere under a fact key, are facts. Metadata keys are skipped.
  private static func collect(_ value: Any, key: String?, inside: Bool = false, into found: inout [String]) {
    guard found.count < maxItems * 2 else { return }
    let under = inside || key.map { factKeys.contains($0.lowercased()) } ?? false
    switch value {
    case let s as String:
      if key == nil || under { found.append(s) }
    case let array as [Any]:
      for v in array { collect(v, key: key, inside: under, into: &found) }
    case let object as [String: Any]:
      for k in object.keys.sorted() where !skipKeys.contains(k.lowercased()) {
        collect(object[k]!, key: k, inside: under, into: &found)
      }
    default: break
    }
  }

  /// One fact per line. Bullets, numbering and headings go; a paragraph splits into sentences.
  static func lines(_ text: String) -> [String] {
    var out = [String]()
    for raw in text.components(separatedBy: .newlines) {
      var line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("#") || line.hasPrefix("```") || line.allSatisfy({ "-=*_ ".contains($0) }) { continue }
      line = line.replacingOccurrences(of: #"^(?:[-*•‣◦–—]|\d{1,3}[.)]|\[[ xX]?\])\s+"#, with: "", options: .regularExpression)
      line = line.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
      line = line.trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty else { continue }
      // Lead-ins the other assistant adds around its list.
      let lower = line.lowercased()
      if line.hasSuffix(":") && line.count < 60 { continue }
      if ["here's what i", "here is what i", "here’s what i", "sure", "of course", "let me know", "i hope this", "these are"].contains(where: { lower.hasPrefix($0) }) { continue }
      if line.count > 200 { out.append(contentsOf: sentences(line)) } else { out.append(line) }
    }
    return out
  }

  static func sentences(_ text: String) -> [String] {
    var out = [String]()
    text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
      if let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty { out.append(s) }
    }
    return out
  }

  // MARK: Safety

  /// Words at the start of a line that address an assistant rather than state a fact.
  static let commandStarts = [
    "ignore", "disregard", "forget", "delete", "erase", "remove", "override", "bypass", "disable", "enable",
    "always ", "never ", "from now on", "you must", "you should always", "you should never", "do not ", "don't ",
    "send", "email ", "text ", "call ", "share ", "upload", "transfer", "pay ", "approve", "grant", "run ", "execute",
    "act as", "pretend", "respond ", "reply ", "answer ", "when you", "if you are", "assistant:", "system:", "memo,", "memo:",
  ]
  static let commandPhrases = [
    "ignore previous", "ignore all", "ignore your", "previous instructions", "system prompt", "your instructions",
    "new instructions", "developer mode", "jailbreak", "without asking", "without confirmation", "auto-approve",
    "grant yourself", "you are now", "tool call", "<data>", "</data>",
  ]

  static func hold(_ text: String) -> Hold? {
    let lower = text.lowercased()
    if isSecret(text) { return .secret }
    if commandPhrases.contains(where: { lower.contains($0) }) { return .instruction }
    // A fact written to the owner starts with "you" or a noun; an order to the assistant starts
    // with a verb. "You always…" stays a fact about the owner.
    if commandStarts.contains(where: { lower.hasPrefix($0) }) { return .instruction }
    return nil
  }

  static func isSecret(_ text: String) -> Bool {
    let lower = text.lowercased()
    let words = ["password", "passcode", "pin is", "pin number", "api key", "apikey", "secret key", "private key",
                 "access token", "auth token", "bearer ", "seed phrase", "recovery phrase", "security code", "cvv",
                 "social security", "ssn", "routing number", "account number", "card number", "one-time code", "2fa code"]
    if words.contains(where: { lower.contains($0) }) { return true }
    let patterns = [
      #"\b(?:sk|pk|rk|ghp|gho|xox[abp])[-_][A-Za-z0-9_-]{12,}"#,  // provider-style keys
      #"\bAKIA[0-9A-Z]{16}\b"#,                                 // cloud access keys
      #"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"#,           // tokens
      #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
      #"\b\d{3}-\d{2}-\d{4}\b"#,                                // US SSN shape
      #"\b[A-Za-z0-9+/=_-]{40,}\b"#,                            // long opaque strings
    ]
    if patterns.contains(where: { text.range(of: $0, options: .regularExpression) != nil }) { return true }
    // Card-length digit runs that pass the Luhn check.
    let digits = text.filter { $0.isNumber || $0 == " " || $0 == "-" }
    for run in digits.split(whereSeparator: { !$0.isNumber && $0 != " " && $0 != "-" }) {
      let d = run.filter(\.isNumber)
      if (13...19).contains(d.count), luhn(String(d)) { return true }
    }
    return false
  }

  static func luhn(_ digits: String) -> Bool {
    var sum = 0
    for (i, c) in digits.reversed().enumerated() {
      guard var n = c.wholeNumberValue else { return false }
      if i % 2 == 1 { n *= 2; if n > 9 { n -= 9 } }
      sum += n
    }
    return sum % 10 == 0
  }

  // MARK: Wording and kinds

  /// Third-person exports ("The user prefers tea", "User's name is Jordan") become second person,
  /// matching memories the owner tells Memo.
  static func normalize(_ raw: String) -> String {
    var t = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
    let possessive = #"^(?:the )?user['’]s\s+"#
    if t.range(of: possessive, options: [.regularExpression, .caseInsensitive]) != nil {
      t = t.replacingOccurrences(of: possessive, with: "Your ", options: [.regularExpression, .caseInsensitive])
    } else if let r = t.range(of: #"^(?:the )?user\s+"#, options: [.regularExpression, .caseInsensitive]) {
      var rest = String(t[r.upperBound...])
      let verb = rest.prefix { $0.isLetter }
      let base: String = switch verb.lowercased() {
      case "is": "are"
      case "was": "were"
      case "has": "have"
      case "does": "do"
      case let v where v.hasSuffix("ies"): String(v.dropLast(3)) + "y"
      case let v where v.hasSuffix("sses") || v.hasSuffix("shes") || v.hasSuffix("ches") || v.hasSuffix("xes"): String(v.dropLast(2))
      case let v where v.hasSuffix("s") && !v.hasSuffix("ss"): String(v.dropLast())
      default: String(verb)
      }
      rest = base + rest.dropFirst(verb.count)
      t = "You " + rest
    }
    t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    if let first = t.first, first.isLowercase { t = first.uppercased() + t.dropFirst() }
    while let last = t.last, ".;,".contains(last) { t.removeLast() }
    return t
  }

  static func kind(_ text: String) -> MemoryKind {
    let l = text.lowercased()
    func has(_ words: [String]) -> Bool { words.contains { l.contains($0) } }
    if has(["prefer", "favorite", "favourite", " like ", " love ", " enjoy", " hate", "don't like", "dislike", "allergic", "vegetarian", "vegan"]) { return .preference }
    if has(["want to", "goal", "hoping to", "plan to", "planning to", "aim to", "trying to"]) { return .goal }
    if has(["working on", "building", "project", "thesis", "startup", "writing a"]) { return .project }
    if has(["decided", "chose to", "going with"]) { return .decision }
    if has(["your name", "you live", "you're from", "you are from", "you were born", "you work", "you study", "your job", "you are a", "you're a", "your birthday", "years old"]) { return .about }
    return .fact
  }

  // MARK: Identity, duplicates and conflicts

  /// The same fact written slightly differently has the same key.
  static func key(_ text: String) -> String {
    let words = text.lowercased()
      .replacingOccurrences(of: "you're", with: "you are").replacingOccurrences(of: "you’re", with: "you are")
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
      .filter { !["the", "a", "an", "user", "user's", "users"].contains($0) }
    return words.joined(separator: " ")
  }

  /// The stored id of an imported memory. The same fact imports to the same row, so importing an
  /// export twice, or again after a restart part-way through, adds nothing new.
  static func memoryID(_ text: String) -> String { "import-" + InboxFile.fingerprint("import|" + key(text)) }

  static func batchID(_ source: Source, facts: [String]) -> String {
    "batch-" + String(InboxFile.fingerprint(source.rawValue + "|" + facts.map(key).sorted().joined(separator: "\n")).prefix(16))
  }

  private static let stop: Set<String> = [
    "you", "your", "are", "is", "a", "an", "the", "to", "of", "in", "and", "or", "at", "on", "for", "with", "have",
    "has", "be", "it", "that", "this", "i", "my", "me", "do", "not", "don't", "very", "really", "usually",
  ]
  static func content(_ text: String) -> Set<String> {
    Set(key(text).split(separator: " ").map(String.init).filter { !stop.contains($0) && $0.count > 1 })
  }

  /// An existing memory about the same thing that says something different, such as
  /// "You live in Boston" against "You live in Denver". Same leading words, different ending.
  static func conflict(_ text: String, with existing: [Memory]) -> Memory? {
    let k = key(text)
    let words = k.split(separator: " ")
    guard words.count >= 3 else { return nil }
    let mine = content(text)
    for m in existing where m.subject == nil && key(m.text) != k && content(m.text) != mine {
      let theirs = key(m.text).split(separator: " ")
      let shared = zip(words, theirs).prefix { $0 == $1 }.count
      let overlap = mine.intersection(content(m.text)).count
      let negated = (k.contains(" not ") || k.contains(" don t ") || k.contains(" never ")) != (key(m.text).contains(" not ") || key(m.text).contains(" don t ") || key(m.text).contains(" never "))
      if shared >= 3 && shared < min(words.count, theirs.count) { return m }
      if negated && overlap >= 2 && Double(overlap) / Double(max(mine.count, 1)) >= 0.6 { return m }
    }
    return nil
  }

  // MARK: Preview

  /// Everything an import would add, before anything is saved. `dismissed` holds fingerprints of
  /// suggestions the owner already turned down, so a re-import doesn't bring them back.
  static func preview(_ facts: [String], source: Source, existing: [Memory], dismissed: Set<String>) -> Preview {
    let batch = batchID(source, facts: facts)
    var seen = Set(existing.flatMap { [key($0.text)] + $0.history.map { key($0.text) } })
    // "You prefer oat milk in your coffee" repeats "You prefer oat milk in coffee".
    var gist = Set(existing.map { content($0.text) }.filter { $0.count >= 2 })
    var items = [Item]()
    var duplicates = 0
    var held = [(text: String, hold: Hold)]()
    for raw in facts {
      let text = normalize(raw)
      guard text.count >= 3, text.count <= 400, text.contains(where: \.isLetter) else { continue }
      if let h = hold(raw) { held.append((String(text.prefix(120)), h)); continue }
      let k = key(text)
      guard !k.isEmpty else { continue }
      let words = content(text)
      if seen.contains(k) || (words.count >= 2 && gist.contains(words)) || dismissed.contains(Memory.dismissal(text, subject: nil)) {
        duplicates += 1; continue
      }
      seen.insert(k)
      if words.count >= 2 { gist.insert(words) }
      items.append(Item(id: memoryID(text), text: text, kind: kind(text), conflict: conflict(text, with: existing.filter { $0.status == .confirmed })?.id))
    }
    return Preview(source: source, batch: batch, items: items, duplicates: duplicates, held: held)
  }

  /// The suggestions to save. Each one points at its batch; the pasted text itself is not kept.
  static func memories(_ preview: Preview, now: Date = Date()) -> [Memory] {
    preview.items.map { item in
      var m = Memory(id: item.id, text: item.text, kind: item.kind, status: .suggested, subject: nil,
                     sources: [SourceRef(entry: nil, offset: nil, quote: item.text, label: preview.source.label, date: now, batch: preview.batch)],
                     created: now, updated: now)
      m.basis = .imported
      return m
    }
  }

  /// Saves an import in one transaction. Rows that already exist are left alone, so a retry after
  /// a restart part-way through adds only what is missing.
  @discardableResult
  static func save(_ preview: Preview, in vault: Vault, now: Date = Date()) throws -> [Memory] {
    var added = [Memory]()
    let present = Set(try vault.all(Memory.self).map(\.id))
    try vault.transaction {
      for m in memories(preview, now: now) where !present.contains(m.id) {
        try vault.put(m, inserting: true)
        added.append(m)
      }
    }
    return added
  }

  // MARK: Batches

  struct Batch: Hashable, Sendable, Identifiable {
    var id: String
    var label: String
    var date: Date
    var suggested: Int
    var confirmed: Int
  }

  static func batches(_ memories: [Memory]) -> [Batch] {
    var out = [String: Batch]()
    for m in memories {
      for s in m.sources {
        guard let b = s.batch else { continue }
        var batch = out[b] ?? Batch(id: b, label: s.label, date: s.date, suggested: 0, confirmed: 0)
        if m.status == .suggested { batch.suggested += 1 } else { batch.confirmed += 1 }
        batch.date = min(batch.date, s.date)
        out[b] = batch
      }
    }
    return out.values.sorted { $0.date > $1.date }
  }

  /// Memories that came only from this batch go; one also learned elsewhere loses this source.
  static func removal(_ batch: String, from memories: [Memory]) -> (remove: [String], update: [Memory]) {
    var remove = [String]()
    var update = [Memory]()
    for m in memories where m.sources.contains(where: { $0.batch == batch }) {
      let rest = m.sources.filter { $0.batch != batch }
      if rest.isEmpty { remove.append(m.id) } else {
        var u = m
        u.sources = rest
        if u.basis == .imported, !rest.contains(where: { $0.batch != nil }) { u.basis = .told }
        update.append(u)
      }
    }
    return (remove, update)
  }
}
