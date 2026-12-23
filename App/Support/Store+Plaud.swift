import Foundation

extension Store {
  /// The Plaud connection, whatever state it is in.
  var plaudLink: Connection? {
    connections.first { $0.isPlaud && $0.id == plaudID } ?? connections.first(where: \.isPlaud)
  }
  /// The Plaud connection when recordings can be read through it.
  var plaudConnection: Connection? {
    plaudLink.flatMap { [.changed, .off].contains(health($0)) || $0.tools.isEmpty ? nil : $0 }
  }

  /// The owner looked at what changed and allowed reading recordings again.
  func acceptPlaudTools() {
    guard var c = plaudLink else { return }
    for i in c.tools.indices where PlaudImport.tools.contains(c.tools[i].name) {
      c.tools[i].changed = false
      c.tools[i].permission = .ask
    }
    if put(c), plaudID != nil { startPlaudImport(resume: true) }
  }

  /// The one thing on the first screen that may ask for the owner: something they rely on stopped.
  var homeNotice: (text: String, route: Route)? {
    if let a = attention.first(where: { $0.state == .blocked || $0.state == .checking && $0.result != nil }) {
      return (a.state == .blocked ? "Couldn’t add “\(a.text)”" : "Not sure “\(a.text)” was added", .action(a.id))
    }
    if plaudID != nil, let c = plaudLink, health(c).needsOwner { return (health(c) == .signIn ? "Sign in to Plaud to get new recordings" : "Plaud: " + health(c).text.prefix(1).lowercased() + health(c).text.dropFirst(), .recorder) }
    if folderProblem { return ("Can’t open your recordings folder", .recorder) }
    return nil
  }
  var folderProblem: Bool { folderStatus?.contains("unavailable") == true }

  func resetPlaud() {
    if batch?.origin == .plaud { stopBatch() }
    plaudID = nil
    plaudStatus = nil
    plaudJob?.cancel()
    for key in ["plaud.seen", "plaud.pending", "plaud.completed", PlaudHistory.modeKey] {
      UserDefaults.standard.removeObject(forKey: key)
    }
  }

  /// Starts the download on a task the screen cannot cancel by rebuilding itself.
  func startPlaudImport(start: Bool = false, latest: Bool = false, history: Bool = false, resume: Bool = false) {
    guard !checkingPlaud else { return }
    plaudJob = Task { await syncPlaud(start: start, latest: latest, history: history, resume: resume) }
  }

