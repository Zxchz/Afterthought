import Foundation

@main struct PlaudImport {
  static func main() async {
    do {
      let root = URL(fileURLWithPath: CommandLine.arguments[1])
      let db = try Vault(root)
      let file = URL(fileURLWithPath: CommandLine.arguments[2])
      let first = try await Audio.ingest(file, dir: root)
      try db.transaction { try db.save(first) }
      let second = try await Audio.ingest(file, dir: root)
      guard first.digest != nil, first.digest == second.digest,
            try Vault(root).load().contains(where: { $0.digest == second.digest })
      else { throw Issue.audio }
      print("Import, persistence and duplicate digest passed")
    } catch { exit(1) }
  }
}
