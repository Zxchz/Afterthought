import Foundation

/// Transcribe existing recordings again with the current engine and speaker
/// settings, fetching audio that is no longer here from Plaud. Nothing the owner decided is lost. The new transcript is built in memory and swaps in
/// with the old one in a single transaction, so an interruption leaves the old transcript intact.
///
/// Kept as is: titles and dates, requests, memories, bookmarks (they hold a recording and a time,
/// not a line), chats, the conversations the owner edited, speaker names, and the ignored and
/// skipped-question preferences. References to a transcript line (a request's anchor, a memory's
/// source, a chat citation) are moved to the nearest new line. Requests and memories are not
/// extracted again, because the owner already reviewed them.
extension Store {
  /// Transcribes the whole file again. Returns false, changing nothing, when the recording
  /// isn't ready, its audio is gone, work was interrupted or nothing was recognised.
  @discardableResult
  func reprocess(_ recording: Entry) async -> Bool {
    guard canProcess, !restoring, !busy, !self.recording else { return false }
    guard recording.kind == .recording, recording.state == .ready, entry(recording.id) == recording,
          let url = file(recording), FileManager.default.fileExists(atPath: url.path) else { return false }
    busy = true
    scanning = recording.id
    stage = "Transcribing again"
    progress = 0
    beginBackground()
    defer {
      busy = false
      scanning = nil
      hearing = nil
      stage = ""
      progress = 0
      workFinished()
    }
    let recognizer = RecordingRecognizer()
    var engine = RecordingSpeech.preferred
    hearing = engine
    var fresh = [Entry]()
    var finalOffset = 0.0
    do {
      do {
        (fresh, finalOffset) = try await transcribeWhole(url, engine: engine, recognizer: recognizer, duration: recording.duration)
      } catch {
        guard engine != .apple, canProcess, !Task.isCancelled, !(error is CancellationError) else { throw error }
        // Off screen, iOS may have refused the chip the model runs on. The old transcript stays.
        if waitsForScreen() { throw error }
        notice = "\(engine.title) couldn’t finish this recording. Continuing with Apple Speech."
        engine = .apple
        hearing = engine
        (fresh, finalOffset) = try await transcribeWhole(url, engine: engine, recognizer: recognizer, duration: recording.duration)
      }
    } catch {
      await recognizer.reset()
      return false
    }
    await recognizer.reset()
    hearing = nil
    guard canProcess, !Task.isCancelled, !restoring, !fresh.isEmpty, entry(recording.id) != nil else { return false }
    for i in fresh.indices {
      fresh[i].source = recording.id
      fresh[i].speechEngine = engine.rawValue
    }
    fresh.sort { $0.offset < $1.offset }

    // Speakers: the same overlap rule `label` uses.
    var turns = [VoiceEngine.Turn]()
    let profiles = voices
    if UserDefaults.standard.bool(forKey: "voices.enabled") {
      stage = "Identifying speakers"
      do {
        turns = try await VoiceEngine.shared.diarize(url, voices: profiles, duration: recording.duration ?? 0)
      } catch {
        notice = "Speaker labels were skipped: " + error.localizedDescription
      }
      guard canProcess, !Task.isCancelled, !restoring, entry(recording.id) != nil else { return false }
    }
    // Sung lines are marked now, while the audio is here.
    if let windows = try? await MusicFinder.windows(url) {
      for i in Music.songs(Segmenter.lines(fresh).map { ($0.start, $0.end) }, in: windows) where fresh.indices.contains(i) { fresh[i].music = true }
    }
    guard canProcess, !Task.isCancelled, !restoring, entry(recording.id) != nil else { return false }
    let end = recording.duration ?? (fresh.last.map { $0.until ?? $0.offset + 8 } ?? 0)
    var ends = [Double]()
    for (i, s) in fresh.enumerated() {
      let next = i + 1 < fresh.count ? fresh[i + 1].offset : max(end, s.offset + 8)
      ends.append(min(s.until ?? next, next))
    }
    if !turns.isEmpty, profiles == voices {
      for i in fresh.indices {
        var totals = [String: Double]()
        for t in turns where t.end > fresh[i].offset && t.start < ends[i] {
          totals[t.label, default: 0] += min(t.end, ends[i]) - max(t.start, fresh[i].offset)
        }
        fresh[i].speaker = SpeakerOverlap.dominant(totals, duration: ends[i] - fresh[i].offset)
      }
    }

    // Commit in one transaction. Read the old transcript now: names given while this ran count.
    guard let vault, let current = entry(recording.id), current.state == .ready else { return false }
    let old = spans(of: current)
    let oldPieces = old.map { SpeakerCarry.Piece(offset: $0.offset, end: max($0.until ?? $0.offset, $0.offset), speaker: $0.speaker) }
    var newPieces = fresh.indices.map { SpeakerCarry.Piece(offset: fresh[$0].offset, end: ends[$0], speaker: fresh[$0].speaker) }
    let renames = SpeakerCarry.names(old: oldPieces, new: newPieces)
    for i in fresh.indices {
      if let label = fresh[i].speaker, let name = renames[label] { fresh[i].speaker = name }
    }
    // Lines the recognizer couldn't place keep the speaker they had.
    newPieces = fresh.indices.map { SpeakerCarry.Piece(offset: fresh[$0].offset, end: ends[$0], speaker: fresh[$0].speaker) }
    let inherited = SpeakerCarry.inherit(old: oldPieces, new: newPieces)
    for i in fresh.indices where fresh[i].speaker == nil { fresh[i].speaker = inherited[i] }

    // Everything that points at an old line moves to the nearest new line.
    let oldIDs = Set(old.map(\.id))
    func nearest(_ id: String) -> String? {
      guard oldIDs.contains(id), let was = old.first(where: { $0.id == id }) else { return nil }
      return fresh.min { abs($0.offset - was.offset) < abs($1.offset - was.offset) }?.id
    }
    var changed = [Entry]()
    for row in rows where row.kind != .span {
      if let a = row.anchor, let to = nearest(a) { var c = row; c.anchor = to; changed.append(c) }
    }
    var movedMemories = [Memory]()
    for m in memories where m.sources.contains(where: { $0.entry.map(oldIDs.contains) == true }) {
      var c = m
      for i in c.sources.indices { if let e = c.sources[i].entry, let to = nearest(e) { c.sources[i].entry = to } }
      movedMemories.append(c)
    }
    var movedMessages = [Message]()
    for m in messages {
      var c = m
      for i in c.citations.indices { if let to = nearest(c.citations[i].id) { c.citations[i].id = to } }
      c.used = c.used.map { nearest($0) ?? $0 }
      c.contextIDs = c.contextIDs?.map { nearest($0) ?? $0 }
      if c != m { movedMessages.append(c) }
    }
    var done = current
    done.speechEngine = engine.rawValue
    done.offset = max(finalOffset, done.offset)
    done.finished = Date()
    do {
      try vault.transaction {
        for s in old { try vault.save(s, delete: true) }
        for s in fresh { try vault.save(s) }
        try vault.save(done)
        for r in changed where r.id != done.id { try vault.save(r) }
        for m in movedMemories { try vault.put(m) }
        for m in movedMessages { try vault.put(m) }
      }
      vectors = [:]
      try reload()
    } catch {
      self.error = error.localizedDescription
      try? reload()
      return false
    }
    stage = "Organizing conversations"
    if let saved = entry(recording.id) {
      await organize(saved, force: true)
      refreshPeople(in: saved.id)
      if UserDefaults.standard.bool(forKey: "voices.enabled") {
        keepVoiceprints(Dictionary(uniqueKeysWithValues: await measureVoices(in: saved, url: url).map { ($0.speaker, $0.vector) }), for: saved.id)
      }
      // The summary and notes described the old transcript.
      if let latest = entry(saved.id) { await enrich(latest) }
      await refreshFinds()
    }
    return true
  }

