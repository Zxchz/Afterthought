import Foundation

extension Store {
  var plaudConnection: Connection? {
    connections.first { c in
      c.endpoint == "https://mcp.plaud.ai/mcp" && c.kind == .mcp && c.auth == .oauth && c.enabled
        && (plaudID == nil || c.id == plaudID)
        && ["list_files", "get_file"].allSatisfy { name in
          c.tools.contains { $0.name == name && $0.risk == .read && $0.permission != .off && !$0.changed }
        }
    }
  }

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
  func startPlaudImport(start: Bool = false, latest: Bool = false, history: Bool = false) {
    guard !checkingPlaud else { return }
    plaudJob = Task { await syncPlaud(start: start, latest: latest, history: history) }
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
        plaudStatus = "Reconnect Plaud in Apps and leave list_files and get_file available."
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
      canProcess && !restoring && !recording && !batchPaused && plaudConnection == c && !Task.isCancelled
        && (!explicit || !armed || batch != nil)
    }
    if start || latest || history {
      UserDefaults.standard.set(mode, forKey: PlaudHistory.modeKey)
    }
    guard canProcess, !restoring, !recording, !batchPaused, plaudConnection == c, !Task.isCancelled else {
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
      let remote = try client(c)
      let items = try await remote.plaudList()
      guard ready(), start || plaudID == c.id else { plaudStatus = plaoudWaitReason(); return }
      var state = PlaudHistory(defaults)
      let keys = Set(items.map { InboxFile.fingerprint($0.id) })
      if start {
        state.seen.formUnion(keys)
        state.save(defaults)
        plaudID = c.id
      }
      if mode == "history" { state.includeHistory(keys) }
      if mode == "latest", let id = PlaudHistory.newest(items.map { ($0.id, $0.created_at) }) {
        state.pending.insert(InboxFile.fingerprint(id))
      }
      // Reconcile an interrupted run: a copy that was saved finishes here instead of downloading again.
      for e in rows where e.kind == .recording { if let key = e.importKey, keys.contains(key) { state.finish(key) } }
      state.save(defaults)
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
          let url = try await remote.plaudDownload(item.id)
          defer { try? FileManager.default.removeItem(at: url) }
          guard ready(), plaudID == c.id else { plaudStatus = plaoudWaitReason(); return }
          let date = item.created_at.flatMap {
            (try? Date($0, strategy: .iso8601.time(includingFractionalSeconds: true))) ?? ISO8601DateFormatter().date(from: $0)
          }
          let outcome = await ingest(url, origin: historical ? "Plaud history" : "Plaud", captured: date,
                                     inbox: try InboxFile.inspect(url), plaudSource: c, importKey: key)
          guard plaudID == c.id else { return }
          guard outcome != .deferred else { waiting += 1; continue }
          if outcome == .stored { added += 1 }
          state = PlaudHistory(defaults)
          state.finish(key)
          state.save(defaults)
        } catch { waiting += 1 }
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
    if let mcp = error as? MCPError {
      switch mcp {
      case .unauthorized: return "Plaud needs you to sign in again in Apps."
      case .http(let code): return "Plaud couldn’t be reached (\(code))."
      case .tooLarge: return "Plaud’s recording list was too large to read."
      case .address: return "Plaud’s address is not valid."
      case .format(let detail): return "Plaud replied in an unexpected format. \(detail)"
      case .server: return "Plaud couldn’t complete the import. Try again."
      }
    }
    if error is URLError || (error as? Issue) == .network {
      return "Plaud import is waiting for a network connection."
    }
    if (error as? Issue) == .audio { return "Plaud’s recording list or audio couldn’t be read." }
    return "Couldn’t check Plaud. Check your connection and sign-in in Apps."
  }
}
