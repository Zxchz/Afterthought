import Foundation

/// Synthetic checks for the responsiveness work: the read-only snapshot connection, change
/// detection on return, in-place commits, Library search and the import queue.
@main struct LibraryPerformance {
  static func check(_ value: Bool, _ message: String) {
    guard value else { fatalError("FAILED: \(message)") }
  }

  static func main() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "Afterthought-Perf-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }

    // MARK: Snapshot and change detection
    let owner = try Vault(dir)
    var recording = Entry(kind: .recording, text: "Launch sync", state: .ready)
    recording.evidence = "launch.m4a"
    recording.captured = Date(timeIntervalSince1970: 1_800_000_000)
    var lines = [Entry]()
    for (i, text) in ["Morning plan", "We talked about the charger", "Ship on Thursday", "Later we discussed hiking"].enumerated() {
      var s = Entry(kind: .span, text: text, source: recording.id, offset: Double(i * 30))
      s.speaker = "Speaker 1"
      lines.append(s)
    }
    try owner.transaction {
      try owner.save(recording)
      for s in lines { try owner.save(s) }
      try owner.put(Topic(recording: recording.id, start: 0, end: 60, title: "Charger"))
      try owner.put(Topic(recording: recording.id, start: 60, end: 200, title: "Weekend"))
      try owner.put(Memory(text: "Prefers mornings", kind: .fact, status: .suggested, sources: []))
    }
    let fromOwner = try owner.snapshot()
    let fromReader = try Vault(reading: dir).snapshot()
    check(fromOwner.rows == fromReader.rows, "read-only connection sees the same entries")
    check(fromOwner.topics == fromReader.topics && fromOwner.memories == fromReader.memories, "read-only connection sees the same records")
    check(fromReader.rows.count == 5 && fromReader.topics.count == 2, "snapshot is complete")

    let version = try owner.dataVersion()
    let changes = owner.localChanges
    var renamed = fromOwner.rows.first { $0.id == recording.id }!
    renamed.text = "Launch sync notes"
    try owner.save(renamed)
    check(try owner.dataVersion() == version, "own commit leaves data_version unchanged")
    check(owner.localChanges > changes, "own commit moves the local change counter")
    // A Shortcut writes through its own connection.
    let shortcut = try Vault(dir)
    try shortcut.put(Memory(text: "From a Shortcut", kind: .fact, status: .confirmed, sources: []))
    check(try owner.dataVersion() != version, "another connection's commit changes data_version")
    let unchanged = try owner.dataVersion()
    _ = try owner.snapshot()
    check(try owner.dataVersion() == unchanged, "reading does not change data_version")

    do {
      _ = try Vault(reading: dir.appending(path: "missing"))
      check(false, "reader refuses a missing store")
    } catch {}

    // MARK: Titles and export
    check(!Entry(kind: .task, text: "", state: .review).hasMeaningfulTitle, "empty title is not approvable")
    check(!Entry(kind: .task, text: " a ", state: .review).hasMeaningfulTitle, "one letter is not approvable")
    check(Entry(kind: .task, text: "Call Mr. Patel", state: .review).hasMeaningfulTitle, "real title is approvable")
    var keyed = recording
    keyed.importKey = "fingerprint"
    check(keyed.portable.importKey == nil, "import fingerprint stays out of exports")

    // MARK: Library search
    let snapshot = try owner.snapshot()
    let items = snapshot.rows.filter { $0.kind == .recording || $0.kind == .note }
    var spans = [String: [Entry]]()
    for s in snapshot.rows where s.kind == .span { spans[s.source ?? "", default: []].append(s) }
    for k in spans.keys { spans[k]?.sort { $0.offset < $1.offset } }
    let topics = Dictionary(grouping: snapshot.topics, by: \.recording).mapValues { $0.sorted { $0.start < $1.start } }

    let all = LibrarySearch.days(items: items, spans: spans, topics: topics, query: "")
    check(all.count == 1 && all[0].lines.count == 3, "unfiltered list shows the recording and both conversations")
    check(Set(all.flatMap(\.lines).map(\.id)).count == 3, "every row has a distinct identifier")

    let charger = LibrarySearch.days(items: items, spans: spans, topics: topics, query: "  CHARGER ")
    let rows = charger.flatMap(\.lines)
    check(rows.count == 2, "a single matching conversation stays visible under its recording")
    check(rows[1].topic?.title == "Charger", "the matching conversation is the one shown")
    check(rows[0].match?.text == "We talked about the charger", "the recording opens at the matching line")
    check(rows[1].match?.offset == 30, "the conversation opens at its own matching line")

