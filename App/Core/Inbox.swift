import CryptoKit
import Foundation

/// A metadata fingerprint is a skip hint. Only the protected audio digest proves duplication.
nonisolated struct InboxFile: Sendable {
  let url: URL
  let key: String
  let legacyKey: String
  static let formats = Set(["mp3", "wav", "m4a", "aac", "caf", "aiff", "aif"])
  static func fingerprint(_ string: String) -> String {
    Data(SHA256.hash(data: Data(string.utf8))).base64EncodedString()
  }
  static func inspect(_ url: URL) throws -> InboxFile {
    let v = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
    guard v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize, size > 0,
          let date = v.contentModificationDate else { throw Issue.audio }
    let legacy = "\(url.lastPathComponent)|\(size)|\(Int(date.timeIntervalSince1970))"
    return InboxFile(url: url, key: fingerprint("\(url.standardizedFileURL.path)|\(size)|\(date.timeIntervalSince1970)"), legacyKey: legacy)
  }
  static func listing(_ folder: URL) async throws -> (files: [InboxFile], deferred: Int) {
    try await Task.detached(priority: .utility) {
      let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
      var files = [InboxFile]()
      var deferred = 0
      for url in urls where formats.contains(url.pathExtension.lowercased()) {
        #if os(iOS)
        if let v = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
           v.ubiquitousItemDownloadingStatus == .notDownloaded {
          try? FileManager.default.startDownloadingUbiquitousItem(at: url)
          deferred += 1
          continue
        }
        #endif
        if let file = try? inspect(url) { files.append(file) } else { deferred += 1 }
      }
      return (files.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }, deferred)
    }.value
  }
}

nonisolated extension InboxFile {
  static func digest(_ url: URL) throws -> String {
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    var hash = SHA256()
    while let data = try input.read(upToCount: 262144), !data.isEmpty {
      try Task.checkCancellation()
      hash.update(data: data)
    }
    return Data(hash.finalize()).base64EncodedString()
  }
}

nonisolated extension Entry {
  func mayReleaseAudio(matching hash: String, rows: [Entry]) -> Bool {
    guard kind == .recording, origin != "Recorded here", digest == hash, !hash.isEmpty,
          evidence != nil, state == .ready, finished != nil,
          rows.contains(where: { $0.source == id && $0.kind == .span }) else { return false }
    return !rows.contains { $0.source == id && ($0.inFlight || $0.state == .review || $0.state == .blocked) }
  }

  /// Whether the local audio can go once transcribed (owner decision, 18 Dec 2026): the original
  /// stays in Plaud or in the folder or app it came from. Audio recorded in Afterthought is the
  /// only copy and always stays. Processing must be finished and nothing from it in flight.
  func mayReleaseAfterTranscript(rows: [Entry]) -> Bool {
    guard kind == .recording, origin != "Recorded here", evidence != nil, state == .ready, finished != nil,
          rows.contains(where: { $0.source == id && $0.kind == .span }) else { return false }
    return !rows.contains { $0.source == id && $0.inFlight }
  }
}
