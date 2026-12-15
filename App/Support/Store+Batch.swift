import BackgroundTasks
import Foundation

/// Saving is separate from transcription. Imports commit each recording as soon as its protected
/// copy is verified. One worker then transcribes saved recordings, one at a time, from their
/// last five-minute checkpoint. An import the owner started is tied to one continued-processing
/// task, so it keeps going after switching apps while iOS allows.
extension Store {
  static let backgroundIdentifier = "org.afterthought.memo.transcribe"

  var batchPaused: Bool { batch?.paused == true }

  /// One line for Home: what the import is doing, with counts and no recording names.
  var importLine: String? {
    if let b = batch {
      let total = max(b.saved, b.transcribed + b.pending.count)
      let counts = total == 0 ? "" : " · \(b.transcribed) of \(total) transcribed"
      if b.paused { return "Import paused" + counts }
      var line: String
      if copying || (b.downloading && checkingPlaud) {
        line = (b.origin == .plaud ? "Downloading from Plaud" : "Saving recordings") + counts
      } else if scanning != nil {
        line = "Transcribing \(min(b.transcribed + 1, max(total, 1))) of \(max(total, 1))"
        if stage == "Transcribing" && progress > 0 { line += " · " + progress.formatted(.percent.precision(.fractionLength(0))) }
        else if !stage.isEmpty && stage != "Transcribing" { line += " · " + stage }
      } else if !canProcess || b.downloading {
        line = "Import waiting to resume" + counts
      } else {
        line = "Import waiting" + counts
      }
      if backgroundLimited { line += " · Keep Afterthought open to finish" }
      return line
    }
    return copying ? "Saving recording" : nil
  }

  /// Saved and waiting for the worker, as opposed to paused for the owner.
  func isQueued(_ e: Entry) -> Bool {
    e.state == .processing && e.evidence != nil && ImportQueue.next([e], batch: batch, held: held) != nil
  }

  // MARK: Batches

  /// Starts a batch, or joins the running one. Only called for something the owner did.
  func beginBatch(_ origin: ImportBatch.Origin, downloading: Bool = false) {
    if var current = batch, !current.paused {
      if downloading { current.downloading = true }
      batch = current
    } else {
      batch = ImportBatch(origin: origin, downloading: downloading)
      held.removeAll()
    }
    beginBackground()
  }

  func pauseBatch() {
    guard var b = batch else { return }
    b.paused = true
    batch = b
    workerTask?.cancel()
    finishBackground(success: false)
  }

  func resumeBatch() {
    guard var b = batch, b.paused else { return }
    b.paused = false
    batch = b
    beginBackground()
    requestProcessing()
    if b.downloading { Task { await syncPlaud(resume: true) } }
  }

  /// The owner's stop. Saved recordings stay in the Library, paused, until they resume them.
  func stopBatch() {
    guard let b = batch else { return }
    held.formUnion(b.pending)
    if b.downloading {
      var state = PlaudHistory(UserDefaults.standard)
      state.pending.removeAll()
      state.save(UserDefaults.standard)
    }
    batch = nil
    workerTask?.cancel()
    finishBackground(success: false)
  }

  /// Resumes one recording from the Library.
  func resumeRecording(_ e: Entry) async {
    held.remove(e.id)
    await scan(e)
  }

  /// Updates batch counts after a recording changes state, and ends the batch when nothing is left.
  func settleBatch() {
    guard var b = batch else { return }
    var index = [String: Entry]()
    for id in b.pending { if let e = entry(id) { index[id] = e } }
    b.settle(index)
    if b != batch { batch = b }
    reportBackgroundProgress()
    if b.finished {
      batch = nil
      finishBackground(success: true)
    }
  }

  // MARK: Worker

  /// Starts the single transcription worker if it isn't running. Never starts a second one.
  func requestProcessing() {
    workerAgain = true
    guard workerTask == nil else { return }
    workerTask = Task {
      while workerAgain && !Task.isCancelled {
        workerAgain = false
        await drainQueue()
      }
      workerTask = nil
      settleBatch()
      if batch == nil || batchPaused || !canProcess { finishBackground(success: batch == nil) }
    }
  }

  private func drainQueue() async {
    while canProcess, !restoring, !recording, !busy, !Task.isCancelled {
      guard let next = ImportQueue.next(recordings, batch: batch, held: held) else { return }
      let before = next.offset
      await scan(next)
      settleBatch()
      // No progress (speech unavailable, storage full): stop instead of retrying in a loop.
      if let now = entry(next.id), now.state == .processing, now.offset == before { return }
    }
  }

  /// A system interruption: the screen locked, protected data went away or iOS ended background
  /// time. Uncommitted speech is discarded; the last checkpoint stays. Not a user pause.
  func pauseForSystem() {
    workerTask?.cancel()
  }

  // MARK: Continued processing

  /// One request per batch. If iOS queues it, the handler attaches to the worker that is already
  /// running. If submission fails, work continues while the app is open and says so.
  func beginBackground() {
    guard batch != nil, !bgRequested, bgTask == nil else { return }
    let id = Store.backgroundIdentifier
    if !bgRegistered {
      bgRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] task in
        guard let task = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: false); return }
        MainActor.assumeIsolated {
          guard let self, self.batch != nil else { task.setTaskCompleted(success: true); return }
          self.bgTask = task
          task.progress.totalUnitCount = 100
          task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.backgroundExpired() }
          }
          self.reportBackgroundProgress()
          self.requestProcessing()
        }
      }
    }
    guard bgRegistered else { backgroundLimited = true; return }
    let request = BGContinuedProcessingTaskRequest(
      identifier: id, title: "Importing recordings", subtitle: "Saving and transcribing on this iPhone")
    request.strategy = .queue
    do {
      try BGTaskScheduler.shared.submit(request)
      bgRequested = true
      backgroundLimited = false
    } catch {
      bgRequested = false
      backgroundLimited = true
    }
  }

  /// iOS ended the time it gave. Stop promptly and complete the task exactly once.
  func backgroundExpired() {
    workerTask?.cancel()
    finishBackground(success: false)
  }

  func finishBackground(success: Bool) {
    bgRequested = false
    guard let task = bgTask else { return }
    bgTask = nil
    task.progress.completedUnitCount = task.progress.totalUnitCount
    task.setTaskCompleted(success: success)
  }

  /// Committed progress only, with counts and no names.
  func reportBackgroundProgress() {
    guard let task = bgTask, let b = batch else { return }
    let total = max(b.saved, b.transcribed + b.pending.count, 1)
    let current = scanning != nil && b.pending.contains(scanning ?? "") ? progress : 0
    let fraction = (Double(b.transcribed) + current) / Double(total)
    task.progress.completedUnitCount = Int64(min(99, fraction * 100))
    task.updateTitle("Importing recordings", subtitle: "\(b.transcribed) of \(total) transcribed")
  }
}
