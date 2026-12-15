import AVFoundation

/// Observed original NotePin stream. Preserve the compressed packets exactly.
/// Refuse unknown layouts instead of treating arbitrary bytes as PCM.
nonisolated enum PlaudAudio {
  static func wrap(_ source: URL, at output: URL) throws {
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    let size = try input.seekToEnd()
    guard size > 0, size <= 536870912, size % 80 == 0 else { throw Issue.audio }
    try input.seek(toOffset: 0)
    var format = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatOpus,
      mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0,
      mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
    var handle: AudioFileID?
    guard AudioFileCreateWithURL(output as CFURL, kAudioFileCAFType, &format, [], &handle) == noErr,
          let file = handle else { throw Issue.audio }
    var keep = false
    defer { if !keep { try? FileManager.default.removeItem(at: output) } }
    var closed = false
    defer { if !closed { AudioFileClose(file) } }
    #if os(iOS)
    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: output.path)
    #endif
    var offset: Int64 = 0
    while let chunk = try input.read(upToCount: 80 * 2048), !chunk.isEmpty {
      try Task.checkCancellation()
      guard chunk.count % 80 == 0,
            stride(from: 0, to: chunk.count, by: 80).allSatisfy({ chunk[$0] == 0xb8 })
      else { throw Issue.audio }
      let packets = (0..<(chunk.count / 80)).map {
        AudioStreamPacketDescription(mStartOffset: Int64($0 * 80), mVariableFramesInPacket: 0, mDataByteSize: 80)
      }
      var count = UInt32(packets.count)
      let status = chunk.withUnsafeBytes {
        AudioFileWritePackets(file, false, UInt32(chunk.count), packets, offset, &count, $0.baseAddress!)
      }
      guard status == noErr, Int(count) == packets.count else { throw Issue.audio }
      offset += Int64(count)
    }
    closed = true
    guard AudioFileClose(file) == noErr, offset * 80 == size else { throw Issue.audio }
    let audio = try AVAudioFile(forReading: output)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4096) else { throw Issue.audio }
    try audio.read(into: buffer)
    guard buffer.frameLength > 0 else { throw Issue.audio }
    keep = true
  }
}
