import AVFoundation
import Foundation

extension Store {
  // MARK: MCP connections

  func client(_ c: Connection) throws -> MCPClient {
    if let existing = clients[c.id] { return existing }
    guard let address = c.endpoint else { throw MCPError.address }
    let url = try MCPClient.validate(address)
    let id = c.id
    let auth = c.auth
    let client = MCPClient(endpoint: url) {
      try await Store.bearer(connection: id, auth: auth)
    }
    clients[c.id] = client
    return client
  }

  /// Returns a current access token, refreshing OAuth tokens shortly before they expire.
  nonisolated static func bearer(connection id: String, auth: Connection.Auth) async throws -> String? {
    switch auth {
    case .none: return nil
    case .bearer, .token: return Secrets.get("conn." + id + ".token")
    case .oauth:
      guard let raw = Secrets.get("conn." + id + ".oauth"),
        var t = try? JSONDecoder().decode(OAuthTokens.self, from: Data(raw.utf8))
      else { throw MCPError.unauthorized(metadata: nil, scope: nil) }
      if let exp = t.expires, exp.timeIntervalSinceNow < 60 {
        t = try await OAuth.refresh(t)
        if let d = try? JSONEncoder().encode(t) { Secrets.set("conn." + id + ".oauth", String(decoding: d, as: UTF8.self)) }
      }
      return t.access
    }
  }

  /// Creates a connection and loads its tools. Returns `.needsSignIn` when the service asks for
  /// OAuth, so the view can open the browser sheet.
  enum ConnectResult { case connected(Connection), needsSignIn(PendingAuth, Connection), failed(String) }

  func connect(name: String, endpoint: String, token: String?, catalog: String?) async -> ConnectResult {
    var c = Connection(kind: .mcp, name: name, endpoint: endpoint.trimmingCharacters(in: .whitespacesAndNewlines), catalog: catalog)
    if let token, !token.isEmpty {
      c.auth = .bearer
      guard Secrets.set("conn." + c.id + ".token", token) else { return .failed(Issue.storage.rawValue) }
    }
    do { _ = try MCPClient.validate(c.endpoint ?? "") } catch {
      Secrets.set("conn." + c.id + ".token", nil)
      return .failed(error.localizedDescription)
    }
    let result = await load(c)
    // A connection that never succeeded leaves no credential behind.
    if case .failed = result { Secrets.set("conn." + c.id + ".token", nil) }
    return result
  }

  func load(_ base: Connection) async -> ConnectResult {
    var c = base
    clients[c.id] = nil
    do {
      let remote = try await client(c).tools()
      c.server = await clients[c.id]?.serverName
      c.tools = merge(remote, into: c.tools)
      c.checked = Date()
      c.problem = nil
      guard put(c) else { return .failed(Issue.storage.rawValue) }
      return .connected(c)
    } catch MCPError.unauthorized(let metadata, let scope) {
      guard c.auth != .bearer, let url = try? MCPClient.validate(c.endpoint ?? "") else {
        return .failed("The service rejected the token.")
      }
      do {
        let pending = try await OAuth.prepare(endpoint: url, metadata: metadata, scope: scope, connection: c.id)
        c.auth = .oauth
        return .needsSignIn(pending, c)
      } catch {
        return .failed(error.localizedDescription)
      }
    } catch {
      return .failed(error.localizedDescription)
    }
  }

  func finishSignIn(_ pending: PendingAuth, callback: URL, connection: Connection) async -> ConnectResult {
    do {
      let tokens = try await OAuth.finish(pending, callback: callback)
      let d = try JSONEncoder().encode(tokens)
      guard Secrets.set("conn." + connection.id + ".oauth", String(decoding: d, as: UTF8.self)) else { return .failed(Issue.storage.rawValue) }
      var c = connection
      c.auth = .oauth
      return await load(c)
    } catch {
      return .failed(error.localizedDescription)
    }
  }

  /// Pins tool definitions. A changed description or schema turns the tool off until reviewed.
  func merge(_ remote: [RemoteTool], into existing: [ToolInfo]) -> [ToolInfo] {
    remote.map { r in
      let risk = Risk.classify(name: r.name, readOnlyHint: r.readOnly, destructiveHint: r.destructive)
      if let old = existing.first(where: { $0.name == r.name }) {
        if old.digest == r.digest { return old }
        return ToolInfo(
          name: r.name, title: r.title, summary: r.description, schema: r.schema, digest: r.digest,
          risk: risk, permission: .off, changed: true)
      }
      return ToolInfo(
        name: r.name, title: r.title, summary: r.description, schema: r.schema, digest: r.digest,
        risk: risk, permission: .ask)
    }
  }

  func setPermission(_ p: Permission, tool: String, in c: Connection) {
    var copy = c
    guard let i = copy.tools.firstIndex(where: { $0.name == tool }) else { return }
    copy.tools[i].permission = p.clamped(to: copy.tools[i].risk)
    copy.tools[i].changed = false
    put(copy)
  }

