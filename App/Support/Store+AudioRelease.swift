import Foundation

extension Store {
  static let keepAudioKey = "audio.keepAfterTranscript"

  /// Owner choice. Off by default (owner decision, 18 Dec 2026): Plaud keeps the original, so the
  /// copy on this iPhone goes once it is transcribed. Audio recorded in Afterthought always stays.
  var keepsAudio: Bool { UserDefaults.standard.bool(forKey: Store.keepAudioKey) }

  /// Removes the local audio of every finished recording whose original lives elsewhere, and
  /// leftover transcription slices. The transcript, speaker labels and everything derived stay.
  /// Playback can be restored with Attach matching audio.
  func releaseTranscribedAudio() {
    guard canProcess, !restoring, !recording else { return }
    #if KEEP_AUDIO
    return  // Test builds for the owner's phone before they approve removal.
    #endif
    if !keepsAudio {
      for rec in recordings where rec.id != scanning && reprocessing == nil {
        guard let rec = entry(rec.id), rec.mayReleaseAfterTranscript(rows: rows), let file = file(rec) else { continue }
        var updated = rec
        updated.evidence = nil
        updated.audioReleased = Date()
        guard commit([updated]) else { return }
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
      }
    }
    guard !busy, scanning == nil else { return }
    let slices = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    for url in slices where url.lastPathComponent.hasSuffix(".slice.caf") {
      try? FileManager.default.removeItem(at: url)
    }
  }

  /// Suggestions saved before blank titles were filtered out. Declined, not deleted, so history stays.
  func declineBlankSuggestions() {
    let blank = rows.filter { $0.kind == .task && $0.state == .review && !$0.hasMeaningfulTitle }
    guard !blank.isEmpty else { return }
    commit(blank.map { var e = $0; e.state = .declined; return e })
  }
}
