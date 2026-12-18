import Foundation

@main struct Ingestion {
  static func main() async throws {
    var first = Entry(kind: .span, text: "I prefer traveling by train because", offset: 10, speaker: "You")
    first.until = 13.5
    first.speechConfidence = 0.9
    var second = Entry(kind: .span, text: "it gives me time to read.", offset: 13.6, speaker: "You")
    second.speechConfidence = 0.6
    let joined = Audio.sentences([first, second])
    precondition(joined.count == 1 && joined[0].speechConfidence == 0.6)
    second.speaker = "Speaker 2"
    precondition(Audio.sentences([first, second]).count == 2)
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
