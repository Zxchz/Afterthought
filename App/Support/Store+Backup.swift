import Darwin
import Foundation
import UIKit

extension Store {
  nonisolated static let backupKey = "recovery.v1"
  // A single sealed snapshot is eligible for native device backup. The live
  // database, voiceprints, grants, write queue and cache stay excluded.
  var deviceCopy: URL { URL.applicationSupportDirectory.appending(path: "Afterthought.atbk") }
  var backupLabel: String {
    if backupWorking { return "Working…" }
    if backup.failure != nil { return "Needs attention" }
    if !backup.enabled { return hasDeviceCopy ? "Local copy" : "Set up" }
    if backup.pending { return backup.drive == nil ? "Waiting for Files" : "Waiting for Drive" }
    if let date = backup.delivered.last?.created { return date.formatted(date: .abbreviated, time: .shortened) }
    return backup.local == nil ? "Waiting" : "On this iPhone"
  }

  var preferences: Preferences {
    Preferences(
      name: name, alias: UserDefaults.standard.string(forKey: "alias") ?? "Memo", appearance: UserDefaults.standard.string(forKey: "appearance") ?? "dark",
      summariesOff: UserDefaults.standard.bool(forKey: "summaries.off"),
      fingerprints: (UserDefaults.standard.stringArray(forKey: "folder.fingerprints") ?? []).sorted())
  }

  func loadBackupState() {
    hasDeviceCopy = FileManager.default.fileExists(atPath: deviceCopy.path)
    do { backup = try BackupState.load(dir) } catch {
      backup.failure = "Can’t open backup settings. Unlock this iPhone and reopen Afterthought."
    }
  }

  func enableBackup(key: String) -> Bool {
    guard canProcess, !backupWorking, (try? RecoveryKey.parse(key)) != nil,
      Secrets.set(Self.backupKey, key), Secrets.get(Self.backupKey) == key
    else {
      backup.failure = BackupError.key.rawValue
      return false
    }
    backup.enabled = true
    startBackup(force: true)
    return true
  }

  func connectDrive(_ grant: OAuthTokens) throws {
    guard !backupWorking, canProcess, backup.enabled, backup.drive == nil, backup.bookmark == nil else {
      throw Issue.stale
    }
    try DriveAccess.save(grant)
    var state = backup
    state.drive = DriveTarget()
    state.delivered = []
    state.failure = nil
    try state.persist(in: dir)
    backup = state
    startBackup(force: true)
  }

  func chooseBackupFolder(_ folder: URL?) {
    guard !backupWorking, canProcess, backup.enabled else { return }
    let scoped = folder?.startAccessingSecurityScopedResource() ?? false
    defer { if scoped { folder?.stopAccessingSecurityScopedResource() } }
    do {
      var state = backup
      state.drive = nil
      state.bookmark = try folder?.bookmarkData(options: .minimalBookmark)
      state.folderName = folder.map(Store.displayName(of:))
      state.delivered = []
      state.failure = nil
      try state.persist(in: dir)
      Secrets.set(DriveAccess.key, nil)
      backup = state
      if folder != nil { startBackup(force: true) }
    } catch { backup.failure = BackupError.destination.rawValue }
  }

