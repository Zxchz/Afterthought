import AVFoundation
import AudioToolbox

/// Rewrites a recording as low-rate Opus speech in a CAF file, with the encoder built into iOS.
/// Read and written in pieces, so a recording of many hours needs little memory.
nonisolated extension SmallAudio {
  /// See research/2026-12-24-small-audio.md for how this was chosen.
  static let bitRate = 12_000

  /// Writes `source` to `target` and proves the copy plays from start to end before returning.
  /// Leaves nothing behind when it fails.
  static func write(_ source: URL, to target: URL, bitRate: Int = bitRate) throws {
    var keep = false
    defer { if !keep { try? FileManager.default.removeItem(at: target) } }
    let input = try AVAudioFile(forReading: source)
    let from = input.processingFormat
    guard input.length > 0, from.sampleRate > 0,
          let speech = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 1, interleaved: true)
    else { throw Issue.audio }
    // 60 ms packets spend the fewest bits on overhead.
    var format = AudioStreamBasicDescription(
      mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 2_880,
      mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
    guard let opus = AVAudioFormat(streamDescription: &format), let toSpeech = AVAudioConverter(from: from, to: speech),
          let encoder = AVAudioConverter(from: speech, to: opus) else { throw Issue.unavailable }
    encoder.bitRateStrategy = AVAudioBitRateStrategy_Variable
    encoder.bitRate = bitRate

    var made: AudioFileID?
    guard AudioFileCreateWithURL(target as CFURL, kAudioFileCAFType, &format, .eraseFile, &made) == noErr, let file = made
    else { throw Issue.audio }
    var closed = false
    defer { if !closed { AudioFileClose(file) } }
    #if os(iOS)
    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
    #endif

    var failure: Error?
    // Pulls the next piece of the recording as 48 kHz speech, or nil at the end.
    func next() -> AVAudioPCMBuffer? {
      guard failure == nil, let out = AVAudioPCMBuffer(pcmFormat: speech, frameCapacity: 48_000) else { return nil }
      var problem: NSError?
      let status = toSpeech.convert(to: out, error: &problem) { _, state in
        guard input.framePosition < input.length,
              let piece = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: 32_768) else { state.pointee = .endOfStream; return nil }
        do { try input.read(into: piece) } catch { failure = error }
        guard failure == nil, piece.frameLength > 0 else {
          failure = failure ?? Issue.audio
          state.pointee = .endOfStream
          return nil
        }
        state.pointee = .haveData
        return piece
      }
      if status == .error { failure = problem ?? Issue.audio }
      return failure == nil && out.frameLength > 0 ? out : nil
    }

    var packets: Int64 = 0
    while true {
      try Task.checkCancellation()
      let out = AVAudioCompressedBuffer(format: opus, packetCapacity: 64, maximumPacketSize: max(encoder.maximumOutputPacketSize, 1))
      var problem: NSError?
      let status = encoder.convert(to: out, error: &problem) { _, state in
        guard let piece = next() else { state.pointee = .endOfStream; return nil }
        state.pointee = .haveData
        return piece
      }
      if let failure { throw failure }
      if status == .error { throw problem ?? Issue.audio }
      if out.packetCount > 0 {
        var count = out.packetCount
        guard let sizes = out.packetDescriptions,
              AudioFileWritePackets(file, false, out.byteLength, sizes, packets, &count, out.data) == noErr,
              count == out.packetCount else { throw Issue.audio }
        packets += Int64(count)
      }
      if status == .endOfStream { break }
      if status == .inputRanDry && out.packetCount == 0 { throw Issue.audio }
    }
    closed = true
    guard AudioFileClose(file) == noErr else { throw Issue.audio }
    try check(target, lasts: Double(input.length) / from.sampleRate)
    keep = true
  }

  /// Plays the whole copy in memory. The original is only deleted after this.
  private static func check(_ url: URL, lasts seconds: Double) throws {
    let copy = try AVAudioFile(forReading: url)
    guard let piece = AVAudioPCMBuffer(pcmFormat: copy.processingFormat, frameCapacity: 65_536) else { throw Issue.audio }
    var frames: Int64 = 0
    while copy.framePosition < copy.length {
      try Task.checkCancellation()
      try copy.read(into: piece)
      guard piece.frameLength > 0 else { break }
      frames += Int64(piece.frameLength)
    }
    guard abs(Double(frames) / copy.processingFormat.sampleRate - seconds) < 0.25 else { throw Issue.audio }
  }
}
