import Foundation

extension Store {
  /// Owner choice, seven days unless changed (owner decision, 24 Dec 2026). Plaud keeps the
  /// original. Audio recorded in Afterthought always stays.
  var keepAudioDays: Int { AudioKeeping.days(.standard) }

  /// Removes the local audio of finished recordings whose original lives elsewhere, once they are
  /// older than the owner's choice, and leftover transcription slices. The transcript, speaker
  /// labels and everything derived stay. Reprocessing or Attach matching audio brings it back.
  func releaseTranscribedAudio() {
    guard canProcess, !restoring, !recording else { return }
    #if KEEP_AUDIO
    return  // Test builds for the owner's phone before they approve removal.
    #endif
    if reprocessing == nil {
      for rec in recordings where rec.id != scanning {
        guard release(rec) else { return }
      }
    }
    guard !busy, scanning == nil else { return }
    let slices = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    for url in slices where url.lastPathComponent.hasSuffix(".slice.caf") {
      try? FileManager.default.removeItem(at: url)
    }
  }

  /// False only when the library can't be written.
  @discardableResult
  func release(_ recording: Entry) -> Bool {
    #if KEEP_AUDIO
    return true
    #else
    guard let rec = entry(recording.id), AudioKeeping.expired(rec, days: keepAudioDays),
          rec.mayReleaseAfterTranscript(rows: rows), let file = file(rec) else { return true }
    var updated = rec
    updated.evidence = nil
    updated.audioReleased = Date()
    guard commit([updated]) else { return false }
    do {
      if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    } catch {
      // Put the reference back so the audio is never orphaned or reported as removed.
      if var current = entry(rec.id) {
        current.evidence = rec.evidence
        current.audioReleased = nil
        commit([current])
      }
    }
    return true
    #endif
  }

  /// Suggestions saved before blank titles were filtered out. Declined, not deleted, so history stays.
  func declineBlankSuggestions() {
    let blank = rows.filter { $0.kind == .task && $0.state == .review && !$0.hasMeaningfulTitle }
    guard !blank.isEmpty else { return }
    commit(blank.map { var e = $0; e.state = .declined; return e })
  }
}
