import AVFoundation
import FluidAudio
import Foundation

nonisolated enum RecordingSpeech: String, CaseIterable, Codable, Identifiable {
  static let preferenceKey = "recordings.speechEngine"
  case cohereNano, parakeetEnglish, apple

  var id: String { rawValue }

  var title: String {
    switch self {
    case .apple: "Apple Speech"
    case .parakeetEnglish: "Parakeet"
    case .cohereNano: "Nano"
    }
  }

  var purpose: String {
    switch self {
    case .apple: "Built into iOS. Least accurate in noisy places."
    case .parakeetEnglish: "Quick to run. Makes more mistakes than Nano."
    case .cohereNano: "Takes longer to run than Parakeet, but greater accuracy."
    }
  }

  /// Approximate size, for the moment before anything is downloaded.
  var downloadBytes: Int64 {
    switch self {
    case .apple: 0
    case .parakeetEnglish: 465_000_000
    case .cohereNano: 585_000_000
    }
  }

  var source: URL? {
    switch self {
    case .apple: nil
    case .parakeetEnglish: URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml")
    case .cohereNano: URL(string: "https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml")
    }
  }

  private static let version = AsrModelVersion.v2
  /// Nano is the last revision before the decoder FluidAudio 0.18.7 can't load.
  private var revision: String {
    switch self {
    case .apple: ""
    case .parakeetEnglish: "ee09c569f73759e6d44c9bd16766f477b2b36d39"
    case .cohereNano: "98f452ae43451bd13c66d9a9ef697f439c5e8a61"
    }
  }
  /// Parakeet Multilingual, offered until December 2026. Only used to clear its download.
  private static let retired = (choice: "parakeetMultilingual", revision: "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe")
  private static var cache: URL { URL.applicationSupportDirectory.appending(path: "AfterthoughtSpeech") }

  static func configureRegistry() {
    ModelRegistry.revisionOverrides = [
      "FluidInference/parakeet-tdt-0.6b-v2-coreml": parakeetEnglish.revision,
      "FluidInference/cohere-transcribe-2.0-nano-coreml": cohereNano.revision,
    ]
  }

  /// Moves anyone on the retired model to one that works, and frees the space it took.
  /// Transcripts it made stay as they are.
  static func retireMultilingual() {
    if UserDefaults.standard.string(forKey: preferenceKey) == retired.choice {
      UserDefaults.standard.set(best.rawValue, forKey: preferenceKey)
    }
    let old = cache.appending(path: retired.revision)
    Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: old) }
  }

  /// Everything this model downloaded, and nothing else.
  private var folder: URL { Self.cache.appending(path: revision) }

  private var directory: URL {
    switch self {
    case .cohereNano: folder.appending(path: Repo.cohereTranscribe2NanoCoreml.folderName)
    default: folder.appending(path: AsrModels.defaultCacheDirectory(for: Self.version).lastPathComponent)
    }
  }

  /// Written once every Nano file has arrived, so a download that stopped halfway never looks ready.
  private var complete: URL { folder.appending(path: ".complete") }

  var installed: Bool {
    switch self {
    case .apple: true
    case .parakeetEnglish: AsrModels.modelsExist(at: directory, version: Self.version)
    case .cohereNano: FileManager.default.fileExists(atPath: complete.path)
    }
  }

  /// The most accurate model that is ready.
  static var best: Self { [cohereNano, parakeetEnglish].first(where: \.installed) ?? .apple }

  /// The owner's choice, or Apple Speech if that model is no longer here.
  static var preferred: Self {
    let choice = Self(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? .apple
    return choice.installed ? choice : .apple
  }

  /// What continues a recording: the recognizer that started it, unless its model was deleted since.
  static func resuming(_ e: Entry) -> Self {
    guard let started = e.speechEngine.flatMap(Self.init(rawValue:)) ?? (e.offset > 0 ? .apple : nil),
          started.installed else { return preferred }
    return started
  }

  func install(progress: @escaping @Sendable (Double) -> Void) async throws {
    guard self != .apple else { return }
    var cache = Self.cache
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try cache.setResourceValues(values)
    if self == .cohereNano {
      // The library counts a plain download as the first half of its progress.
      try await ModelHub.download(.cohereTranscribe2NanoCoreml, to: folder) { progress(min($0.fractionCompleted * 2, 1)) }
      try Task.checkCancellation()
      try Data().write(to: complete)
    } else {
      _ = try await AsrModels.download(to: directory, version: Self.version)
    }
    guard installed else { throw Issue.unavailable }
  }

  /// Removes the download. Transcripts it made stay.
  func remove() throws {
    guard self != .apple else { return }
    // First, so an interrupted delete can't leave something that looks ready.
    if FileManager.default.fileExists(atPath: complete.path) { try FileManager.default.removeItem(at: complete) }
    if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
  }

  /// iOS keeps a prepared copy of each model it has run, as large as the model itself, in the app's
  /// own cache. Clearing it costs any other model a slower first start, nothing more.
  static func clearPrepared() {
    guard let id = Bundle.main.bundleIdentifier else { return }
    try? FileManager.default.removeItem(
      at: URL.cachesDirectory.appending(path: id).appending(path: "com.apple.e5rt.e5bundlecache"))
  }

  /// Space the download takes now, including one that stopped halfway.
  var bytesOnDisk: Int64 {
    guard self != .apple, let files = FileManager.default.enumerator(
      at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
    var total: Int64 = 0
    for case let url as URL in files {
      total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
    }
    return total
  }

  fileprivate func load() async throws -> RecordingRecognizer.Loaded {
    guard self != .apple, installed else { throw Issue.unavailable }
    if self == .cohereNano {
      // No part may use the graphics chip: iOS refuses it to apps that aren't on screen.
      let models = try await CoherePipeline.loadModels(
        encoderDir: directory, decoderDir: directory, vocabDir: directory, model: .transcribe2Nano,
        computeUnits: .cpuAndNeuralEngine, alignmentComputeUnits: .cpuOnly)
      return .nano(CoherePipeline(), models)
    }
    return .parakeet(AsrManager(models: try AsrModels.loadLocal(from: directory, version: Self.version)))
  }
}

/// One recognizer in memory at a time. Only Settings downloads weights; processing is local.
actor RecordingRecognizer {
  fileprivate enum Loaded {
    case parakeet(AsrManager)
    case nano(CoherePipeline, CoherePipeline.LoadedModels)
  }
  private var loaded: (engine: RecordingSpeech, model: Loaded)?

  func scan(_ url: URL, start: Double, engine: RecordingSpeech, vocabulary: [String], preview: Bool = false) async throws -> ([Entry], Double, Bool) {
    if engine == .apple {
      loaded = nil
      return try await Audio.scan(url, start: start, vocabulary: vocabulary, seconds: preview ? 60 : 300)
    }
    try Task.checkCancellation()
    if loaded?.engine != engine {
      loaded = nil
      loaded = (engine, try await engine.load())
    }
    guard let model = loaded?.model else { throw Issue.unavailable }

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

    switch model {
    case .parakeet(let manager):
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

    case .nano(let pipeline, let models):
      // The next minute starts at a quiet moment too, unless the recording ends here.
      let last = end == file.length
      let stop = last ? input.count
        : SpeechPieces.cut(input, from: 0, limit: input.count - 1, search: 10 * SpeechPieces.rate)
      let words = try await Self.nano(Array(input[..<stop]), limit: 20 * SpeechPieces.rate, pipeline, models)
      let lines = words.map { word -> Entry in
        var line = Entry(kind: .span, text: word.text, offset: origin + word.start)
        line.until = origin + word.end
        return line
      }
      let next = last ? Double(end) / rate : origin + Double(stop) / Double(SpeechPieces.rate)
      return (Audio.sentences(lines, pause: 0.75), next, last)
    }
  }

  /// Nano writes a limited number of words per window. When a window hits that limit the rest of it
  /// would be lost, so it is heard again in shorter pieces.
  private static func nano(_ samples: [Float], limit: Int, _ pipeline: CoherePipeline,
                           _ models: CoherePipeline.LoadedModels) async throws -> [SpeechPieces.Word] {
    var out = [SpeechPieces.Word]()
    for range in SpeechPieces.split(samples, limit: limit) {
      try Task.checkCancellation()
      let piece = Array(samples[range])
      let from = Double(range.lowerBound) / Double(SpeechPieces.rate)
      let result = try await pipeline.transcribeLong(
        audio: piece, models: models, language: .english, skipSilentWindows: true)
      var words: [SpeechPieces.Word]
      if result.cappedWindows > 0 {
        // Nobody says that much in five seconds: it is the model repeating itself, usually over music.
        guard piece.count > 5 * SpeechPieces.rate else { continue }
        words = try await nano(piece, limit: max(piece.count / 2, 4 * SpeechPieces.rate), pipeline, models)
      } else {
        words = SpeechPieces.timed(
          result.text, timings: (result.wordTimings ?? []).map { .init(text: $0.word, start: $0.startTime, end: $0.endTime) },
          duration: Double(piece.count) / Double(SpeechPieces.rate))
      }
      for i in words.indices {
        words[i].start += from
        words[i].end += from
      }
      out += words
    }
    return out
  }

  func reset() { loaded = nil }
}
