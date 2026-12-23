import Foundation

// Downloads go to a protected temporary file and are never named in history or prompts.
extension MCPClient {
  func plaudDownload(_ id: String) async throws -> URL {
    let info = try await plaudResult("get_file", ["file_id": id], as: PlaudInventory.self)
    guard let url = URL(string: info.presigned_url), url.scheme == "https",
          url.host?.hasSuffix(".amazonaws.com") == true, url.user == nil,
          url.password == nil, url.port == nil, url.fragment == nil else { throw Issue.audio }
    let (tmp, response) = try await Net.session.download(from: url)
    defer { try? FileManager.default.removeItem(at: tmp) }
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          response.expectedContentLength > 0, response.expectedContentLength <= 536870912,
          Int64(try tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) == response.expectedContentLength
    else { throw Issue.audio }
    let target = FileManager.default.temporaryDirectory.appending(path: "NotePin-" + UUID().uuidString + ".caf")
    try PlaudAudio.wrap(tmp, at: target)
    return target
  }
}
