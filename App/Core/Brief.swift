import Foundation

/// What kind of recording a transcript is, and the dates and days spoken in it, found without a
/// language model. Derived from the transcript and never stored, so it follows edits, relabelling
/// and deletion, and it never grants authority.
nonisolated enum Brief {
  enum Kind: String, Sendable, Hashable {
    case lecture, meeting, conversation, note, recording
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

  // MARK: Text helpers

  static func contains(_ lower: String, word: String) -> Bool {
    lower.range(of: "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b", options: .regularExpression) != nil
  }
}

nonisolated extension String {
  var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
