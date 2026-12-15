import AVFoundation
import FluidAudio
import Foundation

/// Who spoke when, on device, using FluidAudio's diarizer (Apache-2.0, pinned 0.18.7).
/// Models download once from Hugging Face when the owner turns speaker labels on.
/// A voice match labels a transcript; it never authenticates anyone.
actor VoiceEngine {
  static let shared = VoiceEngine()
  private var manager: DiarizerManager?
  private var models: DiarizerModels?

  struct Turn: Sendable {
    var start: Double
    var end: Double
    var label: String
    var owner: Bool
  }

  var isReady: Bool { manager != nil }
  /// FluidAudio's speaker clustering threshold. Lower separates similar voices more readily.
  nonisolated(unsafe) static var clustering: Float = 0.7
  static var downloaded: Bool { UserDefaults.standard.bool(forKey: "voices.models") }

  func prepare() async throws {
    guard manager == nil else { return }
    var folder = URL.applicationSupportDirectory.appending(path: "FluidAudio")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
    let models = try await DiarizerModels.download()
    let m = DiarizerManager()
    m.initialize(models: models)
    self.models = models
    manager = m
    UserDefaults.standard.set(true, forKey: "voices.models")
  }

  // FluidAudio uses a ten-second waveform buffer. Give each part of the
  // setup sample a vote instead of relying on a single model window.
  private func pooled(_ samples: [Float], manager: DiarizerManager) throws -> [Float] {
    var vectors = [[Float]]()
    for start in stride(from: 0, to: samples.count, by: 160_000) {
      let end = min(start + 160_000, samples.count)
      guard end - start >= 64_000 else { break }
      let part = Array(samples[start..<end])
      guard part.contains(where: { abs($0) > 0.001 }) else { continue }
      vectors.append(Self.mean([try manager.extractSpeakerEmbedding(from: part)]))
    }
    guard !vectors.isEmpty else { throw Issue.audio }
    return Self.mean(vectors)
  }

  /// A normalized embedding of one person speaking alone, for enrollment.
  func embedding(_ url: URL) async throws -> [Float] {
    try await prepare()
    guard let manager else { throw Issue.unavailable }
    let samples = try VoiceEngine.samples(url, from: 0, seconds: 60)
    guard samples.count > 16000 * 4 else { throw Issue.audio }
    return try pooled(samples, manager: manager)
  }

  /// A voice from one speaker's labelled lines in a recording, for consented recognition later.
  func embedding(_ url: URL, ranges: [(Double, Double)]) async throws -> [Float] {
    try await prepare()
    guard let manager else { throw Issue.unavailable }
    var samples = [Float]()
    // Longest lines first: they are least likely to include someone else's voice at the edges.
    for r in ranges.sorted(by: { $0.1 - $0.0 > $1.1 - $1.0 }) where samples.count < 16000 * 60 {
      let length = r.1 - r.0
      guard length >= 1.5 else { continue }
      samples += try VoiceEngine.samples(url, from: r.0 + 0.2, seconds: min(length - 0.4, 60 - Double(samples.count) / 16000))
    }
    guard samples.count > 16000 * 4 else { throw Issue.audio }
    return try pooled(samples, manager: manager)
  }

  /// Labels speech in a file. Works in ten-minute windows so a long recording never holds more
  /// than about 40 MB of samples, and links clusters across windows by embedding similarity.
  func diarize(_ url: URL, voices: [Voice], duration: Double) async throws -> [Turn] {
    try await prepare()
    guard let models else { throw Issue.unavailable }
    // The diarizer retains its speaker database. Start each recording with a clean
    // database while keeping the loaded models and tracking speakers across windows.
    let manager = DiarizerManager(config: DiarizerConfig(clusteringThreshold: VoiceEngine.clustering))
    manager.initialize(models: models)
    var unknown = [[Float]]()
    var turns = [Turn]()
    var start = 0.0
    let window = 600.0
    while start < max(duration, 1) {
      try Task.checkCancellation()
      let samples = try VoiceEngine.samples(url, from: start, seconds: window)
      if samples.count < 16000 { break }
      let result = try manager.performCompleteDiarization(samples, sampleRate: 16000, atTime: start)
      var clusters = [String: [[Float]]]()
      for s in result.segments where !s.embedding.isEmpty { clusters[s.speakerId, default: []].append(s.embedding) }
      var names = [String: (String, Bool)]()
      // The diarizer already decided these clusters are different people. Linking to earlier
      // windows must never fold two of them into one label, so each label is used once per window.
      var taken = Set<String>()
      for (id, list) in clusters.sorted(by: { $0.value.count > $1.value.count }) {
        let centroid = VoiceEngine.mean(list)
        names[id] = VoiceEngine.identify(centroid, voices: voices, unknown: &unknown, excluding: taken)
        taken.insert(names[id]!.0)
      }
      for s in result.segments {
        let n = names[s.speakerId] ?? ("Speaker", false)
        turns.append(Turn(start: Double(s.startTimeSeconds), end: Double(s.endTimeSeconds), label: n.0, owner: n.1))
      }
      start += window
    }
    return turns.sorted { $0.start < $1.start }
  }

  /// A known name only for a clear match: above the threshold and clearly ahead of the runner-up.
  /// Anything less stays an anonymous label, which the owner can name. Wrong names are worse.
  static func identify(_ e: [Float], voices: [Voice], unknown: inout [[Float]], excluding: Set<String> = []) -> (String, Bool) {
    let scored = voices.filter { !$0.embedding.isEmpty }
      .map { ($0, Fuse.cosine(e, $0.embedding)) }.sorted { $0.1 > $1.1 }
    if let best = scored.first, best.1 >= 0.72,
      scored.count < 2 || best.1 - scored[1].1 >= 0.08
    {
      let label = best.0.isOwner ? "You" : best.0.name
      if !excluding.contains(label) { return (label, best.0.isOwner) }
    }
    if let i = unknown.indices.filter({ !excluding.contains("Speaker \($0 + 1)") })
      .max(by: { Fuse.cosine(unknown[$0], e) < Fuse.cosine(unknown[$1], e) }),
      Fuse.cosine(unknown[i], e) >= 0.72
    {
      return ("Speaker \(i + 1)", false)
    }
    unknown.append(e)
    return ("Speaker \(unknown.count)", false)
  }

  static func mean(_ list: [[Float]]) -> [Float] {
    guard let n = list.first?.count else { return [] }
    var out = [Float](repeating: 0, count: n)
    for v in list where v.count == n { for i in 0..<n { out[i] += v[i] } }
    let norm = out.reduce(0) { $0 + $1 * $1 }.squareRoot()
    return norm > 0 ? out.map { $0 / norm } : out
  }

  /// Decodes a slice of a file to 16 kHz mono Float32.
  static func samples(_ url: URL, from: Double, seconds: Double) throws -> [Float] {
    guard from.isFinite, from >= 0, seconds.isFinite, seconds > 0 else { throw Issue.audio }
    let file = try AVAudioFile(forReading: url)
    let input = file.processingFormat
    guard input.sampleRate.isFinite, input.sampleRate > 0 else { throw Issue.audio }
    guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: input, to: target)
    else { throw Issue.audio }
    guard from < Double(file.length) / input.sampleRate else { return [] }
    let first = AVAudioFramePosition(from * input.sampleRate)
    guard first < file.length else { return [] }
    file.framePosition = first
    let total = min(AVAudioFrameCount(seconds * input.sampleRate), AVAudioFrameCount(file.length - first))
    var out = [Float]()
    out.reserveCapacity(Int(seconds * 16000))
    var remaining = total
    while remaining > 0 {
      let n = min(remaining, 32768)
      guard let inBuf = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: n) else { throw Issue.audio }
      try file.read(into: inBuf, frameCount: n)
      guard inBuf.frameLength > 0 else { throw Issue.audio }
      remaining -= inBuf.frameLength
      let cap = AVAudioFrameCount(Double(inBuf.frameLength) * 16000 / input.sampleRate) + 64
      guard let outBuf = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { throw Issue.audio }
      var fed = false
      var err: NSError?
      let status = converter.convert(to: outBuf, error: &err) { _, status in
        if fed { status.pointee = .noDataNow; return nil }
        fed = true
        status.pointee = .haveData
        return inBuf
      }
      if let err { throw err }
      if status == .error || outBuf.frameLength == 0 { throw Issue.audio }
      if let ch = outBuf.floatChannelData?[0] {
        out.append(contentsOf: UnsafeBufferPointer(start: ch, count: Int(outBuf.frameLength)))
      } else {
        throw Issue.audio
      }
    }
    return out
  }
}
