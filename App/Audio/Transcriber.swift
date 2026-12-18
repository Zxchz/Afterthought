import AVFoundation
import CryptoKit
import Speech

nonisolated enum Audio {
  static func ingest(_ url: URL, dir: URL, origin: String = "Imported") async throws -> Entry {
    try await Task.detached(priority: .userInitiated) {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      var item = Entry(
        kind: .recording, text: url.deletingPathExtension().lastPathComponent, state: .processing)
      let target = dir.appending(path: item.id + "." + url.pathExtension)
      let before = try InboxFile.inspect(url)
      do {
        try FileManager.default.copyItem(at: url, to: target)
        guard try InboxFile.inspect(url).key == before.key else { throw Issue.audio }
        #if os(iOS)
          try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
        #endif
        let file = try AVAudioFile(forReading: target)
        guard file.length > 0 else { throw Issue.audio }
        item.duration = Double(file.length) / file.processingFormat.sampleRate
        item.origin = origin
        item.captured = Audio.captureHint(url)
        item.sourceFilename = url.lastPathComponent
        item.digest = try InboxFile.digest(target)
        item.evidence = target.lastPathComponent
        return item
      } catch {
        try? FileManager.default.removeItem(at: target)
        throw error
      }
    }.value
  }
  /// A capture time hint from the file name (Plaud exports use dates in names) or metadata.
  /// Only a hint: it is shown as such and never used to authorize anything.
  static func captureHint(_ url: URL) -> Date? {
    let name = url.deletingPathExtension().lastPathComponent
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    for (pattern, format) in [
      (#"\d{4}-\d{2}-\d{2}[ _T]\d{2}[_:.-]\d{2}[_:.-]\d{2}"#, "yyyy-MM-dd HH mm ss"),
      (#"\d{4}-\d{2}-\d{2}[ _T]\d{2}[_:.-]\d{2}"#, "yyyy-MM-dd HH mm"),
      (#"\d{8}[ _-]\d{6}"#, "yyyyMMdd HHmmss"),
    ] {
      if let r = name.range(of: pattern, options: .regularExpression) {
        let raw = name[r].replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "_", with: " ")
          .replacingOccurrences(of: ":", with: " ").replacingOccurrences(of: ".", with: " ")
        var parts = raw.split(separator: " ").map(String.init)
        if format.hasPrefix("yyyy-MM-dd") && parts.count == 2 {
          parts = [parts[0]] + parts[1].split(separator: "-").map(String.init)
        }
        f.dateFormat = format
        if let d = f.date(from: parts.joined(separator: " ")) { return d }
      }
    }
    // Never infer from the file date: that is the export time, not when it was spoken.
    return nil
  }
  /// Plain-language state of the on-device speech model.
  static func modelStatus() async -> String {
    let locale = Locale(identifier: "en_US")
    guard SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
      return await DictationTranscriber.supportedLocale(equivalentTo: locale) == nil ? "Unavailable" : "Ready (dictation model)"
    }
    let module = SpeechTranscriber(locale: supported, preset: .timeIndexedTranscriptionWithAlternatives)
    switch await AssetInventory.status(forModules: [module]) {
    case .installed: return "Ready"
    case .downloading: return "Downloading"
    case .supported: return "Downloads on first use"
    default: return "Unavailable"
    }
  }

  /// Asks iOS to install the on-device speech model now, so the first recording doesn't wait.
  /// iOS downloads it from Apple; nothing about the owner is sent. Returns the resulting status.
  static func prepareModel() async -> String {
    let locale = Locale(identifier: "en_US")
    if SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
      let module = SpeechTranscriber(locale: supported, preset: .timeIndexedTranscriptionWithAlternatives)
      if let request = try? await AssetInventory.assetInstallationRequest(supporting: [module]) {
        do { try await request.downloadAndInstall() } catch { return "Downloads with your first recording" }
      }
    }
    return await modelStatus()
  }

  static func scan(_ url: URL, start: Double, dictation: Bool = false, vocabulary: [String] = [], seconds: Double = 300) async throws -> (
    [Entry], Double, Bool
  ) {
    #if DEBUG && targetEnvironment(simulator)
      // The Simulator can't install speech models. For interface testing only, a transcript made
      // on the Mac from the same synthetic audio can be supplied. Never compiled into releases.
      if let path = ProcessInfo.processInfo.environment["AFTERTHOUGHT_FIXTURE_TRANSCRIPT"],
        let d = FileManager.default.contents(atPath: path),
        let list = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]]
      {
        let parts = list.compactMap { o -> Entry? in
          guard let t = o["text"] as? String, let at = o["offset"] as? Double else { return nil }
          var e = Entry(kind: .span, text: t, offset: at)
          e.until = o["until"] as? Double
          // Labels produced on the Mac by the same FluidAudio diarizer, since the Simulator
          // can't run speech models. Interface testing only.
          e.speaker = o["speaker"] as? String
          return e
        }
        let length = (try? AVAudioFile(forReading: url)).map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
        return (sentences(parts), length, true)
      }
    #endif
    let file = try AVAudioFile(forReading: url)
    guard file.length > 0 else { throw Issue.audio }
    let source = file.processingFormat
    let rate = source.sampleRate
    guard start.isFinite, start >= 0, rate.isFinite, rate > 0, seconds.isFinite, seconds > 0, seconds <= 300,
      start < Double(file.length) / rate
    else { throw Issue.audio }
    let locale = Locale(identifier: "en_US")
    // SpeechTranscriber is preferred. Where it isn't offered (older devices, the Simulator),
    // the system dictation model is the on-device fallback.
    let module: any SpeechModule
    if !dictation, SpeechTranscriber.isAvailable,
      let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    {
      var preset = SpeechTranscriber.Preset.timeIndexedTranscriptionWithAlternatives
      preset.attributeOptions.insert(.transcriptionConfidence)
      module = SpeechTranscriber(locale: supported, preset: preset)
    } else if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
      module = DictationTranscriber(locale: supported, preset: .timeIndexedLongDictation)
    } else {
      throw Issue.unavailable
    }
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      try await request.downloadAndInstall()
    }
    guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
      throw Issue.unavailable
    }
    let first = Int64((start * rate).rounded())
    guard first < file.length else { throw Issue.audio }
    file.framePosition = first
    let end = min(first + Int64(rate * seconds), file.length)
    // One checkpoint, converted to the analyzer's format.
    let temp = url.deletingLastPathComponent().appending(path: UUID().uuidString + ".slice.caf")
    defer { try? FileManager.default.removeItem(at: temp) }
    do {
      let out = try AVAudioFile(
        forWriting: temp, settings: target.settings, commonFormat: target.commonFormat,
        interleaved: target.isInterleaved)
      guard let converter = AVAudioConverter(from: source, to: target),
        let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 32768)
      else { throw Issue.audio }
      let cap = AVAudioFrameCount(Double(32768) * target.sampleRate / rate) + 1024
      var finished = false
      while !finished {
        try Task.checkCancellation()
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { throw Issue.audio }
        var err: NSError?
        var readError: Error?
        let positionBefore = file.framePosition
        let status = converter.convert(to: output, error: &err) { _, state in
          let remaining = end - file.framePosition
          guard remaining > 0 else {
            state.pointee = .endOfStream
            return nil
          }
          do {
            try file.read(into: input, frameCount: AVAudioFrameCount(min(32768, remaining)))
          } catch {
            readError = error
            state.pointee = .endOfStream
            return nil
          }
          guard input.frameLength > 0 else {
            readError = Issue.audio
            state.pointee = .endOfStream
            return nil
          }
          state.pointee = input.frameLength > 0 ? .haveData : .endOfStream
          return input
        }
        if let readError { throw readError }
        if let err { throw err }
        if status == .error { throw Issue.audio }
        if output.frameLength > 0 { try out.write(from: output) }
        if status == .endOfStream {
          finished = true
        } else if output.frameLength == 0 && file.framePosition == positionBefore {
          // A stalled converter must not be mistaken for a completed slice and checkpointed.
          throw Issue.audio
        }
      }
      out.close()
    }
    let clip = try AVAudioFile(forReading: temp)
    guard clip.length > 0 else { throw Issue.audio }
    let analyzer = SpeechAnalyzer(modules: [module])
    // Names of people the owner identified and the request phrase are rare words the recognizer
    // would otherwise misspell. They bias recognition only; they are never inserted as text.
    if !vocabulary.isEmpty {
      let context = AnalysisContext()
      context.contextualStrings[.general] = Array(vocabulary.prefix(100))
      try? await analyzer.setContext(context)
    }
    async let result: [Entry] = {
      var list = [Entry]()
      func span(_ text: AttributedString, _ range: CMTimeRange) -> Entry {
        var e = Entry(kind: .span, text: String(text.characters), offset: start + range.start.seconds)
        e.speechConfidence = text.runs.compactMap { run -> Double? in
          guard text[run.range].characters.contains(where: { $0.isLetter || $0.isNumber }),
                let value = run.transcriptionConfidence, (0...1).contains(value)
          else { return nil }
          return value
        }.min()
        let end = range.end.seconds
        if end.isFinite, end > range.start.seconds { e.until = start + end }
        return e
      }
      if let t = module as? SpeechTranscriber {
        for try await r in t.results where r.isFinal { list.append(span(r.text, r.range)) }
      } else if let t = module as? DictationTranscriber {
        for try await r in t.results where r.isFinal { list.append(span(r.text, r.range)) }
      }
      return list.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }()
    try await finish(analyzer, clip)
    return try await (sentences(result), Double(end) / rate, end == file.length)
  }

  /// The system returns phrase fragments ("Memo, remind" … "me to send"). Spans are merged into
  /// sentences so a spoken request stays in one line with the timestamp where it began.
  static func sentences(_ parts: [Entry], pause: Double = 2) -> [Entry] {
    var out = [Entry]()
    var current: Entry?
    var last = 0.0
    for p in parts {
      let piece = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !piece.isEmpty else { continue }
      if var c = current, p.offset - last < pause,
         c.speaker == p.speaker, c.text.count + piece.count < 400 {
        c.text += " " + piece
        c.until = p.until ?? c.until
        if let confidence = p.speechConfidence {
          c.speechConfidence = min(c.speechConfidence ?? confidence, confidence)
        }
        current = c
      } else {
        if let c = current { out.append(c) }
        current = Entry(kind: .span, text: piece, offset: p.offset)
        current?.until = p.until
        current?.speaker = p.speaker
        current?.speechConfidence = p.speechConfidence
      }
      last = p.until ?? p.offset
      if let c = current, let end = c.text.last, ".?!".contains(end), !Review.abbreviated(c.text) {
        out.append(c)
        current = nil
      }
    }
    if let c = current { out.append(c) }
    return out
  }
  static func finish(_ a: SpeechAnalyzer, _ file: AVAudioFile) async throws {
    do {
      guard let end = try await a.analyzeSequence(from: file) else { throw Issue.audio }
      try await a.finalizeAndFinish(through: end)
    } catch {
      await a.cancelAndFinishNow()
      throw error
    }
  }
}