    let hiking = LibrarySearch.days(items: items, spans: spans, topics: topics, query: "hiking").flatMap(\.lines)
    check(hiking.count == 2 && hiking[1].topic?.title == "Weekend", "match inside the second conversation")
    check(LibrarySearch.days(items: items, spans: spans, topics: topics, query: "zebra").isEmpty, "no match, no rows")
    let byIndex = LibrarySearch.days(items: items, spans: spans, topics: topics, query: "zebra", indexed: [recording.id])
    check(byIndex.count == 1, "full-text index hits are included")

    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return LibrarySearch.days(items: items, spans: spans, topics: topics, query: "charger")
    }
    check(await cancelled.value.isEmpty, "cancelled search stops")

    // MARK: Import queue
    let now = Date()
    func saved(_ age: Double) -> Entry {
      var e = Entry(kind: .recording, text: "Recording", created: now.addingTimeInterval(-age), state: .processing)
      e.evidence = "x.m4a"
      return e
    }
    let old = saved(5 * 86400), recent = saved(60), older = saved(3 * 86400)
    check(ImportQueue.next([old], batch: nil, held: [], now: now) == nil, "old interruptions outside a batch wait for the owner")
    check(ImportQueue.next([recent], batch: nil, held: [], now: now)?.id == recent.id, "recent work resumes")
    var batch = ImportBatch(origin: .plaud)
    batch.add(old.id)
    batch.add(older.id)
    batch.add(old.id)
    check(batch.saved == 2, "a recording joins a batch once")
    check(ImportQueue.next([old, older], batch: batch, held: [], now: now)?.id == old.id, "a batch resumes days later, oldest first")
    check(ImportQueue.next([old], batch: batch, held: [old.id], now: now) == nil, "stopped recordings stay stopped")
    var paused = batch
    paused.paused = true
    check(ImportQueue.next([old, recent], batch: paused, held: [], now: now)?.id == recent.id, "a paused batch stays paused")

    let defaults = UserDefaults(suiteName: "Afterthought-Perf-\(UUID().uuidString)")!
    ImportBatch.store(batch, in: defaults)
    check(ImportBatch.load(defaults) == batch, "batch survives relaunch")
    var done = old
    done.state = .ready
    var failed = older
    failed.state = .failed
    batch.settle([old.id: done, older.id: failed])
    check(batch.pending.isEmpty && batch.transcribed == 1 && batch.finished, "settling counts transcribed and drops failed work")
    ImportBatch.store(nil, in: defaults)
    check(ImportBatch.load(defaults) == nil, "finished batch is cleared")
    var downloading = ImportBatch(origin: .plaud, downloading: true)
    downloading.settle([:])
    check(!downloading.finished, "a batch with downloads left isn't finished")
    check(ImportResume.restart(requested: true, canProcess: true, paused: false), "resume after a cancelled worker starts again")
    check(!ImportResume.restart(requested: true, canProcess: true, paused: true), "a pause stays paused")
    check(!ImportResume.restart(requested: false, canProcess: true, paused: false), "a finished pass does not start work by itself")
    check(downloading.statusLine(
      copying: false, canProcess: true, checkingDownload: false, scanning: false,
      stage: "", progress: 0, backgroundLimited: false, detail: nil
    ) == "Starting Plaud import", "an open app starts a stalled Plaud download")
    check(downloading.statusLine(
      copying: false, canProcess: true, checkingDownload: false, scanning: false,
      stage: "", progress: 0, backgroundLimited: false,
      detail: "Plaud needs you to sign in again in Apps."
    ) == "Plaud needs you to sign in again in Apps.", "a stalled download shows the reason")
    check(downloading.statusLine(
      copying: false, canProcess: false, checkingDownload: false, scanning: false,
      stage: "", progress: 0, backgroundLimited: false, detail: nil
    ) == "Import waiting to resume", "a locked phone still waits to resume")
    check(downloading.statusLine(
      copying: false, canProcess: true, checkingDownload: true, scanning: false,
      stage: "", progress: 0, backgroundLimited: false, detail: nil
    ) == "Downloading from Plaud", "an active Plaud check says it is downloading")

    print("LibraryPerformance passed")
  }
}
