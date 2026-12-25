import BackgroundTasks
import Foundation
import UIKit

/// Saving is separate from transcription. Imports commit each recording as soon as its protected
/// copy is verified. One worker then transcribes saved recordings, one at a time, from their
/// last checkpoint. Transcription that starts while Afterthought is open is tied to one
/// continued-processing task, so it keeps going after switching apps while iOS allows.
extension Store {
  static let backgroundIdentifier = "org.afterthought.memo.transcribe"

  var batchPaused: Bool { batch?.paused == true }

  /// One line for Home: what the import is doing, with counts and no recording names.
  var importLine: String? {
    if let b = batch {
      return b.statusLine(
        copying: copying, canProcess: canProcess, checkingDownload: checkingPlaud,
        scanning: scanning != nil, stage: stage, progress: progress,
        backgroundLimited: backgroundLimited, detail: plaudStatus)
    }
    if let run = reprocessing {
      return (reprocessRun?.audioOnly == true ? "Downloading audio" : refetching ? "Getting audio from Plaud" : "Transcribing again") + " · \(min(run.done + 1, run.total)) of \(run.total)"
    }
    return copying ? "Saving recording" : nil
  }

  /// The owner did not pause, but the Plaud download is not running.
  var importStalled: Bool {
    guard let b = batch, !b.paused, b.downloading else { return false }
    return canProcess && !checkingPlaud && !copying && scanning == nil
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
    requestProcessing()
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
      UserDefaults.standard.removeObject(forKey: PlaudHistory.modeKey)
    }
    batch = nil
    workerTask?.cancel()
    finishBackground(success: false)
  }

  /// Resumes one recording from the Library.
  func resumeRecording(_ e: Entry, usingApple: Bool = false) async {
    guard canProcess, !restoring, !busy, entry(e.id) == e else { return }
    var item = e
    if usingApple {
      item.speechEngine = RecordingSpeech.apple.rawValue
      guard commit([item]), let saved = entry(item.id) else { return }
      item = saved
    }
    held.remove(item.id)
    await scan(item)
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
      // The worker may have other recordings left, and settles this itself when it ends.
      if workerTask == nil { settleBackground() }
    }
  }

  // MARK: Worker

  /// Starts the single transcription worker if it isn't running. A request made while the
  /// previous worker is cancelling is remembered and starts again as soon as that worker exits.
  func requestProcessing() {
    workerRequest &+= 1
    guard workerTask == nil else { return }
    workerTick &+= 1
    let tick = workerTick
    let started = workerRequest
    workerTask = Task {
      var seen = started
      while !Task.isCancelled {
        await drainQueue()
        if Task.isCancelled || workerRequest == seen { break }
        seen = workerRequest
      }
      let restart = ImportResume.restart(
        requested: workerRequest != seen, canProcess: canProcess, paused: batchPaused)
      guard workerTick == tick else { return }
      settleBatch()
      workerTask = nil
      if restart {
        requestProcessing()
      } else {
        settleBackground()
      }
    }
  }

  private func drainQueue() async {
    var skipped = Set<String>()
    while canProcess, !needsScreen, !restoring, !recording, !busy, !Task.isCancelled {
      guard let next = ImportQueue.next(recordings.filter { !skipped.contains($0.id) }, batch: batch, held: held) else { return }
      let before = next.offset
      let state = next.state
      await scan(next)
      settleBatch()
      guard canProcess, !Task.isCancelled, !needsScreen else { return }
      // One recording that cannot move (speech unavailable, missing audio) must not freeze the rest.
      if let now = entry(next.id), now.state == state, now.offset == before { skipped.insert(next.id) }
    }
  }

  /// A system interruption: the screen locked, protected data went away or iOS ended background
  /// time. Uncommitted speech is discarded; the last checkpoint stays. Not a user pause.
  func pauseForSystem() {
    workerTask?.cancel()
    reprocessTask?.cancel()
  }

  // MARK: Continued processing

  /// Something is being transcribed, or an import the owner started has more to do.
  private var hasBackgroundWork: Bool {
    batch != nil && !batchPaused || scanning != nil || reprocessing != nil
  }

  private var backgroundTitle: String { batch == nil ? "Transcribing" : "Importing recordings" }

  /// One request at a time. If iOS queues it, the handler attaches to the worker that is already
  /// running. If submission fails, work continues while the app is open and says so.
  func beginBackground() {
    guard hasBackgroundWork, !bgRequested, bgTask == nil else { return }
    // iOS only accepts the request from an app that is open.
    guard UIApplication.shared.applicationState != .background else { return }
    let id = Store.backgroundIdentifier
    guard BackgroundImport.registered else { backgroundLimited = true; return }
    let request = BGContinuedProcessingTaskRequest(
      identifier: id, title: backgroundTitle, subtitle: "On this iPhone")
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

  /// True when a model failed while Afterthought was off screen, so the work should wait.
  func waitsForScreen() -> Bool {
    guard UIApplication.shared.applicationState == .background else { return false }
    needsScreen = true
    return true
  }

  /// Ends the continued-processing task once there is nothing it could still do.
  func settleBackground(waiting: Bool = false) {
    guard waiting || !busy && reprocessing == nil else { return }
    let importing = batch != nil && !batchPaused && canProcess && !needsScreen
    if !importing { finishBackground(success: batch == nil && !needsScreen) }
  }

  /// iOS ended the continued-processing task. Finish that task once. Keep transcribing if
  /// Afterthought is open and the library is readable; otherwise stop at the last checkpoint.
  func backgroundExpired() {
    finishBackground(success: false)
    let foreground = UIApplication.shared.applicationState == .active && canProcess && !batchPaused
    if foreground {
      requestProcessing()
    } else {
      workerTask?.cancel()
    }
  }

  func receiveBackground(_ task: BGContinuedProcessingTask) {
    guard hasBackgroundWork, UIApplication.shared.isProtectedDataAvailable else {
      // It arrived after the work was done, or while the iPhone was locked.
      bgRequested = false
      task.setTaskCompleted(success: !hasBackgroundWork)
      return
    }
    bgTask = task
    bgRequested = true
    backgroundLimited = false
    task.progress.totalUnitCount = 100
    task.expirationHandler = { [weak self] in
      Task { @MainActor in self?.backgroundExpired() }
    }
    reportBackgroundProgress()
    start()
  }

  func finishBackground(success: Bool) {
    let waiting = bgRequested && bgTask == nil
    bgRequested = false
    if waiting { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Store.backgroundIdentifier) }
    guard let task = bgTask else { return }
    bgTask = nil
    task.progress.completedUnitCount = task.progress.totalUnitCount
    task.setTaskCompleted(success: success)
  }

  /// Committed progress only, with counts and no names.
  func reportBackgroundProgress() {
    guard let task = bgTask else { return }
    guard let b = batch else {
      var fraction = progress
      var line = "\(Int(progress * 100))% of this recording"
      if let r = reprocessing {
        fraction = (Double(r.done) + progress) / Double(max(r.total, 1))
        line = "\(r.done) of \(r.total) recordings done"
      }
      // Never backwards: iOS ends tasks that seem stuck.
      task.progress.completedUnitCount = max(task.progress.completedUnitCount, Int64(min(99, fraction * 100)))
      task.updateTitle(backgroundTitle, subtitle: line)
      return
    }
    let total = max(b.saved, b.transcribed + b.pending.count, 1)
    let current = scanning != nil && b.pending.contains(scanning ?? "") ? progress : 0
    let fraction = (Double(b.transcribed) + current) / Double(total)
    task.progress.completedUnitCount = Int64(min(99, fraction * 100))
    task.updateTitle(backgroundTitle, subtitle: "\(b.transcribed) of \(total) transcribed")
  }
}

/// Registered at launch so iOS can deliver the continued-processing task even after a relaunch.
enum BackgroundImport {
  static weak var store: Store?
  private(set) static var registered = false

  static func register() {
    guard !registered else { return }
    registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Store.backgroundIdentifier, using: .main) { task in
      MainActor.assumeIsolated {
        guard let task = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: false); return }
        guard let store else { task.setTaskCompleted(success: false); return }
        store.receiveBackground(task)
      }
    }
  }
}
