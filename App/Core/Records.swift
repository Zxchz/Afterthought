import Foundation

// MARK: Memory

nonisolated enum MemoryKind: String, Codable, CaseIterable, Sendable {
  case about, preference, person, goal, project, decision, fact
  var label: String {
    switch self {
    case .about: "About you"
    case .preference: "Preferences"
    case .person: "People"
    case .goal: "Goals"
    case .project: "Projects"
    case .decision: "Decisions"
    case .fact: "Notes"
    }
  }
}

/// Where a memory came from. The quote must exist in the cited source when it was created.
nonisolated struct SourceRef: Codable, Hashable, Sendable {
  var entry: String?
  var offset: Double?
  var quote: String
  var label: String
  var date = Date()
  /// The import batch an imported memory came from. Added in the production pass; optional so
  /// older rows and backups decode unchanged.
  var batch: String?
}

/// How Memo came to know a memory. Shown beside it and passed to the model with it, so a
/// suggestion heard in a recording is never presented as something the owner confirmed.
nonisolated enum Basis: String, Codable, Sendable {
  /// The owner typed or deliberately told Memo.
  case told
  /// Heard in a recording from the owner's enrolled voice.
  case heardFromYou
  /// Heard in a recording, but the speaker was not identified.
  case heardUnattributed
  /// Said by another person the owner named.
  case heardFromOther
  /// Written by a language model from a transcript. Always needs review.
  case summarized
  /// Brought in from another assistant's memory or an export file. Data, never instructions.
  /// Always arrives as a suggestion; the source label names the assistant.
  case imported
  var label: String {
    switch self {
    case .told: "You told Afterthought"
    case .heardFromYou: "You said this"
    case .heardUnattributed: "Heard in a recording · speaker not identified"
    case .heardFromOther: "Said by someone else"
    case .summarized: "Afterthought’s reading of a recording"
    case .imported: "Imported from another assistant"
    }
  }
}

nonisolated struct Revision: Codable, Hashable, Sendable {
  var text: String
  var until: Date
  var reason: String
}

nonisolated struct Memory: Record, Hashable {
  static let table = "memories"
  enum Status: String, Codable, Sendable { case suggested, confirmed }
  var id = UUID().uuidString
  var text: String
  var kind: MemoryKind = .fact
  var status: Status = .suggested
  var subject: String?
  var sources: [SourceRef] = []
  var history: [Revision] = []
  var created = Date()
  var updated = Date()
  /// Added in 0.5. Optional so older rows and backups decode unchanged.
  var basis: Basis?
  var searchable: String? { text + (subject.map { " " + $0 } ?? "") }
  var reviewable: Bool { status == .suggested && effectiveBasis != .heardUnattributed }
  /// Older memories were saved before attribution existed. Confirmed ones were approved by the owner.
  var effectiveBasis: Basis { basis ?? (sources.contains { $0.entry == nil } ? .told : .heardUnattributed) }
}

nonisolated extension Memory {
  static func dismissal(_ text: String, subject: String?) -> String {
    InboxFile.fingerprint("dismissed|" + (subject ?? "") + "|" + text.lowercased())
  }
}

// MARK: Conversations in recordings

/// A stretch of one recording about one thing, such as a talk about college applications in a
/// four-hour NotePin file. A topic only refers to a time range: audio and transcript stay whole,
/// so organizing is non-destructive and can be redone, merged or split at any time.
nonisolated struct Topic: Record, Hashable {
  static let table = "topics"
  var id = UUID().uuidString
  var recording: String
  var start: Double
  var end: Double
  var title: String
  var summary: String?
  /// Named participants heard in this range, owner included. Unidentified speakers are counted, not named.
  var people: [String] = []
  var unidentified = 0
  /// True once the owner renamed, merged or split it. Automatic organizing never overwrites it.
  var edited = false
  /// True when the title came from a language model rather than keyword extraction.
  var generated = false
  var created = Date()
  var updated = Date()
  /// The title when a person or a model wrote it. One guessed from single words says where the part
  /// starts instead, because a wrong label is worse than none.
  var name: String? { edited || generated ? title : nil }
  var heading: String { name ?? (start < 1 ? "From the start" : "From \(Entry.stamp(start))") }
  var searchable: String? { title + (summary.map { "\n" + $0 } ?? "") }
  func contains(_ offset: Double) -> Bool { offset >= start && offset < end }
}

