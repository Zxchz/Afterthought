import Foundation

/// Deliberately independent of Memo's tools and chat permissions. Never exposes
/// a Drive listing, a bearer token or a resumable upload URL to a model.
nonisolated struct DriveTarget: Sendable, Codable {
  var folder: String?
  var files: [String: String] = [:]
}

nonisolated struct Drive: Sendable {
  struct Reply: Sendable {
    var status: Int
    var data = Data()
    var location: String?
  }
  typealias Transport = @Sendable (URLRequest, URL?) async throws -> Reply
  var transport: Transport
  private static let base = "https://www.googleapis.com/drive/v3/files"
  private static let folderType = "application/vnd.google-apps.folder"

  private func request(
    _ url: String, method: String = "GET", json: [String: Any]? = nil,
    file: URL? = nil
  ) async throws -> Reply {
    try Task.checkCancellation()
    guard let u = URL(string: url), u.scheme == "https", u.host == "www.googleapis.com",
      u.user == nil, u.password == nil, u.port == nil, u.fragment == nil,
      u.path.hasPrefix("/drive/v3/files") || u.path == "/upload/drive/v3/files"
    else { throw BackupError.destination }
    var r = URLRequest(url: u)
    r.httpMethod = method
    if let json {
      r.httpBody = try JSONSerialization.data(withJSONObject: json)
      r.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
    }
    if file != nil { r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type") }
    return try await transport(r, file)
  }

  private func nextID() async throws -> String {
    let result = try await request(Self.base + "/generateIds?count=1&space=drive")
    guard result.status == 200,
      let ids = try JSONSerialization.jsonObject(with: result.data) as? [String: Any],
      let id = (ids["ids"] as? [String])?.first,
      id.range(of: #"^[A-Za-z0-9_-]{1,256}$"#, options: .regularExpression) != nil
    else { throw BackupError.destination }
    return id
  }

  private func metadata(_ id: String) async throws -> [String: Any]? {
    let result = try await request(Self.base + "/" + id + "?fields=id,name,parents,mimeType,trashed,sha256Checksum")
    if result.status == 404 { return nil }
    guard result.status == 200,
      let body = try JSONSerialization.jsonObject(with: result.data) as? [String: Any],
      body["id"] as? String == id, body["trashed"] as? Bool == false
    else { throw BackupError.destination }
    return body
  }

  /// Reserve and persist IDs before issuing creates. On restart read back first.
  /// A lost PUT response or 409 never authorizes creation under a different ID.
  func deliver(_ state: BackupState, from source: URL, dir: URL) async throws -> BackupState {
    guard var target = state.drive, let copy = state.local,
      try Archive.digest(source) == copy.digest
    else { throw BackupError.destination }
    var next = state
    if target.folder == nil { target.folder = try await nextID() }
    if target.files[copy.digest] == nil { target.files[copy.digest] = try await nextID() }
    guard let folder = target.folder, let id = target.files[copy.digest] else { throw BackupError.destination }
    next.drive = target
    try next.persist(in: dir)
    if try await metadata(folder) == nil {
      let reply = try await request(
        Self.base, method: "POST",
        json: [
          "id": folder, "name": "Afterthought Backups", "mimeType": Self.folderType,
        ])
      guard [200, 201, 409].contains(reply.status) else { throw BackupError.destination }
    }
    guard try await metadata(folder)?["mimeType"] as? String == Self.folderType else { throw BackupError.destination }
    if try await metadata(id) == nil {
      let start = try await request(
        "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable",
        method: "POST",
        json: [
          "id": id, "name": copy.filename, "parents": [folder],
          "mimeType": "application/octet-stream",
        ])
      if start.status == 200, let location = start.location {
        guard URL(string: location)?.path == "/upload/drive/v3/files" else { throw BackupError.destination }
        let upload = try await request(location, method: "PUT", file: source)
        guard [200, 201, 409].contains(upload.status) else { throw BackupError.destination }
      } else if start.status != 409 {
        throw BackupError.destination
      }
    }
    func matches(_ value: [String: Any]?, _ receipt: BackupCopy) -> Bool {
      value?["sha256Checksum"] as? String == receipt.digest && value?["parents"] as? [String] == [folder]
        && value?["name"] as? String == receipt.filename
    }
    guard matches(try await metadata(id), copy) else { throw BackupError.destination }
    next.delivered.removeAll { $0 == copy }
    next.delivered.append(copy)
    try next.persist(in: dir)
    for old in BackupCopy.expired(next.delivered) where old != copy {
      guard let oldID = target.files[old.digest], matches(try await metadata(oldID), old) else { continue }
      let reply = try await request(Self.base + "/" + oldID, method: "PATCH", json: ["trashed": true])
      guard reply.status == 200 else { throw BackupError.destination }
      target.files[old.digest] = nil
      next.delivered.removeAll { $0 == old }
    }
    next.drive = target
    return next
  }
}
