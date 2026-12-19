import AVFoundation
import BackgroundTasks
import Network
import SwiftUI

@MainActor @Observable final class Store {
  // Persisted state, reloaded from the vault after every commit.
  // Persisted state. Commits update it in place; a full read happens on launch, after a change
  // from another connection and for recovery. Derived lists are cached until their inputs change.
  var rows = [Entry]() { didSet { derived.rowsChanged(); revision &+= 1 } }
  var memories = [Memory]() { didSet { derived.memoriesChanged() } }
  var conversations = [Conversation]() { didSet { derived.chats = nil } }
  var messages = [Message]()
  var connections = [Connection]()
  var rules = [Rule]()
  var voices = [Voice]() { didSet { derived.people = nil } }
  var topics = [Topic]() { didSet { derived.topicsChanged(); revision &+= 1 } }
  /// The conversations the last Reorganize replaced, until the owner undoes it or leaves.
  var organizeUndo: OrganizeUndo?
  @ObservationIgnored var derived = Derived()
  /// Recording briefs by recording, with the transcript signature they were made from.
  @ObservationIgnored var briefCache = [String: (key: Int, brief: Brief.Result?)]()
  /// Changes with every committed change to entries or conversations. Keys search work.
  var revision = 0

  // Transient state.
  var backup = BackupState()
  var backupWorking = false
  var restoring = false
  var hasDeviceCopy = false
  @ObservationIgnored var backupJob: Task<BackupState, Never>?
  @ObservationIgnored var backupTimer: Task<Void, Never>?
  @ObservationIgnored var restoreJob: Task<Snapshot, Error>?
  var error: String?
  var notice: String?
  var latestReceipt: String?
  /// Transcription, speaker or voice work: one at a time.
  var busy = false
  /// Copying and verifying an import. Independent of transcription.
  var copying = false
  var batch = ImportBatch.load(.standard) {
    didSet { if batch != oldValue { ImportBatch.store(batch, in: .standard) } }
  }
  /// Recordings the owner stopped. They wait in the Library until resumed there.
  var held = Set(UserDefaults.standard.stringArray(forKey: "import.held") ?? []) {
    didSet { UserDefaults.standard.set(Array(held), forKey: "import.held") }
  }
  /// iOS refused continued processing for the current batch.
  var backgroundLimited = false
  var scanning: String?
  /// Progress of the hidden "Reprocess all recordings" run. See Store+Reprocess.swift.
  var reprocessing: (done: Int, total: Int)?
  @ObservationIgnored var reprocessTask: Task<Void, Never>?
  var memoryScanProgress: String?
  var checkingLibraryVoices = false
  var voiceQueue = UserDefaults.standard.stringArray(forKey: "voices.queue") ?? [] {
    didSet { UserDefaults.standard.set(voiceQueue, forKey: "voices.queue") }
  }
  /// Recordings the owner told Memo to ignore. A local preference like `skippedQuestions`:
  /// cleared on erase and restore. See Store+Ignore.swift.
  var ignoredRecordings = Set(UserDefaults.standard.stringArray(forKey: Store.ignoredKey) ?? []) {
    didSet { UserDefaults.standard.set(Array(ignoredRecordings), forKey: Store.ignoredKey) }
  }
  var skippedQuestions = Set(UserDefaults.standard.stringArray(forKey: "memory.skipped") ?? []) {
    didSet { UserDefaults.standard.set(Array(skippedQuestions), forKey: "memory.skipped") }
  }
  var progress = 0.0
  var stage = ""
  var recording = false
  var recordStart: Date?
  var level: Float = 0
  var connected = false
  var running = false
  private var drainPending = false
  var thinking: String?
  /// The reply being written, shown before it is saved.
  var pending: Message?
  var drafts = [String: String]()
  /// A chat another screen asked to open, such as "Ask Memo about Alex". Root consumes it.
  var requestedChat: String?
  var provider = ProviderConfig.current
  var folderStatus: String?
  var folderPaused = UserDefaults.standard.bool(forKey: "folder.paused") {
    didSet { UserDefaults.standard.set(folderPaused, forKey: "folder.paused") }
  }
  var plaudID = UserDefaults.standard.string(forKey: "plaud.connection") {
    didSet { UserDefaults.standard.set(plaudID, forKey: "plaud.connection") }
  }
  var checkingPlaud = false
  var plaudStatus: String?
  var checkingFolder = false
  var folderGeneration = 0
  var canProcess = false
  /// True once the library has been read at least once, so first-run decisions see real data.
  var launched = false
  @ObservationIgnored var inboxObserver: InboxObserver?
  @ObservationIgnored var inboxScoped = false
  @ObservationIgnored var inboxDebounce: Task<Void, Never>?
  @ObservationIgnored var inboxPending = false
  @ObservationIgnored var pendingURLs = [URL]()
  /// A text or JSON file opened from another app, waiting for the owner to review it as a memory import.
  var memoryImportFile: URL?
  @ObservationIgnored var responseTask: Task<Void, Never>?

  @ObservationIgnored var recorder: AVAudioRecorder?
  @ObservationIgnored let monitor = NWPathMonitor()
  @ObservationIgnored var vault: Vault?
  @ObservationIgnored let apple = AppleConnector()
  @ObservationIgnored var clients = [String: MCPClient]()
  @ObservationIgnored var meter: Timer?
  @ObservationIgnored var bgTask: BGContinuedProcessingTask?
  @ObservationIgnored var bgRequested = false
  @ObservationIgnored var workerTask: Task<Void, Never>?
  @ObservationIgnored var workerTick = 0
  /// Increments on every request. The worker restarts after a cancellation when this moved.
  @ObservationIgnored var workerRequest = 0
  /// Survives the import button’s view being rebuilt, which was cancelling the download.
  @ObservationIgnored var plaudJob: Task<Void, Never>?
  @ObservationIgnored var vectors = [String: (input: String, value: [Double])]()
  @ObservationIgnored var startTask: Task<Void, Never>?
  @ObservationIgnored var monitoring = false
  /// `PRAGMA data_version` when memory last matched the store, on the owner's connection.
  @ObservationIgnored var dataVersion: Int?

