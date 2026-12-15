import Foundation

/// Written only inside the excluded device vault. The snapshot is the durable
/// payload. The same immutable name is checked after an uncertain transfer.
nonisolated struct BackupCopy: Codable, Sendable, Equatable {
  let created: Date
  let digest: String
  var filename: String { "Afterthought-\(Int(created.timeIntervalSince1970))-\(digest).atbk" }

  static func expired(_ copies: [Self]) -> [Self] {
    var days = Set<Int>()
    var weeks = Set<Int>()
    var months = Set<Int>()
    var years = Set<Int>()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return copies.sorted { $0.created > $1.created }.enumerated().compactMap { index, copy in
      let day = Int(copy.created.timeIntervalSince1970 / 86400)
      let year = calendar.component(.year, from: copy.created)
      let month = year * 12 + calendar.component(.month, from: copy.created)
      let daily = days.insert(day).inserted && days.count <= 7
      let weekly = weeks.insert(day / 7).inserted && weeks.count <= 4
      let monthly = months.insert(month).inserted && months.count <= 12
      let annual = years.insert(year).inserted
      return index < 3 || daily || weekly || monthly || annual ? nil : copy
    }
  }

  func publish(from local: URL, into folder: URL) throws {
    let fm = FileManager.default
    let final = folder.appending(path: filename)
    if !fm.fileExists(atPath: final.path) {
      let part = folder.appending(path: UUID().uuidString + ".partial")
      defer { try? fm.removeItem(at: part) }
      try fm.copyItem(at: local, to: part)
      guard try Archive.digest(part) == digest else { throw BackupError.destination }
      try Task.checkCancellation()
      try fm.moveItem(at: part, to: final)
    }
    guard try Archive.digest(final) == digest else { throw BackupError.destination }
  }
}

nonisolated struct BackupState: Codable, Sendable {
  var enabled = false
  var drive: DriveTarget?
  var bookmark: Data?
  var folderName: String?
  var snapshot: Snapshot?
  var local: BackupCopy?
  var delivered: [BackupCopy] = []
  var failure: String?
  var pending: Bool { (bookmark != nil || drive != nil) && local != nil && local != delivered.last }

  static func url(_ dir: URL) -> URL { dir.appending(path: "backup-state.json") }
  func persist(in dir: URL) throws {
    try JSONEncoder().encode(self).write(to: Self.url(dir), options: [.atomic, .completeFileProtection])
  }
  static func load(_ dir: URL) throws -> Self {
    guard FileManager.default.fileExists(atPath: url(dir).path) else { return Self() }
    return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url(dir)))
  }

  mutating func deliver(from source: URL) throws {
    guard let bookmark, let local else { throw BackupError.destination }
    var stale = false
    let url = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    if stale { self.bookmark = try url.bookmarkData(options: .minimalBookmark) }

    var coordinationError: NSError?
    var result: Result<[BackupCopy], Error> = .failure(BackupError.destination)
    let previous = delivered
    NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { folder in
      result = Result {
        try local.publish(from: source, into: folder)
        var copies = previous.filter { $0 != local } + [local]
        // Only prune our own successful deliveries, with matching content.
        for old in BackupCopy.expired(copies) where old != local {
          try Task.checkCancellation()
          let file = folder.appending(path: old.filename)
          if FileManager.default.fileExists(atPath: file.path) {
            guard (try? Archive.digest(file)) == old.digest else { continue }
            try FileManager.default.removeItem(at: file)
          }
          copies.removeAll { $0 == old }
        }
        return copies
      }
    }
    guard coordinationError == nil else { throw BackupError.destination }
    delivered = try result.get()
  }
}
