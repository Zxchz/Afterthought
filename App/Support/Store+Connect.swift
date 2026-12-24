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
    let client = MCPClient(endpoint: url) { rejected in
      switch auth {
      case .none: nil
      case .bearer, .token: Secrets.get("conn." + id + ".token")
      case .oauth: try await Store.tokens.token(id, rejected: rejected)
      }
    }
    clients[c.id] = client
    return client
  }

  nonisolated static let tokens = TokenKeeper(
    load: { id in Secrets.get("conn." + id + ".oauth").flatMap { try? JSONDecoder().decode(OAuthTokens.self, from: Data($0.utf8)) } },
    save: { id, t in
      guard let d = try? JSONEncoder().encode(t) else { return false }
      return Secrets.set("conn." + id + ".oauth", String(decoding: d, as: UTF8.self))
    },
    renew: { try await OAuth.refresh($0) })

  /// Runs something against a connection and records how it went, so its state is always true.
  func using<T>(_ c: Connection, _ work: (MCPClient) async throws -> T) async throws -> T {
    do {
      let value = try await work(client(c))
      note(nil, for: c.id)
      return value
    } catch {
      if !(error is CancellationError) && (error as? URLError)?.code != .cancelled { note(Health.from(error), for: c.id) }
      throw error
    }
  }

  func note(_ health: Health?, for id: String) {
    if trouble[id] != health { trouble[id] = health }
    // Only a needed sign-in outlives the app; everything else is found again by trying.
    guard var c = connections.first(where: { $0.id == id }) else { return }
    let problem = health == .signIn ? Health.signIn.text : nil
    if c.kind == .mcp, c.problem != problem { c.problem = problem; put(c) }
  }

  func health(_ c: Connection) -> Health {
    if c.kind == .apple {
      guard c.enabled else { return .off }
      return apple.calendarAccess || apple.reminderAccess ? .ready : .access
    }
    if c.problem != nil { return .signIn }
    if !c.enabled { return .off }
    if c.isPlaud {
      let found = PlaudImport.tools.map { name in c.tools.first { $0.name == name } }
      if found.contains(where: { $0 == nil }) { return .broken("Plaud no longer lets apps read recordings. Import from Files instead") }
      if found.contains(where: { $0!.changed || $0!.permission == .off }) { return .changed }
    } else if c.tools.contains(where: \.changed) { return .changed }
    return trouble[c.id] ?? .ready
  }

  /// Every app the owner connected. Calendar and Reminders is always stored, so it counts once it's on.
  var linked: [Connection] { connections.filter { $0.kind != .apple || $0.enabled } }

  /// Creates a connection and loads its tools. Returns `.needsSignIn` when the service asks for
  /// OAuth, so the view can open the browser sheet.
  enum ConnectResult { case connected(Connection), needsSignIn(PendingAuth, Connection), failed(String) }

  /// Signing in again reuses the connection, so imports carry on where they stopped.
  func connect(name: String, endpoint: String, catalog: String?, token: String? = nil) async -> ConnectResult {
    do { _ = try MCPClient.validate(endpoint) } catch { return .failed(error.localizedDescription) }
    let old = connections.first { $0.endpoint == endpoint && $0.kind == .mcp }
    var c = old ?? Connection(kind: .mcp, name: name, endpoint: endpoint, catalog: catalog)
    if let token {
      let key = "conn." + c.id + ".token", before = Secrets.get(key)
      c.auth = .bearer
      guard Secrets.set(key, token) else { return .failed(Issue.storage.rawValue) }
      let result = await load(c)
      // A token that didn't work isn't kept, and doesn't replace one that did.
      if case .connected = result {} else { Secrets.set(key, before); clients[c.id] = nil }
      return result
    }
    if old != nil { return await load(c) }
    // Plaud's recordings are already here once imported, so questions never go through it.
    if c.isPlaud { c.useInChat = false }
    return await load(c)
  }

  func load(_ base: Connection) async -> ConnectResult {
    var c = base
    clients[c.id] = nil
    let existing = connections.contains { $0.id == c.id }
    do {
      let remote = try await client(c).tools()
      c.server = await clients[c.id]?.serverName
      c.tools = merge(remote, into: c.tools)
      c.checked = Date()
      c.problem = nil
      guard put(c) else { return .failed(Issue.storage.rawValue) }
      trouble[c.id] = nil
      return .connected(c)
    } catch MCPError.unauthorized(let metadata, let scope) {
      guard c.auth != .bearer, let url = try? MCPClient.validate(c.endpoint ?? "") else {
        return .failed("The service rejected the token.")
      }
      do {
        let pending = try await OAuth.prepare(endpoint: url, metadata: metadata, scope: scope, connection: c.id, fresh: existing)
        c.auth = .oauth
        return .needsSignIn(pending, c)
      } catch {
        return .failed(error.localizedDescription)
      }
    } catch {
      if existing { note(Health.from(error), for: c.id) }
      return .failed(error is URLError ? Health.from(error).text + "." : error.localizedDescription)
    }
  }

  func finishSignIn(_ pending: PendingAuth, callback: URL, connection: Connection) async -> ConnectResult {
    do {
      let tokens = try await OAuth.finish(pending, callback: callback)
      let d = try JSONEncoder().encode(tokens)
      guard Secrets.set("conn." + connection.id + ".oauth", String(decoding: d, as: UTF8.self)) else { return .failed(Issue.storage.rawValue) }
      await Store.tokens.forget(connection.id)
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
    trouble[c.id] = nil
    Task { await Store.tokens.forget(c.id) }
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
    c.problem = nil
    put(c)
  }

  /// Saves a Google Calendar grant and loads the server's tools. One Google Calendar connection.
  func connectGoogleCalendar(_ tokens: OAuthTokens) async -> ConnectResult {
    var c = connections.first(where: { $0.catalog == GoogleCalendarAuth.catalogID })
      ?? Connection(kind: .mcp, name: "Google Calendar", endpoint: GoogleCalendarAuth.endpoint, catalog: GoogleCalendarAuth.catalogID)
    c.auth = .oauth
    guard let d = try? JSONEncoder().encode(tokens), Secrets.set("conn." + c.id + ".oauth", String(decoding: d, as: UTF8.self))
    else { return .failed(Issue.storage.rawValue) }
    await Store.tokens.forget(c.id)
    let result = await load(c)
    if case .needsSignIn = result { return .failed("Google Calendar rejected the sign-in. Check that the OAuth client is marked for AI agents.") }
    if case .failed = result, connections.first(where: { $0.id == c.id }) == nil { Secrets.set("conn." + c.id + ".oauth", nil) }
    return result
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
      v.learn(e, fromRecording: false)
      v.name = name
      v.isOwner = owner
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
