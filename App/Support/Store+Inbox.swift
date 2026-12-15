import Foundation

/// Observe changes while active. File providers can coalesce events, so activation always rescans.
nonisolated final class InboxObserver: NSObject, NSFilePresenter, @unchecked Sendable {
  let presentedItemURL: URL?
  let presentedItemOperationQueue = OperationQueue()
  let changed: @Sendable () -> Void
  init(_ url: URL, changed: @escaping @Sendable () -> Void) {
    presentedItemURL = url
    self.changed = changed
    presentedItemOperationQueue.maxConcurrentOperationCount = 1
    super.init()
  }
  func presentedItemDidChange() { changed() }
  func presentedSubitemDidAppear(at url: URL) { changed() }
  func presentedSubitemDidChange(at url: URL) { changed() }
}

extension Store {
  /// The name Files shows for a folder. The root of On My iPhone is stored as
  /// "File Provider Storage", which means nothing to a person.
  nonisolated static func displayName(of url: URL) -> String {
    if let local = try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName,
       !local.isEmpty, local != "File Provider Storage" { return local }
    return url.lastPathComponent == "File Provider Storage" ? "On My iPhone" : url.lastPathComponent
  }

  var folderName: String? {
    _ = folderGeneration
    return UserDefaults.standard.string(forKey: "folder.name")
  }

  func setFolder(_ url: URL) {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
      stopWatching()
      let defaults = UserDefaults.standard
      defaults.set(data, forKey: "folder")
      defaults.set(Store.displayName(of: url), forKey: "folder.name")
      defaults.removeObject(forKey: "folder.seen")
      folderStatus = nil
      folderPaused = false
      folderGeneration += 1
      Task { await syncFolder() }
    } catch { self.error = "Couldn’t keep access to that folder." }
  }

  func stopWatching() {
    inboxDebounce?.cancel()
    if let observer = inboxObserver {
      NSFileCoordinator.removeFilePresenter(observer)
      if inboxScoped { observer.presentedItemURL?.stopAccessingSecurityScopedResource() }
      inboxObserver = nil
      inboxScoped = false
    }
    folderGeneration += 1
  }

  func clearFolder() {
    stopWatching()
    for key in ["folder", "folder.name", "folder.seen", "folder.paused"] {
      UserDefaults.standard.removeObject(forKey: key)
    }
    folderStatus = nil
    folderPaused = false
  }

  func pauseFolder(_ paused: Bool) {
    folderPaused = paused
    stopWatching()
    if !paused { Task { await syncFolder() } }
  }

  func requestFolderCheck() {
    inboxDebounce?.cancel()
    inboxDebounce = Task {
      do { try await Task.sleep(for: .seconds(2)) } catch { return }
      await syncFolder()
    }
  }

  func syncFolder() async {
    let defaults = UserDefaults.standard
    guard !restoring, let data = defaults.data(forKey: "folder"), !folderPaused, canProcess else { return }
    guard !checkingFolder, !copying, !recording else { inboxPending = true; return }
    checkingFolder = true
    inboxPending = false
    defer {
      checkingFolder = false
      if inboxPending { requestFolderCheck() }
    }
    let generation = folderGeneration
    var stale = false
    do {
      let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      if stale { defaults.set(try url.bookmarkData(), forKey: "folder") }
      if inboxObserver == nil {
        let observer = InboxObserver(url) { [weak self] in
          Task { @MainActor in self?.requestFolderCheck() }
        }
        inboxScoped = url.startAccessingSecurityScopedResource()
        inboxObserver = observer
        NSFileCoordinator.addFilePresenter(observer)
      }
      let batch = try await InboxFile.listing(url)
      guard generation == folderGeneration else { return }
      var seen = Set(defaults.stringArray(forKey: "folder.fingerprints") ?? [])
      let legacy = Set(defaults.stringArray(forKey: "folder.seen") ?? [])
      var added = 0, deferred = batch.deferred
      for file in batch.files {
        guard generation == folderGeneration else { return }
        if seen.contains(file.key) { continue }
        if legacy.contains(file.legacyKey) { seen.insert(file.key); continue }
        if recording || copying { inboxPending = true; return }
        let outcome = await ingest(file.url, origin: "Folder", inbox: file, generation: generation)
        guard generation == folderGeneration else { return }
        switch outcome {
        case .stored: added += 1
        case .duplicate: break
        case .deferred: deferred += 1; continue
        }
        seen.insert(file.key)
        defaults.set(Array(seen), forKey: "folder.fingerprints")
      }
      if !legacy.isEmpty {
        defaults.set(Array(seen), forKey: "folder.fingerprints")
        defaults.removeObject(forKey: "folder.seen")
      }
      scheduleBackup()
      folderStatus = "Checked " + Date().formatted(date: .omitted, time: .shortened)
        + (added > 0 ? " · \(added) imported" : "")
        + (deferred > 0 ? " · \(deferred) waiting for readable audio" : "")
    } catch {
      if generation == folderGeneration { folderStatus = "Folder unavailable. Check Files or choose it again." }
    }
  }
}