  func scheduleBackup(onOpen: Bool = false) {
    guard backup.enabled, canProcess, !restoring, !backupWorking, let vault else { return }
    if backupTimer != nil && !onOpen { return }
    let needsUpdate = backup.snapshot?.change != (try? vault.change) || backup.snapshot?.preferences != preferences
    guard needsUpdate || backup.pending || backup.failure != nil || !hasDeviceCopy else { return }
    backupTimer?.cancel()
    let age = max(0, -(backup.local?.created.timeIntervalSinceNow ?? -86400))
    let delay = backup.failure != nil || backup.pending ? (onOpen ? 2.0 : 900.0) : max(10, 3600 - age)
    backupTimer = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(delay)) } catch { return }
      self?.backupTimer = nil
      self?.startBackup()
    }
  }

  func startBackup(force: Bool = false) {
    guard backup.enabled, !backupWorking, !restoring, canProcess, vault != nil,
      UIApplication.shared.isProtectedDataAvailable, UIApplication.shared.applicationState == .active
    else { return }
    backupTimer?.cancel()
    backupTimer = nil
    backupWorking = true
    let state = backup
    let dir = dir
    let target = deviceCopy
    let prefs = preferences
    let task = Task.detached(priority: .utility) {
      var next = state
      do {
        guard let secret = Secrets.get(Store.backupKey) else { throw BackupError.key }
        let key = try RecoveryKey.parse(secret)
        let db = try Vault(dir)
        let change = try db.change
        if (force && !next.pending) || next.snapshot?.change != change || next.snapshot?.preferences != prefs
          || next.local == nil || (try? Archive.digest(target)) != next.local?.digest
        {
          let temp = dir.appending(path: UUID().uuidString + ".partial")
          defer { try? FileManager.default.removeItem(at: temp) }
          let info = try db.snapshot(to: temp, key: key, preferences: prefs)
          let copy = BackupCopy(created: info.created, digest: try Archive.digest(temp))
          try Task.checkCancellation()
          guard Darwin.rename(temp.path, target.path) == 0 else { throw Issue.storage }
          var path = target
          var flags = URLResourceValues()
          flags.isExcludedFromBackup = false
          try path.setResourceValues(flags)
          next.snapshot = info
          next.local = copy
        }
        next.failure = nil
        try next.persist(in: dir)
        if next.pending {
          try Task.checkCancellation()
          if next.drive != nil {
            do {
              let drive = try await DriveAccess.open()
              next = try await drive.deliver(next, from: target, dir: dir)
            } catch {
              next = (try? BackupState.load(dir)) ?? next
              throw BackupError.drive
            }
          } else {
            do { try next.deliver(from: target) } catch { throw BackupError.destination }
          }
          try next.persist(in: dir)
        }
      } catch {
        next.failure =
          Task.isCancelled
          ? "Backup interrupted. Reopen Afterthought to retry."
          : (error as? BackupError)?.rawValue ?? "Can’t update the backup. Check iPhone storage and try again."
        try? next.persist(in: dir)
      }
      return next
    }
    backupJob = task
    Task {
      backup = await task.value
      hasDeviceCopy = FileManager.default.fileExists(atPath: target.path)
      backupWorking = false
      backupJob = nil
      scheduleBackup()
    }
  }

  func stopBackupWork() {
    backupTimer?.cancel()
    backupTimer = nil
    backupJob?.cancel()
    restoreJob?.cancel()
  }

  func restoreBackup(_ url: URL, key: String, legacy: Bool) async -> String {
    guard canProcess, !backupWorking, !restoring, !busy, !recording, !running, !checkingFolder,
      thinking == nil, let vault, !backup.enabled
    else {
      return "Use a fresh installation before setting up backups or importing recordings."
    }
    do { try vault.requireEmpty() } catch { return BackupError.occupied.rawValue }
    restoring = true
    stopWatching()
    defer {
      restoring = false
      restoreJob = nil
    }
    let dir = dir
    let task = Task.detached(priority: .userInitiated) {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      // Don't wait for a cloud provider while holding a SQLite write lock.
      let tmp = dir.appending(path: UUID().uuidString + ".partial")
      defer { try? FileManager.default.removeItem(at: tmp) }
      var issue: NSError?
      var copied: Result<Void, Error> = .failure(BackupError.invalid)
      NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &issue) { file in
        copied = Result {
          guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw BackupError.invalid
          }
          try FileManager.default.copyItem(at: file, to: tmp)
          try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: tmp.path)
        }
      }
      guard issue == nil else { throw BackupError.destination }
      try copied.get()
      let db = try Vault(dir)
      return try db.restore(from: tmp, key: legacy ? nil : RecoveryKey.parse(key), legacy: legacy)
    }
    restoreJob = task
    do {
      let snapshot = try await task.value
      voiceQueue = []
      skippedQuestions = []
      ignoredRecordings = []
      resetPlaud()
      clearFolder()
      let defaults = UserDefaults.standard
      defaults.set(snapshot.preferences.fingerprints, forKey: "folder.fingerprints")
      defaults.set(snapshot.preferences.summariesOff ?? false, forKey: "summaries.off")
      defaults.set(snapshot.preferences.name, forKey: "name")
      defaults.set(snapshot.preferences.alias, forKey: "alias")
      defaults.set(snapshot.preferences.appearance, forKey: "appearance")
      provider = ProviderConfig()
      ProviderConfig.current = provider
      defaults.set(false, forKey: "voices.enabled")
      defaults.removeObject(forKey: Store.wearerHintsKey)
      for k in ProviderKind.allCases { defaults.removeObject(forKey: "profile." + k.rawValue) }
      try reload()
      defaults.removeObject(forKey: Store.shownKey)
      Task { await refreshFinds() }
      return
        "Restored \(snapshot.created.formatted()) · \(recordings.count) recordings, \(memories.count) memories and \(conversations.count) conversations. Reattach audio to play it. Review paused rules, reconnect apps and set up backups again."
    } catch is CancellationError { return "Restore interrupted. Unlock your iPhone and try again." } catch {
      return (error as? BackupError)?.rawValue ?? (error as? Issue)?.rawValue ?? BackupError.invalid.rawValue
    }
  }
}