  func setAll(_ p: Permission, risk: Risk, in c: Connection) {
    var copy = c
    for i in copy.tools.indices where copy.tools[i].risk == risk {
      copy.tools[i].permission = p.clamped(to: risk)
      copy.tools[i].changed = false
    }
    put(copy)
  }

  /// Removes the connection and its credentials. Past receipts stay in Activity.
  func disconnect(_ c: Connection) {
    if plaudID == c.id { resetPlaud() }
    if c.catalog == GoogleCalendarAuth.catalogID, let raw = Secrets.get("conn." + c.id + ".oauth"),
      let t = try? JSONDecoder().decode(OAuthTokens.self, from: Data(raw.utf8)) {
      Task.detached { await GoogleCalendarAccess.revoke(t.refresh ?? t.access) }
    }
    Secrets.set("conn." + c.id + ".token", nil)
    Secrets.set("conn." + c.id + ".oauth", nil)
    clients[c.id] = nil
    if c.kind == .apple {
      var paused = c
      paused.enabled = false
      paused.useInChat = false
      for var rule in rules where rule.target == .reminders { rule.enabled = false; put(rule) }
      put(paused)
      return
    }
    if c.kind == .ticktick {
      try? Access.clear()
      for var r in rules where r.target == .ticktick {
        r.enabled = false
        put(r)
      }
    }
    remove(Connection.self, c.id)
  }

  func enableApple(for tool: String? = nil) async {
    _ = await apple.requestAccess(for: tool)
    var c = connections.first(where: { $0.kind == .apple }) ?? Connection(id: "apple", kind: .apple, name: "Apple Calendar and Reminders", catalog: "apple", tools: AppleConnector.tools)
    c.enabled = apple.calendarAccess || apple.reminderAccess
    if tool == nil { c.useInChat = true }
    c.checked = Date()
    c.problem = c.enabled ? nil : "Allow access in Settings → Privacy."
    put(c)
  }

  /// Saves a Google Calendar grant and loads the server's tools. One Google Calendar connection.
  func connectGoogleCalendar(_ tokens: OAuthTokens) async -> ConnectResult {
    var c = connections.first(where: { $0.catalog == GoogleCalendarAuth.catalogID })
      ?? Connection(kind: .mcp, name: "Google Calendar", endpoint: GoogleCalendarAuth.endpoint, catalog: GoogleCalendarAuth.catalogID)
    c.auth = .oauth
    guard let d = try? JSONEncoder().encode(tokens), Secrets.set("conn." + c.id + ".oauth", String(decoding: d, as: UTF8.self))
    else { return .failed(Issue.storage.rawValue) }
    let result = await load(c)
    if case .needsSignIn = result { return .failed("Google Calendar rejected the sign-in. Check that the OAuth client is marked for AI agents.") }
    if case .failed = result, connections.first(where: { $0.id == c.id }) == nil { Secrets.set("conn." + c.id + ".oauth", nil) }
    return result
  }

  func connectTickTick(_ access: Access) {
    do {
      try access.store()
      var c = connections.first(where: { $0.kind == .ticktick })
        ?? Connection(id: "ticktick", kind: .ticktick, name: "TickTick", catalog: "ticktick", auth: .token, tools: TickTickTools.all)
      c.endpoint = access.project.name
      c.checked = Date()
      put(c)
    } catch { self.error = error.localizedDescription }
  }

  // MARK: Voices

  /// Records a short sample for enrollment. The sample is deleted after the embedding is made.
  func enroll(name: String, owner: Bool, sample: URL) async -> Bool {
    do {
      stage = "Learning your voice"
      let e = try await VoiceEngine.shared.embedding(sample)
      try? FileManager.default.removeItem(at: sample)
      // A matching display name must never replace a different person's profile.
      var v = voices.first(where: { owner ? $0.isOwner : (!$0.isOwner && $0.name == name) }) ?? Voice(name: name)
      if v.embedding.count == e.count, v.samples > 0 {
        // Running average of normalized embeddings, renormalized.
        let n = Float(v.samples)
        v.embedding = VoiceEngine.mean([v.embedding.map { $0 * n }, e])
      } else {
        v.embedding = e
      }
      v.name = name
      v.isOwner = owner
      v.samples += 1
      v.enrolled = Date()
      v.consent = v.consent ?? Date()
      guard put(v) else { throw Issue.storage }
      UserDefaults.standard.set(true, forKey: "voices.enabled")
      if owner { queueVoiceChecks() }
      stage = ""
      return true
    } catch {
      try? FileManager.default.removeItem(at: sample)
      stage = ""
      self.error = "Couldn’t learn that sample. Try again somewhere quieter. (\(error.localizedDescription))"
      return false
    }
  }

  /// Renames a speaker label across a recording, for example “Speaker 2” → “Sam”.
  func rename(speaker: String, to name: String, in recording: Entry) {
    let n = name.trimmingCharacters(in: .whitespaces)
    guard !n.isEmpty else { return }
    let updated = spans(of: recording).filter { $0.speaker == speaker }.map { s -> Entry in
      var c = s
      c.speaker = n
      return c
    }
    commit(updated)
  }
}