  var dir: URL { URL.applicationSupportDirectory.appending(path: "Memo") }
  var capture: URL { dir.appending(path: "capture.m4a") }
  var alias: String { UserDefaults.standard.string(forKey: "alias") ?? "Memo" }
  var name: String { UserDefaults.standard.string(forKey: "name") ?? "" }

  // MARK: Lifecycle

  /// Launch, activation, unlock and protected-data return all call this. Overlapping calls merge
  /// into the one in progress. An unchanged library is not read again on return.
  func start() {
    guard !restoring, UIApplication.shared.isProtectedDataAvailable else { return }
    canProcess = true
    BackgroundImport.store = self
    guard startTask == nil else {
      Task { await resumeInterrupted() }
      return
    }
    do {
      if vault == nil {
        // Native backups contain a sealed recovery file and may bring back
        // preferences. Never resume off-device processing or old grants from them.
        if !FileManager.default.fileExists(atPath: dir.appending(path: "memo.sqlite").path) {
          voiceQueue = []
          skippedQuestions = []
          ignoredRecordings = []
          batch = nil
          held = []
          resetPlaud()
          clearFolder()
          provider = ProviderConfig()
          ProviderConfig.current = provider
          for k in ProviderKind.allCases { UserDefaults.standard.removeObject(forKey: "profile." + k.rawValue) }
          UserDefaults.standard.set(false, forKey: "voices.enabled")
          UserDefaults.standard.removeObject(forKey: Store.wearerHintsKey)
          try? Access.clear()
          Secrets.removeAll()
        }
        vault = try Vault(dir)
        dataVersion = nil
        loadBackupState()
        for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
          where file.pathExtension == "partial" { try? FileManager.default.removeItem(at: file) }
        if !monitoring {
          monitoring = true
          monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
              self?.connected = online
              guard let self, online else { return }
              await self.drain()
              if self.batch?.downloading == true { await self.syncPlaud(resume: true) }
            }
          }
          monitor.start(queue: DispatchQueue(label: "Connectivity"))
        }
        try ensureBuiltins()
      }
    } catch {
      canProcess = false
      self.error = (error as? BackupError)?.rawValue ?? Issue.storage.rawValue
      return
    }
    startTask = Task { await open() }
  }

  private func open() async {
    defer { startTask = nil }
    let interval = Perf.begin(launched ? "Return" : "Launch")
    do {
      try await refresh()
    } catch {
      Perf.end(interval)
      canProcess = false
      self.error = (error as? BackupError)?.rawValue ?? Issue.storage.rawValue
      return
    }
    Perf.end(interval)
    guard canProcess, vault != nil else { return }
    launched = true
    #if DEBUG && targetEnvironment(simulator)
    if ProcessInfo.processInfo.environment["AFTERTHOUGHT_FIXTURE_INBOX"] == "1", folderName == nil {
      let inbox = URL.documentsDirectory.appending(path: "Synthetic Inbox", directoryHint: .isDirectory)
      try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
      setFolder(inbox)
    }
    if let path = ProcessInfo.processInfo.environment["AFTERTHOUGHT_FIXTURE_LIBRARY"], recordings.isEmpty,
       let library = try? SyntheticLibrary(contentsOf: URL(fileURLWithPath: path)) {
      commit(library.entries)
      for t in library.topics { put(t) }
      for m in library.memories { put(m) }
      for c in library.conversations { put(c) }
      for m in library.messages { put(m) }
      if (UserDefaults.standard.string(forKey: "name") ?? "").isEmpty {
        UserDefaults.standard.set(library.owner, forKey: "name")
      }
    }
    #endif
    scheduleBackup(onOpen: true)
    // Let the first usable frame and the first tap through before optional work starts.
    await Task.yield()
    Task { await backfillMemories() }
    #if DEBUG
    Task { await speakerReportIfRequested() }
    #endif
    Task {
      await drain()
      await processShared()
      await syncFolder()
      await resumeInterrupted()
      await syncPlaud()
      await resumeVoiceChecks()
    }
  }

  /// Reads the library only when another connection changed it (a Shortcut, a restore) or it
  /// hasn't been read yet. Decoding runs off the main actor on its own read connection.
  func refresh() async throws {
    guard let vault else { throw Issue.storage }
    let version = try vault.dataVersion()
    if launched, dataVersion == version {
      Perf.skippedReload()
      return
    }
    let dir = dir
    let writes = vault.localChanges
    let snapshot = try await Task.detached(priority: .userInitiated) {
      try Vault(reading: dir).snapshot()
    }.value
    guard self.vault === vault else { return }
    // A local write landed while reading. The snapshot may predate it, so read again here.
    guard writes == vault.localChanges else { return try reload() }
    apply(snapshot)
    dataVersion = version
    Perf.reloaded(rows.count)
    scheduleBackup()
  }

  /// Full synchronous read. Used for recovery after a failed or conflicting write and after
  /// a restore; ordinary commits update memory in place.
  func reload() throws {
    guard let vault else { throw Issue.storage }
    let version = try vault.dataVersion()
    apply(try vault.snapshot())
    dataVersion = version
    Perf.reloaded(rows.count)
    scheduleBackup()
  }

  private func apply(_ s: LibrarySnapshot) {
    if rows != s.rows { rows = s.rows }
    if memories != s.memories { memories = s.memories }
    if conversations != s.conversations { conversations = s.conversations }
    if messages != s.messages { messages = s.messages }
    if connections != s.connections { connections = s.connections }
    if rules != s.rules { rules = s.rules }
    if voices != s.voices { voices = s.voices }
    if topics != s.topics { topics = s.topics }
  }

  /// Calendar and Reminders is always present so Memo can use it once access is granted.
  private func ensureBuiltins() throws {
    guard let vault else { return }
    let existing = try vault.all(Connection.self)
    if var old = existing.first(where: { $0.kind == .apple }) {
      // Earlier builds called it "Calendar and Reminders". Keep permissions, refresh the text.
      if old.name == "Calendar and Reminders" { old.name = "Apple Calendar and Reminders" }
      for i in old.tools.indices {
        if let t = AppleConnector.tools.first(where: { $0.name == old.tools[i].name }) { old.tools[i].summary = t.summary }
      }
      if old != existing.first(where: { $0.kind == .apple }) { try vault.put(old) }
    } else {
      try vault.put(
        Connection(
          id: "apple", kind: .apple, name: "Apple Calendar and Reminders", catalog: "apple",
          tools: AppleConnector.tools, enabled: apple.calendarAccess || apple.reminderAccess))
    }
    if let access = Access.read(), !existing.contains(where: { $0.kind == .ticktick }) {
      try vault.put(
        Connection(
          id: "ticktick", kind: .ticktick, name: "TickTick", endpoint: access.project.name,
          catalog: "ticktick", auth: .token, tools: TickTickTools.all))
    }
  }

  @discardableResult func commit(_ changes: [Entry], remove: [Entry] = []) -> Bool {
    do {
      guard let vault else { throw Issue.storage }
      try vault.transaction {
        for e in changes { try vault.save(e) }
        for e in remove { try vault.save(e, delete: true) }
      }
      merge(saved: changes, removed: remove)
      scheduleBackup()
      if let verified = changes.first(where: { $0.state == .verified && ($0.kind == .task || $0.kind == .action) }) {
        latestReceipt = verified.id
      }
      return true
    } catch {
      self.error = error.localizedDescription
      try? reload()
      return false
    }
  }

  /// Applies a committed transaction to memory: saved rows take their next revision, new rows go
  /// first as in a fresh read (newest rowid first), removed rows leave. No library read.
  func merge(saved: [Entry], removed: [Entry] = []) {
    var next = rows
    if !removed.isEmpty {
      let gone = Set(removed.map(\.id))
      next.removeAll { gone.contains($0.id) }
    }
    var position = removed.isEmpty ? entryIndex : [:]
    if !removed.isEmpty { for (i, e) in next.enumerated() { position[e.id] = i } }
    var added = [Entry]()
    for e in saved {
      var copy = e
      copy.revision += 1
      if let i = position[e.id], i < next.count, next[i].id == e.id { next[i] = copy } else { added.append(copy) }
    }
    rows = added.reversed() + next
  }

  /// A row this connection just wrote outside `commit`, such as an outbox claim.
  func adopt(_ e: Entry) {
    if let i = entryIndex[e.id], i < rows.count, rows[i].id == e.id { rows[i] = e } else { rows.insert(e, at: 0) }
  }

  @discardableResult func put<T: Record>(_ r: T) -> Bool {
    do {
      guard let vault else { throw Issue.storage }
      try vault.put(r)
      // Updating one message or memory must not decode every transcript again.
      switch r {
      case let m as Message:
        messages.removeAll { $0.id == m.id }
        if let index = messages.firstIndex(where: { $0.created > m.created }) { messages.insert(m, at: index) }
        else { messages.append(m) }
      case let c as Conversation:
        conversations.removeAll { $0.id == c.id }
        conversations.insert(c, at: 0)
      case let m as Memory:
        memories.removeAll { $0.id == m.id }
        memories.insert(m, at: 0)
      case let t as Topic:
        topics.removeAll { $0.id == t.id }
        topics.append(t)
        topics.sort { ($0.recording, $0.start) < ($1.recording, $1.start) }
      default: try reload()
      }
      scheduleBackup()
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }

  func remove<T: Record>(_ type: T.Type, _ id: String) {
    do {
      if type.table == Memory.table {
        cancelReply()
        vectors = [:]
        try vault?.transaction {
          try vault?.remove(type, id: id)
          try redactReplies(citing: [id])
        }
      } else { try vault?.remove(type, id: id) }
      try reload()
    } catch { self.error = error.localizedDescription }
  }

  func deleteConversation(_ id: String) {
    if pending?.conversation == id { cancelReply() }
    do {
      guard let vault else { throw Issue.storage }
      let removed = thread(id)
      try vault.transaction {
        try redactReplies(citing: Set(removed.map(\.id)))
        for message in removed { try vault.remove(Message.self, id: message.id) }
        try vault.remove(Conversation.self, id: id)
      }
      try reload()
      scheduleBackup()
    } catch { self.error = Issue.storage.rawValue }
  }

  func redactReplies(citing ids: Set<String>) throws {
    for var message in messages where message.role == .assistant {
      guard message.citations.contains(where: { ids.contains($0.id) }) || !ids.isDisjoint(with: message.used)
        || !ids.isDisjoint(with: message.contextIDs ?? []) else { continue }
      message.contextIDs = nil
      message.provider = nil
      message.text = "The source for this answer was deleted."
      message.citations = []
      message.used = []
      try vault?.put(message)
    }
  }

  func file(_ e: Entry) -> URL? {
    guard e.kind == .recording, let name = e.evidence else { return nil }
    return dir.appending(path: name)
  }

  /// Deletes a recording or note with everything derived from it: spans, bookmarks, drafts,
  /// memories that cite only it. Remote effects that already happened stay where they are.
  func delete(_ e: Entry) {
    let group = rows.filter { $0.id == e.id || $0.source == e.id }
    guard scanning != e.id else { error = "Wait for processing to finish before deleting this recording."; return }
    guard !group.contains(where: \.inFlight) else {
      error = "Wait for pending deliveries from this recording to finish."
      return
    }
    guard let vault, entry(e.id) == e else { error = Issue.stale.rawValue; return }
    let audio = file(e)
    cancelReply()
    vectors = [:]
    var ids = Set(group.map(\.id))
    do {
      try vault.transaction {
        for m in memories where m.sources.contains(where: { ids.contains($0.entry ?? "") }) {
          var copy = m
          copy.sources.removeAll { ids.contains($0.entry ?? "") }
          if copy.sources.isEmpty {
            ids.insert(m.id)
            try vault.remove(Memory.self, id: m.id)
          } else {
            try vault.put(copy)
          }
        }
        for t in topics where t.recording == e.id { try vault.remove(Topic.self, id: t.id) }
        try redactReplies(citing: ids)
        for row in group { try vault.save(row, delete: true) }
      }
      // A failed transaction must never destroy the only playable source.
      if let audio, FileManager.default.fileExists(atPath: audio.path) {
        do { try FileManager.default.removeItem(at: audio) }
        catch { self.error = "Library entry removed. Couldn’t remove its audio from this iPhone." }
      }
      try reload()
    } catch { self.error = error.localizedDescription }
  }

  // MARK: Capture

  func record() async {
    if recording {
      recorder?.stop()
      recorder = nil
      meter?.invalidate()
      recording = false
      let began = recordStart
      recordStart = nil
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      await ingest(capture, origin: "Recorded here", captured: began, batched: true)
      return
    }
    if FileManager.default.fileExists(atPath: capture.path) {
      await ingest(capture, origin: "Recorded here", captured: nil, batched: true)
      return
    }
    guard await AVAudioApplication.requestRecordPermission() else {
      error = "Allow microphone access in Settings to record."
      return
    }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
      try session.setActive(true)
      let r = try AVAudioRecorder(
        url: capture,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 32000, AVNumberOfChannelsKey: 1,
          AVEncoderBitRateKey: 48000,
        ])
      r.isMeteringEnabled = true
      guard r.record() else { throw Issue.audio }
      recorder = r
      recordStart = Date()
      recording = true
      meter = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
        Task { @MainActor in
          guard let self, let r = self.recorder else { return }
          r.updateMeters()
          self.level = max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 50))
        }
      }
    } catch { self.error = error.localizedDescription }
  }

  enum ImportOutcome { case stored, duplicate, deferred }

  func processShared() async {
    guard canProcess, !restoring, !copying, !recording, vault != nil else { return }
    while canProcess, !copying, !recording, !pendingURLs.isEmpty {
      let url = pendingURLs.removeFirst()
      await ingest(url, origin: "Shared", batched: true)
    }
  }

  func workFinished() {
    if !voiceQueue.isEmpty { Task { await resumeVoiceChecks() } }
    if !pendingURLs.isEmpty { Task { await processShared() } }
    if inboxPending && !checkingFolder { requestFolderCheck() }
    // The worker continues by itself; this restarts it after other exclusive work.
    if workerTask == nil { requestProcessing() }
  }

  /// Saves a verified protected copy and returns. Transcription runs afterwards in the worker,
  /// so the next download never waits for speech, speakers or summaries.
  /// - Parameters:
  ///   - generation: the folder watcher's generation for folder imports. Plaud imports pass nil,
  ///     so pausing the folder never invalidates a Plaud copy.
  ///   - importKey: the source fingerprint, saved in the same transaction as the recording.
  ///   - batched: the owner started this import; it joins their batch.
  @discardableResult
  func ingest(_ url: URL, origin: String = "Imported", captured: Date? = nil,
              inbox: InboxFile? = nil, generation: Int? = nil, matching: String? = nil, plaudSource: Connection? = nil,
              importKey: String? = nil, batched: Bool = false) async -> ImportOutcome {
    guard !restoring, !copying, !recording, canProcess else {
      if inbox == nil { pendingURLs.append(url); notice = "Waiting for the current recording to finish." }
      return .deferred
    }
    copying = true
    defer { copying = false; workFinished() }
    do {
      var e = try await Audio.ingest(url, dir: dir, origin: origin)
      var keep = false
      defer { if !keep, let u = file(e) { try? FileManager.default.removeItem(at: u) } }
      if let inbox {
        guard generation == nil || generation == folderGeneration, (try? InboxFile.inspect(url).key) == inbox.key else { return .deferred }
      }
      if let matching, entry(matching)?.digest != e.digest { throw Issue.audio }
      guard canProcess else { return .deferred }
      if let plaudSource, plaudID != plaudSource.id || plaudConnection != plaudSource { return .deferred }
      if let captured { e.captured = captured }
      e.importKey = importKey
      let name = url.deletingPathExtension().lastPathComponent
      e.text = plaudSource != nil || url == capture || name.range(of: #"^NotePin-[a-f0-9]{32}$"#, options: .regularExpression) != nil
        ? "Recording" : Store.title(for: name, captured: e.captured)
      if var existing = rows.first(where: { $0.kind == .recording && $0.digest == e.digest }) {
        if inbox == nil && file(existing).map({ FileManager.default.fileExists(atPath: $0.path) }) != true {
          existing.evidence = e.evidence
          existing.copyMatched = nil
          guard commit([existing]) else { return .deferred }
          keep = true
          if url == capture { try? FileManager.default.removeItem(at: url) }
          notice = "Playback restored. The original transcript and requests are unchanged."
          return .stored
        }
        if url == capture { try? FileManager.default.removeItem(at: url) }
        if inbox == nil { notice = Issue.duplicate.rawValue }
        return .duplicate
      }
      if batched && batch == nil { beginBatch(.files) }
      guard commit([e]) else { return .deferred }
      keep = true
      if url == capture { try? FileManager.default.removeItem(at: url) }
      if batched || batch?.downloading == true, var b = batch {
        b.add(e.id)
        batch = b
      }
      Perf.event("Recording saved")
      requestProcessing()
      return .stored
    } catch {
      if inbox == nil { self.error = Issue.audio.rawValue }
      return .deferred
    }
  }

  /// Placeholder titles that a model or the owner may replace.
  static func isGeneric(_ title: String) -> Bool {
    title.hasPrefix("Recording") || title.count < 4
      || title.range(of: #"^(Morning|Afternoon|Evening|Night) recording$"#, options: .regularExpression) != nil
  }

  static func title(for name: String, captured: Date?) -> String {
    // Drop recorder prefixes and the date and time already shown as metadata,
    // for example "Plaud 2026-12-12 09-30 Launch sync" becomes "Launch sync".
    let cleaned = name.replacingOccurrences(of: "_", with: " ")
      .replacingOccurrences(of: #"^(?i)(plaud|notepin|rec|recording|audio)\b[\s-]*"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"\b\d{4}[-.]?\d{2}[-.]?\d{2}([ T-]?\d{1,2}[-.:h]?\d{2}([-.:]?\d{2})?)?\b"#, with: "", options: .regularExpression)
      .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-·")))
    if let captured, cleaned.isEmpty {
      // The date is already shown beside every recording; the part of day tells them apart.
      let hour = Calendar.current.component(.hour, from: captured)
      let part = (5..<12).contains(hour) ? "Morning" : (12..<17).contains(hour) ? "Afternoon" : (17..<22).contains(hour) ? "Evening" : "Night"
      return part + " recording"
    }
    return cleaned.isEmpty ? "Recording" : cleaned
  }

  /// Transcribes in five-minute restart units. Each unit commits its spans and the new offset in
  /// one transaction, so a crash resumes from the last finished unit.
  func scan(_ initial: Entry) async {
    guard canProcess, !busy, initial.state == .processing || initial.state == .failed, entry(initial.id) == initial, let url = file(initial) else { return }
    busy = true
    scanning = initial.id
    stage = "Transcribing"
    progress = initial.duration.map { initial.offset / max($0, 1) } ?? 0
    defer {
      busy = false
      scanning = nil
      stage = ""
      workFinished()
    }
    var item = initial
    var engine = item.speechEngine.flatMap(RecordingSpeech.init(rawValue:))
      ?? (item.offset > 0 ? .apple : RecordingSpeech.preferred)
    let recognizer = RecordingRecognizer()
    do {
      while item.finished == nil {
        let result: ([Entry], Double, Bool)
        do {
          result = try await recognizer.scan(url, start: item.offset, engine: engine, vocabulary: vocabulary)
        } catch {
          guard engine != .apple, canProcess, !Task.isCancelled, !(error is CancellationError),
                !batchHolds(item.id) else { throw error }
          notice = "Parakeet couldn’t finish this recording. Continuing with Apple Speech."
          engine = .apple
          result = try await recognizer.scan(url, start: item.offset, engine: engine, vocabulary: vocabulary)
        }
        let (parts, next, done) = result
        // Paused, locked or out of background time: discard this unit, keep the last checkpoint.
        guard canProcess, !Task.isCancelled, !batchHolds(item.id), entry(item.id) != nil else { return }
        var fresh = parts
        for i in fresh.indices {
          fresh[i].source = item.id
          fresh[i].speechEngine = engine.rawValue
        }
        item.speechEngine = engine.rawValue
        item.offset = next
        item.state = .processing
        if done { item.finished = Date() }
        progress = item.duration.map { next / max($0, 1) } ?? 0
        guard commit([item] + fresh), let saved = entry(item.id) else { return }
        reportBackgroundProgress()
        item = saved
        if done { break }
      }
      await recognizer.reset()
      await afterTranscript(item)
    } catch {
      // An interruption is not a failure: the recording resumes from its checkpoint.
      guard canProcess, !Task.isCancelled, !(error is CancellationError) else { return }
      item.state = .failed
      commit([item])
      self.error = (error as? Issue)?.rawValue ?? "Transcription paused. Check speech availability and storage, then resume in Library."
    }
  }

  /// A read-only transcription sample from an existing recording. Never indexes, dispatches or enriches.
  func previewTranscript(_ recordingID: String, start: Double, engine: RecordingSpeech) async throws -> [Entry] {
    guard canProcess, !restoring, !busy, !recording,
          let item = entry(recordingID), item.state == .ready, let url = file(item),
          engine.installed else { throw Issue.unavailable }
    busy = true
    defer {
      busy = false
      workFinished()
    }
    let (lines, _, _) = try await RecordingRecognizer().scan(
      url, start: start, engine: engine, vocabulary: vocabulary, preview: true)
    try Task.checkCancellation()
    guard canProcess, !restoring, entry(recordingID) == item else { throw Issue.unavailable }
    return lines
  }

  /// Resumes saved work: a batch the owner started at any age, other recordings within a day.
  func resumeInterrupted() async {
    settleBatch()
    if batch != nil && !batchPaused { beginBackground() }
    requestProcessing()
  }

  /// True when the owner paused the batch this recording belongs to, or stopped it.
  func batchHolds(_ id: String) -> Bool {
    held.contains(id) || (batchPaused && batch?.pending.contains(id) == true)
  }

  /// Speaker labels, request candidates, rules, memories and an optional summary.
  func afterTranscript(_ recording: Entry) async {
    if UserDefaults.standard.bool(forKey: "voices.enabled"), let url = file(recording) {
      stage = "Identifying speakers"
      await label(recording, url: url)
    }
    guard canProcess else { return }
    stage = "Finding requests"
    let spans = spans(of: recording)
    var found = Review.suggestions(spans, prior: [], source: recording.id, alias: alias)
    if recording.origin != "Plaud history",
       spans.allSatisfy({ $0.speechEngine == nil || $0.speechEngine == RecordingSpeech.apple.rawValue }) {
      found = found.map { applyRules(to: $0, recording: recording, spans: spans) }.flatMap { $0 }
    }
    guard var complete = entry(recording.id) else { return }
    complete.state = .ready
    guard commit([complete] + found) else { return }
    stage = "Remembering"
    if let fresh = entry(recording.id), MemoryScan.pending(fresh) {
      saveMemoryScan(fresh, candidates: MemoryScan.candidates(fresh, spans: spans, alias: alias, ownerName: ownerName))
    } else {
      extractMemories(recording, spans: spans)
    }
    stage = "Organizing conversations"
    await organize(recording)
    await enrich(recording)
  }

  func label(_ recording: Entry, url: URL, library: Bool = false) async {
    let profiles = voices
    let ordered = spans(of: recording)
    if library && ordered.contains(where: { $0.speaker != nil }) { return }
    do {
      let turns = try await VoiceEngine.shared.diarize(url, voices: voices, duration: recording.duration ?? 0)
      guard canProcess, UserDefaults.standard.bool(forKey: "voices.enabled"), !turns.isEmpty else { return }
      guard !restoring, !Task.isCancelled, profiles == voices, entry(recording.id) != nil,
            spans(of: recording) == ordered else { return }
      var updated = [Entry]()
      for (i, s) in ordered.enumerated() {
        let next = i + 1 < ordered.count ? ordered[i + 1].offset : (recording.duration ?? s.offset + 8)
        let end = min(s.until ?? next, next)
        var totals = [String: Double]()
        for t in turns where t.end > s.offset && t.start < end {
          totals[t.label, default: 0] += min(t.end, end) - max(t.start, s.offset)
        }
        if let best = SpeakerOverlap.dominant(totals, duration: end - s.offset), best != s.speaker {
          var copy = s
          copy.speaker = best
          updated.append(copy)
        }
      }
      guard commit(updated) else { return }
      // Remember who sounded closest to the recorder, so the recording can ask whether it was the
      // owner. A suggestion only: nothing is relabelled until the owner answers.
      if let near = turns.first(where: \.closest)?.label, Segmenter.isAnonymous(near),
         !turns.contains(where: \.owner) {
        wearerHints[recording.id] = near
      }
      if library {
        await checkOwner(in: recording, library: true)
        refreshPeople(in: recording.id)
      } else {
        await checkOwner(in: recording, automatic: true)
      }
    } catch {
      notice = "Speaker labels were skipped: " + error.localizedDescription
    }
  }

  var ownerName: String? { voices.first(where: \.isOwner)?.name }

  static let wearerHintsKey = "voices.wearerHints"
  /// By recording, the unnamed speaker who sounded closest to the recorder. A local preference,
  /// cleared on erase and restore. It only chooses which speaker to ask the owner about.
  var wearerHints: [String: String] {
    get { UserDefaults.standard.dictionary(forKey: Store.wearerHintsKey) as? [String: String] ?? [:] }
    set { UserDefaults.standard.set(newValue, forKey: Store.wearerHintsKey) }
  }

  /// The speaker to ask about in a recording, if it still has no owner lines.
  func wearerHint(in recording: Entry) -> String? {
    guard let hint = wearerHints[recording.id] else { return nil }
    let lines = spans(of: recording)
    guard !lines.contains(where: { isOwner($0.speaker) }), lines.contains(where: { $0.speaker == hint }) else { return nil }
    return hint
  }

  /// "Yes, that's me": names the speaker as the owner in this recording and learns the owner's
  /// voice from those lines, as recorded by the NotePin.
  func confirmWearer(_ speaker: String, in recording: Entry) async {
    let ranges = Segmenter.lines(spans(of: recording)).filter { $0.speaker == speaker }.map { ($0.start, $0.end) }
    wearerHints[recording.id] = nil
    identify(speaker, as: Store.ownerLabel, in: recording.id)
    guard let fresh = entry(recording.id) else { return }
    _ = await rememberVoice(of: Store.ownerLabel, in: fresh, ranges: ranges)
    queueVoiceChecks()
  }

  /// Turns a detected request into either an automatic action, a preview or a review row.
  private func applyRules(to suggestion: Entry, recording: Entry, spans: [Entry]) -> [Entry] {
    guard suggestion.kind == .task else { return [suggestion] }
    let source: RuleSource = recording.origin == "Recorded here" ? .recordedHere : .imported
    for rule in rules where rule.enabled && rule.sources.contains(source) {
      let quote = suggestion.evidence ?? ""
      guard let start = quote.range(of: rule.phrase, options: .caseInsensitive) else { continue }
      let sentence = String(quote[start.lowerBound...]).split(whereSeparator: { ".!?".contains($0) }).first.map(String.init) ?? ""
      guard let intent = Parse.intent(sentence, phrase: rule.phrase), intent.target == rule.target else { continue }
      let near = spans.filter { abs($0.offset - suggestion.offset) < 6 }
      let owner = ownerName
      let candidate = Candidate(
        intent: intent, source: source,
        spokenAt: recording.captured.map { $0.addingTimeInterval(suggestion.offset) },
        ownerVoice: owner != nil && suggestion.speaker == owner,
        otherSpeakers: Set(near.compactMap(\.speaker)).count > 1, transcriptComplete: true)
      let decision = RulePolicy.evaluate(
        candidate, rule: rule, todayRuns: runsToday(rule), destinationReady: ready(rule.target))
      var e = action(for: intent, rule: rule)
      e.source = recording.id
      e.offset = suggestion.offset
      e.evidence = suggestion.evidence
      e.anchor = suggestion.anchor
      e.speaker = suggestion.speaker
      switch decision {
      case .automatic:
        e.state = .queued
        e.automatic = true
      case .preview(let r):
        e.state = .shadow
        e.reason = r
      case .review(let r):
        e.state = .review
        e.reason = r
      }
      return [e]
    }
    return [defaultDestination(suggestion)]
  }

  /// A request no rule claimed goes to TickTick only when it's connected; otherwise to Reminders,
  /// which every iPhone has. Either way it waits for approval.
  private func defaultDestination(_ s: Entry) -> Entry {
    guard s.kind == .task, Access.read() == nil else { return s }
    var e = s
    e.kind = .action
    e.project = nil
    e.connector = "apple"
    e.tool = "create_reminder"
    var args: [String: Any] = ["title": s.text]
    if let due = s.due { args["due"] = ISO8601DateFormatter().string(from: due) }
    e.arguments = Store.json(args)
    return e
  }

  func runsToday(_ rule: Rule) -> Int {
    rows.filter { $0.rule == rule.id && $0.automatic == true && Calendar.current.isDateInToday($0.created) }.count
  }

  private func permitted(_ kind: Connection.Kind, tool: String) -> Bool {
    connections.contains { connection in
      connection.kind == kind && connection.enabled && connection.tools.contains {
        $0.name == tool && !$0.changed && $0.permission != .off
      }
    }
  }

  func ready(_ target: Rule.Target) -> Bool {
    switch target {
    case .reminders: apple.reminderAccess && permitted(.apple, tool: "create_reminder")
    case .ticktick: Access.read() != nil && permitted(.ticktick, tool: "create_task")
    case .note: true
    }
  }

  /// The outbox row a rule produces. Only validated fields travel; nothing from the transcript
  /// beyond the title reaches the destination.
  func action(for intent: Intent, rule: Rule?) -> Entry {
    var e: Entry
    switch intent.target {
    case .ticktick:
      e = Entry(kind: .task, text: intent.title, project: Access.read()?.project.id, state: .review)
      e.connector = "ticktick"
    case .reminders:
      e = Entry(kind: .action, text: intent.title, state: .review)
      e.connector = "apple"
      e.tool = "create_reminder"
      e.arguments = Store.json(["title": intent.title])
    case .note:
      e = Entry(kind: .action, text: intent.title, state: .review)
      e.connector = "note"
      e.tool = "save_note"
      e.arguments = Store.json(["text": intent.title])
    }
    e.rule = rule?.id
    return e
  }

  static func json(_ o: [String: Any]) -> String {
    (try? JSONSerialization.data(withJSONObject: o, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
  }

  // MARK: Outbox

  func approve(_ e: Entry) {
    guard canProcess, !restoring, e.archivedState == nil, e.state == .review, entry(e.id)?.revision == e.revision,
      e.hasMeaningfulTitle else { return }
    var copy = e
    if e.isServerAction {
      guard connected else { error = "Connect to the internet before approving this app request."; return }
      copy.checked = Date()
    }
    copy.state = .queued
    copy.zone = TimeZone.current.identifier
    if copy.kind == .task {
      guard let access = Access.read() else { error = "Connect TickTick first."; return }
      copy.project = access.project.id
    }
    // Approving an Apple action is consent to use Calendar or Reminders, so ask for access and
    // mark the connection on before the outbox runs it.
    let needsApple = copy.connector == "apple"
      && (!(copy.tool == "create_event" || copy.tool == "calendar_events" ? apple.calendarAccess : apple.reminderAccess)
        || connections.first(where: { $0.kind == .apple })?.enabled != true)
    if commit([copy]) {
      Task {
        if needsApple { await enableApple(for: copy.tool) }
        await drain()
      }
    }
  }

  func decline(_ e: Entry) {
    var copy = e
    copy.state = .declined
    commit([copy])
  }

  /// Claims each queued row before dispatch. Ambiguous outcomes stay in Needs verification and
  /// are never re-sent automatically. Only a readback marks a row Verified.
  func drain() async {
    guard !restoring, canProcess else { return }
    if running { drainPending = true; return }
    running = true
    defer {
      running = false
      if drainPending { drainPending = false; Task { await drain() } }
    }
    for row in rows.reversed() where row.inFlight {
      guard canProcess else { return }
      guard let vault, let current = entry(row.id), current.archivedState == nil, current.inFlight else { continue }
      var item = current
      if item.state == .queued, item.automatic == true {
        guard item.source == nil, item.created.timeIntervalSinceNow >= -1800,
          let rule = rules.first(where: { $0.id == item.rule }), rule.enabled,
          rule.mode == .automatic, rule.sources.contains(.chat), ready(rule.target),
          rule.target.rawValue == (item.connector == "apple" ? "reminders" : item.connector),
          runsToday(rule) <= min(5, rule.dailyCap) else {
            item.state = .review
            item.automatic = false
            item.reason = "Automatic permission changed or expired"
            commit([item])
            continue
        }
      }
      do {
        switch (item.kind, item.connector) {
        case (.task, _):
          guard connected else { continue }
          guard let access = Access.read(), item.project == access.project.id,
            item.state == .checking || connections.contains(where: { $0.kind == .ticktick && $0.enabled && $0.tools.contains { $0.name == "create_task" && $0.permission != .off && !$0.changed } })
          else {
            if item.state == .queued { item.state = .blocked; item.result = "Reconnect the approved TickTick list and review access."; commit([item]) }
            continue
          }
          if item.state == .queued {
            if let due = item.due, due <= Date() {
              item.state = .review
              item.reason = "The deadline has passed"
              commit([item])
              continue
            }
            if item.automatic == true && item.created.timeIntervalSinceNow < -1800 {
              item.state = .review
              item.automatic = false
              item.reason = "Waited too long to send automatically"
              commit([item])
              continue
            }
            item = try vault.claim(item)
            adopt(item)
          }
          let r = try await TickTick(access.token).perform(item, create: current.state == .queued)
          item.state = .verified
          item.remote = r.id
          item.checked = Date()
          commit([item])
        case (.action, "apple"):
          if item.state == .checking {
            // Reconcile: look for what an earlier attempt may have written.
            if let id = await apple.find(item) {
              item.state = .verified
              item.remote = id
              item.result = nil
              item.checked = Date()
              commit([item])
            }
            continue
          }
          guard item.state == .queued else { continue }
          guard connections.contains(where: { $0.kind == .apple && $0.enabled && $0.tools.contains { $0.name == item.tool && $0.permission != .off && !$0.changed } }) else {
            item.state = .blocked
            item.result = "Memo isn’t allowed to do this in Apps. Turn it on in Apps, then review again."
            commit([item])
            continue
          }
          if item.isAppleRead {
            let call = ToolCall(id: item.id, name: item.tool ?? "", arguments: item.arguments ?? "{}")
            item.result = try await apple.read(call.name, call)
            item.checked = Date()
            item.state = .submitted
            commit([item])
            continue
          }
          item = try vault.claim(item)
          adopt(item)
          do {
            let id = try await apple.write(item)
            item.state = .verified
            item.remote = id
            item.result = nil
            item.checked = Date()
          } catch is AppleConnector.Unverified {
            item.state = .checking
            item.result = AppleConnector.Unverified().errorDescription
          } catch {
            item.state = .blocked
            let calendar = item.tool == "create_event"
            if !(calendar ? apple.calendarAccess : apple.reminderAccess) {
              item.result = Store.accessDenied(calendar: calendar)
            } else {
              item.result = error.localizedDescription
            }
          }
          commit([item])
        case (.action, "note"):
          guard item.state == .queued else { continue }
          var note = Entry(kind: .note, text: item.text)
          note.origin = "Memo"
          item.state = .verified
          item.remote = note.id
          item.checked = Date()
          commit([note, item])
        case (.action, "memory"), (.action, "rules"):
          guard item.state == .queued else { continue }
          do {
            try vault.transaction {
              try applyLocal(&item, in: vault)
              try vault.save(item)
            }
            try reload()
          } catch {
            item.state = .blocked
            item.checked = nil
            item.result = "The original changed or couldn’t be saved. Review it again."
            commit([item])
          }
        case (.action, let c?):
          // Generic connectors: one attempt. A lost reply leaves the row in Needs verification.
          guard item.state == .queued, connected else { continue }
          guard let conn = connections.first(where: { $0.id == c && $0.enabled && $0.useInChat }),
            let tool = conn.tools.first(where: { $0.name == item.tool && !$0.changed && $0.permission != .off }),
            tool.digest == item.digest, let approved = item.checked, (-300...0).contains(approved.timeIntervalSinceNow)
          else {
            item.state = .blocked
            item.result = "Access, tool definition or approval changed. Make a fresh request."
            commit([item])
            continue
          }
          let remoteTools = try await client(conn).tools()
          guard connections.contains(conn), canProcess, entry(item.id) == item, (-300...0).contains(approved.timeIntervalSinceNow),
            remoteTools.filter({ $0.name == tool.name }).map(\.digest) == [tool.digest] else {
            item.state = .blocked
            item.result = "Tool changed. Refresh it in Apps and make a new request."
            commit([item])
            continue
          }
          item = try vault.claim(item)
          adopt(item)
          do {
            let out = try await client(conn).call(item.tool ?? "", arguments: item.arguments ?? "{}")
            item.state = out.isError ? .checking : .submitted
            let sanitized = out.text.replacingOccurrences(of: #"https?://[^\s"<>]+"#, with: "[link omitted]", options: .regularExpression)
            item.result = String(sanitized.prefix(2000))
            item.checked = Date()
          } catch let e as MCPError {
            if case .http(let code) = e, [400, 401, 403, 404, 405, 422].contains(code) {
              item.state = .blocked
              item.result = e.localizedDescription
            } else if case .unauthorized = e {
              item.state = .blocked
              item.result = "Sign in to \(conn.name) again."
            } else {
              item.result = "No reply. It may or may not have happened. Check \(conn.name) before trying again."
            }
          } catch {
            item.result = "No reply. It may or may not have happened. Check \(conn.name) before trying again."
          }
          commit([item])
        default: continue
        }
      } catch {
        try? reload()
        if var fresh = entry(row.id), fresh.state == .queued, fresh.connector != "apple", fresh.kind == .action {
          fresh.state = .blocked
          fresh.result = "Couldn’t validate access. Refresh the app connection."
          commit([fresh])
        }
      }
    }
  }

  /// An ambiguous dispatch never transitions back to queued.
  /// The blocked-action text when iOS access was refused. The action card offers Open Settings.
  static func accessDenied(calendar: Bool) -> String {
    "Afterthought can’t add \(calendar ? "events" : "reminders"). Allow access in Settings, then review again."
  }

  func retry(_ e: Entry) {
    guard e.state == .blocked, entry(e.id) == e else { return }
    var copy = e
    copy.state = .review
    copy.result = nil
    copy.automatic = false
    commit([copy])
  }

  func markHandled(_ e: Entry) {
    var copy = e
    copy.state = .closed
    commit([copy])
  }

  private func applyLocal(_ item: inout Entry, in vault: Vault) throws {
    let call = ToolCall(id: item.id, name: item.tool ?? "", arguments: item.arguments ?? "{}")
    switch (item.connector, item.tool) {
    case ("memory", "update"), ("memory", "forget"):
      guard let id = call.string("id"), var m = try vault.all(Memory.self).first(where: { $0.id == id }),
        m.text == item.original else { throw Issue.stale }
      if item.tool == "forget" {
        try vault.remove(Memory.self, id: id)
        try redactReplies(citing: [id])
        vectors = [:]
      } else {
        guard let text = call.string("text"), !text.isEmpty, text == item.text else { throw Issue.stale }
        m.history.append(Revision(text: m.text, until: Date(), reason: "Corrected in chat"))
        m.text = text
        m.status = .confirmed
        m.updated = Date()
        try vault.put(m)
      }
    case ("rules", "create"):
      guard let d = item.arguments?.data(using: .utf8), var rule = try? JSONDecoder().decode(Rule.self, from: d),
        rule.mode == .review, !rule.phrase.isEmpty else { throw Issue.stale }
      rule.created = Date()
      try vault.put(rule)
    default: throw Issue.stale
    }
    item.state = .verified
    item.checked = Date()
  }

  // MARK: Export and erase

  func exportBundle() throws -> Data {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    enc.dateEncodingStrategy = .iso8601
    return try enc.encode(LegacyExport(items: rows.map(\.portable), memories: memories, conversations: conversations,
                                       messages: messages, rules: rules.map(\.portable), topics: topics))
  }

  /// Removes the library, credentials and voice profiles from this iPhone.
  func eraseEverything() {
    guard !backupWorking, !restoring, !busy, !copying, !recording, !running, !rows.contains(where: \.inFlight) else {
      error = "Wait for pending deliveries to finish first."
      return
    }
    voiceQueue = []
    skippedQuestions = []
    ignoredRecordings = []
    workerTask?.cancel()
    finishBackground(success: false)
    batch = nil
    held = []
    resetPlaud()
    clearFolder()
    cancelReply()
    pendingURLs = []
    latestReceipt = nil
    notice = nil
    vectors = [:]
    stopBackupWork()
    vault = nil
    startTask = nil
    do {
      if FileManager.default.fileExists(atPath: deviceCopy.path) { try FileManager.default.removeItem(at: deviceCopy) }
      try FileManager.default.removeItem(at: dir)
      backup = BackupState()
      hasDeviceCopy = false
    }
    catch { self.error = "Couldn’t erase the library. Unlock the phone and try again."; start(); return }
    Secrets.removeAll()
    try? Access.clear()
    for k in ["folder", "folder.name", "folder.seen", "folder.fingerprints", "alias", "provider", "onboarded", "voices.enabled", Store.wearerHintsKey, "name", "summaries.off", "keep"] {
      UserDefaults.standard.removeObject(forKey: k)
    }
    clients = [:]
    for k in ProviderKind.allCases { UserDefaults.standard.removeObject(forKey: "profile." + k.rawValue) }
    provider = ProviderConfig()
    briefCache = [:]
    rows = []
    memories = []
    conversations = []
    messages = []
    connections = []
    rules = []
    voices = []
    topics = []
    start()
  }
}
