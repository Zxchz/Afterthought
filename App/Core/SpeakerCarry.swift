import Foundation

/// Carries speaker names the owner already settled from an old transcript to a fresh one, so
/// reprocessing a recording never asks about the same person again. Pure time arithmetic.
nonisolated enum SpeakerCarry {
  /// One transcript line reduced to what matters here: when it was spoken and by whom.
  struct Piece: Hashable, Sendable {
    var offset: Double
    var end: Double
    var speaker: String?
    init(offset: Double, end: Double, speaker: String?) {
      self.offset = offset
      self.end = end
      self.speaker = speaker
    }
  }

  static let share = 0.60
  static let minimum = 5.0

  /// For each anonymous label in `new`, the one named speaker of `old` who held at least 60% of
  /// the speech that label overlaps, over at least five seconds. Labels that are already names,
  /// and labels without a clear owner, are left out.
  static func names(old: [Piece], new: [Piece]) -> [String: String] {
    var totals = [String: [String: Double]]()
    var overlapped = [String: Double]()
    let ordered = old.filter { $0.end > $0.offset }.sorted { $0.offset < $1.offset }
    for n in new {
      guard let label = n.speaker, Segmenter.isAnonymous(label), n.end > n.offset else { continue }
      for o in ordered {
        if o.offset >= n.end { break }
        let t = min(o.end, n.end) - max(o.offset, n.offset)
        guard t > 0 else { continue }
        overlapped[label, default: 0] += t
        if let name = o.speaker, !Segmenter.isAnonymous(name) {
          totals[label, default: [:]][name, default: 0] += t
        }
      }
    }
    var map = [String: String]()
    for (label, whole) in overlapped {
      guard let best = totals[label]?.max(by: { $0.value < $1.value }),
            best.value >= minimum, best.value >= whole * share else { continue }
      // A tie at exactly the threshold between two names cannot both be the majority.
      if totals[label]?.filter({ $0.value == best.value }).count ?? 0 > 1 { continue }
      map[label] = best.key
    }
    return map
  }

  /// Without speaker recognition there are no new labels to rename. Each new line instead takes
  /// the old speaker who covered at least 60% of it.
  static func inherit(old: [Piece], new: [Piece]) -> [String?] {
    let ordered = old.filter { $0.end > $0.offset && $0.speaker != nil }.sorted { $0.offset < $1.offset }
    return new.map { n in
      guard n.end > n.offset else { return nil }
      var totals = [String: Double]()
      for o in ordered {
        if o.offset >= n.end { break }
        let t = min(o.end, n.end) - max(o.offset, n.offset)
        if t > 0, let s = o.speaker { totals[s, default: 0] += t }
      }
      guard let best = totals.max(by: { $0.value < $1.value }),
            best.value >= (n.end - n.offset) * share else { return nil }
      return best.key
    }
  }
}
