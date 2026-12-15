import Foundation

/// Deterministic checks around model output and owner text. Pure functions with no app state,
/// so they run in the standalone tests (Tests/Deterministic.swift) without a simulator.
nonisolated enum Guards {
  /// The fact in "Remember that I …", "Note that …" or "Don't forget …". Nil for questions.
  static func explicitFact(_ prompt: String) -> String? {
    let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !p.hasSuffix("?") else { return nil }
    let pattern = #"^(?i)(?:please\s+)?(?:remember|note|keep in mind|don't forget|do not forget)(?:\s+that)?[,:]?\s+(.{4,280})$"#
    guard let r = try? NSRegularExpression(pattern: pattern),
      let m = r.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)),
      let range = Range(m.range(at: 1), in: p)
    else { return nil }
    var fact = String(p[range]).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".!")))
    if let first = fact.first, fact.lowercased().hasPrefix("i ") == false { fact = first.uppercased() + fact.dropFirst() }
    return fact
  }

  /// The day range a calendar question refers to, or nil when it isn't about the calendar.
  static func calendarRange(_ prompt: String, now: Date = Date(), calendar: Calendar = .current) -> (start: Date, end: Date, label: String)? {
    let p = prompt.lowercased()
    guard p.range(of: #"\b(calendar|schedule|agenda|meetings?|events?|busy|free)\b"#, options: .regularExpression) != nil else { return nil }
    let today = calendar.startOfDay(for: now)
    func ahead(_ count: Int) -> Date { calendar.date(byAdding: .day, value: count, to: today) ?? today }
    if p.contains("tomorrow") { return (ahead(1), ahead(2), "tomorrow") }
    if p.contains("week") { return (today, ahead(7), "the next 7 days") }
    if p.contains("today") || p.contains("tonight") { return (today, ahead(1), "today") }
    return (today, ahead(3), "the next 3 days")
  }

  /// Keeps only the sources the answer cites and renumbers markers to match, so the list under
  /// an answer is what it relied on. Markers that point nowhere are removed.
  static func keepCited(_ text: String, _ citations: [Citation]) -> (String, [Citation]) {
    guard let r = try? NSRegularExpression(pattern: #"\s?\[(\d+)\]"#) else { return (text, []) }
    let ns = text as NSString
    var order = [Int]()
    for m in r.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
      if let n = Int(ns.substring(with: m.range(at: 1))), n >= 1, n <= citations.count, !order.contains(n) {
        order.append(n)
      }
    }
    var out = text
    for m in r.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
      guard let whole = Range(m.range, in: out), let n = Int(ns.substring(with: m.range(at: 1))) else { continue }
      let prefix = ns.substring(with: m.range).hasPrefix(" ") ? " " : ""
      if let i = order.firstIndex(of: n) { out.replaceSubrange(whole, with: "\(prefix)[\(i + 1)]") } else { out.removeSubrange(whole) }
    }
    return (out, order.map { citations[$0 - 1] })
  }

  /// Removes [n] markers that don't point at a source shown under the answer.
  static func dropUnknownCitations(_ text: String, count: Int) -> String {
    guard let r = try? NSRegularExpression(pattern: #"\s?\[(\d+)\]"#) else { return text }
    var out = text
    for m in r.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
      guard let nr = Range(m.range(at: 1), in: text), let whole = Range(m.range, in: out), let n = Int(text[nr]) else { continue }
      if n < 1 || n > count { out.removeSubrange(whole) }
    }
    return out
  }
  /// Repairs common model slips before the owner sees a request: an event without a sensible
  /// end gets 30 minutes. Anything still invalid is refused when the outbox runs it.
  static func normalized(tool: String, arguments: String, prompt: String = "", now: Date = Date()) -> String {
    guard tool == "create_event" || tool == "create_reminder" else { return arguments }
    var o = Guards.object(arguments)
    let iso = ISO8601DateFormatter()
    iso.timeZone = .current
    let key = tool == "create_event" ? "start" : "due"
    // Small models get weekday arithmetic wrong. When the owner's own words name a time, the
    // system date detector decides it.
    if let said = spokenDate(prompt, now: now) {
      let old = Guards.date(o[key] as? String)
      o[key] = iso.string(from: said)
      if tool == "create_event", let old, let end = Guards.date(o["end"] as? String), end > old {
        o["end"] = iso.string(from: said.addingTimeInterval(end.timeIntervalSince(old)))
      }
    }
    if tool == "create_event", let start = Guards.date(o["start"] as? String) {
      let end = Guards.date(o["end"] as? String)
      if end == nil || end! <= start { o["end"] = iso.string(from: start.addingTimeInterval(1800)) }
    }
    return Guards.json(o)
  }

  /// The first future date and time the text names, such as "Friday at 9am" or "tomorrow at 3".
  static func spokenDate(_ text: String, now: Date = Date()) -> Date? {
    guard !text.isEmpty, let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    return d.matches(in: text, range: range).compactMap(\.date).first { $0 > now.addingTimeInterval(-60) }
  }

  /// Parses the ISO 8601 and plain date forms models write for event and reminder times.
  static func date(_ s: String?) -> Date? {
    guard let s, !s.isEmpty else { return nil }
    let iso = ISO8601DateFormatter()
    if let d = iso.date(from: s) { return d }
    iso.formatOptions = [.withFullDate]
    if s.count == 10 { iso.timeZone = .current; return iso.date(from: s) }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    for p in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
      f.dateFormat = p
      if let d = f.date(from: s) { return d }
    }
    return nil
  }

  static func json(_ o: [String: Any]) -> String {
    (try? JSONSerialization.data(withJSONObject: o, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
  }

  static func object(_ arguments: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any]) ?? [:]
  }

  /// Ollama names models it runs on its own servers with a "cloud" tag, like "gpt-oss:120b-cloud".
  static func routedOff(_ model: String) -> Bool {
    let m = model.lowercased()
    return m.hasSuffix("-cloud") || m.hasSuffix(":cloud") || m.contains(":cloud-") || m.contains("-cloud:")
  }

  /// Larger models write list and heading syntax that inline Markdown leaves raw. Bullets become
  /// "•", numbered items keep their numbers and heading marks become bold lines.
  static func blocks(_ s: String) -> String {
    s.components(separatedBy: "\n").map { line in
      let t = line.drop { $0 == " " }
      let indent = String(repeating: " ", count: min(line.count - t.count, 4))
      for mark in ["- ", "* ", "+ "] where t.hasPrefix(mark) { return indent + "• " + t.dropFirst(2) }
      if t.hasPrefix("#") {
        let h = t.drop { $0 == "#" }
        if h.hasPrefix(" ") { return "**" + h.dropFirst().trimmingCharacters(in: .whitespaces) + "**" }
      }
      return line
    }.joined(separator: "\n")
  }

  /// The registry matches substrings of server names, so "hugging face" finds nothing while
  /// "huggingface" does. Try the text as typed, then joined, then its longest word.
  static func variants(_ q: String) -> [String] {
    let words = q.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    var out = [q.trimmingCharacters(in: .whitespaces)]
    if words.count > 1 {
      out.append(words.joined())
      if let longest = words.max(by: { $0.count < $1.count }), longest.count > 3 { out.append(longest) }
    }
    var seen = Set<String>()
    return out.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
  }
}
