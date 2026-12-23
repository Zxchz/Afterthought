import Foundation
import SQLite3

nonisolated enum Issue: String, LocalizedError {
  case storage = "Storage unavailable. Unlock your device and check available space."
  case stale = "This item changed. Reopen it before trying again."
  case audio = "Can’t read this audio. Choose a playable recording with speech."
  case unavailable = "English transcription isn’t available on this device yet."
  case network = "Couldn’t reach the service. Check your connection and credentials."
  case duplicate = "This recording is already in your library."
  var errorDescription: String? { rawValue }
}

nonisolated struct Remote: Codable, Sendable {
  var id: String
  var projectId: String
  var title: String
  var content: String?
  var dueDate: String?
  var isAllDay: Bool?
  var timeZone: String?
}

/// Persisted raw values. Never rename a case: stored rows decode by raw value.
nonisolated enum Kind: String, Codable, Sendable { case recording, note, task, span, bookmark, action }

/// Persisted raw values. Never rename a case. User-facing wording lives in `Stage.label`.
nonisolated enum Stage: String, Codable, Sendable {
  case closed = "Closed without verification"
  case ready = "Saved"
  case processing = "Waiting for transcription"
  case failed = "Scan interrupted"
  case review = "Review"
  case queued = "Queued"
  case checking = "Needs verification"
  case verified = "Verified in TickTick"
  case blocked = "Check connection"
  case submitted = "Submitted"
  case declined = "Declined"
  case shadow = "Would run"
}

/// One durable row. Recordings, transcript spans, notes, bookmarks and outbox operations share it
/// so that source offsets, revisions and deletion propagate through one table.
nonisolated struct Entry: Identifiable, Codable, Hashable, Sendable {
  var id = UUID().uuidString
  var kind: Kind
  var text: String
  var source: String?
  var offset: Double = 0
  var created = Date()
  var project: String?
  var state: Stage = .ready
  var due: Date?
  var zone = TimeZone.current.identifier
  var remote: String?
  var evidence: String?
  var digest: String?
  var revision = 0
  var finished: Date?
  var checked: Date?
  var automatic: Bool?
  var original: String?
  var anchor: String?
  // Added in schema 1. Optional so older rows decode unchanged.
  var speaker: String?
  var connector: String?
  var tool: String?
  var arguments: String?
  var result: String?
  var summary: String?
  var duration: Double?
  var origin: String?
  var sourceFilename: String?
  var plaudReference: String?
  var copyMatched: Date?
  /// When the local audio was removed after transcription because another copy keeps it.
  var audioReleased: Date?
  var archivedState: Stage?
  var summaryPartial: Bool?
  var captured: Date?
  var rule: String?
  var reason: String?
  // Added in schema 3. Where a transcript line ends, when the recognizer reported it.
  var until: Double?
  /// Minimum reported word confidence when the recognizer provides it.
  var speechConfidence: Double?
  /// Local engine used for recording checkpoints and transcript spans.
  var speechEngine: String?
  /// Missing on recordings saved before the local memory pass.
  var memoryScanVersion: Int?
  /// Fingerprint of the import source (never its name), saved in the same transaction as the
  /// recording so an interrupted import is reconciled instead of repeated.
  var importKey: String?
  /// Moments in this recording the owner dismissed from the first screen, in seconds. Missing on
  /// recordings saved before finds.
  var dismissedFinds: [Double]?
  /// What an allowed language model picked from this recording to show.
  var findReview: FindReview?

  var isAppleRead: Bool { connector == "apple" && (tool == "calendar_events" || tool == "open_reminders") }
  var isServerAction: Bool {
    kind == .action && connector != nil && !["apple", "note", "memory", "rules", "ticktick"].contains(connector ?? "")
  }
  var marker: String { "Memo-" + id }
  var stamp: String { Entry.stamp(offset) }
  static func stamp(_ t: Double) -> String {
    let s = Int(t)
    return s >= 3600
      ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
      : String(format: "%d:%02d", s / 60, s % 60)
  }
  var dateFormat: DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: zone)
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
    return f
  }
  /// A request title worth approving: at least two letters after trimming.
  var hasMeaningfulTitle: Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).filter(\.isLetter).count >= 2
  }
  /// True while the outbox may still dispatch or reconcile this row.
  var inFlight: Bool { state == .queued || state == .checking }
  func match(_ rows: [Remote]) -> Remote? {
    let candidates = rows.filter { $0.content == marker }
    guard candidates.count == 1, let r = candidates.first, r.projectId == project, r.title == text,
      !r.id.isEmpty
    else { return nil }
    if let due {
      guard let raw = r.dueDate, let d = dateFormat.date(from: raw),
        abs(d.timeIntervalSince(due)) < 1, r.timeZone == zone, r.isAllDay != true
      else { return nil }
    } else if r.dueDate != nil {
      return nil
    }
    return r
  }
  static func cue(_ phrase: String) -> Bool {
    let s = phrase.lowercased()
    return [
      "ticktick", "tick tick", "tic tic", "remind me", "to-do", "to do list",
      "add it to", "bookmark this", "reminders", "remember that",
    ].contains { !$0.isEmpty && s.contains($0) }
  }
}

