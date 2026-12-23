import Foundation

/// One row of the Library list: a recording or note, or one conversation listed under its
/// recording. Every row has its own stable identifier, so the list never builds a variable
/// number of rows from a single element.
nonisolated struct LibraryLine: Identifiable, Hashable, Sendable {
  var entry: Entry
  /// Set for a conversation row under `entry`.
  var topic: Topic?
  /// The first transcript line containing the query, opened as a passage.
  var match: Entry?
  var id: String { topic.map { "topic." + $0.id } ?? entry.id }
}

/// The rows captured on one calendar day, newest first. Recordings whose recorder gave no date are
/// kept apart under the day they were added, so an old one is never passed off as today's.
nonisolated struct LibraryDay: Identifiable, Hashable, Sendable {
  var day: Date
  var dated = true
  var id: String { (dated ? "" : "added.") + String(Int(day.timeIntervalSince1970)) }
  var lines: [LibraryLine]
}

/// Literal, offline Library search. Pure, so it runs off the main actor and in standalone tests.
nonisolated enum LibrarySearch {
  static func contains(_ text: String?, _ query: String) -> Bool {
    guard let text, !query.isEmpty else { return false }
    return text.range(of: query, options: .caseInsensitive) != nil
  }

  /// - Parameters:
  ///   - items: recordings and notes, newest capture first.
  ///   - spans: transcript lines by recording, in time order.
  ///   - topics: conversations by recording, in time order.
  ///   - indexed: recordings and notes the full-text index matched for this query.
  static func days(
    items: [Entry], spans: [String: [Entry]], topics: [String: [Topic]], query raw: String,
    indexed: Set<String> = [], calendar: Calendar = .current
  ) -> [LibraryDay] {
    let query = raw.trimmingCharacters(in: .whitespaces)
    var days = [LibraryDay]()
    for e in items {
      if Task.isCancelled { return [] }
      let lines = spans[e.id] ?? []
      let parts = topics[e.id] ?? []
      var match: Entry?
      var shown = parts.count > 1 ? parts.map { LibraryLine(entry: e, topic: $0) } : []
      if !query.isEmpty {
        let line = e.kind == .recording ? lines.first { contains($0.text, query) } : nil
        let topicHit = parts.contains { contains($0.title, query) || contains($0.summary, query) }
        guard contains(e.text, query) || contains(e.summary, query) || line != nil || topicHit
          || indexed.contains(e.id) else { continue }
        if !contains(e.summary, query) { match = line }
        if parts.count > 1 {
          // Matching conversations only, each opening at its own matching line. A single match
          // stays visible. With no conversation-level match, list them all.
          let hits: [LibraryLine] = parts.compactMap { t in
            let inside = lines.first { t.contains($0.offset) && contains($0.text, query) }
            guard contains(t.title, query) || contains(t.summary, query) || inside != nil else { return nil }
            return LibraryLine(entry: e, topic: t, match: inside)
          }
          if !hits.isEmpty { shown = hits }
        }
      }
      let day = calendar.startOfDay(for: e.captured ?? e.created)
      let row = [LibraryLine(entry: e, match: match)] + shown
      let dated = e.kind == .note || e.captured != nil
      if let i = days.lastIndex(where: { $0.day == day && $0.dated == dated }) { days[i].lines += row }
      else { days.append(LibraryDay(day: day, dated: dated, lines: row)) }
    }
    // On the same day, what is known to be from that day comes first.
    return days.enumerated().sorted { a, b in
      a.element.day == b.element.day ? a.element.dated && !b.element.dated : a.offset < b.offset
    }.map(\.element)
  }
}