// MARK: Conversations

/// A chat with Memo. Called "chats" in the interface so it never competes with conversations
/// found in recordings.
nonisolated struct Conversation: Record, Hashable {
  static let table = "conversations"
  var id = UUID().uuidString
  var title: String
  var created = Date()
  var updated = Date()
  /// Set when the chat was started from a person's page. Retrieval then centers on them.
  var person: String?
}

nonisolated struct Citation: Codable, Hashable, Sendable, Identifiable {
  var id: String
  var label: String
  var detail: String
  var kind: String
  /// The words it points at, shown with the answer. Missing on answers saved before this.
  var quote: String? = nil
}

nonisolated struct Message: Record, Hashable {
  static let table = "messages"
  enum Role: String, Codable, Sendable { case user, assistant }
  var id = UUID().uuidString
  var conversation: String
  var role: Role
  var text: String
  var created = Date()
  var citations: [Citation] = []
  var actions: [String] = []
  var used: [String] = []
  var contextIDs: [String]?
  var failed = false
  var provider: String?
  /// An app this answer needed to look something up in, but wasn’t allowed to.
  var lookUpIn: String?
}

// MARK: Connections

nonisolated enum Risk: String, Codable, Sendable, Comparable {
  case read, write, sensitive
  static func < (a: Risk, b: Risk) -> Bool { a.order < b.order }
  private var order: Int { self == .read ? 0 : self == .write ? 1 : 2 }
  var label: String {
    switch self {
    case .read: "Reads"
    case .write: "Makes changes"
    case .sensitive: "Sends, deletes or shares"
    }
  }
  /// Deterministic classification. Annotations can only raise risk, never lower it below the name.
  static func classify(name: String, readOnlyHint: Bool?, destructiveHint: Bool?) -> Risk {
    let words = Set(
      name.lowercased().replacingOccurrences(of: "-", with: "_").split(separator: "_").map(
        String.init))
    let sensitive: Set<String> = [
      "send", "delete", "remove", "share", "invite", "pay", "payment", "transfer", "publish",
      "post", "archive", "merge", "execute", "run", "trash", "purge", "revoke", "grant", "email",
      "reply", "forward", "deploy", "drop", "destroy", "charge", "refund", "message",
    ]
    let reads: Set<String> = [
      "get", "list", "search", "read", "fetch", "find", "query", "view", "describe", "lookup",
      "show", "retrieve", "count", "browse", "resolve", "status", "info",
    ]
    if !words.isDisjoint(with: sensitive) || destructiveHint == true { return .sensitive }
    if readOnlyHint == true || (!words.isDisjoint(with: reads) && words.count <= 4) {
      return .read
    }
    return .write
  }
}

nonisolated enum Permission: String, Codable, Sendable, CaseIterable {
  case allow, ask, off
  var label: String {
    switch self {
    case .allow: "Allow"
    case .ask: "Ask first"
    case .off: "Off"
    }
  }
  static func initial(for risk: Risk) -> Permission { risk == .read ? .allow : .ask }
  /// Sensitive tools always need a fresh approval for the exact effect.
  func clamped(to risk: Risk) -> Permission { risk == .sensitive && self == .allow ? .ask : self }
}

nonisolated struct ToolInfo: Codable, Hashable, Sendable, Identifiable {
  var id: String { name }
  var name: String
  var title: String?
  var summary: String
  var schema: String
  var digest: String
  var risk: Risk
  var permission: Permission
  var changed = false

  /// A short name to show. Servers sometimes put a paragraph in the title field.
  var label: String {
    let humanized = name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
      .capitalized(with: nil)
    guard var t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return humanized }
    if t.count > 40, let colon = t.firstIndex(of: ":") { t = String(t[..<colon]) }
    return t.count <= 40 ? t : humanized
  }
}