  /// The whole file in five-minute units, kept in memory. Nothing is saved here.
  private func transcribeWhole(_ url: URL, engine: RecordingSpeech, recognizer: RecordingRecognizer,
                               duration: Double?) async throws -> ([Entry], Double) {
    var all = [Entry]()
    var offset = 0.0
    while true {
      let (parts, next, done) = try await recognizer.scan(url, start: offset, engine: engine, vocabulary: vocabulary)
      guard canProcess, !Task.isCancelled else { throw CancellationError() }
      all += parts
      progress = duration.map { min(next / max($0, 1), 1) } ?? 0
      reportBackgroundProgress()
      if done { return (all, next) }
      guard next > offset else { throw Issue.audio }
      offset = next
    }
  }

  // MARK: All recordings

  func startReprocessAll() { start(ReprocessRun(recordings.filter { $0.state == .ready }.map(\.id))) }

  /// Recordings with a transcript whose audio Plaud may still have.
  var missingAudio: [Entry] { recordings.filter { $0.state == .ready && $0.evidence == nil && AudioReturn.isFromPlaud($0) } }

  /// Brings audio back without touching transcripts.
  func startDownload(_ ids: [String]) { start(ReprocessRun(ids, audioOnly: true)) }

  private func start(_ run: ReprocessRun) {
    guard reprocessTask == nil, reprocessRun == nil, !run.pending.isEmpty else { return }
    reprocessRun = run
    resumeReprocess(asked: true)
  }