/// A typed record stored as versioned JSON in its own table.
nonisolated protocol Record: Codable, Identifiable, Sendable where ID == String {
  static var table: String { get }
  /// Text indexed for literal search, or nil to skip indexing.
  var searchable: String? { get }
}
nonisolated extension Record { var searchable: String? { nil } }

/// The decoded library, built off the main actor and handed over in one assignment.
nonisolated struct LibrarySnapshot: Sendable {
  var rows = [Entry]()
  var memories = [Memory]()
  var conversations = [Conversation]()
  var messages = [Message]()
  var connections = [Connection]()
  var rules = [Rule]()
  var voices = [Voice]()
  var topics = [Topic]()
}

nonisolated struct Hit: Sendable, Hashable {
  let id: String
  let kind: String
  let rank: Double
}

// One connection per owner. All app mutations are serialized on the main actor.
nonisolated final class Vault {
  private var handle: OpaquePointer?
  let dir: URL
  /// 4: memories may carry the imported basis, which older apps can't decode, so they refuse the
  /// store as newer instead of failing to load it. No table changes.
  static let schema = 4
  static let tables = ["memories", "conversations", "messages", "connections", "rules", "speakers", "topics"]
  init(_ dir: URL) throws {
    self.dir = dir
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    #if os(iOS)
      try FileManager.default.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: dir.path)
      var path = dir
      var v = URLResourceValues()
      v.isExcludedFromBackup = true
      try path.setResourceValues(v)
    #endif
    guard sqlite3_open(dir.appending(path: "memo.sqlite").path, &handle) == SQLITE_OK else {
      throw Issue.storage
    }
    sqlite3_busy_timeout(handle, 4000)
    #if os(iOS)
      // Background transcription and locked recording need the store after first unlock.
      for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasPrefix("memo.sqlite") {
        try? FileManager.default.setAttributes(
          [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
          ofItemAtPath: dir.appending(path: name).path)
      }
    #endif
    try execute(
      "PRAGMA journal_mode=WAL; PRAGMA secure_delete=ON; PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY, body BLOB NOT NULL, version INTEGER NOT NULL);"
    )
    try migrate()
  }
  deinit { sqlite3_close(handle) }

  /// A second, read-only connection for loading the library away from the main actor. It never
  /// migrates or writes, and WAL lets it read while the owner's connection commits.
  init(reading dir: URL) throws {
    self.dir = dir
    guard sqlite3_open_v2(dir.appending(path: "memo.sqlite").path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK
    else { sqlite3_close(handle); handle = nil; throw Issue.storage }
    sqlite3_busy_timeout(handle, 4000)
    let version = try scalar("PRAGMA user_version")
    guard version <= Vault.schema else { throw BackupError.newer }
    guard version == Vault.schema else { throw Issue.storage }
  }

  /// Changes whenever another connection commits, such as a Shortcut or a restore. This
  /// connection's own commits leave it unchanged, so compare it only on the same open handle.
  func dataVersion() throws -> Int { try scalar("PRAGMA data_version") }

  /// Rows this connection has changed since it opened. Any local write moves it.
  var localChanges: Int { Int(sqlite3_total_changes64(handle)) }

  /// Every library record from one consistent read transaction.
  func snapshot() throws -> LibrarySnapshot {
    var s = LibrarySnapshot()
    try transaction(readOnly: true) {
      s.rows = try load()
      s.memories = try all(Memory.self)
      s.conversations = try all(Conversation.self)
      s.messages = try all(Message.self).sorted { $0.created < $1.created }
      s.connections = try all(Connection.self).sorted { $0.created < $1.created }
      s.rules = try all(Rule.self).sorted { $0.created < $1.created }
      s.voices = try all(Voice.self)
      s.topics = try all(Topic.self).sorted { ($0.recording, $0.start) < ($1.recording, $1.start) }
    }
    return s
  }

  /// Additive, idempotent migrations. Never drops or rewrites existing rows.
  private func migrate() throws {
    let current = try scalar("PRAGMA user_version")
    guard current <= Vault.schema else { throw BackupError.newer }
    guard current < Vault.schema else { return }
    try transaction {
      if current < 1 {
        for t in Vault.tables {
          try execute(
            "CREATE TABLE IF NOT EXISTS \(t)(id TEXT PRIMARY KEY, body BLOB NOT NULL, updated REAL NOT NULL);"
          )
        }
        try execute(
          "CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(id UNINDEXED, kind UNINDEXED, body, tokenize='porter unicode61');"
        )
        for e in try load() { try index(e) }
      }
      if current < 2 {
        try execute("CREATE TABLE IF NOT EXISTS changes(token INTEGER NOT NULL); INSERT INTO changes SELECT 1 WHERE NOT EXISTS(SELECT 1 FROM changes);")
        for table in ["items", "memories", "conversations", "messages", "rules"] {
          for operation in ["INSERT", "UPDATE", "DELETE"] {
            try execute("CREATE TRIGGER IF NOT EXISTS track_\(table)_\(operation) AFTER \(operation) ON \(table) BEGIN UPDATE changes SET token=token+1; END")
          }
        }
      }
      if current < 3 {
        // Conversations found inside recordings. Additive: existing rows are untouched and an
        // older app refuses this file instead of misreading it.
        try execute("CREATE TABLE IF NOT EXISTS topics(id TEXT PRIMARY KEY, body BLOB NOT NULL, updated REAL NOT NULL);")
        for operation in ["INSERT", "UPDATE", "DELETE"] {
          try execute("CREATE TRIGGER IF NOT EXISTS track_topics_\(operation) AFTER \(operation) ON topics BEGIN UPDATE changes SET token=token+1; END")
        }
      }
      try execute("PRAGMA user_version=\(Vault.schema)")
    }
  }
  func execute(_ sql: String) throws {
    guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw Issue.storage }
  }
  func scalar(_ sql: String) throws -> Int {
    var p: OpaquePointer?
    guard sqlite3_prepare_v2(handle, sql, -1, &p, nil) == SQLITE_OK else { throw Issue.storage }
    defer { sqlite3_finalize(p) }
    guard sqlite3_step(p) == SQLITE_ROW else { throw Issue.storage }
    return Int(sqlite3_column_int64(p, 0))
  }
  private var depth = 0
  func transaction(readOnly: Bool = false, _ work: () throws -> Void) throws {
    if depth > 0 { return try work() }
    try execute(readOnly ? "BEGIN" : "BEGIN IMMEDIATE")
    depth += 1
    defer { depth -= 1 }
    do {
      try work()
      try execute("COMMIT")
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }
  private static let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

  // MARK: Entries

  func load() throws -> [Entry] {
    var p: OpaquePointer?
    guard
      sqlite3_prepare_v2(handle, "SELECT body FROM items ORDER BY rowid DESC", -1, &p, nil)
        == SQLITE_OK
    else { throw Issue.storage }
    defer { sqlite3_finalize(p) }
    var list = [Entry]()
    let decoder = JSONDecoder()
    while true {
      let rc = sqlite3_step(p)
      if rc == SQLITE_DONE { return list }
      guard rc == SQLITE_ROW, let b = sqlite3_column_blob(p, 0) else { throw Issue.storage }
      list.append(
        try decoder.decode(Entry.self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(p, 0)))))
    }
  }
  func save(_ item: Entry, delete: Bool = false, restoring: Bool = false) throws {
    if depth == 0 { return try transaction { try save(item, delete: delete, restoring: restoring) } }
    var p: OpaquePointer?
    let sql =
      delete
      ? "DELETE FROM items WHERE id=?1 AND version=?3"
      : item.revision == 0 || restoring
        ? (restoring ? "INSERT INTO items VALUES(?1,?2,?3)" : "INSERT INTO items VALUES(?1,?2,1)")
        : "UPDATE items SET body=?2,version=version+1 WHERE id=?1 AND version=?3"
    guard sqlite3_prepare_v2(handle, sql, -1, &p, nil) == SQLITE_OK else { throw Issue.storage }
    defer { sqlite3_finalize(p) }
    var next = item
    if !restoring { next.revision += 1 }
    sqlite3_bind_text(p, 1, item.id, -1, Vault.copy)
    if !delete {
      let data = try JSONEncoder().encode(next)
      _ = data.withUnsafeBytes {
        sqlite3_bind_blob(p, 2, $0.baseAddress, Int32(data.count), Vault.copy)
      }
    }
    if restoring || item.revision > 0 { sqlite3_bind_int64(p, 3, Int64(item.revision)) }
    guard sqlite3_step(p) == SQLITE_DONE, sqlite3_changes(handle) == 1 else { throw Issue.stale }
    if delete { try unindex(item.id) } else { try index(next, inserting: restoring || item.revision == 0) }
  }
  private func index(_ e: Entry, inserting: Bool = false) throws {
    guard [.span, .note, .recording, .bookmark].contains(e.kind) else { return }
    var body = e.text
    if let s = e.summary { body += "\n" + s }
    try reindex(id: e.id, kind: e.kind.rawValue, body: body, inserting: inserting)
  }
  func claim(_ item: Entry) throws -> Entry {
    guard item.archivedState == nil, item.state == .queued, item.revision > 0 else { throw Issue.stale }
    var attempt = item
    attempt.state = .checking
    try save(attempt)
    attempt.revision += 1
    return attempt
  }

  // MARK: Typed records

  func all<T: Record>(_ type: T.Type) throws -> [T] {
    var list = [T]()
    try visit(type, table: T.table, order: "updated DESC") { list.append($0) }
    return list
  }

  // Snapshot readers must fail on a damaged row or interrupted SELECT, never skip it.
  func visit<T: Decodable>(_ type: T.Type, table: String, order: String = "rowid",
                           _ body: (T) throws -> Void) throws {
    var p: OpaquePointer?
    guard sqlite3_prepare_v2(handle, "SELECT body FROM \(table) ORDER BY \(order)", -1, &p, nil) == SQLITE_OK
    else { throw Issue.storage }
    defer { sqlite3_finalize(p) }
    let decoder = JSONDecoder()
    while true {
      let rc = sqlite3_step(p)
      if rc == SQLITE_DONE { return }
      guard rc == SQLITE_ROW, let b = sqlite3_column_blob(p, 0) else { throw Issue.storage }
      try body(decoder.decode(T.self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(p, 0)))))
    }
  }
  func put<T: Record>(_ record: T, inserting: Bool = false) throws {
    if depth == 0 { return try transaction { try put(record, inserting: inserting) } }
    let verb = inserting ? "INSERT" : "INSERT OR REPLACE"
    var p: OpaquePointer?
    guard
      sqlite3_prepare_v2(
        handle, "\(verb) INTO \(T.table)(id, body, updated) VALUES(?1,?2,?3)", -1, &p,
        nil) == SQLITE_OK
    else { throw Issue.storage }
    defer { sqlite3_finalize(p) }
    let data = try JSONEncoder().encode(record)
    sqlite3_bind_text(p, 1, record.id, -1, Vault.copy)
    _ = data.withUnsafeBytes {
      sqlite3_bind_blob(p, 2, $0.baseAddress, Int32(data.count), Vault.copy)
    }
    sqlite3_bind_double(p, 3, Date().timeIntervalSince1970)
    guard sqlite3_step(p) == SQLITE_DONE else { throw Issue.storage }
    if let text = record.searchable {
      try reindex(id: record.id, kind: T.table, body: text, inserting: inserting)
    }
  }
  func remove<T: Record>(_ type: T.Type, id: String) throws {
    if depth == 0 { return try transaction { try remove(type, id: id) } }
    var p: OpaquePointer?
    guard
      sqlite3_prepare_v2(handle, "DELETE FROM \(T.table) WHERE id=?1", -1, &p, nil) == SQLITE_OK
    else { throw Issue.storage }
    defer { sqlite3_finalize(p) }
    sqlite3_bind_text(p, 1, id, -1, Vault.copy)
    guard sqlite3_step(p) == SQLITE_DONE else { throw Issue.storage }
    try unindex(id)
  }

  // MARK: Full-text index

  private func reindex(id: String, kind: String, body: String, inserting: Bool) throws {
    if !inserting { try unindex(id) }
    var p: OpaquePointer?
    guard
      sqlite3_prepare_v2(handle, "INSERT INTO search(id, kind, body) VALUES(?1,?2,?3)", -1, &p, nil)
        == SQLITE_OK
    else { throw Issue.storage }
    defer { sqlite3_finalize(p) }
    sqlite3_bind_text(p, 1, id, -1, Vault.copy)
    sqlite3_bind_text(p, 2, kind, -1, Vault.copy)
    sqlite3_bind_text(p, 3, body, -1, Vault.copy)
    guard sqlite3_step(p) == SQLITE_DONE else { throw Issue.storage }
  }
  private func unindex(_ id: String) throws {
    var p: OpaquePointer?
    guard sqlite3_prepare_v2(handle, "DELETE FROM search WHERE id=?1", -1, &p, nil) == SQLITE_OK
    else { throw Issue.storage }
    defer { sqlite3_finalize(p) }
    sqlite3_bind_text(p, 1, id, -1, Vault.copy)
    guard sqlite3_step(p) == SQLITE_DONE else { throw Issue.storage }
  }
  /// Words that match almost every line and would drown the ones that carry meaning.
  static let stopwords: Set<String> = [
    "a", "an", "and", "are", "as", "at", "be", "but", "by", "can", "could", "did", "do", "does",
    "for", "from", "had", "has", "have", "how", "i", "if", "in", "into", "is", "it", "its", "me",
    "my", "of", "on", "or", "our", "say", "said", "so", "than", "that", "the", "their", "them",
    "then", "there", "these", "they", "this", "to", "was", "we", "were", "what", "when", "where",
    "which", "who", "whom", "why", "will", "with", "would", "you", "your", "about", "tell", "any",
  ]
  /// Search terms from free text: lowercased words, stopwords removed unless nothing else is left.
  static func terms(_ query: String) -> [String] {
    let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
      .map(String.init).filter { $0.count > 1 }
    let meaningful = words.filter { !stopwords.contains($0) }
    return Array((meaningful.isEmpty ? words : meaningful).prefix(12))
  }
  /// BM25 candidates. Every query term is quoted, so user text cannot inject FTS syntax.
  func lexical(_ query: String, limit: Int = 40) -> [Hit] {
    let terms = Vault.terms(query)
    guard !terms.isEmpty else { return [] }
    return lexical(match: terms.map { "\"\($0)\"*" }.joined(separator: " OR "), limit: limit)
  }

  /// Runs an FTS5 match expression built from quoted terms only.
  func lexical(match: String, limit: Int) -> [Hit] {
    var p: OpaquePointer?
    guard
      sqlite3_prepare_v2(
        handle, "SELECT id, kind, bm25(search) FROM search WHERE search MATCH ?1 ORDER BY 3 LIMIT ?2",
        -1, &p, nil) == SQLITE_OK
    else { return [] }
    defer { sqlite3_finalize(p) }
    sqlite3_bind_text(p, 1, match, -1, Vault.copy)
    sqlite3_bind_int(p, 2, Int32(limit))
    var hits = [Hit]()
    while sqlite3_step(p) == SQLITE_ROW {
      guard let id = sqlite3_column_text(p, 0), let kind = sqlite3_column_text(p, 1) else {
        continue
      }
      hits.append(
        Hit(id: String(cString: id), kind: String(cString: kind), rank: sqlite3_column_double(p, 2)))
    }
    return hits
  }
}

