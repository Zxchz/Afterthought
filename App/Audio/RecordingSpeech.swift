import AVFoundation
import FluidAudio
import Foundation

nonisolated enum RecordingSpeech: String, CaseIterable, Codable, Identifiable {
  static let preferenceKey = "recordings.speechEngine"
  case apple, parakeetEnglish, parakeetMultilingual

  var id: String { rawValue }

  var title: String {
    switch self {
    case .apple: "Apple Speech"
    case .parakeetEnglish: "Parakeet English"
    case .parakeetMultilingual: "Parakeet Multilingual"
    }
  }

  var purpose: String {
    switch self {
    case .apple: "Low setup · English (US)"
    case .parakeetEnglish: "Prioritize accuracy · English"
    case .parakeetMultilingual: "Multilingual · 25 languages"
    }
  }

  private var version: AsrModelVersion { self == .parakeetEnglish ? .v2 : .v3 }

  private static let v2Revision = "ee09c569f73759e6d44c9bd16766f477b2b36d39"
  private static let v3Revision = "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe"
  private static var cache: URL { URL.applicationSupportDirectory.appending(path: "AfterthoughtSpeech") }

  static func configureRegistry() {
    ModelRegistry.revisionOverrides = [
      "FluidInference/parakeet-tdt-0.6b-v2-coreml": v2Revision,
      "FluidInference/parakeet-tdt-0.6b-v3-coreml": v3Revision
    ]
  }

  private var directory: URL {
    let pin = self == .parakeetEnglish ? Self.v2Revision : Self.v3Revision
    return Self.cache.appending(path: pin)
      .appending(path: AsrModels.defaultCacheDirectory(for: version).lastPathComponent)
  }

  var installed: Bool { self == .apple || AsrModels.modelsExist(at: directory, version: version) }

  static var preferred: Self {
    Self(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? .apple
  }

  func install() async throws {
    guard self != .apple else { return }
    var folder = Self.cache
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
    _ = try await AsrModels.download(to: directory, version: version)
    guard installed else { throw Issue.unavailable }
  }

  fileprivate func load() throws -> AsrManager {
    guard self != .apple, installed else { throw Issue.unavailable }
    let models = try AsrModels.loadLocal(from: directory, version: version)
    return AsrManager(models: models)
  }
}

/// One recognizer in memory at a time. Only Settings downloads weights; processing is local.
actor RecordingRecognizer {
  private var loaded: (RecordingSpeech, AsrManager)?

  func scan(_ url: URL, start: Double, engine: RecordingSpeech, vocabulary: [String], preview: Bool = false) async throws -> ([Entry], Double, Bool) {
    if engine == .apple {
      loaded = nil
      return try await Audio.scan(url, start: start, vocabulary: vocabulary, seconds: preview ? 60 : 300)
    }
    try Task.checkCancellation()
    if loaded?.0 != engine { loaded = (engine, try engine.load()) }
    guard let manager = loaded?.1 else { throw Issue.unavailable }

    let file = try AVAudioFile(forReading: url)
    let rate = file.processingFormat.sampleRate
    guard rate.isFinite, rate > 0, start.isFinite, start >= 0 else { throw Issue.audio }
    let first = AVAudioFramePosition((start * rate).rounded())
    guard first < file.length else { throw Issue.audio }
    let end = min(first + AVAudioFramePosition(60 * rate), file.length)
    let origin = Double(first) / rate
    let duration = Double(end - first) / rate
    let input = try VoiceEngine.samples(url, from: origin, seconds: duration)
    guard !input.isEmpty else { throw Issue.audio }

    var state = TdtDecoderState.make()
    let result = try await manager.transcribe(input, decoderState: &state)
    try Task.checkCancellation()
    let words = buildWordTimings(from: result.tokenTimings ?? []).compactMap { word -> Entry? in
      guard word.startTime.isFinite, word.endTime.isFinite,
            word.startTime >= 0, word.startTime < duration else { return nil }
      var line = Entry(kind: .span, text: word.word, offset: origin + word.startTime)
      line.until = origin + min(duration, max(word.startTime, word.endTime))
      return line
    }
    // Preserve the result if the recognizer returned text without timing.
    if words.isEmpty, !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      var span = Entry(kind: .span, text: result.text, offset: origin)
      span.until = Double(end) / rate
      return ([span], Double(end) / rate, end == file.length)
    }
    return (Audio.sentences(words, pause: 0.75), Double(end) / rate, end == file.length)
  }

  func reset() { loaded = nil }
}
