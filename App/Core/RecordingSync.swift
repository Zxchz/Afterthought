import Foundation

/// Older versions combined baseline skips and completed imports in "seen".
/// A one-time history request must check those items against the library digest.
nonisolated struct PlaudHistory {
  var seen: Set<String>
  var completed: Set<String>
  var pending: Set<String>

  init(_ defaults: UserDefaults) {
    seen = Set(defaults.stringArray(forKey: "plaud.seen") ?? [])
    completed = Set(defaults.stringArray(forKey: "plaud.completed") ?? [])
    pending = Set(defaults.stringArray(forKey: "plaud.pending") ?? [])
  }

  mutating func includeHistory(_ keys: Set<String>) {
    pending.formUnion(keys.subtracting(completed))
  }

  mutating func finish(_ key: String) {
    seen.insert(key)
    completed.insert(key)
    pending.remove(key)
  }

  func save(_ defaults: UserDefaults) {
    defaults.set(Array(seen), forKey: "plaud.seen")
    defaults.set(Array(completed), forKey: "plaud.completed")
    defaults.set(Array(pending), forKey: "plaud.pending")
  }

  static let modeKey = "plaud.importMode"

  /// An automatic follow-up must not forget that the owner asked for the full library or the newest file.
  static func mode(start: Bool, latest: Bool, history: Bool, saved: String?) -> String {
    if history { return "history" }
    if latest { return "latest" }
    if start { return "automatic" }
    return saved ?? "automatic"
  }

  /// Plaud’s list order is not guaranteed. ISO-8601 timestamps sort chronologically.
  static func newest(_ items: [(id: String, created: String?)]) -> String? {
    items.max { ($0.created ?? "") < ($1.created ?? "") }?.id
  }
}

nonisolated enum SpeakerOverlap {
  static func recheckIDs(_ rows: [Entry]) -> [String] {
    var unlabelled = Set<String>()
    var labelled = Set<String>()
    var unknown = Set<String>()
    for span in rows where span.kind == .span {
      guard let id = span.source else { continue }
      guard let label = span.speaker else { unlabelled.insert(id); continue }
      labelled.insert(id)
      if label.hasPrefix("Speaker ") && Segmenter.isAnonymous(label) { unknown.insert(id) }
    }
    let candidates = unknown.union(unlabelled.subtracting(labelled))
    return rows.filter { $0.kind == .recording && $0.state == .ready && $0.evidence != nil && candidates.contains($0.id) }.map(\.id)
  }

  static func dominant(_ totals: [String: Double], duration: Double) -> String? {
    let ranked = totals.sorted { $0.value > $1.value }
    guard let first = ranked.first, duration > 0, first.value >= duration * 0.70,
          ranked.count == 1 || ranked[1].value <= duration * 0.15 else { return nil }
    return first.key
  }
}
