import Foundation

/// "Ignore this recording": background audio, or anything else the owner doesn't want Memo to use.
/// The ids live in a local preference (`Store.ignoredRecordings`), not in the database. The
/// transcript and audio stay in the Library; Memo, Home, people questions and memory suggestions
/// skip the recording. `brief(of:)`, `shelf` and the memory backfill read the set.
extension Store {
  static let ignoredKey = "recordings.ignored"

  func isIgnored(_ recording: Entry) -> Bool { ignoredRecordings.contains(recording.id) }

  func setIgnored(_ recording: Entry, _ ignored: Bool) {
    if ignored { ignoredRecordings.insert(recording.id) } else { ignoredRecordings.remove(recording.id) }
    briefCache[recording.id] = nil
  }
}