// Only called from a deliberate, authenticated request. Never pass recording text here.
nonisolated enum DirectRule {
  static let blocked: Set<String> = [
    "not", "never", "no", "ignore", "cancel", "instead", "yesterday", "today", "tomorrow",
    "tonight", "by", "due", "before", "after", "at", "next", "monday", "tuesday", "wednesday",
    "thursday", "friday", "saturday", "sunday", "send", "delete", "share", "and", "said", "if",
    "already", "add", "don't", "dont", "stop", "unless", "except", "maybe", "actually", "without",
  ]
  static func proposal(
    _ input: String, alias: String, project: String, history: [Entry], now: Date = Date(),
    destination: String = "ticktick"
  ) -> Entry? {
    let prefix = alias.lowercased().trimmingCharacters(in: .whitespaces)
    let normalized = input.lowercased().replacingOccurrences(of: ", ", with: " ")
    let suffix = " to " + destination
    guard prefix.count >= 3, normalized.hasPrefix(prefix + " add "),
      normalized.hasSuffix(suffix), input.count <= 130
    else { return nil }
    let title = String(
      input.dropLast(suffix.count).split(separator: " ", omittingEmptySubsequences: true)
        .dropFirst(prefix.split(separator: " ").count + 1).joined(separator: " "))
    let words = Set(title.lowercased().split(separator: " ").map(String.init))
    guard title.count >= 3, title.allSatisfy({ $0.isLetter || $0 == " " }),
      words.isDisjoint(with: blocked),
      !history.contains(where: {
        ($0.kind == .task || $0.kind == .action) && $0.text.lowercased() == title.lowercased()
          && now.timeIntervalSince($0.created) < 86400
      }),
      history.filter({ $0.automatic == true && now.timeIntervalSince($0.created) < 86400 }).count
        < 5
    else { return nil }
    return Entry(
      kind: .task, text: title, created: now, project: project, state: .queued, automatic: true)
  }
}

