import Foundation

/// The recordings and notes from one calendar day, newest first. Recordings whose recorder gave no
/// date are kept apart under the day they were added, so an old one is never passed off as today's.
nonisolated struct LibraryDay: Identifiable, Hashable, Sendable {
  var day: Date
  var dated = true
  var id: String { (dated ? "" : "added.") + String(Int(day.timeIntervalSince1970)) }
  var entries: [Entry]
}

/// A recording or note that contains what was typed, with the line where it was said.
nonisolated struct LibraryHit: Identifiable, Hashable, Sendable {
  var entry: Entry
  var line: Entry?
  /// How many other lines in the recording match too.
  var more = 0
  var id: String { entry.id }
}

/// Browsing and literal, offline search. Pure, so it runs off the main actor and in standalone tests.
nonisolated enum LibrarySearch {
  static func days(_ items: [Entry], calendar: Calendar = .current) -> [LibraryDay] {
    var days = [LibraryDay]()
    for e in items {
      let day = calendar.startOfDay(for: e.captured ?? e.created)
      let dated = e.kind == .note || e.captured != nil
      if let i = days.lastIndex(where: { $0.day == day && $0.dated == dated }) { days[i].entries.append(e) }
      else { days.append(LibraryDay(day: day, dated: dated, entries: [e])) }
    }
    // On the same day, what is known to be from that day comes first.
    return days.enumerated().sorted { a, b in
      a.element.day == b.element.day ? a.element.dated && !b.element.dated : a.offset < b.offset
    }.map(\.element)
  }

  /// Everything containing all the typed words: in its name, in one line, or as a speaker. The exact
  /// phrase comes first, then the newest.
  /// - Parameters:
  ///   - items: recordings and notes, newest first.
  ///   - spans: transcript lines by recording, in time order.
  ///   - topics: conversations by recording. Only names and summaries somebody or a model wrote count.
  static func hits(_ raw: String, items: [Entry], spans: [String: [Entry]], topics: [String: [Topic]] = [:]) -> [LibraryHit] {
    let query = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
    let words = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
    guard !words.isEmpty else { return [] }
    func has(_ text: String?, _ word: String) -> Bool { text?.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    func all(_ text: String?) -> Bool { words.allSatisfy { has(text, $0) } }
    var exact = [LibraryHit](), loose = [LibraryHit]()
    for e in items {
      if Task.isCancelled { return [] }
      let lines = spans[e.id] ?? []
      let phrase = lines.filter { has($0.text, query) }
      let matching = phrase.isEmpty && words.count > 1 ? lines.filter { all($0.text) } : phrase
      if let first = matching.first {
        if phrase.isEmpty { loose.append(LibraryHit(entry: e, line: first, more: matching.count - 1)) }
        else { exact.append(LibraryHit(entry: e, line: first, more: matching.count - 1)) }
      } else if all(e.text) || all(e.summary) {
        exact.append(LibraryHit(entry: e))
      } else if let t = topics[e.id]?.first(where: { all($0.name) || all($0.summary) }) {
        loose.append(LibraryHit(entry: e, line: lines.first { t.contains($0.offset) }))
      } else if let spoke = lines.first(where: { all($0.speaker) }) {
        loose.append(LibraryHit(entry: e, line: spoke))
      }
    }
    return exact + loose
  }
}
