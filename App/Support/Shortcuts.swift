import AppIntents
import Foundation

enum TaskDestination: String, AppEnum {
  case reminders, ticktick
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Destination"
  static let caseDisplayRepresentations: [TaskDestination: DisplayRepresentation] = [
    .reminders: "Reminders", .ticktick: "TickTick",
  ]
}

struct CaptureMemory: AppIntent {
  static let title: LocalizedStringResource = "Remember with Afterthought"
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  @Parameter(title: "Memory") var text: String
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else { throw Issue.stale }
    try await requestConfirmation(dialog: "Save “\(body)” to Afterthought?")
    let db = try Vault(URL.applicationSupportDirectory.appending(path: "Memo"))
    try db.put(
      Memory(text: body, kind: .fact, status: .confirmed, sources: [SourceRef(quote: body, label: "Shortcut")]))
    return .result(dialog: "Remembered.")
  }
}

/// A deliberate, authenticated request. The system confirmation shows the exact effect,
/// and the result is reported only after a readback.
struct CaptureTask: AppIntent {
  static let title: LocalizedStringResource = "Add task with Afterthought"
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  @Parameter(title: "Task") var text: String
  @Parameter(title: "Due") var due: Date?
  @Parameter(title: "Destination", default: .reminders) var destination: TaskDestination

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty, body.count <= 200 else {
      return .result(dialog: "That task is empty or too long.")
    }
    if let due, due <= Date() { return .result(dialog: "That time has already passed.") }
    let db = try Vault(URL.applicationSupportDirectory.appending(path: "Memo"))
    let recent = try db.load().contains {
      ($0.kind == .task || $0.kind == .action) && $0.text == body && $0.created.timeIntervalSinceNow > -120
    }
    if recent { return .result(dialog: "You just added that. Check Afterthought before adding it again.") }
    switch destination {
    case .ticktick:
      guard let access = Access.read() else { return .result(dialog: "Connect TickTick in Afterthought first.") }
      try await requestConfirmation(dialog: "Add “\(body)” to \(access.project.name)?")
      guard let current = Access.read(), current.token == access.token,
        current.project.id == access.project.id
      else { throw Issue.stale }
      var job = Entry(kind: .task, text: body, project: access.project.id, state: .queued, due: due)
      job.connector = "ticktick"
      try db.save(job)
      job.revision = 1
      job = try db.claim(job)
      do {
        let record = try await TickTick(access.token).perform(job, create: true)
        job.remote = record.id
        job.state = .verified
        job.checked = Date()
        try db.save(job)
        return .result(dialog: "Added to TickTick and checked.")
      } catch {
        return .result(dialog: "Sent, but not confirmed yet. Check Afterthought before repeating.")
      }
    case .reminders:
      let apple = AppleConnector()
      guard apple.reminderAccess else { return .result(dialog: "Allow Reminders in Afterthought first.") }
      try await requestConfirmation(dialog: "Add “\(body)” to Reminders?")
      var job = Entry(kind: .action, text: body, state: .queued)
      job.connector = "apple"
      job.tool = "create_reminder"
      var args: [String: Any] = ["title": body]
      if let due { args["due"] = ISO8601DateFormatter().string(from: due) }
      job.arguments = Store.json(args)
      try db.save(job)
      job.revision = 1
      job = try db.claim(job)
      do {
        job.remote = try await apple.write(job)
        job.state = .verified
        job.checked = Date()
        try db.save(job)
        return .result(dialog: "Added to Reminders.")
      } catch is AppleConnector.Unverified {
        job.state = .checking
        job.result = AppleConnector.Unverified().errorDescription
        try? db.save(job)
        return .result(dialog: "Saved, but not confirmed yet. Afterthought will check it.")
      } catch {
        job.state = .blocked
        job.result = error.localizedDescription
        try? db.save(job)
        return .result(dialog: "Couldn’t confirm the reminder. Check Afterthought.")
      }
    }
  }
}

struct MemoShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: CaptureMemory(), phrases: ["Remember with \(.applicationName)"],
      shortTitle: "Remember", systemImageName: "bookmark")
    AppShortcut(
      intent: CaptureTask(), phrases: ["Add a task with \(.applicationName)"],
      shortTitle: "Add task", systemImageName: "checklist")
  }
}