  /// Continues after a locked phone, a closed app or a lost connection.
  func resumeReprocess(asked: Bool = false) {
    guard reprocessTask == nil, reprocessRun != nil, canProcess else { return }
    reprocessTask = Task {
      await reprocessAll(asked: asked)
      let interrupted = Task.isCancelled
      reprocessTask = nil
      // Unlocked again before the cancelled pass had finished.
      if interrupted, canProcess { resumeReprocess() }
    }
  }

  func stopReprocessing() {
    reprocessRun = nil
    reprocessTask?.cancel()
  }

  /// One at a time, newest first: recordings whose audio is here, then the ones whose audio has to
  /// come back from Plaud. Finished recordings stay finished whatever interrupts the rest.
  private func reprocessAll(asked: Bool) async {
    guard reprocessing == nil, let run = reprocessRun else { return }
    reprocessing = (run.done, run.total)
    beginBackground()
    defer {
      reprocessing = nil
      refetching = false
      settleBackground()
      releaseTranscribedAudio()
    }
    // Recordings deleted since.
    for id in run.pending where entry(id) == nil { reprocessRun?.finish(id, .gone) }
    let waiting = run.pending.compactMap { entry($0) }.sorted { ($0.captured ?? $0.created) > ($1.captured ?? $1.created) }
    for e in waiting where hasAudio(e) { guard await redo(e.id) else { return } }

    let missing = waiting.filter { !hasAudio($0) }
    for e in missing where !AudioReturn.isFromPlaud(e) { reprocessRun?.finish(e.id, .gone) }
    let lost = missing.filter(AudioReturn.isFromPlaud)
    if !lost.isEmpty {
      do { guard try await redoFromPlaud(lost) else { return } } catch {
        guard canProcess, !Task.isCancelled, let left = reprocessRun?.pending.count else { return }
        if asked { notice = "\(left) recordings are waiting for their audio. " + ((error as? PlaudAway)?.text ?? Self.plaoudFailure(error)) + " Afterthought will continue when it can." }
        return
      }
    }
    guard let done = reprocessRun, done.pending.isEmpty else { return }
    reprocessRun = nil
    notice = done.summary
  }

  /// Transcribes one again, or only keeps its audio, and records how it went. False when the whole run has to pause.
  private func redo(_ id: String) async -> Bool {
    while busy || recording, canProcess, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
    guard canProcess, !Task.isCancelled, reprocessRun != nil else { return false }
    // Read the latest copy: it may have changed, or been deleted, since the list was made.
    var ok = false
    if reprocessRun?.audioOnly == true { ok = true }
    else if let latest = entry(id) { ok = await reprocess(latest) }
    if !ok, needsScreen {
      settleBackground(waiting: true)
      while needsScreen || busy, canProcess, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
      if let again = entry(id) { ok = await reprocess(again) }
    }
    if !ok { guard canProcess, !Task.isCancelled, !needsScreen else { return false } }
    // Smaller, or gone when the owner set a limit, before the next one arrives.
    if let e = entry(id) { release(e) }
    await shrink(id, owned: true)
    reprocessRun?.finish(id, ok ? .redone : .failed)
    if let run = reprocessRun { reprocessing = (run.done, run.total) }
    return true
  }

