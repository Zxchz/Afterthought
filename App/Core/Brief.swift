import Foundation

/// What a recording was and what in it matters later, found without a language model: the kind of
/// recording, dates and deadlines that were mentioned, what someone asked of the owner and what
/// the owner promised. Briefs are derived from the transcript and never stored, so they follow
/// edits, relabelling and deletion, and they never grant authority: a heard ask is a suggestion.
nonisolated enum Brief {
  enum Kind: String, Sendable, Hashable {
    case lecture, meeting, conversation, note, recording
    /// Mostly unclear speech, such as a video playing nearby.
    case background

    var title: String {
      switch self {
      case .lecture: "Class"
      case .meeting: "Meeting"
      case .conversation: "Conversation"
      case .note: "Note to self"
      case .recording: "Recording"
      case .background: "Background audio"
      }
    }
  }

  struct Line: Sendable, Hashable {
    var id: String
    var offset: Double
    var speaker: String?
    var owner: Bool
    var text: String
    /// False for lines `Clarity` judged unclear. They count toward the kind only.
    var clear = true
  }

  struct Item: Sendable, Hashable, Identifiable {
    enum Sort: String, Sendable { case date, ask, promise }
    var sort: Sort
    var line: String
    var offset: Double
    /// Short label such as "Midterm" or the asked action.
    var label: String
    /// The words as heard, trimmed to the clause.
    var quote: String
    /// When it happens, resolved against the day of the recording. Nil for asks and promises.
    var date: Date?
    /// The spoken phrase that gave the date, such as "next Thursday".
    var when: String?
    var speaker: String?
    var id: String { sort.rawValue + line + label }
  }

  struct Result: Sendable, Hashable {
    var kind: Kind
    /// Share of words said by the speaker who said the most, when speakers are labelled.
    var dominantShare: Double?
    var dominant: String?
    var dates: [Item] = []
    var asks: [Item] = []
    var promises: [Item] = []

    var isEmpty: Bool { dates.isEmpty && asks.isEmpty && promises.isEmpty }

    /// One compact line for Memo's context, well under 600 bytes.
    func digest(stamp: (Double) -> String) -> String {
      var parts = ["Kind: \(kind.title.lowercased())"]
      if let dominant, let share = dominantShare, share >= 0.6, kind == .lecture || kind == .meeting {
        parts.append("\(dominant) said \(Int((share * 100).rounded()))%")
      }
      if !dates.isEmpty {
        parts.append("Dates heard: " + dates.prefix(4).map { "\($0.label) \($0.when ?? "") [\(stamp($0.offset))]" }.joined(separator: "; "))
      }
      if !asks.isEmpty {
        parts.append("Asked of the owner: " + asks.prefix(3).map { "\($0.label) [\(stamp($0.offset))]" }.joined(separator: "; "))
      }
      if !promises.isEmpty {
        parts.append("Owner said they would: " + promises.prefix(3).map { "\($0.label) [\(stamp($0.offset))]" }.joined(separator: "; "))
      }
      return String(parts.joined(separator: ". ").prefix(600))
    }
  }

  // MARK: Making a brief

  static func make(_ lines: [Line], captured: Date, calendar: Calendar = .current) -> Result? {
    guard !lines.isEmpty else { return nil }
    let unclear = lines.filter { !$0.clear }.count
    var kind = classify(lines)
    if lines.count >= 3 && Double(unclear) / Double(lines.count) >= 0.6 { kind.kind = .background }
    var result = Result(kind: kind.kind, dominantShare: kind.share, dominant: kind.dominant)
    var seen = Set<String>()
    for line in lines {
      let text = line.text
      guard text.count >= 8, line.clear else { continue }
      if result.dates.count < 8, let item = date(in: line, captured: captured, calendar: calendar) {
        let key = item.label.lowercased() + (item.date.map { String(Int($0.timeIntervalSince1970 / 86_400)) } ?? "")
        if seen.insert(key).inserted { result.dates.append(item) }
      }
      if !line.owner, result.asks.count < 6, let item = ask(in: line) {
        if seen.insert("ask" + item.label.lowercased()).inserted { result.asks.append(item) }
      }
      if line.owner, result.promises.count < 6, let item = promise(in: line) {
        if seen.insert("promise" + item.label.lowercased()).inserted { result.promises.append(item) }
      }
    }
    return result
  }

  static let classCues: Set<String> = [
    "homework", "exam", "midterm", "quiz", "syllabus", "lecture", "chapter", "chapters", "slide", "slides",
    "textbook", "assignment", "assignments", "semester", "professor", "lab", "grading", "graded", "rubric",
    "office", "students", "class", "essay", "reading", "readings",
  ]
  static let meetingCues: Set<String> = [
    "agenda", "action", "items", "stakeholders", "roadmap", "sprint", "deliverable", "deliverables",
    "client", "quarter", "kpi", "standup", "sync", "minutes", "budget", "launch", "timeline",
  ]

  static func words(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
  }

  static func classify(_ lines: [Line]) -> (kind: Kind, share: Double?, dominant: String?) {
    var bySpeaker = [String: Int]()
    var total = 0
    var ownerWords = 0
    var classHits = 0
    var meetingHits = 0
    for line in lines {
      let w = words(line.text)
      total += w.count
      if line.owner { ownerWords += w.count }
      if let s = line.speaker { bySpeaker[s, default: 0] += w.count }
      for word in w {
        if classCues.contains(word) { classHits += 1 }
        if meetingCues.contains(word) { meetingHits += 1 }
      }
    }
    guard total > 0 else { return (.recording, nil, nil) }
    let labelled = bySpeaker.values.reduce(0, +)
    let top = bySpeaker.max { $0.value < $1.value }
    let share = labelled > total / 2 && labelled > 0 ? top.map { Double($0.value) / Double(labelled) } : nil
    let speakers = bySpeaker.filter { Double($0.value) >= Double(max(labelled, 1)) * 0.05 }.count
    let ownerShare = Double(ownerWords) / Double(total)
    let perThousand = { (hits: Int) in Double(hits) * 1_000 / Double(total) }

    if ownerShare >= 0.9 && speakers <= 1 { return (.note, share, top?.key) }
    // Someone else did most of the talking, with classroom words: a class.
    if let share, share >= 0.6, total >= 400, ownerShare < 0.2, perThousand(classHits) >= 2 {
      return (.lecture, share, top?.key)
    }
    if share == nil && total >= 400 && perThousand(classHits) >= 4 { return (.lecture, nil, nil) }
    if perThousand(meetingHits) >= 3 && (speakers >= 3 || share == nil) { return (.meeting, share, top?.key) }
    if speakers >= 2 { return (.conversation, share, top?.key) }
    return (.recording, share, top?.key)
  }

  // MARK: Dates

  /// Things that happen on a date. The first one found in a line labels it.
  static let events: [(String, String)] = [
    ("midterm", "Midterm"), ("final exam", "Final exam"), ("finals", "Finals"), ("exam", "Exam"),
    ("quiz", "Quiz"), ("test", "Test"), ("problem set", "Problem set"), ("homework", "Homework"),
    ("assignment", "Assignment"), ("essay", "Essay"), ("paper", "Paper"), ("project", "Project"),
    ("presentation", "Presentation"), ("lab report", "Lab report"), ("report", "Report"),
    ("interview", "Interview"), ("appointment", "Appointment"), ("meeting", "Meeting"),
    ("flight", "Flight"), ("birthday", "Birthday"), ("party", "Party"), ("dinner", "Dinner"),
    ("game", "Game"), ("practice", "Practice"), ("shift", "Shift"), ("rent", "Rent"),
    ("deadline", "Deadline"), ("due", "Due"),
  ]

  static let past = ["had", "was", "were", "went", "did", "got back", "last time", "yesterday", "ago"]

  static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
  static let months: [(String, Int)] = [
    ("january", 1), ("february", 2), ("march", 3), ("april", 4), ("may", 5), ("june", 6), ("july", 7),
    ("august", 8), ("september", 9), ("october", 10), ("november", 11), ("december", 12),
    ("jan", 1), ("feb", 2), ("mar", 3), ("apr", 4), ("jun", 6), ("jul", 7), ("aug", 8),
    ("sept", 9), ("sep", 9), ("oct", 10), ("nov", 11), ("dec", 12),
  ]
  static let counts: [String: Int] = [
    "a": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "a couple": 2, "couple": 2,
  ]

  /// A future date mentioned with an event, resolved against the day of the recording.
  /// Words before an event noun that make it something other than the event itself.
  static let notEvents = ["practice", "mock", "sample", "old", "last", "previous", "to"]
  /// Date words common in ordinary talk ("today we're finishing…"). They date an event only next to it.
  static let weak: Set<String> = ["today", "tonight", "this afternoon"]

  /// A future date mentioned with an event in the same clause, resolved against the day of the
  /// recording. "Today we're finishing elasticity and then I'll talk about the midterm" dates nothing.
  static func date(in line: Line, captured: Date, calendar: Calendar) -> Item? {
    let day = calendar.startOfDay(for: captured)
    for clause in clauses(line.text) {
      let lower = clause.lowercased()
      // Something that already happened is not coming up.
      guard !past.contains(where: { contains(lower, word: $0) }) else { continue }
      guard let event = events.first(where: { e in
        contains(lower, word: e.0) && !notEvents.contains { contains(lower, word: $0 + " " + e.0) }
      }) else { continue }
      guard let found = when(lower, captured: captured, calendar: calendar), found.date >= day else { continue }
      if weak.contains(found.phrase), distance(lower, event.0, found.phrase) > 4 { continue }
      return Item(sort: .date, line: line.id, offset: line.offset, label: event.1,
                  quote: Brief.clause(line.text, around: [event.0, found.phrase]), date: found.date, when: found.phrase,
                  speaker: line.speaker)
    }
    return nil
  }

  /// Clauses of a line: sentences split again at commas, semicolons and dashes.
  static func clauses(_ text: String) -> [String] {
    text.split(omittingEmptySubsequences: true) { ".!?,;—".contains($0) }
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  /// Words between two phrases in a lowercased clause.
  static func distance(_ lower: String, _ a: String, _ b: String) -> Int {
    let w = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
    let first = a.split(separator: " ").first.map(String.init) ?? a
    let second = b.split(separator: " ").first.map(String.init) ?? b
    guard let i = w.firstIndex(of: first), let j = w.firstIndex(of: second) else { return .max }
    return abs(i - j)
  }

  static func when(_ lower: String, captured: Date, calendar: Calendar) -> (date: Date, phrase: String)? {
    let day = calendar.startOfDay(for: captured)
    func add(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: day) ?? day }
    if contains(lower, word: "tomorrow") { return (add(1), "tomorrow") }
    if contains(lower, word: "tonight") || contains(lower, word: "today") || contains(lower, word: "this afternoon") {
      return (day, contains(lower, word: "tonight") ? "tonight" : "today")
    }
    if contains(lower, word: "next week") { return (add(7), "next week") }
    // "in two weeks", "in 3 days"
    if let m = lower.range(of: #"\bin (a couple of|a couple|couple of|a|one|two|three|four|five|six|seven|\d{1,2}) (day|days|week|weeks)\b"#, options: .regularExpression) {
      let parts = lower[m].dropFirst(3).split(separator: " ")
      let unit = String(parts.last ?? "")
      let number = parts.dropLast().filter { $0 != "of" }.joined(separator: " ")
      if let n = Int(number) ?? counts[number] {
        return (add(unit.hasPrefix("week") ? n * 7 : n), String(lower[m]))
      }
    }
    // "October 30th", "Oct. 30"
    for (name, month) in months {
      guard let m = lower.range(of: "\\b\(name)\\.? (\\d{1,2})(st|nd|rd|th)?\\b", options: .regularExpression) else { continue }
      let digits = lower[m].filter(\.isNumber)
      guard let d = Int(digits), (1...31).contains(d) else { continue }
      var parts = calendar.dateComponents([.year], from: day)
      parts.month = month
      parts.day = d
      guard var date = calendar.date(from: parts) else { continue }
      // A date earlier than the recording means next year, unless it was within the last month.
      if date < day, let next = calendar.date(byAdding: .year, value: 1, to: date),
         day.timeIntervalSince(date) > 30 * 86_400 { date = next }
      return (date, String(lower[m]))
    }
    // "12/5"
    if let m = lower.range(of: #"\b(\d{1,2})/(\d{1,2})\b"#, options: .regularExpression) {
      let pair = lower[m].split(separator: "/").compactMap { Int($0) }
      if pair.count == 2, (1...12).contains(pair[0]), (1...31).contains(pair[1]) {
        var parts = calendar.dateComponents([.year], from: day)
        parts.month = pair[0]
        parts.day = pair[1]
        if var date = calendar.date(from: parts) {
          if date < day, day.timeIntervalSince(date) > 30 * 86_400,
             let next = calendar.date(byAdding: .year, value: 1, to: date) { date = next }
          return (date, String(lower[m]))
        }
      }
    }
    // "Saturday the tenth": the day number decides; a weekday that doesn't match it is a slip.
    if let m = lower.range(of: #"\b(sunday|monday|tuesday|wednesday|thursday|friday|saturday) the (\w+?)(st|nd|rd|th)?\b"#, options: .regularExpression),
       let n = ordinal(String(lower[m].split(separator: " ").last ?? "")) {
      let weekday = weekdays.firstIndex { lower[m].hasPrefix($0) } ?? 0
      var candidates = [Date]()
      for monthAhead in 0..<3 {
        guard let month = calendar.date(byAdding: .month, value: monthAhead, to: day) else { continue }
        var parts = calendar.dateComponents([.year, .month], from: month)
        parts.day = n
        if let date = calendar.date(from: parts), date >= day, calendar.component(.day, from: date) == n { candidates.append(date) }
      }
      let match = candidates.first { calendar.component(.weekday, from: $0) - 1 == weekday }
      if let date = match ?? candidates.first { return (date, String(lower[m]).capitalizedFirst) }
    }
    // "The ninth of January", "January ninth".
    if let m = lower.range(of: spokenMonth, options: .regularExpression) {
      let part = lower[m].split(separator: " ").map(String.init)
      if let month = part.lazy.compactMap({ w in months.first { $0.0 == w }?.1 }).first,
         let n = ordinal(part.filter { w in !["the", "of"].contains(w) && !months.contains { $0.0 == w } }.joined(separator: " ")) {
        var parts = calendar.dateComponents([.year], from: day)
        parts.month = month; parts.day = n
        if var date = calendar.date(from: parts) {
          if date < day, day.timeIntervalSince(date) > 30 * 86_400, let next = calendar.date(byAdding: .year, value: 1, to: date) { date = next }
          return (date, String(lower[m]).capitalizedFirst)
        }
      }
    }
    // Weekdays: "next Thursday" is in the following week, "Thursday" or "this Thursday" the next one ahead.
    for (index, name) in weekdays.enumerated() where contains(lower, word: name) {
      if contains(lower, word: "last " + name) { return nil }
      let today = calendar.component(.weekday, from: day) - 1
      var ahead = (index - today + 7) % 7
      if ahead == 0 { ahead = 7 }
      let next = contains(lower, word: "next " + name)
      if next {
        // The weekday in the calendar week after this one.
        ahead = (7 - today) + index
      }
      let phrase = next ? "next " + name : contains(lower, word: "this " + name) ? "this " + name : name
      return (add(ahead), phrase.capitalizedFirst)
    }
    // "By the third": the next one that comes round.
    if let m = lower.range(of: spokenDate, options: .regularExpression) {
      let part = lower[m].split(separator: " ").map(String.init)
      if let n = ordinal(part.dropFirst(2).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)), part[0] != "for" || n > 3 {
        for ahead in 0..<3 {
          guard let month = calendar.date(byAdding: .month, value: ahead, to: day) else { continue }
          var parts = calendar.dateComponents([.year, .month], from: month)
          parts.day = n
          if let date = calendar.date(from: parts), date >= day, calendar.component(.day, from: date) == n {
            return (date, part.dropFirst().joined(separator: " ").trimmingCharacters(in: .punctuationCharacters).capitalizedFirst)
          }
        }
      }
    }
    return nil
  }

  static let ordinals: [String: Int] = [
    "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9,
    "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15, "sixteenth": 16,
    "seventeenth": 17, "eighteenth": 18, "nineteenth": 19, "twentieth": 20, "thirtieth": 30,
  ]

  /// A day of the month in words or figures: "ninth", "9th", "twenty first".
  private static let nth = "(?:(?:twenty|thirty)[ -](?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth)|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth|thirteenth|fourteenth|fifteenth|sixteenth|seventeenth|eighteenth|nineteenth|twentieth|thirtieth|\\d{1,2}(?:st|nd|rd|th))"
  private static let monthNames = "(?:january|february|march|april|may|june|july|august|september|october|november|december)"
  static let spokenMonth = "\\b(?:the )?\(nth) of \(monthNames)\\b|\\b\(monthNames) (?:the )?\(nth)\\b"
  /// "By the third", "we said the ninth": only where nothing but a date fits, never "the second one".
  static let spokenDate = "\\b(?:by|before|until|till|on|said|for) the \(nth)(?=$|[.,?!]| (?:at|so|then|and|please|right|if|or|okay)\\b)"
  static let spokenDay = spokenMonth + "|" + spokenDate

  static func ordinal(_ word: String) -> Int? {
    let w = word.lowercased()
    if let n = ordinals[w] { return n }
    let pair = w.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
    if pair.count == 2, let tens = ["twenty": 20, "thirty": 30][pair[0]], let n = ordinals[pair[1]], n < 10, tens + n < 32 { return tens + n }
    let digits = w.prefix { $0.isNumber }
    if let n = Int(digits), (1...31).contains(n) { return n }
    return nil
  }

  // MARK: Asks and promises

  static let askPatterns = [
    #"\b(can|could|would) you (please )?(?<verb>[a-z']+)"#,
    #"\bi need you to (?<verb>[a-z']+)"#,
    #"\bmake sure (you|to) (?<verb>[a-z']+)"#,
    #"\bdon'?t forget to (?<verb>[a-z']+)"#,
    #"\bremember to (?<verb>[a-z']+)"#,
    #"\bbe sure to (?<verb>[a-z']+)"#,
    #"\byou (need|have|have got|'ve got|got) to (?<verb>[a-z']+)"#,
    #"\byou should (?<verb>[a-z']+)"#,
  ]
  /// Verbs that make a "can you…" into conversation rather than a request.
  static let notAsks: Set<String> = [
    "believe", "imagine", "hear", "see", "guess", "tell", "feel", "think", "say", "be", "know", "even",
    "not", "just", "really", "actually", "ever", "still", "like", "get", "have", "go", "come", "do",
  ]

  static func ask(in line: Line) -> Item? {
    let lower = line.text.lowercased()
    for pattern in askPatterns {
      guard let regex = try? NSRegularExpression(pattern: pattern),
            let m = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
            let verbRange = Range(m.range(withName: "verb"), in: lower) else { continue }
      let verb = String(lower[verbRange])
      guard !notAsks.contains(verb), verb.count > 2 else { continue }
      guard let start = Range(m.range, in: lower) else { continue }
      let action = phrase(from: line.text, at: lower.distance(from: lower.startIndex, to: verbRange.lowerBound))
      guard action.split(separator: " ").count >= 2 else { continue }
      _ = start
      return Item(sort: .ask, line: line.id, offset: line.offset, label: action.capitalizedFirst,
                  quote: clause(line.text, around: [verb]), speaker: line.speaker)
    }
    return nil
  }

  static let promisePatterns = [
    #"\bi'?ll (?<verb>[a-z']+)"#,
    #"\bi will (?<verb>[a-z']+)"#,
    #"\bi'?m going to (?<verb>[a-z']+)"#,
    #"\bi'?m gonna (?<verb>[a-z']+)"#,
    #"\blet me (?<verb>[a-z']+)"#,
  ]
  static let notPromises: Set<String> = [
    "be", "see", "think", "probably", "just", "try", "say", "never", "always", "have", "get", "go", "do",
    "tell", "know", "guess", "bet", "admit", "need", "want", "like", "feel", "die", "lose", "miss", "keep",
    "ask", "start", "show", "put", "make", "take",
  ]

  static func promise(in line: Line) -> Item? {
    let lower = line.text.lowercased()
    guard !lower.hasSuffix("?"), !Extract.uncertain(line.text, spoken: true) else { return nil }
    for pattern in promisePatterns {
      guard let regex = try? NSRegularExpression(pattern: pattern),
            let m = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
            let verbRange = Range(m.range(withName: "verb"), in: lower) else { continue }
      let verb = String(lower[verbRange])
      guard !notPromises.contains(verb), verb.count > 2 else { continue }
      let action = phrase(from: line.text, at: lower.distance(from: lower.startIndex, to: verbRange.lowerBound))
      guard action.split(separator: " ").count >= 2 else { continue }
      return Item(sort: .promise, line: line.id, offset: line.offset, label: action.capitalizedFirst,
                  quote: clause(line.text, around: [verb]), speaker: line.speaker)
    }
    return nil
  }

  // MARK: Text helpers

  static func contains(_ lower: String, word: String) -> Bool {
    lower.range(of: "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b", options: .regularExpression) != nil
  }

  /// The words from an offset to the end of the clause, at most twelve. A longer clause ends on a
  /// content word with an ellipsis. "Before then" names the date said in the same line, or goes.
  static func phrase(from text: String, at offset: Int) -> String {
    let start = text.index(text.startIndex, offsetBy: min(offset, text.count))
    let rest = text[start...]
    let end = rest.firstIndex { ".,;!?—".contains($0) } ?? rest.endIndex
    let all = rest[..<end].split(separator: " ").map(String.init)
    var words = Array(all.prefix(12))
    let cut = words.count < all.count
    if cut { while let last = words.last, Clarity.dangling.contains(last.lowercased()) || last.count <= 2 { words.removeLast() } }
    var out = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    for vague in [" before then", " by then", " until then"] where out.lowercased().hasSuffix(vague) {
      let kept = String(out.dropLast(" then".count))
      if let day = weekdays.first(where: { contains(text.lowercased(), word: $0) }) {
        out = kept + " " + day.capitalized
      } else {
        out = String(out.dropLast(vague.count))
      }
    }
    return cut ? out + "…" : out
  }

  /// The sentence that holds the first of the given words, at most 140 characters.
  static func clause(_ text: String, around words: [String]) -> String {
    let sentences = text.split(omittingEmptySubsequences: true) { ".!?".contains($0) }
      .map { $0.trimmingCharacters(in: .whitespaces) }
    let hit = sentences.first { s in words.contains { !$0.isEmpty && s.lowercased().contains($0.lowercased()) } } ?? text
    return hit.count > 140 ? String(hit.prefix(139)) + "…" : hit
  }
}

nonisolated extension String {
  var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
