import EventKit
import Foundation
import Security

/// Apple Calendar and Reminders through EventKit. Calendars come only from the accounts the
/// owner leaves on (see `CalendarAccounts`); Google accounts start off so they stay with the
/// Google Calendar connection. Writes are verified by reading the saved item back from the store.
@MainActor final class AppleConnector {
  let store = EKEventStore()

  struct Account: Identifiable, Hashable {
    var id: String
    var title: String
    var calendars: Int
    var included: Bool
    var google: Bool
  }

  /// Accounts that hold event calendars, for the switches in Apple Calendar's settings.
  var accounts: [Account] {
    guard calendarAccess else { return [] }
    let overrides = CalendarAccounts.overrides
    let byID = Dictionary(grouping: store.calendars(for: .event), by: { $0.source.sourceIdentifier })
    return byID.compactMap { id, cals in
      guard let source = cals.first?.source else { return nil }
      return Account(
        id: id, title: source.title, calendars: cals.count,
        included: CalendarAccounts.included(id: id, title: source.title, overrides: overrides),
        google: CalendarAccounts.looksGoogle(source.title))
    }.sorted { ($0.google ? 1 : 0, $0.title) < ($1.google ? 1 : 0, $1.title) }
  }

  func setIncluded(_ on: Bool, account: String) {
    var o = CalendarAccounts.overrides
    o[account] = on
    CalendarAccounts.overrides = o
  }

  /// Event calendars Memo may use. Empty means none are on.
  var eventCalendars: [EKCalendar] {
    let overrides = CalendarAccounts.overrides
    return store.calendars(for: .event).filter {
      CalendarAccounts.included(id: $0.source.sourceIdentifier, title: $0.source.title, overrides: overrides)
    }
  }

  /// The default calendar when its account is on, otherwise the first writable included one.
  var calendarForNewEvents: EKCalendar? {
    let allowed = eventCalendars.filter(\.allowsContentModifications)
    if let d = store.defaultCalendarForNewEvents, allowed.contains(where: { $0.calendarIdentifier == d.calendarIdentifier }) { return d }
    return allowed.first
  }

  var calendarAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
  var reminderAccess: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

  func requestAccess(for tool: String? = nil) async -> Bool {
    if tool == "create_reminder" || tool == "open_reminders" {
      return (try? await store.requestFullAccessToReminders()) == true
    }
    if tool == "create_event" || tool == "calendar_events" {
      return (try? await store.requestFullAccessToEvents()) == true
    }
    let a = (try? await store.requestFullAccessToEvents()) ?? false
    let b = (try? await store.requestFullAccessToReminders()) ?? false
    return a || b
  }