  /// False when the run has to pause. Throws when Plaud can't be reached or needs the owner.
  private func redoFromPlaud(_ lost: [Entry]) async throws -> Bool {
    refetching = true
    let plaud = try plaudAudio()
    let items = try await plaud.list()
    guard canProcess, !Task.isCancelled else { return false }
    let plan = AudioReturn.plan(lost, library: recordings, items: items)
    for e in lost {
      guard let item = plan.known[e.id] else { continue }
      if try await fetch(item, from: plaud, for: { _, _ in e.id }, sameReference: true) == nil {
        guard canProcess, !Task.isCancelled else { return false }
        reprocessRun?.finish(e.id, .failed)
      } else {
        guard await redo(e.id) else { return false }
      }
    }
    // Imported before references were saved: only the audio itself can say which is which.
    var left = lost.filter { plan.known[$0.id] == nil }
    for item in plan.unclaimed where !left.isEmpty {
      let candidates = left
      let found = try await fetch(item, from: plaud, for: { digest, duration in
        candidates.first { AudioReturn.matches($0, digest: digest, duration: duration, sameReference: false) }?.id
      }, sameReference: false)
      guard canProcess, !Task.isCancelled else { return false }
      guard let found else { continue }
      left.removeAll { $0.id == found }
      guard await redo(found) else { return false }
    }
    for e in left { reprocessRun?.finish(e.id, .gone) }
    return true
  }

  /// Downloads one Plaud recording and gives its audio back to the library recording it belongs to.
  /// Returns that recording, or nil when it belongs to none or can't be read.
  private func fetch(_ item: PlaudItem, from plaud: PlaudAudioSource, for owner: (String?, Double?) -> String?,
                     sameReference: Bool) async throws -> String? {
    guard canProcess, !Task.isCancelled, reprocessRun != nil else { return nil }
    refetching = true
    defer { refetching = false }
    let url: URL
    do { url = try await plaud.download(item) } catch {
      if error is CancellationError || Task.isCancelled { return nil }
      if error is MCPError || error is URLError { throw error }
      return nil  // One bad file doesn't stop the rest.
    }
    defer { try? FileManager.default.removeItem(at: url) }
    guard let copy = try? await Audio.ingest(url, dir: dir) else { return nil }
    var keep = false
    defer { if !keep, let u = file(copy) { try? FileManager.default.removeItem(at: u) } }
    guard canProcess, !Task.isCancelled, !restoring, let id = owner(copy.digest, copy.duration), var e = entry(id),
          AudioReturn.matches(e, digest: copy.digest, duration: copy.duration, sameReference: sameReference) else { return nil }
    if hasAudio(e) { return id }
    e.evidence = copy.evidence
    e.digest = copy.digest
    e.audioReleased = nil
    e.importKey = InboxFile.fingerprint(item.id)
    e.captured = e.captured ?? item.recorded
    guard commit([e]) else { return nil }
    keep = true
    return id
  }
}

/// Plaud can't be asked until the owner does something.
struct PlaudAway: Error { var text: String }

/// Where lost audio comes back from: the owner's Plaud account, or synthetic files in the Simulator.
struct PlaudAudioSource {
  var list: () async throws -> [PlaudItem]
  var download: (PlaudItem) async throws -> URL
}

extension Store {
  func plaudAudio() throws -> PlaudAudioSource {
    #if DEBUG && targetEnvironment(simulator)
    if let path = ProcessInfo.processInfo.environment["AFTERTHOUGHT_FIXTURE_PLAUD"] {
      let folder = URL(fileURLWithPath: path)
      return PlaudAudioSource(
        list: { try FileManager.default.contentsOfDirectory(atPath: path).sorted().map { PlaudItem(id: $0) } },
        download: { item in
          try await Task.sleep(for: .seconds(2))
          let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "-" + item.id)
          try FileManager.default.copyItem(at: folder.appending(path: item.id), to: copy)
          return copy
        })
    }
    #endif
    guard let c = plaudConnection else { throw PlaudAway(text: plaudLink.map { "Plaud: " + health($0).text + "." } ?? "Connect Plaud in Apps first.") }
    return PlaudAudioSource(
      list: { try await self.using(c) { try await $0.plaudList() } },
      download: { item in
        do { return try await self.using(c) { try await $0.plaudDownload(item.id) } } catch let e as URLError where e.code != .cancelled {
          // A connection that dropped for a moment shouldn't end a long run.
          try await Task.sleep(for: .seconds(3))
          return try await self.using(c) { try await $0.plaudDownload(item.id) }
        }
      })
  }
}
