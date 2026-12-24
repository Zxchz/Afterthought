import Foundation

/// How long audio from Plaud and other outside sources stays on the iPhone after transcription.
/// The recorder's own days count, not the day it arrived, so importing years of history doesn't
/// fill the phone for a week. Audio recorded in Afterthought is the only copy and always stays.
nonisolated enum AudioKeeping {
  static let key = "audio.keepDays"
  static let always = -1
  static let usual = 7
  /// Plaud's NotePin audio: 80 bytes every 20 milliseconds.
  static let bytesPerSecond = 4_000.0

  static func days(_ defaults: UserDefaults) -> Int {
    if let days = defaults.object(forKey: key) as? Int { return days }
    // The switch this replaced.
    return defaults.bool(forKey: "audio.keepAfterTranscript") ? always : usual
  }

  static func expired(_ e: Entry, days: Int, now: Date = Date()) -> Bool {
    guard days != always else { return false }
    return now.timeIntervalSince(e.captured ?? e.created) >= Double(days) * 86_400
  }
}

/// "Reprocess all" as saved work, so a locked phone or a closed app pauses it instead of losing it.
nonisolated struct ReprocessRun: Codable, Equatable, Sendable {
  static let key = "reprocess.run"
  var pending: [String]
  var total: Int
  var redone = 0
  /// No matching audio here or in Plaud.
  var gone = 0
  /// The audio couldn't be read, or nothing could be heard in it.
  var failed = 0

  init(_ ids: [String]) { pending = ids; total = ids.count }

  enum Outcome { case redone, gone, failed }

  mutating func finish(_ id: String, _ outcome: Outcome) {
    guard let i = pending.firstIndex(of: id) else { return }
    pending.remove(at: i)
    switch outcome {
    case .redone: redone += 1
    case .gone: gone += 1
    case .failed: failed += 1
    }
  }

  var done: Int { total - pending.count }

  var summary: String {
    var line = "Transcribed \(redone) recording\(redone == 1 ? "" : "s") again."
    if gone > 0 { line += " \(gone) kept the old transcript because the audio couldn’t be found." }
    if failed > 0 { line += " \(failed) kept the old transcript because the audio couldn’t be read or had no clear speech." }
    return line
  }

  static func load(_ defaults: UserDefaults) -> ReprocessRun? {
    defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ReprocessRun.self, from: $0) }
  }

  static func store(_ run: ReprocessRun?, in defaults: UserDefaults) {
    if let run, let data = try? JSONEncoder().encode(run) { defaults.set(data, forKey: key) }
    else { defaults.removeObject(forKey: key) }
  }
}

/// Which Plaud recording holds the audio a library recording lost.
nonisolated enum AudioReturn {
  static func isFromPlaud(_ e: Entry) -> Bool { e.origin?.hasPrefix("Plaud") == true || e.importKey != nil }

  /// `known`: library recording to Plaud recording, by the reference saved when it was imported.
  /// `unclaimed`: Plaud recordings no library recording refers to. Recordings imported before
  /// references existed can only be among these, and only the audio itself can tell which.
  static func plan(_ missing: [Entry], library: [Entry], items: [PlaudItem]) -> (known: [String: PlaudItem], unclaimed: [PlaudItem]) {
    let byKey = Dictionary(items.map { (InboxFile.fingerprint($0.id), $0) }, uniquingKeysWith: { a, _ in a })
    let claimed = Set(library.compactMap(\.importKey))
    var known = [String: PlaudItem]()
    for e in missing { if let item = e.importKey.flatMap({ byKey[$0] }) { known[e.id] = item } }
    return (known, items.filter { !claimed.contains(InboxFile.fingerprint($0.id)) })
  }

  /// The same bytes, or the same Plaud recording at the same length. Anything less could put one
  /// recording's words under another's name.
  static func matches(_ e: Entry, digest: String?, duration: Double?, sameReference: Bool) -> Bool {
    if let digest, !digest.isEmpty, digest == e.digest { return true }
    guard sameReference, let a = e.duration, let b = duration else { return false }
    return abs(a - b) <= 1
  }
}