  static let tools: [ToolInfo] = [
    ToolInfo(
      name: "calendar_events", title: "Read calendar",
      summary: "List Apple Calendar events between two dates. Google calendars are separate.",
      schema: #"{"type":"object","properties":{"from":{"type":"string","description":"Start date, ISO 8601 or YYYY-MM-DD"},"to":{"type":"string","description":"End date, ISO 8601 or YYYY-MM-DD"}},"required":["from"]}"#,
      digest: "apple.1", risk: .read, permission: .allow),
    ToolInfo(
      name: "open_reminders", title: "Read reminders", summary: "List incomplete reminders.",
      schema: #"{"type":"object","properties":{}}"#, digest: "apple.1", risk: .read, permission: .allow),
    ToolInfo(
      name: "create_reminder", title: "Add a reminder",
      summary: "Create a reminder in the default list, optionally with a due date.",
      schema: #"{"type":"object","properties":{"title":{"type":"string","description":"Short reminder title"},"due":{"type":"string","description":"Optional due time, ISO 8601 with offset"}},"required":["title"]}"#,
      digest: "apple.1", risk: .write, permission: .ask),
    ToolInfo(
      name: "create_event", title: "Add a calendar event",
      summary: "Create an event in the default Apple calendar.",
      schema: #"{"type":"object","properties":{"title":{"type":"string"},"start":{"type":"string","description":"ISO 8601 with offset"},"end":{"type":"string","description":"ISO 8601 with offset"}},"required":["title","start","end"]}"#,
      digest: "apple.1", risk: .write, permission: .ask),
  ]

  nonisolated static func marked(_ rs: [EKReminder]?, tag: String) -> String? {
    (rs ?? []).first { $0.notes == tag }?.calendarItemIdentifier
  }
  nonisolated static func lines(_ rs: [EKReminder]?) -> [String] {
    (rs ?? []).prefix(40).map {
      ($0.title ?? "") + ($0.dueDateComponents?.date.map { " · due " + $0.formatted() } ?? "")
    }
  }

  static func date(_ s: String?) -> Date? { Guards.date(s) }

  func read(_ tool: String, _ call: ToolCall) async throws -> String {
    switch tool {
    case "calendar_events":
      guard calendarAccess else { return "Calendar access isn’t granted." }
      let from = AppleConnector.date(call.string("from")) ?? Calendar.current.startOfDay(for: Date())
      let to = AppleConnector.date(call.string("to")) ?? from.addingTimeInterval(86400)
      let end = to <= from ? from.addingTimeInterval(86400) : to
      let calendars = eventCalendars
      guard !calendars.isEmpty else { return "No Apple calendars are turned on." }
      let events = store.events(matching: store.predicateForEvents(withStart: from, end: end, calendars: calendars))
        .prefix(40)
      if events.isEmpty { return "No events." }
      return events.map {
        "\($0.title ?? "Untitled") · \($0.isAllDay ? $0.startDate.formatted(date: .abbreviated, time: .omitted) : $0.startDate.formatted(date: .abbreviated, time: .shortened)) · \($0.calendar.title)"
      }.joined(separator: "\n")
    case "open_reminders":
      guard reminderAccess else { return "Reminders access isn’t granted." }
      let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
      // EventKit calls back on its own queue, so the closure must not touch main-actor state.
      let items: [String] = await withCheckedContinuation { c in
        store.fetchReminders(matching: pred) { @Sendable rs in
          c.resume(returning: AppleConnector.lines(rs))
        }
      }
      return items.isEmpty ? "No open reminders." : items.joined(separator: "\n")
    default: throw MCPError.server("Unknown Apple tool.")
    }
  }

  /// Thrown when the save call returned but the item couldn't be found afterwards. The write may
  /// have happened, so the outbox must check again instead of writing a second copy.
  struct Unverified: LocalizedError {
    var errorDescription: String? { "Saved, but Afterthought couldn’t confirm it yet. Check again before trying it again." }
  }

  /// Finds an item Memo wrote earlier by the marker in its notes. This is the readback.
  func find(_ e: Entry) async -> String? {
    let call = ToolCall(id: e.id, name: e.tool ?? "", arguments: e.arguments ?? "{}")
    // Items written before 0.5 say "Added by Memo"; both are this app's own marker.
    let tags: Set<String> = ["Added by Afterthought · " + e.marker, "Added by Memo · " + e.marker]
    switch e.tool {
    case "create_event":
      guard calendarAccess else { return nil }
      guard let start = AppleConnector.date(call.string("start")),
        let end = AppleConnector.date(call.string("end")), end > start
      else { return nil }
      let title = call.string("title") ?? e.text
      // Search every calendar: a match anywhere is something Memo already wrote, even if its
      // account was turned off since.
      let pred = store.predicateForEvents(
        withStart: start.addingTimeInterval(-86400 * 2), end: start.addingTimeInterval(86400 * 2), calendars: nil)
      let matches = store.events(matching: pred).filter {
        tags.contains($0.notes ?? "") && $0.title == title
          && abs($0.startDate.timeIntervalSince(start)) < 60
          && abs($0.endDate.timeIntervalSince(end)) < 60
      }
      return matches.count == 1 ? matches[0].calendarItemIdentifier : nil
    case "create_reminder":
      guard reminderAccess else { return nil }
      let title = call.string("title") ?? e.text
      let due = AppleConnector.date(call.string("due"))
      let pred = store.predicateForReminders(in: nil)
      return await withCheckedContinuation { c in
        store.fetchReminders(matching: pred) { @Sendable rs in
          let matches = (rs ?? []).filter { reminder in
            guard tags.contains(reminder.notes ?? ""), reminder.title == title,
              !reminder.isCompleted
            else { return false }
            guard let due else { return reminder.dueDateComponents?.date == nil }
            return reminder.dueDateComponents?.date.map { abs($0.timeIntervalSince(due)) < 60 } == true
          }
          c.resume(returning: matches.count == 1 ? matches[0].calendarItemIdentifier : nil)
        }
      }
    default: return nil
    }
  }

  /// Creates the item and returns its identifier only after reading it back with matching fields.
  /// Anything already written for this request is returned instead of creating a second one.
  func write(_ e: Entry) async throws -> String {
    if let existing = await find(e) { return existing }
    let call = ToolCall(id: e.id, name: e.tool ?? "", arguments: e.arguments ?? "{}")
    let title = call.string("title") ?? e.text
    let tag = "Added by Afterthought · " + e.marker
    switch e.tool {
    case "create_reminder":
      guard reminderAccess, let list = store.defaultCalendarForNewReminders() else {
        throw MCPError.server("Allow Reminders access in Settings.")
      }
      let r = EKReminder(eventStore: store)
      r.title = title
      r.calendar = list
      r.notes = tag
      let due = AppleConnector.date(call.string("due"))
      if let due {
        r.dueDateComponents = Calendar.current.dateComponents(
          [.year, .month, .day, .hour, .minute, .timeZone], from: due)
      }
      do { try store.save(r, commit: true) } catch { throw Unverified() }
      let savedID = r.calendarItemIdentifier
      let listID = list.calendarIdentifier
      store.reset()
      guard let back = store.calendarItem(withIdentifier: savedID) as? EKReminder,
        back.notes == tag, back.calendar.calendarIdentifier == listID,
        back.title == title,
        !back.isCompleted,
        due.map({ target in back.dueDateComponents?.date.map { abs($0.timeIntervalSince(target)) < 60 } == true }) ?? (back.dueDateComponents == nil)
      else {
        if let found = await find(e) { return found }
        throw Unverified()
      }
      return back.calendarItemIdentifier
    case "create_event":
      guard calendarAccess, let cal = calendarForNewEvents,
        let start = AppleConnector.date(call.string("start")),
        let end = AppleConnector.date(call.string("end")), end > start
      else { throw MCPError.server("Check calendar access, the event times and that an Apple calendar account is on in Apps.") }
      let ev = EKEvent(eventStore: store)
      ev.title = title
      ev.startDate = start
      ev.endDate = end
      ev.calendar = cal
      ev.notes = tag
      do { try store.save(ev, span: .thisEvent, commit: true) } catch { throw Unverified() }
      let calendarID = cal.calendarIdentifier
      store.reset()
      guard let checkedCalendar = store.calendar(withIdentifier: calendarID) else { throw Unverified() }
      // Event identifiers can change once a calendar syncs, so read back by time window and marker.
      let pred = store.predicateForEvents(withStart: start.addingTimeInterval(-60), end: end.addingTimeInterval(60), calendars: [checkedCalendar])
      guard let back = store.events(matching: pred).first(where: { $0.notes == tag }),
        back.title == title, abs(back.startDate.timeIntervalSince(start)) < 60,
        abs(back.endDate.timeIntervalSince(end)) < 60
      else {
        if let found = await find(e) { return found }
        throw Unverified()
      }
      return back.calendarItemIdentifier
    default: throw MCPError.server("Unknown Apple tool.")
    }
  }
}

// MARK: TickTick

nonisolated struct Project: Codable, Identifiable, Hashable, Sendable {
  let id: String
  let name: String
}
nonisolated struct ProjectData: Decodable { let tasks: [Remote] }

/// The personal TickTick token and chosen private list. Same Keychain item as earlier builds.
nonisolated struct Access: Codable, Sendable {
  let token: String
  let project: Project
  static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "Afterthought.TickTick", kSecAttrAccount as String: "personal",
    ]
  }
  static func read() -> Access? {
    var q = query
    q[kSecReturnData as String] = true
    var data: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &data) == errSecSuccess, let bytes = data as? Data
    else { return nil }
    return try? JSONDecoder().decode(Self.self, from: bytes)
  }
  static func clear() throws {
    let s = SecItemDelete(query as CFDictionary)
    guard s == errSecSuccess || s == errSecItemNotFound else { throw Issue.storage }
  }
  func store() throws {
    try? Access.clear()
    var q = Self.query
    q[kSecValueData as String] = try JSONEncoder().encode(self)
    q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw Issue.storage }
  }
}

