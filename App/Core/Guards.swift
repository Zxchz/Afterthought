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
    // "Remember what Sam said…" asks a question; "remember to…" asks for a reminder.
    let first = fact.lowercased().split(separator: " ").first.map(String.init) ?? ""
    if ["what", "who", "whom", "where", "when", "why", "how", "which", "whether", "if", "to", "anything", "everything"].contains(first) { return nil }
    if let first = fact.first, fact.lowercased().hasPrefix("i ") == false { fact = first.uppercased() + fact.dropFirst() }
    return fact
  }

  /// Text outside quotation marks and reported speech ("Sam said he added…"), so a check for
  /// Memo's own claims doesn't fire on what someone in a recording said.
  static func unquoted(_ text: String) -> String {
    var out = text.replacingOccurrences(of: #"[“"][^”"]*[”"]"#, with: " ", options: .regularExpression)
    out = out.replacingOccurrences(of: #"(?i)\b(?:said|says|told|mentioned|asked|wrote)\b[^.!?\n]*"#, with: " ", options: .regularExpression)
    return out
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
  static func keepCited(_ raw: String, _ citations: [Citation]) -> (String, [Citation]) {
    var text = normalizeMarkers(raw)
    // Small models sometimes start lowercase after a stripped prefix.
    if let first = text.first, first.isLowercase { text = first.uppercased() + text.dropFirst() }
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

  /// Models write "[1, 3]", "[2-3]" and recording times in brackets. Lists and ranges become one
  /// marker each; a bracketed time ("[40:10]", "[1:31–10:55]") becomes "(at 40:10)".
  static func normalizeMarkers(_ text: String) -> String {
    var out = text
    let time = #"\d{1,2}:\d{2}(?::\d{2})?"#
    if let r = try? NSRegularExpression(pattern: #"\[(\#(time))\s*(?:\]\s*)?[—–-]\s*\[?\#(time)\]"#) {
      out = r.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "(at $1)")
    }
    if let r = try? NSRegularExpression(pattern: #"\[(\#(time))\]"#) {
      out = r.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "(at $1)")
    }
    guard let list = try? NSRegularExpression(pattern: #"\[(\d+(?:\s*(?:,|–|-|—|and)\s*\d+)+)\]"#) else { return out }
    for m in list.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
      guard let whole = Range(m.range, in: out), let inner = Range(m.range(at: 1), in: out) else { continue }
      let body = String(out[inner])
      var numbers = [Int]()
      if body.contains(where: { "–-—".contains($0) }), !body.contains(","), !body.contains("and") {
        let ends = body.split(whereSeparator: { "–-—".contains($0) }).compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if ends.count == 2, ends[0] <= ends[1], ends[1] - ends[0] <= 10 { numbers = Array(ends[0]...ends[1]) }
      } else {
        numbers = body.components(separatedBy: CharacterSet(charactersIn: ",–-—")).flatMap { $0.components(separatedBy: "and") }
          .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
      }
      if !numbers.isEmpty { out.replaceSubrange(whole, with: numbers.map { "[\($0)]" }.joined()) }
    }
    return out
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
    if var said = onlyDate(prompt, now: now) {
      let old = Guards.date(o[key] as? String)
      // "Add dinner on Friday" names a day. The time came from the recording, so it stays.
      if let old, !namesTime(prompt) {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: old)
        said = Calendar.current.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: said) ?? said
      }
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

  /// The time the text names, when it names just one. With several, one can't stand for them all.
  static func onlyDate(_ text: String, now: Date = Date()) -> Date? {
    guard !text.isEmpty, let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
    return d.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) == 1 ? spokenDate(text, now: now) : nil
  }

  static func namesTime(_ text: String) -> Bool {
    text.range(of: #"(?i)\b(?:\d{1,2}(?::\d{2})?\s*(?:am|pm|a\.m\.|p\.m\.)|\d{1,2}:\d{2}|at \d{1,2}|noon|midnight|tonight|in \w+ (?:minutes?|hours?)|o[’']clock)\b"#, options: .regularExpression) != nil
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
}
