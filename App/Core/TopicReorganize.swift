import Foundation

/// Rules for splitting a recording again without losing what the owner shaped by hand.
nonisolated enum TopicReorganize {
  /// A fresh split trimmed to the time not covered by conversations the owner edited.
  /// Kept conversations are never changed. A new section that falls wholly inside one is dropped,
  /// and one that overlaps it is cut back to its largest free stretch.
  static func fit(_ made: [Topic], around kept: [Topic], minimum: Double = 1) -> [Topic] {
    let blocks = kept.sorted { $0.start < $1.start }
    guard !blocks.isEmpty else { return made }
    return made.compactMap { t in
      var free = [(Double, Double)]()
      var cursor = t.start
      for b in blocks where b.end > cursor && b.start < t.end {
        if b.start > cursor { free.append((cursor, b.start)) }
        cursor = max(cursor, b.end)
      }
      if cursor < t.end { free.append((cursor, t.end)) }
      guard let best = free.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }), best.1 - best.0 >= minimum else { return nil }
      var fitted = t
      fitted.start = best.0
      fitted.end = best.1
      return fitted
    }
  }
}

/// What a reorganize replaced, so one step can put it back exactly.
nonisolated struct OrganizeUndo: Equatable {
  var recording: String
  var before: [Topic]
  /// Edited conversations the reorganize left alone. Undo leaves them alone too.
  var preserved: Set<String>
}
