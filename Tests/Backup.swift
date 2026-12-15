import CryptoKit
import Foundation

@main struct BackupTests {
  static func check(_ condition: @autoclosure () throws -> Bool, line: Int = #line) throws {
    if try !condition() { fatalError("Failed backup check at line \(line)") }
  }
  static func rejects(_ operation: () throws -> Void, line: Int = #line) {
    do {
      try operation()
      fatalError("Expected rejection at line \(line)")
    } catch {}
  }
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    func file(_ name: String) -> URL { root.appending(path: name) }
    let db = try Vault(file("source"))
    var recording = Entry(
      kind: .recording, text: "Example", evidence: "never-restore.mp3",
      digest: "synthetic", finished: Date())
    recording.sourceFilename = "NotePin Test.mp3"
    recording.plaudReference = "Synthetic meeting"
    let span = Entry(kind: .span, text: "Remember synthetic junipers", source: recording.id, offset: 72)
    let note = Entry(kind: .note, text: "Linked", source: recording.id, offset: 72, anchor: span.id)
    let memory = Memory(
      text: "New preference", status: .confirmed, sources: [SourceRef(entry: span.id, quote: span.text, label: "Test")],
      history: [Revision(text: "Old preference", until: Date(), reason: "Test")])
    let chat = Conversation(title: "Example chat")
    let message = Message(
      conversation: chat.id, role: .assistant, text: "Answer",
      citations: [Citation(id: span.id, label: "Example", detail: "1:12", kind: "span")])
    var rule = Rule(name: "Test rule")
    rule.mode = .automatic
    let states: [Stage] = [.checking, .queued, .review, .verified, .blocked, .shadow, .submitted, .declined, .closed]
    try db.transaction {
      for e in [recording, span, note] { try db.save(e) }
      for state in states {
        var action = Entry(kind: .action, text: "Test", state: state)
        action.connector = "dummy-server"
        action.arguments = "private-arguments"
        action.result = "private-response"
        try db.save(action)
        try db.save(Entry(kind: .task, text: "Test", project: "private-list", state: state, automatic: true))
      }
      for i in 0..<1800 {
        try db.save(
          Entry(kind: .span, text: "Synthetic transcript segment \(i)", source: recording.id, offset: Double(i)))
      }
      try db.put(memory)
      try db.put(chat)
      try db.put(message)
      try db.put(rule)
      try db.put(Voice(name: "private-voice", embedding: [123]))
      try db.put(Connection(kind: .mcp, name: "private-connection"))
    }
    try check(recording.mayReleaseAudio(matching: "synthetic", rows: [span]))
    try check(!recording.mayReleaseAudio(matching: "different", rows: [span]))
    try check(
      !recording.mayReleaseAudio(
        matching: "synthetic", rows: [span, Entry(kind: .task, text: "Review", source: recording.id, state: .review)]))
    var captured = recording
    captured.origin = "Recorded here"
    try check(!captured.mayReleaseAudio(matching: "synthetic", rows: [span]))
    let text = RecoveryKey.generate()
    let key = try RecoveryKey.parse(text)
    let original = file("test.atbk")
    let info = try db.snapshot(to: original, key: key, preferences: Preferences(alias: "Test"))
    let bytes = try Data(contentsOf: original)
    try check(bytes.range(of: Data("junipers".utf8)) == nil)
    try Archive.read(original, key: key) { row in
      let line = String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
      try check(!line.contains("private-") && !line.contains("never-restore"))
    }
    let target = try Vault(file("new"))
    rejects { _ = try target.restore(from: original, key: RecoveryKey.parse(RecoveryKey.generate())) }
    var damaged = bytes
    damaged[damaged.count - 40] ^= 1
    for bad in [damaged, bytes.dropLast(36), bytes.prefix(100), bytes + Data([1])] {
      try bad.write(to: file("bad"))
      rejects { _ = try target.restore(from: file("bad"), key: key) }
      try target.requireEmpty()
      try check(target.lexical("junipers").isEmpty)
    }
    let future = try Archive.Writer(file("future"), key: key)
    try future.append(.manifest(Snapshot(version: 42, change: 0, preferences: Preferences())))
    try future.finish()
    rejects { _ = try target.restore(from: file("future"), key: key) }
    let restored = try target.restore(from: original, key: key)
    try check(restored == info)
    let restart = try Vault(file("new"))
    let rows = try restart.load()
    try check(rows.count == db.load().count)
    try check(rows.first { $0.id == recording.id }?.evidence == nil)
    try check(rows.first { $0.id == recording.id }?.plaudReference == recording.plaudReference)
    try check(rows.first { $0.id == note.id }?.anchor == span.id)
    try check(restart.lexical("junipers").first?.id == span.id)
    try check(restart.all(Memory.self) == [memory] && restart.all(Message.self) == [message])
    try check(restart.all(Rule.self).first?.enabled == false && restart.all(Rule.self).first?.mode == .review)
    try check(restart.all(Voice.self).isEmpty && restart.all(Connection.self).isEmpty)
    for var job in rows where job.kind == .task || job.kind == .action {
      try check(!job.inFlight && job.state != .blocked && job.state != .review && job.archivedState != nil)
      job.state = .queued
      rejects { _ = try restart.claim(job) }
    }
    rejects { _ = try restart.restore(from: original, key: key) }
    try check(restart.load().count == rows.count)
    try check(restart.change > 1)
    print("Encrypted multi-frame restore, rollback, receipts, search, linked history and audio safeguards passed")
    let old = LegacyExport(
      items: try db.load(), memories: [memory], conversations: [chat], messages: [message], rules: [rule])
    let enc = JSONEncoder()
    enc.dateEncodingStrategy = .iso8601
    try enc.encode(old).write(to: file("v2.json"))
    let legacy = try Vault(file("legacy"))
    _ = try legacy.restore(from: file("v2.json"), key: nil, legacy: true)
    try check(legacy.load().count == rows.count && !legacy.load().contains(where: \.inFlight))
    try legacy.execute("PRAGMA user_version=1; DROP TABLE changes;")
    let migrated = try Vault(file("legacy"))
    let token = try migrated.change
    try migrated.save(Entry(kind: .note, text: "After migration"))
    try check(migrated.change > token && migrated.load().count == rows.count + 1)
    try migrated.execute("PRAGMA user_version=999")
    rejects { _ = try Vault(file("legacy")) }
    print("Legacy v2 import, SQLite upgrade, forward version refusal passed")
    let folder = file("destination")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let receipt = BackupCopy(created: info.created, digest: try Archive.digest(original))
    try bytes.prefix(50).write(to: folder.appending(path: "abandoned.partial"))
    rejects { try receipt.publish(from: file("bad"), into: folder) }
    try receipt.publish(from: original, into: folder)
    try receipt.publish(from: original, into: folder)
    try check(fm.contentsOfDirectory(atPath: folder.path).count == 2)
    let versions = (0..<900).map {
      BackupCopy(created: info.created.addingTimeInterval(-Double($0) * 86400), digest: String($0))
    }
    let expired = BackupCopy.expired(versions)
    try check(expired.count > 850 && !expired.contains(versions[6]))
    if let out = CommandLine.arguments.dropFirst().first {
      // Synthetic interoperability fixture only. Never log or pass a real key in arguments.
      let dest = URL(fileURLWithPath: out, isDirectory: true)
      try fm.createDirectory(at: dest, withIntermediateDirectories: true)
      try receipt.publish(from: original, into: dest)
      try Data(text.utf8).write(to: dest.appending(path: "synthetic-key"))
    }
    print("Interrupted transfer, idempotent readback and retention passed")
  }
}
