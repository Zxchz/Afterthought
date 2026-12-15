import Foundation

// No URLSession, tokens or accounts. Simulate a server committing the PUT before
// the connection drops. The next process must retrieve the same file by ID.
private actor FakeDrive {
  var issued = 0, puts = 0
  var folder = false, file = false
  var wrongHash = false
  let copy: BackupCopy
  init(_ copy: BackupCopy) { self.copy = copy }
  func corrupt() { wrongHash = true }
  func counts() -> [Int] { [issued, puts] }
  func reply(_ r: URLRequest, _ body: URL?) throws -> Drive.Reply {
    let id = r.url!.lastPathComponent
    func json(_ object: [String: Any]) throws -> Drive.Reply {
      Drive.Reply(status: 200, data: try JSONSerialization.data(withJSONObject: object))
    }
    switch (r.httpMethod!, id) {
    case ("GET", "generateIds"):
      issued += 1
      return try json(["ids": ["test-\(issued)"]])
    case ("GET", "test-1"):
      if !folder { return Drive.Reply(status: 404) }
      return try json(["id": id, "trashed": false, "mimeType": "application/vnd.google-apps.folder"])
    case ("GET", "test-2"):
      if !file { return Drive.Reply(status: 404) }
      return try json([
        "id": id, "trashed": false, "name": copy.filename, "parents": ["test-1"],
        "sha256Checksum": wrongHash ? "wrong" : copy.digest,
      ])
    case ("POST", "files"):
      let metadata = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
      if !folder {
        precondition(metadata["id"] as? String == "test-1")
        folder = true
        return Drive.Reply(status: 200)
      }
      precondition(metadata["id"] as? String == "test-2")
      return Drive.Reply(status: 200, location: "https://www.googleapis.com/upload/drive/v3/files?upload_id=test")
    case ("PUT", "files"):
      precondition((try? Archive.digest(body!)) == copy.digest)
      file = true
      puts += 1
      throw Issue.network
    default: fatalError("Unexpected request")
    }
  }
}

@main struct DriveRecovery {
  static func main() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appending(path: "sealed")
    try Data("synthetic".utf8).write(to: url)
    let copy = BackupCopy(created: Date(), digest: try Archive.digest(url))
    let fake = FakeDrive(copy)
    let drive = Drive { try await fake.reply($0, $1) }
    let state = BackupState(enabled: true, drive: DriveTarget(), local: copy)
    do {
      _ = try await drive.deliver(state, from: url, dir: root)
      fatalError()
    } catch Issue.network {}
    let retry = try BackupState.load(root)
    precondition(retry.pending && retry.delivered.isEmpty && retry.drive?.files[copy.digest] == "test-2")
    let result = try await drive.deliver(retry, from: url, dir: root)
    let counts = await fake.counts()
    precondition(result.delivered == [copy] && !result.pending && counts == [2, 1])
    await fake.corrupt()
    do {
      _ = try await drive.deliver(retry, from: url, dir: root)
      fatalError()
    } catch BackupError.destination {}
    print("Drive double: lost response reconciled with one upload, bad checksum rejected")
  }
}
