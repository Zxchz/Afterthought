import Foundation
import NaturalLanguage

/// Plans what Memo reads to answer a question about recordings. Pure and deterministic, so it
/// runs off the main actor and in the standalone tests. Nothing here grants authority.
nonisolated enum Recall {
  // MARK: Query terms

  /// Spoken-language words that appear in nearly every transcript line. They drown the words
  /// that carry meaning ("What's going to be on my midterm?" should search for the midterm).
  static let filler: Set<String> = [
    "going", "gonna", "like", "just", "know", "okay", "ok", "yeah", "yes", "um", "uh", "really",
    "get", "got", "one", "think", "want", "need", "thing", "things", "right", "well", "here", "now",
    "out", "up", "all", "some", "more", "very", "been", "being", "also", "kind", "sort", "lot",
    "stuff", "something", "anything", "everything", "mean", "actually", "basically", "let", "make",
    "see", "look", "sure", "way", "go", "says", "talk", "talked", "told", "heard", "hear",
    "remember", "recording", "recordings", "conversation", "please", "memo", "should", "supposed",
    "us", "guy", "guys", "person", "people", "someone", "anyone", "somebody", "anybody", "he", "she", "him", "her", "his", "hers", "not", "no", "again", "much", "many",
  ]

  /// Words people use interchangeably for the same thing. A question about the midterm must
  /// find a teacher saying "the exam" or "the test".
  static let synonyms: [[String]] = [
    ["midterm", "midterms", "exam", "exams", "test", "tests", "quiz", "quizzes", "final", "finals"],
    ["homework", "assignment", "assignments", "worksheet", "pset"],
    ["due", "deadline", "deadlines", "submit", "submitted"],
    ["class", "lecture", "lesson", "course", "seminar"],
    ["teacher", "professor", "prof", "instructor", "lecturer"],
    ["meeting", "call", "standup"],
    ["chapter", "chapters", "section", "sections", "unit", "units", "module"],
    ["cover", "covers", "covered", "covering", "include", "includes", "included"],
    ["study", "review", "prepare", "practice"],
    ["grade", "grades", "graded", "grading", "points", "weight", "worth"],
    ["birthday", "bday"],
    ["doctor", "dentist", "appointment"],
    ["code", "passcode", "password", "pin", "combination", "combo", "keypad"],
    ["concert", "gig", "show", "band"],
    ["apartment", "place", "unit", "rental"],
    ["boss", "manager", "supervisor"],
    ["mom", "mother"], ["dad", "father"],
    ["photo", "photos", "picture", "pictures"],
    ["trip", "travel", "vacation", "flight"],
    ["movie", "film"], ["job", "shift", "work"],
  ]

  /// Search terms for a question, with synonyms. Original terms come first so they survive the cap.
  static func terms(_ question: String, limit: Int = 18) -> [String] {
    let words = question.lowercased()
      .replacingOccurrences(of: "’", with: "'")
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
      .map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : String($0) }
      .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
      .filter { $0.count > 1 }
    var core = [String]()
    for w in words where !Vault.stopwords.contains(w) && !filler.contains(w) && !core.contains(w) { core.append(w) }
    if core.isEmpty { return Vault.terms(question) }
    var out = core
    for w in core {
      guard let group = synonyms.first(where: { $0.contains(w) }) else { continue }
      for s in group where !out.contains(s) { out.append(s) }
    }
    return Array(out.prefix(limit))
  }

  /// The synonyms `terms` added for a question, which match whole words only.
  static func expansions(_ question: String) -> Set<String> {
    let all = terms(question, limit: 64)
    let typed = Set(question.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    return Set(all.filter { !typed.contains($0) })
  }

  // MARK: Time

  /// The period a question refers to, such as "today's class" or "what did Sam say on Tuesday".
  /// Nil when the question names no period. Weekdays mean the most recent one, today included.
  static func window(_ question: String, now: Date = Date(), calendar: Calendar = .current) -> DateInterval? {
    let q = " " + question.lowercased().replacingOccurrences(of: "’", with: "'") + " "
    let today = calendar.startOfDay(for: now)
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
    func hours(_ from: Int, _ to: Int, on start: Date) -> DateInterval {
      DateInterval(start: start.addingTimeInterval(Double(from) * 3600), end: start.addingTimeInterval(Double(to) * 3600))
    }
    if q.contains(" this morning") { return hours(0, 12, on: today) }
    if q.contains(" this afternoon") { return hours(12, 18, on: today) }
    if q.contains(" tonight") || q.contains(" this evening") { return hours(17, 24, on: today) }
    if q.contains(" last night") { return hours(17, 28, on: day(-1)) }
    if q.contains(" yesterday") { return DateInterval(start: day(-1), end: today) }
    if q.contains(" today") { return DateInterval(start: today, end: day(1)) }
    if q.contains(" this week") {
      let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? day(-6)
      return DateInterval(start: start, end: day(1))
    }
    if q.contains(" last week") {
      let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? day(-6)
      let start = calendar.date(byAdding: .day, value: -7, to: thisWeek) ?? thisWeek
      return DateInterval(start: start, end: thisWeek)
    }
    let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    for (index, name) in names.enumerated() where q.contains(" " + name) || q.contains(" " + name + "'s") {
      // Calendar weekdays are 1-based from Sunday.
      let current = calendar.component(.weekday, from: today)
      let back = (current - (index + 1) + 7) % 7
      // "Last Tuesday" said on a Tuesday means a week ago.
      let offset = back == 0 && q.contains("last " + name) ? 7 : back
      return DateInterval(start: day(-offset), end: day(-offset + 1))
    }
    return nil
  }

  // MARK: Passages

  /// One transcript line as Recall sees it.
  struct Line: Sendable, Hashable {
    var id: String
    var offset: Double
    var speaker: String?
    var text: String
  }

  /// Contiguous stretches of a transcript around matching lines, best first, within a byte budget.
  /// A stretch reaches `radius` seconds either side of each match and at least `minimum` lines,
  /// so the answer sees what led up to and followed the words that matched. Budget left over
  /// widens the stretches up to `reach` seconds from a match.
  static func passages(_ lines: [Line], hits: [Int: Double], budget: Int, radius: Double = 45, minimum: Int = 2, reach: Double = 300) -> [ClosedRange<Int>] {
    guard !lines.isEmpty, !hits.isEmpty, budget > 0 else { return [] }
    var windows = [ClosedRange<Int>]()
    for index in hits.keys.sorted() where lines.indices.contains(index) {
      var low = index
      var high = index
      while low > 0, lines[index].offset - lines[low - 1].offset <= radius || index - low < minimum { low -= 1 }
      while high < lines.count - 1, lines[high + 1].offset - lines[index].offset <= radius || high - index < minimum { high += 1 }
      if let last = windows.last, low <= last.upperBound + 1 {
        windows[windows.count - 1] = last.lowerBound...max(high, last.upperBound)
      } else {
        windows.append(low...high)
      }
    }
    func score(_ r: ClosedRange<Int>) -> Double { r.reduce(0) { $0 + (hits[$1] ?? 0) } }
    func cost(_ r: ClosedRange<Int>) -> Int { r.reduce(0) { $0 + render(lines[$1]).utf8.count + 1 } }
    var chosen = [ClosedRange<Int>]()
    var remaining = budget
    for window in windows.sorted(by: { score($0) == score($1) ? $0.lowerBound < $1.lowerBound : score($0) > score($1) }) {
      let c = cost(window)
      if c <= remaining {
        chosen.append(window)
        remaining -= c
        continue
      }
      // Too long: keep the densest part that fits, centered on its best line.
      guard let best = window.max(by: { (hits[$0] ?? 0) < (hits[$1] ?? 0) }) else { continue }
      var low = best
      var high = best
      var used = render(lines[best]).utf8.count + 1
      guard used <= remaining else { continue }
      while true {
        let left = low > window.lowerBound ? render(lines[low - 1]).utf8.count + 1 : Int.max
        let right = high < window.upperBound ? render(lines[high + 1]).utf8.count + 1 : Int.max
        let next = min(left, right)
        guard next != Int.max, used + next <= remaining else { break }
        used += next
        if left <= right { low -= 1 } else { high += 1 }
      }
      chosen.append(low...high)
      remaining -= used
    }
    return widen(chosen, lines, hits: hits, remaining: remaining, reach: reach)
  }

  /// Spends leftover budget on more context around each chosen stretch, best stretch first, a
  /// line at a time on alternating sides, never further than `reach` seconds from a match and
  /// never into another stretch.
  static func widen(_ chosen: [ClosedRange<Int>], _ lines: [Line], hits: [Int: Double], remaining: Int, reach: Double) -> [ClosedRange<Int>] {
    var out = chosen
    var left = remaining
    var grew = true
    while grew && left > 0 {
      grew = false
      for i in out.indices {
        let r = out[i]
        let matches = hits.keys.filter { r.contains($0) }.map { lines[$0].offset }
        guard let first = matches.min(), let last = matches.max() else { continue }
        let others = out.indices.filter { $0 != i }.map { out[$0] }
        var low = r.lowerBound
        var high = r.upperBound
        if low > 0, first - lines[low - 1].offset <= reach, !others.contains(where: { $0.contains(low - 1) }) {
          let c = render(lines[low - 1]).utf8.count + 1
          if c <= left { low -= 1; left -= c; grew = true }
        }
        if high < lines.count - 1, lines[high + 1].offset - last <= reach, !others.contains(where: { $0.contains(high + 1) }) {
          let c = render(lines[high + 1]).utf8.count + 1
          if c <= left { high += 1; left -= c; grew = true }
        }
        out[i] = low...high
      }
    }
    return out
  }

  /// "[12:41] Speaker 1: text", the form Memo reads transcript passages in.
  static func render(_ line: Line) -> String {
    "[" + stamp(line.offset) + "] " + (line.speaker.map { $0 + ": " } ?? "") + line.text
  }

  static func stamp(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded(.down)))
    return s >= 3600
      ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
      : String(format: "%d:%02d", s / 60, s % 60)
  }

  /// The speaker who said most of a stretch, when one clearly leads. In a class this is usually
  /// the instructor, so Memo is told about it rather than guessing who was talking.
  static func dominant(_ lines: some Collection<Line>) -> (speaker: String, share: Double)? {
    var words = [String: Int]()
    var total = 0
    for line in lines {
      let n = line.text.split(separator: " ").count
      total += n
      if let s = line.speaker { words[s, default: 0] += n }
    }
    guard total >= 150, let top = words.max(by: { $0.value < $1.value }) else { return nil }
    let share = Double(top.value) / Double(total)
    return share >= 0.6 ? (top.key, share) : nil
  }

  // MARK: Gathering

  /// One recording's transcript and conversation ranges, as Recall needs them.
  struct Source: Sendable {
    var id: String
    var date: Date
    var lines: [Line]
    /// Conversation ranges in seconds, in time order.
    var topics: [ClosedRange<Double>] = []
  }

  /// What Memo will read from one recording.
  struct Passage: Sendable, Hashable {
    var recording: String
    var range: ClosedRange<Int>
    /// True when this is a whole conversation rather than a stretch around matches.
    var whole: Bool
  }

  /// Chooses transcript passages for a question. `hits` are matching line ids, best first.
  /// Matching recordings share the budget by how well they match. A conversation that holds most
  /// of a recording's matches is read whole when it fits; otherwise Memo reads the stretches
  /// around the matches. With a time window, recordings from that period come first, and when
  /// nothing there matches, the period's recordings are read anyway: "What did we cover in class
  /// today?" should not depend on the words matching.
  /// With `broad`, recordings without matches fill the remaining places, newest first: advice
  /// questions are answered from how conversations went, not from words that match.
  static func gather(hits: [String], sources: [Source], window: DateInterval?, budget: Int, maxRecordings: Int = 3, broad: Bool = false) -> [Passage] {
    guard budget > 0, !sources.isEmpty else { return [] }
    var location = [String: (source: Int, line: Int)]()
    for (s, source) in sources.enumerated() {
      for (l, line) in source.lines.enumerated() { location[line.id] = (s, l) }
    }
    var weights = [Int: [Int: Double]]()
    for (rank, id) in hits.enumerated() {
      guard let at = location[id] else { continue }
      if let window, !window.contains(sources[at.source].date) { continue }
      weights[at.source, default: [:]][at.line, default: 0] += 1 / Double(10 + rank)
    }
    var order = weights.keys.sorted { weights[$0]!.values.reduce(0, +) > weights[$1]!.values.reduce(0, +) }
    if order.isEmpty, let window {
      // Nothing matched in the period: read the period's own recordings, newest first.
      order = sources.indices.filter { window.contains(sources[$0].date) }.sorted { sources[$0].date > sources[$1].date }
    }
    if broad, order.count < maxRecordings {
      let rest = sources.indices.filter { weights[$0] == nil }.sorted { sources[$0].date > sources[$1].date }
      order += rest.prefix(maxRecordings - order.count)
    }
    order = Array(order.prefix(maxRecordings))
    guard !order.isEmpty else { return [] }
    let total = order.reduce(0.0) { $0 + max(weights[$1]?.values.reduce(0, +) ?? 1, 0.0001) }
    var remaining = budget
    var out = [Passage]()
    for (position, s) in order.enumerated() {
      let source = sources[s]
      let score = weights[s]?.values.reduce(0, +) ?? 1
      // Later recordings may use what earlier ones left over.
      let share = position == order.count - 1 ? remaining : max(remaining / 4, Int(Double(budget) * score / total))
      let allowance = min(remaining, share)
      guard allowance > 80, !source.lines.isEmpty else { continue }
      let used: Int
      if let hitsHere = weights[s] {
        if let range = wholeConversation(source, hits: hitsHere, allowance: allowance) {
          out.append(Passage(recording: source.id, range: range, whole: true))
          used = cost(source.lines, range)
        } else {
          let ranges = passages(source.lines, hits: hitsHere, budget: allowance)
          out += ranges.map { Passage(recording: source.id, range: $0, whole: false) }
          used = ranges.reduce(0) { $0 + cost(source.lines, $1) }
        }
      } else {
        let rendered = source.lines.map(render)
        let chosen = MemoRecall.recordingEvidence(rendered, budget: allowance).indices.sorted()
        let ranges = contiguous(chosen)
        out += ranges.map { Passage(recording: source.id, range: $0, whole: ranges.count == 1 && $0.count == source.lines.count) }
        used = ranges.reduce(0) { $0 + cost(source.lines, $1) }
      }
      remaining -= used
      if remaining <= 80 { break }
    }
    return out
  }

  /// The conversation holding most of the matches, as line indices, if it fits whole.
  static func wholeConversation(_ source: Source, hits: [Int: Double], allowance: Int) -> ClosedRange<Int>? {
    let ranges = source.topics.isEmpty ? [(source.lines.first?.offset ?? 0)...(source.lines.last?.offset ?? 0)] : source.topics
    let total = hits.values.reduce(0, +)
    var best: (range: ClosedRange<Int>, weight: Double)?
    for topic in ranges {
      let indices = source.lines.indices.filter { topic.contains(source.lines[$0].offset) }
      guard let low = indices.first, let high = indices.last else { continue }
      let weight = hits.filter { (low...high).contains($0.key) }.values.reduce(0, +)
      if weight > (best?.weight ?? 0) { best = (low...high, weight) }
    }
    guard let best, best.weight >= total * 0.5, cost(source.lines, best.range) <= allowance else { return nil }
    return best.range
  }

  static func cost(_ lines: [Line], _ range: ClosedRange<Int>) -> Int {
    range.reduce(0) { $0 + render(lines[$1]).utf8.count + 1 }
  }

  static func contiguous(_ sorted: [Int]) -> [ClosedRange<Int>] {
    var out = [ClosedRange<Int>]()
    for i in sorted {
      if let last = out.last, last.upperBound + 1 == i { out[out.count - 1] = last.lowerBound...i } else { out.append(i...i) }
    }
    return out
  }

  // MARK: Semantic ranking

  /// Cosine ranking against cached sentence vectors. Returns ranked ids and any vectors it had to
  /// compute, for the caller to cache. Safe to run off the main actor.
  static func semantic(_ query: String, pool: [(id: String, text: String)], cache: [String: (input: String, value: [Double])],
                       threshold: Double = 0.35, limit: Int = 20) -> (ranked: [String], computed: [String: (input: String, value: [Double])]) {
    guard let model = NLEmbedding.sentenceEmbedding(for: .english), let q = model.vector(for: query) else { return ([], [:]) }
    var computed = [String: (input: String, value: [Double])]()
    var scored = [(String, Double)]()
    for (id, text) in pool {
      let input = String(text.prefix(400))
      let cached = cache[id].flatMap { $0.input == input ? $0.value : nil }
      guard let v = cached ?? model.vector(for: input) else { continue }
      if cached == nil { computed[id] = (input, v) }
      scored.append((id, cosine(q, v)))
    }
    let ranked = scored.filter { $0.1 > threshold }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    return (ranked, computed)
  }

  static func cosine(_ a: [Double], _ b: [Double]) -> Double {
    guard a.count == b.count else { return 0 }
    var d = 0.0, x = 0.0, y = 0.0
    for i in a.indices { d += a[i] * b[i]; x += a[i] * a[i]; y += b[i] * b[i] }
    return x > 0 && y > 0 ? d / (x.squareRoot() * y.squareRoot()) : 0
  }
}

nonisolated extension Vault {
  /// BM25 candidates for prepared terms. Every term is quoted, so user text cannot inject FTS syntax.
  /// Terms in `exact` match whole words only: a synonym such as "final" must not find "finally".
  func lexical(terms: [String], exact: Set<String> = [], limit: Int) -> [Hit] {
    let clean = terms.map { t in (t.filter { $0.isLetter || $0.isNumber }, exact.contains(t)) }.filter { !$0.0.isEmpty }
    guard !clean.isEmpty else { return [] }
    return lexical(match: clean.map { "\"\($0.0)\"" + ($0.1 ? "" : "*") }.joined(separator: " OR "), limit: limit)
  }
}
