import Foundation

/// Voices of people nobody has named yet, kept so that naming "Speaker 2" as a friend can teach the
/// app their voice even though the audio is gone by then. Numbers only, on this iPhone only: never in
/// a backup or export. A voice goes as soon as its speaker is named, after a month, with its
/// recording, or when speaker recognition is turned off.
extension Store {
  private var printsFile: URL { dir.appending(path: "voiceprints.json") }
  static let printDays = 30

  /// By recording, then by the label the speaker has there.
  var voiceprints: [String: [String: [Float]]] {
    get { (try? Data(contentsOf: printsFile)).flatMap { try? JSONDecoder().decode([String: [String: [Float]]].self, from: $0) } ?? [:] }
    set {
      let kept = newValue.filter { !$0.value.isEmpty }
      if kept.isEmpty { try? FileManager.default.removeItem(at: printsFile); return }
      guard let data = try? JSONEncoder().encode(kept) else { return }
      try? data.write(to: printsFile, options: [.atomic, .completeFileProtectionUnlessOpen])
    }
  }

  func keepVoiceprints(_ prints: [String: [Float]], for recording: String) {
    guard UserDefaults.standard.bool(forKey: "voices.enabled"), !prints.isEmpty else { return }
    var all = voiceprints
    all[recording] = prints
    voiceprints = all
  }

  func dropVoiceprint(of speaker: String, in recording: String) {
    var all = voiceprints
    guard all[recording]?.removeValue(forKey: speaker) != nil else { return }
    voiceprints = all
  }

  func pruneVoiceprints(now: Date = .now) {
    let all = voiceprints
    guard !all.isEmpty else { return }
    let on = UserDefaults.standard.bool(forKey: "voices.enabled")
    let live = Set(recordings.filter { now.timeIntervalSince($0.created) < Double(Store.printDays) * 86_400 }.map(\.id))
    let kept = on ? all.filter { live.contains($0.key) } : [:]
    if kept.count != all.count { voiceprints = kept }
  }

  /// Each unnamed speaker's voice and how close it sounded.
  func measureVoices(in recording: Entry, url: URL) async -> [(speaker: String, vector: [Float], cluster: Proximity.Cluster)] {
    let groups = Dictionary(grouping: Segmenter.lines(spans(of: recording).filter { $0.music != true }).filter {
      $0.speaker?.hasPrefix("Speaker ") == true && Segmenter.isAnonymous($0.speaker)
    }, by: { $0.speaker ?? "" })
    var out = [(speaker: String, vector: [Float], cluster: Proximity.Cluster)]()
    for (speaker, lines) in groups {
      guard canProcess, !Task.isCancelled, !restoring, UserDefaults.standard.bool(forKey: "voices.enabled") else { return out }
      let ranges = lines.map { ($0.start, $0.end) }
      guard let vector = try? await VoiceEngine.shared.embedding(url, ranges: ranges) else { continue }
      let level = await VoiceEngine.shared.level(url, ranges: ranges)
      out.append((speaker, vector, Proximity.Cluster(label: speaker, seconds: ranges.reduce(0) { $0 + max(0, $1.1 - $1.0) }, level: level)))
    }
    return out
  }

  /// Marks lines that were a song rather than someone talking.
  func markMusic(in recording: Entry, url: URL) async {
    let lines = spans(of: recording)
    guard !lines.isEmpty, let windows = try? await MusicFinder.windows(url) else { return }
    let ends = Segmenter.lines(lines)
    let songs = Music.songs(ends.map { ($0.start, $0.end) }, in: windows)
    guard !songs.isEmpty, canProcess, !restoring, spans(of: recording) == lines else { return }
    commit(songs.map { var s = lines[$0]; s.music = true; return s })
  }
}
