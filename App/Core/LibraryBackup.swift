import CryptoKit
import Foundation

nonisolated struct Preferences: Codable, Equatable, Sendable {
  var name = ""
  var alias = "Memo"
  var appearance = "dark"
  var summariesOff: Bool?
  var fingerprints: [String] = []
}

nonisolated struct Snapshot: Codable, Equatable, Sendable {
  var version = 1
  var created = Date()
  var change: Int
  var preferences: Preferences
}

nonisolated enum BackupRow: Codable, Sendable {
  case manifest(Snapshot)
  case item(Entry)
  case memory(Memory)
  case conversation(Conversation)
  case message(Message)
  case rule(Rule)
  /// Added in 0.5. Older readers reject an archive that contains one instead of dropping it.
  case topic(Topic)
}

nonisolated extension Entry {
  var portable: Entry {
    var e = self
    if kind == .recording { e.evidence = nil; e.importKey = nil }
    if kind == .action || kind == .task {
      // Do not export arbitrary server payloads, service replies or opaque account identifiers.
      e.arguments = nil
      e.result = nil
      e.project = nil
      e.remote = nil
      if isServerAction { e.text = "Connected app request" }
    }
    return e
  }

  func restored() throws -> Entry {
    var e = portable
    guard revision > 0, revision < Int.max, offset >= 0, offset < 1e10,
      (0..<1e10).contains(duration ?? 0)
    else { throw BackupError.invalid }
    e.copyMatched = nil
    if kind == .action || kind == .task {
      if e.archivedState == nil { e.archivedState = state }
      if ![.verified, .declined, .submitted].contains(state) { e.state = .closed }
      e.reason = "Restored history. Check the destination before making a new request."
    } else if state != .ready {
      guard kind == .recording, state == .processing || state == .failed else { throw BackupError.invalid }
      e.state = .failed
    }
    return e
  }
}

nonisolated extension Rule {
  var portable: Rule {
    var r = self
    r.destination = nil
    r.destinationName = nil
    return r
  }
}

nonisolated extension Vault {
  var change: Int { get throws { try scalar("SELECT token FROM changes") } }

  func snapshot(to url: URL, key: SymmetricKey, preferences: Preferences) throws -> Snapshot {
    let writer = try Archive.Writer(url, key: key)
    var snapshot = Snapshot(change: 0, preferences: preferences)
    try transaction(readOnly: true) {
      snapshot.change = try change
      try writer.append(.manifest(snapshot))
      try visit(Entry.self, table: "items") { try writer.append(.item($0.portable)) }
      try visit(Memory.self, table: Memory.table) { try writer.append(.memory($0)) }
      try visit(Conversation.self, table: Conversation.table) { try writer.append(.conversation($0)) }
      try visit(Message.self, table: Message.table) { try writer.append(.message($0)) }
      try visit(Rule.self, table: Rule.table) { try writer.append(.rule($0.portable)) }
      try visit(Topic.self, table: Topic.table) { try writer.append(.topic($0)) }
    }
    try writer.finish()
    try Archive.read(url, key: key) { _ in }
    return snapshot
  }

  func requireEmpty() throws {
    for table in ["items"] + Vault.tables where table != Connection.table {
      guard try scalar("SELECT EXISTS(SELECT 1 FROM \(table))") == 0 else { throw BackupError.occupied }
    }
    let connected = try all(Connection.self)
    guard connected.allSatisfy({ $0.kind == .apple }) else { throw BackupError.occupied }
  }

  // Rebuild the search index from typed rows. No database, SQL, access grants,
  // file paths or live outbox state from the source can be installed.
  func restore(from url: URL, key: SymmetricKey?, legacy: Bool = false) throws -> Snapshot {
    var manifest: Snapshot?
    try transaction {
      try requireEmpty()
      func insert(_ row: BackupRow) throws {
        try Task.checkCancellation()
        if case .manifest(let info) = row {
          guard manifest == nil else { throw BackupError.invalid }
          guard info.version == 1 else { throw BackupError.newer }
          manifest = info
          return
        }
        guard manifest != nil else { throw BackupError.invalid }
        switch row {
        case .manifest: throw BackupError.invalid
        case .item(let e): try save(e.restored(), restoring: true)
        case .memory(let m): try put(m, inserting: true)
        case .conversation(let c): try put(c, inserting: true)
        case .message(var m):
          m.failed = false
          m.provider = nil
          try put(m, inserting: true)
        case .rule(var r):
          r = r.portable
          r.enabled = false
          r.mode = .review
          try put(r, inserting: true)
        case .topic(let t):
          guard t.start >= 0, t.end > t.start, t.end < 1e7 else { throw BackupError.invalid }
          try put(t, inserting: true)
        }
      }
      if legacy {
        try LegacyExport.read(url, consume: insert)
      } else {
        guard let key else { throw BackupError.key }
        try Archive.read(url, key: key, consume: insert)
      }
      guard manifest != nil else { throw BackupError.invalid }
      for var c in try all(Connection.self) {
        c.enabled = false
        c.useInChat = false
        try put(c)
      }
      try Task.checkCancellation()
    }
    guard let manifest else { throw BackupError.invalid }
    return manifest
  }
}

// The existing, explicitly selected afterthought.v2 readable export. It has no
// authenticity guarantee and is never treated as an encrypted archive.
nonisolated struct LegacyExport: Codable {
  var format = "afterthought.v2"
  var exported = Date()
  var items: [Entry]
  var memories: [Memory]
  var conversations: [Conversation]
  var messages: [Message]
  var rules: [Rule]
  var topics: [Topic]?

  static func read(_ url: URL, consume: (BackupRow) throws -> Void) throws {
    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard size > 0 && size <= 64 * 1024 * 1024 else { throw BackupError.invalid }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let old = try decoder.decode(Self.self, from: Data(contentsOf: url))
    guard old.format == "afterthought.v2" else { throw BackupError.newer }
    try consume(.manifest(Snapshot(created: old.exported, change: 0, preferences: Preferences())))
    for e in old.items.reversed() { try consume(.item(e)) }
    for m in old.memories.reversed() { try consume(.memory(m)) }
    for c in old.conversations { try consume(.conversation(c)) }
    for m in old.messages { try consume(.message(m)) }
    for r in old.rules { try consume(.rule(r)) }
    for t in old.topics ?? [] { try consume(.topic(t)) }
  }
}