nonisolated final class TickTick: Sendable {
  let token: String
  init(_ token: String) { self.token = token }
  func call(_ path: String, body: [String: Any]? = nil) async throws -> Data {
    guard let url = URL(string: "https://api.ticktick.com/open/v1/" + path) else {
      throw Issue.network
    }
    var req = URLRequest(url: url, timeoutInterval: 20)
    req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    if let body {
      req.httpMethod = "POST"
      req.httpBody = try JSONSerialization.data(withJSONObject: body)
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (data, response) = try await Net.session.data(for: req)
    guard let http = response as? HTTPURLResponse, [200, 201].contains(http.statusCode) else {
      throw Issue.network
    }
    return data
  }
  func projects() async throws -> [Project] {
    try JSONDecoder().decode([Project].self, from: await call("project"))
  }
  func perform(_ item: Entry, create: Bool) async throws -> Remote {
    guard let id = item.project, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else {
      throw Issue.network
    }
    var rows = [Remote]()
    if create {
      var body: [String: Any] = ["title": item.text, "content": item.marker, "projectId": id]
      if let due = item.due {
        let s = item.dateFormat.string(from: due)
        body["dueDate"] = s
        body["startDate"] = s
        body["timeZone"] = item.zone
        body["isAllDay"] = false
      }
      let data = try await call("task", body: body)
      if let result = try? JSONDecoder().decode(Remote.self, from: data),
        result.id.allSatisfy({ $0.isLetter || $0.isNumber })
      {
        rows = [
          try JSONDecoder().decode(
            Remote.self, from: await call("project/" + id + "/task/" + result.id))
        ]
      }
    }
    if rows.isEmpty {
      rows = try JSONDecoder().decode(ProjectData.self, from: await call("project/" + id + "/data"))
        .tasks
    }
    guard let match = item.match(rows) else { throw Issue.stale }
    return match
  }
}
