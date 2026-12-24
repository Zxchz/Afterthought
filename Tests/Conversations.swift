import Foundation

/// Conversation segmentation, memory attribution filters, request dedupe and topic storage.
/// Synthetic text only.
@main struct ConversationTests {
  static func check(_ condition: @autoclosure () throws -> Bool, _ note: String = "", line: Int = #line) throws {
    if try !condition() { fatalError("Failed conversation check at line \(line) \(note)") }
  }

  static func spans(_ lines: [(Double, String, String?)], in recording: String) -> [Entry] {
    lines.map {
      var e = Entry(kind: .span, text: $0.1, source: recording, offset: $0.0)
      e.speaker = $0.2
      return e
    }
  }

  static func main() throws {
    try segmentation()
    try memories()
    try requests()
    try storage()
  }

  static func segmentation() throws {
    let id = "rec"
    // An evening: three subjects with pauses between them. Only a long silence starts a new conversation.
    var raw: [(Double, String, String?)] = []
    let essay = ["Did you finish the essay draft yet", "The essay intro needs another pass", "I rewrote the essay conclusion twice",
                 "Send me the essay before Friday", "The essay prompt asks about a challenge", "My essay is almost done"]
    let code = ["Should the app use Swift or Kotlin", "Swift has better tooling for the iPhone app", "The app needs offline sync",
                "Kotlin would mean rewriting the app", "Let us build the app in Swift", "The app prototype runs already"]
    let hike = ["Are we still hiking on Sunday", "The trail starts at nine", "Bring snacks for the hiking trail",
                "The mountain trail is steep", "Hiking boots are in my car", "We meet at the trail parking lot"]
    var t = 0.0
    for (i, s) in essay.enumerated() { raw.append((t, s, i.isMultiple(of: 2) ? "Speaker 1" : "Speaker 2")); t += 6 }
    t += 50  // a pause and a new subject
    for (i, s) in code.enumerated() { raw.append((t, s, i.isMultiple(of: 2) ? "Speaker 1" : "Speaker 3")); t += 6 }
    t += 700  // nobody spoke for over ten minutes
    for (i, s) in hike.enumerated() { raw.append((t, s, i.isMultiple(of: 2) ? "Speaker 1" : "Speaker 2")); t += 6 }
    let lines = Segmenter.lines(spans(raw, in: id))
    try check(lines.count == 18 && lines.allSatisfy { $0.end >= $0.start })
    let parts = Segmenter.split(lines)
    try check(parts.map(\.first) == [0, 12], "got \(parts)")
    try check(parts.last?.last == 17)

    // A shorter silence counts when both sides are long and the people and subject changed.
    func long(_ words: [String], _ who: String, from: Double) -> [(Double, String, String?)] { (0..<70).map { (from + Double($0) * 5, words[$0 % words.count], who) } }
    let visit = long(essay, "Speaker 1", from: 0) + long(hike, "Speaker 4", from: 440)
    try check(Segmenter.split(Segmenter.lines(spans(visit, in: id))).map(\.first) == [0, 70])
    let same = long(essay, "Speaker 1", from: 0) + long(essay, "Speaker 1", from: 440)
    try check(Segmenter.split(Segmenter.lines(spans(same, in: id))).count == 1)

    // One continuous subject stays whole; tiny inputs never split.
    let steady = Segmenter.lines(spans(essay.enumerated().map { (Double($0.offset) * 5, $0.element, "Speaker 1") }, in: id))
    try check(Segmenter.split(steady).count == 1)
    try check(Segmenter.split([]).isEmpty)
    try check(Segmenter.split(Array(steady.prefix(2))).count == 1)

    // Titles a model proposes must come from the transcript.
    let text = essay.joined(separator: ". ")
    try check(Segmenter.grounded("Essay draft progress", in: text))
    try check(!Segmenter.grounded("Quarterly revenue forecast", in: text))

    // Anonymous labels and relabelling summaries.
    try check(Segmenter.isAnonymous("Speaker 2") && Segmenter.isAnonymous("Unidentified") && !Segmenter.isAnonymous("Alex"))
    try check(Segmenter.relabel("Speaker 1 asked Speaker 12. Speaker 1 agreed.", from: "Speaker 1", to: "Alex")
      == "Alex asked Speaker 12. Alex agreed.")
    try check(Segmenter.relabel("Speaker 1 met (Speaker 1)", from: "Speaker 1", to: "$0 \\1") == "$0 \\1 met ($0 \\1)")
    print("Segmentation, grounding and speaker relabelling passed")
  }

