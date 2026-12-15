import Foundation

@main struct Ingestion {
  static func main() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let db = try Vault(root)
    for path in CommandLine.arguments.dropFirst() {
      let url = URL(fileURLWithPath: path)
      var item = try await Audio.ingest(url, dir: root)
      let (spans, _, done) = try await Audio.scan(root.appending(path: item.evidence!), start: 0)
      let reviews = Review.suggestions(spans, prior: [], source: item.id, alias: "Memo")
      guard done, !spans.isEmpty, !reviews.isEmpty, reviews.allSatisfy({ $0.state == .review })
      else { throw Issue.audio }
      item.state = .ready
      try db.transaction {
        try db.save(item)
        for var entry in spans + reviews {
          entry.source = item.id
          try db.save(entry)
        }
      }
      let matching = try Vault(root).load().filter { $0.source == item.id && $0.kind == .task }
      print(url.pathExtension, spans.count, "segments", matching.map(\.text))
    }
  }
}