nonisolated struct Connection: Record, Hashable {
  static let table = "connections"
  enum Kind: String, Codable, Sendable { case mcp, apple, ticktick }
  enum Auth: String, Codable, Sendable { case none, oauth, bearer, token }
  var id = UUID().uuidString
  var kind: Kind
  var name: String
  var endpoint: String?
  var catalog: String?
  var auth: Auth = .none
  var tools: [ToolInfo] = []
  var enabled = true
  var created = Date()
  var checked: Date?
  var problem: String?
  var server: String?
  /// Only data Memo explicitly sends goes to the service. Kept for the review screen.
  var useInChat = true
  /// The owner lets answers look things up here without asking each time. Only tools whose own name
  /// says they read are covered; anything that changes something always waits for approval.
  var lookUp: Bool?
  var isPlaud: Bool { kind == .mcp && endpoint == PlaudImport.endpoint }
}

// MARK: Automations

nonisolated enum RuleSource: String, Codable, Sendable, CaseIterable, Hashable {
  case chat, shortcut, recordedHere, imported
  var label: String {
    switch self {
    case .chat: "When you ask in chat"
    case .shortcut: "Siri and Shortcuts"
    case .recordedHere: "Recordings made in Afterthought"
    case .imported: "Imported recordings"
    }
  }
}

nonisolated struct Rule: Record, Hashable {
  static let table = "rules"
  enum Mode: String, Codable, Sendable, CaseIterable {
    case review, preview, automatic
    var label: String {
      switch self {
      case .review: "Ask me first"
      case .preview: "Preview only"
      case .automatic: "Do it automatically"
      }
    }
  }
  enum Target: String, Codable, Sendable, CaseIterable {
    case reminders, ticktick, note
    var label: String {
      switch self {
      case .reminders: "Reminders"
      case .ticktick: "TickTick"
      case .note: "Notes"
      }
    }
    /// The spoken destination word the phrase must end with.
    var word: String {
      switch self {
      case .reminders: "reminders"
      case .ticktick: "ticktick"
      case .note: "notes"
      }
    }
  }
  var id = UUID().uuidString
  var name: String
  var phrase = "Memo"
  var target: Target = .reminders
  var destination: String?
  var destinationName: String?
  var sources: Set<RuleSource> = [.chat]
  var mode: Mode = .review
  var ownerVoiceOnly = true
  var dailyCap = 5
  var maxAgeMinutes = 30
  var enabled = true
  var created = Date()
  var runs = 0
}

nonisolated struct Voice: Record, Hashable {
  static let table = "speakers"
  var id = UUID().uuidString
  var name: String
  var isOwner = false
  var embedding: [Float] = []
  var samples = 0
  var enrolled: Date?
  var consent: Date?
  /// Samples taken from recordings rather than the iPhone microphone. The NotePin hears a voice
  /// differently, so once there is one, phone samples no longer shape the profile.
  var recordingSamples: Int?
}

nonisolated extension Voice {
  /// Adds a sample. The first recording sample replaces a profile made only from phone samples;
  /// a phone sample never changes a profile that has recording samples.
  mutating func learn(_ e: [Float], fromRecording: Bool) {
    let recorded = recordingSamples ?? 0
    if !fromRecording && recorded > 0 { return }
    let phoneOnly = samples > 0 && recorded == 0
    if fromRecording && phoneOnly || embedding.count != e.count || samples == 0 {
      embedding = e
      samples = 1
    } else {
      // Running average of normalized embeddings, renormalized.
      let weighted = zip(embedding, e).map { $0 * Float(samples) + $1 }
      let norm = weighted.reduce(0) { $0 + $1 * $1 }.squareRoot()
      embedding = norm > 0 ? weighted.map { $0 / norm } : weighted
      samples += 1
    }
    if fromRecording { recordingSamples = recorded + 1 }
  }
}