  static func memories() throws {
    func kept(_ s: String, spoken: Bool = true) -> [String] { Extract.memories(s, spoken: spoken).map(\.0) }
    // Sincere first-person statements survive.
    try check(kept("I prefer window seats on long flights.").count == 1)
    try check(kept("I'm allergic to peanuts and tree nuts.").count == 1)
    // Speech that is not a sincere current fact is rejected.
    for s in [
      "She said I prefer the blue one.",          // reported speech
      "If I lived in Boston I would bike.",        // hypothetical
      "Oh great, I just love waiting in line.",    // sarcasm
      "I used to live in Chicago.",               // outdated
      "Do I prefer tea?",                          // question
      "I prefer tea",                              // spoken fragment under four words
      "Remember that the code is 1234.",           // spoken command without the request phrase
      "I'm not sure, maybe I prefer the train.",   // hedge
    ] {
      try check(kept(s).isEmpty, s)
    }
    // There is no request phrase any more: a spoken command is just speech. Typed notes keep it.
    try check(kept("Memo, remember that the gym opens at six.").isEmpty)
    try check(kept("Remember that the gym opens at six.", spoken: false).count == 1)
    // Another person's words become third person about them, never about the owner.
    try check(Extract.thirdPerson("I'm allergic to peanuts", name: "Alex") == "Alex is allergic to peanuts")
    try check(Extract.thirdPerson("I prefer the morning shift", name: "Alex").hasPrefix("Alex prefers"))
    print("Memory filters for quotes, hypotheticals, sarcasm, outdated facts and other speakers passed")
  }

  static func requests() throws {
    try check(Review.title("Memo. Remind me to email Mr. Patel about the letter tomorrow.")
      == "Email Mr. Patel about the letter tomorrow")
    try check(Review.title("Memo, don't remind me to call Dr. Lee.").isEmpty)
    print("Request titles with abbreviations passed")
  }

  static func storage() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let db = try Vault(root.appending(path: "source"))
    let recording = Entry(kind: .recording, text: "Synthetic", digest: "synthetic", finished: Date())
    var topic = Topic(recording: recording.id, start: 0, end: 46, title: "Essay draft")
    topic.summary = "Speaker 1 and Alex discussed the essay."
    topic.people = ["Alex"]
    var memory = Memory(text: "Alex is allergic to peanuts", status: .suggested,
                        sources: [SourceRef(entry: "line", quote: "I'm allergic to peanuts", label: "Test")])
    memory.basis = .heardFromOther
    memory.subject = "Alex"
    try db.transaction {
      try db.save(recording)
      try db.put(topic)
      try db.put(memory)
    }
    try check(db.all(Topic.self) == [topic])
    let key = try RecoveryKey.parse(RecoveryKey.generate())
    let file = root.appending(path: "b.atbk")
    _ = try db.snapshot(to: file, key: key, preferences: Preferences(alias: "Memo"))
    let target = try Vault(root.appending(path: "target"))
    _ = try target.restore(from: file, key: key)
    try check(target.all(Topic.self) == [topic])
    let back = try target.all(Memory.self).first
    try check(back?.basis == .heardFromOther && back?.subject == "Alex")
    // Older memories without a basis still read and default sensibly.
    var legacy = memory
    legacy.basis = nil
    try check(legacy.effectiveBasis == .heardUnattributed)
    legacy.sources = [SourceRef(entry: nil, quote: "typed", label: "Chat")]
    try check(legacy.effectiveBasis == .told)
    // Readable export carries conversations.
    let export = LegacyExport(items: try db.load(), memories: [memory], conversations: [], messages: [], rules: [], topics: [topic])
    let enc = JSONEncoder()
    enc.dateEncodingStrategy = .iso8601
    try enc.encode(export).write(to: root.appending(path: "v2.json"))
    let readable = try Vault(root.appending(path: "readable"))
    _ = try readable.restore(from: root.appending(path: "v2.json"), key: nil, legacy: true)
    // ISO 8601 keeps whole seconds, so compare content rather than timestamps.
    let read = try readable.all(Topic.self)
    try check(read.map(\.id) == [topic.id] && read.first?.title == topic.title && read.first?.summary == topic.summary
      && read.first?.people == ["Alex"] && read.first?.end == 46)
    // A schema 2 store gains the topics table without losing rows.
    try readable.execute("PRAGMA user_version=2; DROP TABLE topics;")
    let upgraded = try Vault(root.appending(path: "readable"))
    try check(upgraded.all(Topic.self).isEmpty && upgraded.load().count == 1)
    try upgraded.put(topic)
    try check(upgraded.all(Topic.self).count == 1)
    print("Topic and memory basis backup, readable export and schema 3 upgrade passed")
  }
}