nonisolated enum Review {
  /// Titles that end in a period without ending a sentence.
  static let abbreviations = ["Mr.", "Mrs.", "Ms.", "Dr.", "St.", "Prof.", "Jr.", "Sr.", "vs.", "etc.", "e.g.", "i.e."]
  static func abbreviated(_ text: String) -> Bool {
    abbreviations.contains { text.hasSuffix(" " + $0) || text == $0 }
  }
  // Suggestions are always editable. A quoted command is never an authorization.
  static func title(_ quote: String) -> String {
    var normalized = quote.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    // "Mr. Patel" must not end the request at "Mr".
    for a in abbreviations { normalized = normalized.replacingOccurrences(of: a + " ", with: String(a.dropLast()) + "\u{2024} ") }
    guard
      normalized.range(
        of: #"(?i)\b(don't|never|ignore|cancel|not|if|said|already)\b"#, options: .regularExpression
      ) == nil
    else { return "" }
    for pattern in [
      #"(?i)\badd (.{2,90}?) to (?:my )?(?:tick ?tick|tic tic|to.do list|reminders)\b"#,
      #"(?i)\bi have (?:an? )?([a-z ]{2,65}) due\b"#, #"(?i)\bremind me to ([^.!?]{2,90})"#,
    ] {
      guard let re = try? NSRegularExpression(pattern: pattern),
        let result = re.firstMatch(
          in: normalized, range: NSRange(normalized.startIndex..., in: normalized)),
        let r = Range(result.range(at: 1), in: normalized)
      else { continue }
      let title = String(normalized[r]).replacingOccurrences(of: "\u{2024}", with: ".")
      if !["it", "this", "that"].contains(title.lowercased()) {
        return title.prefix(1).uppercased() + title.dropFirst()
      }
    }
    return ""
  }
  static func suggestions(_ parts: [Entry], prior: [Entry], source: String)
    -> [Entry]
  {
    let context = prior + parts
    var result = [Entry]()
    var anchors = Set<String>()
    for i in prior.count..<context.count {
      let s = context[i]
      // Unclear speech, such as a video playing nearby, never proposes a task.
      guard Clarity.isClear(s) else { continue }
      let joined = i > 0 ? context[i - 1].text + " " + s.text : s.text
      guard
        Entry.cue(s.text)
          || (i > 0 && !Entry.cue(context[i - 1].text)
            && Entry.cue(joined))
      else { continue }
      let quote = context[max(0, i - 2)...min(i + 2, context.count - 1)].map(\.text).joined(
        separator: " ")
      let mark = s.text.localizedCaseInsensitiveContains("bookmark this")
      let proposed = mark ? quote : title(quote)
      // One spoken request may place the invocation and destination in separate ASR segments.
      if let last = result.last, s.offset - last.offset < 6,
        last.evidence == quote || last.text == proposed || proposed.isEmpty
          || proposed.lowercased().hasPrefix(last.text.lowercased()) || last.text.lowercased().hasPrefix(proposed.lowercased())
      {
        // The same request split across recognizer segments. Keep the more complete title.
        if proposed.count > last.text.count { result[result.count - 1].text = proposed }
        continue
      }
      // A cue with no request behind it ("a big to-do about", "she said add milk") is not a task.
      guard mark || !proposed.isEmpty else { continue }
      guard anchors.insert(s.id).inserted else { continue }
      var e = Entry(
        kind: mark ? .bookmark : .task, text: proposed, source: source, offset: s.offset,
        state: mark ? .ready : .review, evidence: quote, anchor: s.id)
      e.speaker = s.speaker
      result.append(e)
    }
    return result
  }
}
