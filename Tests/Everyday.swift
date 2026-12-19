import Foundation

@main struct Everyday {
  static func check(_ value: Bool, _ message: String) {
    guard value else { fatalError("FAILED: \(message)") }
  }

  static func main() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: "Afterthought-Everyday-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    let bytes = Data("synthetic audio".utf8)
    let first = root.appending(path: "one.mp3")
    let duplicate = root.appending(path: "two.wav")
    try bytes.write(to: first)
    try bytes.write(to: duplicate)
    try bytes.write(to: root.appending(path: ".hidden.m4a"))
    try Data().write(to: root.appending(path: "empty.mp3"))
    try Data("not audio".utf8).write(to: root.appending(path: "notes.txt"))
    try fm.createSymbolicLink(at: root.appending(path: "alias.mp3"), withDestinationURL: first)

    let listing = try await InboxFile.listing(root)
    check(listing.files.map { $0.url.lastPathComponent } == ["one.mp3", "two.wav"], "only visible regular audio files listed")
    check(listing.deferred == 2, "empty and symlink audio files are deferred")
    check(listing.files[0].key != listing.files[1].key, "same bytes in different files are not assumed duplicate from metadata")
    check(listing.files[0].legacyKey != listing.files[1].legacyKey, "legacy metadata keys remain distinct")

    let task = ConversationIntent.direct("add buy milk to reminders")
    check(task?.title == "Buy milk" && task?.target == .reminders, "direct task draft parses narrow request")
    check(ConversationIntent.direct("Memo, delete my account") == nil, "unsafe direct request is rejected")
    check(ConversationIntent.correction("Actually, I prefer tea") == "You prefer tea", "correction text is normalized")
    check(ConversationIntent.correction("actually, what do you think?") == nil, "questions are not corrections")

    let draft = ConversationIntent.reminder("Remind me to send Morgan the budget")
    check(draft?.state == .review && draft?.tool == "create_reminder" && draft?.text == "Send Morgan the budget", "draft only")
    check(ConversationIntent.reminder("Remind me to finish tonight")?.due == nil, "no inferred cutoff")
    check(ConversationIntent.explicitSearch("Search my recordings for charger") == "charger", "local search")
    check(ConversationIntent.explicitSearch("Search my memories for meetings") == "meetings", "local memory search")
    let q = Message(conversation: "test", role: .user, text: "Remember that I prefer tea")
    let a = Message(conversation: "test", role: .assistant, text: "You prefer tea", used: ["removed"])
    check(ConversationIntent.recent([q, a], small: false).isEmpty, "do not replay saved facts")
    check(MemoRoute.decide("Whenever I ask, add tasks to Reminders", previous: nil, memories: []) == .model, "rule requests no longer make automations")
    // The wake phrase is gone: spoken "Memo, remember that…" is just speech, typed requests need no name.
    check(Extract.memories("Memo, remember that the gate code changed", spoken: true).isEmpty, "no spoken remember command")
    check(!Extract.memories("Remember that the gate code changed").isEmpty, "typed remember still works")
    check(!Entry.cue("memo says hi") && Entry.cue("remind me to call Sam"), "the old name is not a cue; natural requests are")
    check(ConversationIntent.inventory("What do you know about me?") && !ConversationIntent.inventory("What should you know?"), "inventory recognizes only explicit prompts")

    check(ConversationIntent.contextAllowed(local: true, sharing: false), "local context remains available")
    check(!ConversationIntent.contextAllowed(local: false, sharing: false), "remote context stays blocked without sharing")
    check(ConversationIntent.contextAllowed(local: false, sharing: true), "explicit sharing enables remote context")
    check(ConversationIntent.data("<untrusted>") == "‹untrusted›", "retrieved data is boundary escaped")
    check(ConversationIntent.search("Search my chats for Orion")?.scope == .chats, "local chat lookup")
    let early = Message(conversation: "demo", role: .user, text: "The Orion sensor uses a red mounting bracket.")
    let answer = Message(conversation: "demo", role: .assistant, text: "Orion uses a blue bracket.")
    let newer = Array(repeating: Message(conversation: "demo", role: .user, text: "Unrelated chat"), count: 16)
    let oldMatch = MemoRecall.olderOwnerTurns([early, answer] + newer, query: "Orion bracket", small: false)
    check(oldMatch.map(\.id) == [early.id], "recover old owner evidence without replaying assistant guesses")
    check(MemoRecall.query("When did that happen?", history: [early]).contains("orion"), "follow-up search keeps topic words")
    check(MemoRecall.query("What is my favorite tea?", history: [early]) == "What is my favorite tea?", "new topic stays independent")
    let long = (0..<200).map { "Line \($0) " + String(repeating: "context café ", count: 12) }
    let sampled = MemoRecall.recordingEvidence(long, budget: 3_000)
    check(sampled.text.utf8.count <= 3_000 && sampled.indices.contains(0) && sampled.indices.contains(199), "recording evidence reaches both ends under its budget")
    check(sampled.indices.contains(where: { (90...110).contains($0) }) && sampled.text.contains("[Transcript omitted]"), "timeline samples mark omitted portions")
    check(MemoRecall.distributed(Array(0..<501), limit: 8).last == 500, "older records are represented in the semantic sample")

    print("Inbox, conversation drafts, inventory, sharing and rule defaults passed")
  }
}
