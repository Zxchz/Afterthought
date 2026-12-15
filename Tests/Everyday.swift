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

    let task = ConversationIntent.direct("add buy milk to reminders", alias: "Memo")
    check(task?.title == "Buy milk" && task?.target == .reminders, "direct task draft parses narrow request")
    check(ConversationIntent.direct("Memo, delete my account", alias: "Memo") == nil, "unsafe direct request is rejected")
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
    let rule = ConversationIntent.rule("Whenever I ask, add tasks to Reminders", alias: "Memo")
    check(rule?.mode == .review && rule?.sources == [.chat] && rule?.target == .reminders, "new automation starts in review for chat only")
    check(ConversationIntent.rule("Whenever I ask, add tasks to Reminders and TickTick", alias: "Memo") == nil, "ambiguous destination rule request rejected")
    check(ConversationIntent.inventory("What do you know about me?") && !ConversationIntent.inventory("What should you know?"), "inventory recognizes only explicit prompts")

    check(ConversationIntent.contextAllowed(local: true, sharing: false), "local context remains available")
    check(!ConversationIntent.contextAllowed(local: false, sharing: false), "remote context stays blocked without sharing")
    check(ConversationIntent.contextAllowed(local: false, sharing: true), "explicit sharing enables remote context")
    check(ConversationIntent.data("<untrusted>") == "‹untrusted›", "retrieved data is boundary escaped")
    print("Inbox, conversation drafts, inventory, sharing and rule defaults passed")
  }
}