  /// Explicit recording permission is independent of the chat tool settings.
  /// `start`, `latest` and `history` are the owner's requests and start a batch that continues
  /// after switching apps when iOS allows. `resume` continues that batch after an interruption.
  /// The automatic check never starts a batch and never asks for background time.
  func syncPlaud(start: Bool = false, latest: Bool = false, history: Bool = false, resume: Bool = false) async {
    if batch != nil, !batchPaused, canProcess { requestProcessing() }
    guard !checkingPlaud else { return }
    guard let c = plaudConnection else {
      if start || latest || history || resume || batch?.downloading == true {
        plaudStatus = plaudLink.map { "Plaud: " + health($0).text } ?? "Plaud isn’t connected."
      }
      return
    }
    guard start || plaudID == c.id else { return }
    let savedMode = UserDefaults.standard.string(forKey: PlaudHistory.modeKey)
    let mode = PlaudHistory.mode(
      start: start, latest: latest, history: history,
      saved: resume || batch?.downloading == true ? savedMode : nil)
    let explicit = start || latest || history || resume || batch?.downloading == true
    var armed = batch != nil
    func ready() -> Bool {
      canProcess && !restoring && !recording && !batchPaused && plaudConnection?.id == c.id && !Task.isCancelled
        && (!explicit || !armed || batch != nil)
    }
    if start || latest || history {
      UserDefaults.standard.set(mode, forKey: PlaudHistory.modeKey)
    }
    guard canProcess, !restoring, !recording, !batchPaused, plaudConnection?.id == c.id, !Task.isCancelled else {
      plaudStatus = plaoudWaitReason()
      return
    }
    checkingPlaud = true
    if explicit { plaudStatus = "Checking Plaud…" }
    defer {
      checkingPlaud = false
      settleBatch()
    }
    let defaults = UserDefaults.standard
    do {
      let items = try await using(c) { try await $0.plaudList() }
      guard ready(), start || plaudID == c.id else { plaudStatus = plaoudWaitReason(); return }
      var state = PlaudHistory(defaults)
      let keys = Set(items.map { InboxFile.fingerprint($0.id) })
      if start {
        state.seen.formUnion(keys)
        state.save(defaults)
        plaudID = c.id
      }
      if mode == "history" { state.includeHistory(keys) }
      if mode == "latest", let id = PlaudHistory.newest(items) {
        state.pending.insert(InboxFile.fingerprint(id))
      }
      // Reconcile an interrupted run: a copy that was saved finishes here instead of downloading again.
      for e in rows where e.kind == .recording { if let key = e.importKey, keys.contains(key) { state.finish(key) } }
      state.save(defaults)
      // Recordings brought in before the app could read Plaud's dates get them now.
      let filled = PlaudHistory.fill(recordings, from: items, generic: Store.isGeneric)
      if !filled.isEmpty { commit(filled) }
      let total = keys.subtracting(state.seen).union(keys.intersection(state.pending)).count
      if total > 0, explicit {
        beginBatch(.plaud, downloading: true)
        armed = true
      }
      var checked = 0
      var added = 0
      var waiting = 0
      for item in items.reversed() {
        let key = InboxFile.fingerprint(item.id)
        let historical = state.pending.contains(key)
        if state.seen.contains(key) && !historical { continue }
        checked += 1
        plaudStatus = "Checking recording \(checked) of \(total) · \(added) imported"
        guard ready(), plaudID == c.id else { plaudStatus = plaoudWaitReason(); return }
        do {
          let url = try await using(c) { try await $0.plaudDownload(item.id) }
          defer { try? FileManager.default.removeItem(at: url) }
          guard ready(), plaudID == c.id else { plaudStatus = plaoudWaitReason(); return }
          let outcome = await ingest(url, origin: historical ? "Plaud history" : "Plaud", captured: item.recorded,
                                     inbox: try InboxFile.inspect(url), plaudSource: c, importKey: key, title: item.title)
          guard plaudID == c.id else { return }
          guard outcome != .deferred else { waiting += 1; continue }
          if outcome == .stored { added += 1 }
          state = PlaudHistory(defaults)
          state.finish(key)
          state.save(defaults)
        } catch {
          // Sign-in, offline or an outage stops the run; one bad file doesn't.
          if error is MCPError || error is URLError { throw error }
          waiting += 1
        }
      }
      if waiting > 0 {
        if batch == nil, explicit { beginBatch(.plaud, downloading: true) }
        else if var b = batch { b.downloading = true; batch = b }
        plaudStatus = "Couldn’t download \(waiting) recording\(waiting == 1 ? "" : "s"). Afterthought will try again."
      } else {
        if var b = batch, b.downloading { b.downloading = false; batch = b }
        if mode == "history" || mode == "latest" {
          UserDefaults.standard.removeObject(forKey: PlaudHistory.modeKey)
        }
        if added == 0 {
          plaudStatus = items.isEmpty
            ? "Plaud didn’t list any recordings."
            : mode == "latest"
              ? "The latest Plaud recording is already in your library."
              : "All \(items.count) Plaud recordings are already in your library. New NotePin recordings appear after the Plaud app uploads them."
          if explicit { notice = plaudStatus }
        } else {
          plaudStatus = "Checked " + Date().formatted(date: .omitted, time: .shortened)
            + " · \(items.count) in cloud · \(added) imported"
        }
      }
    } catch {
      plaudStatus = Self.plaoudFailure(error)
    }
  }

  /// Why a Plaud download cannot run this moment. Shown on the import line.
  func plaoudWaitReason() -> String {
    if !canProcess { return "Import resumes when Afterthought is open and unlocked." }
    if recording { return "Waiting for the current recording to finish." }
    if restoring { return "Import resumes after the restore finishes." }
    if batchPaused { return "Import paused." }
    return "Plaud import is waiting."
  }

  /// A short reason with no recording names, links or account details.
  static func plaoudFailure(_ error: Error) -> String {
    if (error as? Issue) == .network { return Health.offline.text + "." }
    if error is MCPError || error is URLError { return "Plaud: " + Health.from(error).text + "." }
    if (error as? Issue) == .audio { return "Plaud’s recording list or audio couldn’t be read." }
    return "Couldn’t check Plaud. Trying again by itself."
  }
}
