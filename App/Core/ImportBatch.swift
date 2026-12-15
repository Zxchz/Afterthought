import Foundation

/// An import the owner started: a Plaud download, files from the picker, a shared file or a
/// recording made here. Saved so it resumes from its last checkpoint after iOS interrupts it,
/// even days later. Automatic discovery never creates one.
nonisolated struct ImportBatch: Codable, Equatable, Sendable {
  enum Origin: String, Codable, Sendable { case plaud, files }
  var origin: Origin
  var started = Date()
  /// Paused by the owner. A system interruption never sets this, so it resumes by itself.
  var paused = false
  /// Plaud recordings remain to be downloaded.
  var downloading = false
  /// Recordings saved by this batch that still need transcription.
  var pending: [String] = []
  var saved = 0
  var transcribed = 0

  static let key = "import.batch"

  static func load(_ defaults: UserDefaults) -> ImportBatch? {
    defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ImportBatch.self, from: $0) }
  }

  static func store(_ batch: ImportBatch?, in defaults: UserDefaults) {
    if let batch, let data = try? JSONEncoder().encode(batch) { defaults.set(data, forKey: key) }
    else { defaults.removeObject(forKey: key) }
  }

  var finished: Bool { pending.isEmpty && !downloading }

  mutating func add(_ id: String) {
    guard !pending.contains(id) else { return }
    pending.append(id)
    saved += 1
  }

  /// Drops recordings that are no longer waiting: transcribed, failed, deleted or stopped.
  mutating func settle(_ rows: [String: Entry]) {
    pending.removeAll { id in
      guard let e = rows[id] else { return true }
      if e.state == .ready { transcribed += 1; return true }
      return e.state != .processing || e.evidence == nil
    }
  }
}

nonisolated enum ImportQueue {
  /// The next recording the worker may transcribe without asking. Recordings in a running batch
  /// are always eligible. Others resume automatically only within a day of being saved, as
  /// before. Recordings the owner stopped or paused wait for them. Oldest first.
  static func next(
    _ recordings: [Entry], batch: ImportBatch?, held: Set<String>, now: Date = Date()
  ) -> Entry? {
    let paused = batch?.paused == true ? Set(batch?.pending ?? []) : []
    let batched = batch?.paused == false ? Set(batch?.pending ?? []) : []
    return recordings
      .filter {
        $0.kind == .recording && $0.state == .processing && $0.evidence != nil
          && !held.contains($0.id) && !paused.contains($0.id)
          && (batched.contains($0.id) || now.timeIntervalSince($0.created) < 86400)
      }
      .min { $0.created < $1.created }
  }
}
