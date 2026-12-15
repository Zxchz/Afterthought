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
    for key in ["plaud.seen", "plaud.pending", "plaud.completed"] { UserDefaults.standard.removeObject(forKey: key) }
  }

  /// Explicit recording permission is independent of the chat tool settings.
  /// `start`, `latest` and `history` are the owner's requests and start a batch that continues
  /// after switching apps when iOS allows. `resume` continues that batch after an interruption.
  /// The automatic check never starts a batch and never asks for background time.
  func syncPlaud(start: Bool = false, latest: Bool = false, history: Bool = false, resume: Bool = false) async {
    guard let c = plaudConnection, start || plaudID == c.id, !checkingPlaud else { return }
    let tracked = start || latest || history || resume || batch?.downloading == true
    func ready() -> Bool {
      canProcess && !restoring && !recording && !batchPaused && plaudConnection == c && !Task.isCancelled
        && (!tracked || batch != nil)
    }
    if start || latest || history { beginBatch(.plaud, downloading: true) }
    guard ready() else {
      plaudStatus = batchPaused ? "Import paused." : "Waiting for the current recording to finish."
      return
    }
    checkingPlaud = true
    defer {
      checkingPlaud = false
      settleBatch()
    }
    let defaults = UserDefaults.standard
    do {
      let remote = try client(c)
      let items = try await remote.plaudList()
      guard ready(), start || plaudID == c.id else { return }
      var state = PlaudHistory(defaults)
      let keys = Set(items.map { InboxFile.fingerprint($0.id) })
      if start {
        state.seen.formUnion(keys)
        state.save(defaults)
        plaudID = c.id
      }
      if history { state.includeHistory(keys) }
      if latest, let item = items.first { state.pending.insert(InboxFile.fingerprint(item.id)) }
      // Reconcile an interrupted run: a copy that was saved finishes here instead of downloading again.
      for e in rows where e.kind == .recording { if let key = e.importKey, keys.contains(key) { state.finish(key) } }
      state.save(defaults)
      let total = keys.subtracting(state.seen).union(keys.intersection(state.pending)).count
      if total == 0, var b = batch, b.downloading {
        b.downloading = false
        batch = b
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
        guard ready(), plaudID == c.id else { return }
        do {
          let url = try await remote.plaudDownload(item.id)
          defer { try? FileManager.default.removeItem(at: url) }
          guard ready(), plaudID == c.id else { return }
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
      // The list was read through. Recordings still waiting are retried on the next check.
      if var b = batch, b.downloading {
        b.downloading = false
        batch = b
      }
      plaudStatus = "Checked " + Date().formatted(date: .omitted, time: .shortened)
        + " · \(items.count) in cloud · \(added) imported" + (waiting == 0 ? "" : " · \(waiting) waiting for supported audio")
    } catch { plaudStatus = "Couldn’t check Plaud. Check your connection and sign-in in Apps." }
  }
}
