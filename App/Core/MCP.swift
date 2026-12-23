import CryptoKit
import Foundation

nonisolated enum MCPError: LocalizedError {
  case address
  case unauthorized(metadata: URL?, scope: String?)
  case http(Int)
  /// Told to slow down (HTTP 429), with the wait the service asked for, in seconds.
  case busy(Double?)
  case format(String)
  case tooLarge
  case server(String)
  var errorDescription: String? {
    switch self {
    case .address: "Enter an HTTPS address without credentials in it."
    case .unauthorized: "This service needs you to sign in."
    case .http(let c): c == 404 ? "Nothing answered at that address." : "The service returned an error (\(c))."
    case .busy: "The service is busy. Try again in a minute."
    case .format(let s): "The service replied in an unexpected format. \(s)"
    case .tooLarge: "The reply was larger than 2 MB and was discarded."
    case .server(let s): s
    }
  }
}

nonisolated struct RemoteTool: Sendable {
  var name: String
  var title: String?
  var description: String
  var schema: String
  var readOnly: Bool?
  var destructive: Bool?
  var digest: String {
    let fields = [name, title ?? "", description, schema, String(describing: readOnly), String(describing: destructive)]
    let d = SHA256.hash(data: Data(fields.joined(separator: "\u{0}").utf8))
    return d.prefix(12).map { String(format: "%02x", $0) }.joined()
  }
}

/// Model Context Protocol client over Streamable HTTP (JSON or SSE replies).
/// It never advertises sampling, roots or elicitation, so servers cannot ask Memo to act.
///
/// It recovers by itself where nothing can happen twice: a rejected token is refreshed once, a
/// forgotten session is reopened once, and reads are repeated after a short wait when the service is
/// busy or failing. A call that may have changed something is never repeated.
actor MCPClient {
  static let versions = ["2025-11-25", "2025-06-18", "2025-03-26"]
  let endpoint: URL
  /// Returns the token to send. True asks for a fresh one because the last was rejected.
  private let bearer: @Sendable (Bool) async throws -> String?
  private let network: URLSession
  private let pause: @Sendable (Double) async throws -> Void
  private var session: String?
  private var version: String?
  private var starting: Task<Void, Error>?
  private var nextID = 1
  private(set) var serverName: String?

  init(endpoint: URL, network: URLSession = Net.session,
       pause: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
       bearer: @escaping @Sendable (Bool) async throws -> String?) {
    self.endpoint = endpoint
    self.network = network
    self.pause = pause
    self.bearer = bearer
  }

  static func validate(_ address: String) throws -> URL {
    let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), let host = url.host, url.user == nil, url.password == nil,
      url.fragment == nil,
      url.scheme == "https" || (url.scheme == "http" && (host == "localhost" || host.hasSuffix(".local")))
    else { throw MCPError.address }
    return url
  }

  /// - Parameter safe: true when repeating the call can't change anything.
  func rpc(_ method: String, _ params: [String: Any], notify: Bool = false, safe: Bool = true) async throws -> [String: Any] {
    var renewed = false, reopened = false, tries = 0
    var token = try await bearer(false)
    while true {
      do {
        return try await send(method, params, notify: notify, token: token)
      } catch let error as MCPError {
        switch error {
        case .unauthorized where !renewed:
          // The request was turned away before it ran, so sending it again is safe.
          renewed = true
          let fresh = try await bearer(true)
          guard fresh != token else { throw error }
          token = fresh
        case .http(404) where session != nil && !reopened && method != "initialize":
          reopened = true
          session = nil
          version = nil
          try await ensure()
        case .busy(let wait) where safe && tries < 2 && (wait ?? 0) <= 20:
          tries += 1
          try await pause(max(wait ?? 0, Double(tries) * 2))
        case .http(let code) where safe && tries < 2 && (500...599).contains(code):
          tries += 1
          try await pause(Double(tries) * 2)
        default: throw error
        }
      } catch let error as URLError where safe && tries < 1 && [.timedOut, .networkConnectionLost].contains(error.code) {
        tries += 1
        try await pause(1)
      }
    }
  }

  private func send(_ method: String, _ params: [String: Any], notify: Bool, token: String?) async throws -> [String: Any] {
    var request = URLRequest(url: endpoint, timeoutInterval: 45)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    if let version { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
    if let session { request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
    if let token, !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    var payload: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
    let id = nextID
    if !notify {
      payload["id"] = id
      nextID += 1
    }
    request.httpBody = try JSONSerialization.data(withJSONObject: payload)
    let (bytes, res) = try await network.bytes(for: request)
    guard let http = res as? HTTPURLResponse else { throw MCPError.format("No HTTP response.") }
    if http.statusCode == 401 || http.statusCode == 403 {
      let header = http.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
      throw MCPError.unauthorized(
        metadata: OAuth.param("resource_metadata", in: header).flatMap(URL.init(string:)),
        scope: OAuth.param("scope", in: header))
    }
    if http.statusCode == 429 {
      throw MCPError.busy(http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
    }
    guard (200...299).contains(http.statusCode) else { throw MCPError.http(http.statusCode) }
    if let s = http.value(forHTTPHeaderField: "Mcp-Session-Id") { session = s }
    if notify { return [:] }
    func message(_ d: Data) throws -> [String: Any]? {
      guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
        (o["id"] as? Int) == id || (o["id"] as? String) == String(id)
      else { return nil }
      if let e = o["error"] as? [String: Any] {
        throw MCPError.server((e["message"] as? String) ?? "The service reported an error.")
      }
      return o["result"] as? [String: Any] ?? [:]
    }
    var size = 0
    if http.mimeType == "text/event-stream" {
      for try await line in SSE.lines(bytes) {
        size += line.utf8.count
        guard size <= 2_000_000 else { throw MCPError.tooLarge }
        guard line.hasPrefix("data:") else { continue }
        if let r = try message(Data(line.dropFirst(5).utf8)) { return r }
      }
      throw MCPError.format("The stream ended without a reply.")
    }
    var data = Data()
    for try await b in bytes {
      data.append(b)
      guard data.count <= 2_000_000 else { throw MCPError.tooLarge }
    }
    guard let r = try message(data) else { throw MCPError.format("Missing reply.") }
    return r
  }

  /// Opens the session once, however many calls arrive together.
  func ensure() async throws {
    guard version == nil else { return }
    if let starting { return try await starting.value }
    let task = Task { try await open() }
    starting = task
    defer { starting = nil }
    try await task.value
  }

  private func open() async throws {
    let info = try await rpc(
      "initialize",
      [
        "protocolVersion": MCPClient.versions[0], "capabilities": [String: Any](),
        "clientInfo": ["name": "Afterthought", "title": "Afterthought", "version": "0.3"],
      ])
    let v = info["protocolVersion"] as? String ?? ""
    guard MCPClient.versions.contains(v) else {
      throw MCPError.format("Unsupported protocol version \(v.isEmpty ? "(none)" : v).")
    }
    version = v
    serverName = (info["serverInfo"] as? [String: Any])?["name"] as? String
    _ = try await rpc("notifications/initialized", [:], notify: true)
  }

  func tools() async throws -> [RemoteTool] {
    try await ensure()
    var all = [RemoteTool]()
    var cursor: String?
    for _ in 0..<10 {
      let r = try await rpc("tools/list", cursor.map { ["cursor": $0] } ?? [:])
      for t in r["tools"] as? [[String: Any]] ?? [] {
        guard let name = t["name"] as? String, name.count <= 128 else { continue }
        let schema = t["inputSchema"].flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }
          .map { String(decoding: $0, as: UTF8.self) } ?? "{\"type\":\"object\"}"
        let ann = t["annotations"] as? [String: Any]
        all.append(
          RemoteTool(
            name: name, title: (t["title"] as? String) ?? (ann?["title"] as? String),
            description: String(((t["description"] as? String) ?? "").prefix(1200)), schema: schema,
            readOnly: ann?["readOnlyHint"] as? Bool, destructive: ann?["destructiveHint"] as? Bool))
      }
      cursor = r["nextCursor"] as? String
      if cursor == nil { break }
    }
    return all
  }

  /// Returns the text content of a tool result. Non-text parts are summarized, never executed.
  func call(_ name: String, arguments: String, safe: Bool = false) async throws -> (text: String, isError: Bool) {
    try await ensure()
    guard let args = try JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any] else { throw MCPError.format("Invalid arguments.") }
    let r = try await rpc("tools/call", ["name": name, "arguments": args], safe: safe)
    var parts = [String]()
    for c in r["content"] as? [[String: Any]] ?? [] {
      switch c["type"] as? String {
      case "text": parts.append(c["text"] as? String ?? "")
      case "resource":
        if let res = c["resource"] as? [String: Any], let t = res["text"] as? String { parts.append(t) }
      case "resource_link": parts.append("Link: " + ((c["uri"] as? String) ?? ""))
      case let t?: parts.append("[\(t) content omitted]")
      default: break
      }
    }
    if parts.isEmpty, let s = r["structuredContent"],
      let d = try? JSONSerialization.data(withJSONObject: s)
    {
      parts.append(String(decoding: d, as: UTF8.self))
    }
    return (String(parts.joined(separator: "\n").prefix(24_000)), r["isError"] as? Bool ?? false)
  }
}

// MARK: OAuth 2.1 for MCP

nonisolated struct OAuthTokens: Codable, Sendable {
  var access: String
  var refresh: String?
  var expires: Date?
  var tokenEndpoint: String
  var clientID: String
  var resource: String
}

nonisolated struct PendingAuth: Sendable {
  var url: URL
  var verifier: String
  var state: String
  var tokenEndpoint: URL
  var clientID: String
  var resource: String
}

nonisolated enum OAuth {
  static let redirect = "afterthought://oauth/callback"
  static let scheme = "afterthought"

  static func param(_ name: String, in header: String) -> String? {
    guard let r = header.range(of: name + "=\"") else { return nil }
    let rest = header[r.upperBound...]
    guard let end = rest.firstIndex(of: "\"") else { return nil }
    return String(rest[..<end])
  }

  private static func json(_ url: URL) async -> [String: Any]? {
    guard url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
    var r = URLRequest(url: url, timeoutInterval: 15)
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    guard let (d, res) = try? await Net.session.data(for: r),
      (res as? HTTPURLResponse)?.statusCode == 200
    else { return nil }
    return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
  }

  private static func wellKnown(_ base: URL, _ suffix: String) -> [URL] {
    guard var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return [] }
    let path = c.path == "/" ? "" : c.path
    c.query = nil
    var out = [URL]()
    c.path = "/.well-known/" + suffix + path
    if let u = c.url { out.append(u) }
    c.path = "/.well-known/" + suffix
    if let u = c.url, !out.contains(u) { out.append(u) }
    return out
  }

  /// Discovers the authorization server, registers Afterthought dynamically and builds the
  /// browser URL with PKCE. No client secret is ever embedded or stored.
  /// - Parameter fresh: registers the app again instead of reusing the saved registration, in case
  ///   the service dropped it. Used when signing in again.
  static func prepare(endpoint: URL, metadata: URL?, scope: String?, connection: String, fresh: Bool = false) async throws
    -> PendingAuth
  {
    var prm: [String: Any]?
    if let metadata { prm = await json(metadata) }
    if prm == nil {
      for u in wellKnown(endpoint, "oauth-protected-resource") {
        if let p = await json(u) { prm = p; break }
      }
    }
    var issuer = endpoint
    if let s = (prm?["authorization_servers"] as? [String])?.first, let u = URL(string: s) { issuer = u }
    else if var c = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) {
      c.path = ""
      issuer = c.url ?? endpoint
    }
    var meta: [String: Any]?
    for u in wellKnown(issuer, "oauth-authorization-server") + wellKnown(issuer, "openid-configuration") {
      if let m = await json(u) { meta = m; break }
    }
    guard let meta, let authorize = (meta["authorization_endpoint"] as? String).flatMap(URL.init(string:)),
      let token = (meta["token_endpoint"] as? String).flatMap(URL.init(string:)),
      authorize.scheme == "https", token.scheme == "https"
    else { throw MCPError.server("This service doesn’t publish standard sign-in details.") }
    let methods = meta["code_challenge_methods_supported"] as? [String]
    guard methods == nil || methods!.contains("S256") else {
      throw MCPError.server("This service doesn’t support secure sign-in for apps (PKCE).")
    }
    let isTickTick = endpoint.host == "mcp.ticktick.com"
    let grants = isTickTick ? ["authorization_code"] : ["authorization_code", "refresh_token"]
    let issuerKey = "oauth.client." + (authorize.host ?? "")
    var clientID = fresh ? nil : Secrets.get(issuerKey)
    if clientID == nil {
      guard let reg = (meta["registration_endpoint"] as? String).flatMap(URL.init(string:)), reg.scheme == "https", reg.host != nil else {
        throw MCPError.server(
          "This service only accepts apps it has approved. Connect it through an automation hub such as Activepieces or Zapier instead.")
      }
      var r = URLRequest(url: reg, timeoutInterval: 20)
      r.httpMethod = "POST"
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      r.httpBody = try JSONSerialization.data(withJSONObject: [
        "client_name": "Afterthought", "redirect_uris": [redirect],
        "grant_types": grants, "response_types": ["code"],
        "token_endpoint_auth_method": "none", "application_type": "native",
      ])
      let (d, res) = try await Net.session.data(for: r)
      guard (200...299).contains((res as? HTTPURLResponse)?.statusCode ?? 0),
        let o = try JSONSerialization.jsonObject(with: d) as? [String: Any],
        let id = o["client_id"] as? String
      else { throw MCPError.server("This service declined Afterthought’s registration.") }
      Secrets.set(issuerKey, id)
      clientID = id
    }
    let verifier = random(48)
    let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    let state = random(24)
    let resource = canonical(endpoint)
    var c = URLComponents(url: authorize, resolvingAgainstBaseURL: false)!
    var items = c.queryItems ?? []
    items += [
      .init(name: "response_type", value: "code"), .init(name: "client_id", value: clientID),
      .init(name: "redirect_uri", value: redirect), .init(name: "code_challenge", value: challenge),
      .init(name: "code_challenge_method", value: "S256"), .init(name: "state", value: state),
      .init(name: "resource", value: resource),
    ]
    // TickTick advertises its task scopes in resource metadata rather than the 401 challenge.
    let scopes = scope ?? (isTickTick ? "tasks:read tasks:write" : nil)
    if let scopes, !scopes.isEmpty { items.append(.init(name: "scope", value: scopes)) }
    c.queryItems = items
    guard let url = c.url else { throw MCPError.address }
    return PendingAuth(
      url: url, verifier: verifier, state: state, tokenEndpoint: token, clientID: clientID!,
      resource: resource)
  }

  static func finish(_ p: PendingAuth, callback: URL) async throws -> OAuthTokens {
    guard callback.scheme == scheme, callback.host == "oauth", callback.path == "/callback" else { throw MCPError.address }
    let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
    if let e = items.first(where: { $0.name == "error" })?.value {
      throw MCPError.server(e == "access_denied" ? "Sign-in was cancelled." : "Sign-in failed (\(e)).")
    }
    guard items.first(where: { $0.name == "state" })?.value == p.state,
      let code = items.first(where: { $0.name == "code" })?.value
    else { throw MCPError.server("Sign-in response didn’t match. Try again.") }
    return try await exchange(
      p.tokenEndpoint,
      [
        "grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
        "client_id": p.clientID, "code_verifier": p.verifier, "resource": p.resource,
      ], clientID: p.clientID, resource: p.resource, previous: nil)
  }

  static func refresh(_ t: OAuthTokens, network: URLSession = Net.session) async throws -> OAuthTokens {
    guard let refresh = t.refresh, let url = URL(string: t.tokenEndpoint) else {
      throw MCPError.unauthorized(metadata: nil, scope: nil)
    }
    var form = ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": t.clientID]
    // Google's token endpoint has no resource parameter; those grants store it empty.
    if !t.resource.isEmpty { form["resource"] = t.resource }
    return try await exchange(url, form, clientID: t.clientID, resource: t.resource, previous: refresh, network: network)
  }

  static func exchange(
    _ url: URL, _ form: [String: String], clientID: String, resource: String, previous: String?, network: URLSession = Net.session
  ) async throws -> OAuthTokens {
    var r = URLRequest(url: url, timeoutInterval: 20)
    r.httpMethod = "POST"
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    r.httpBody = Data(
      form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
        .joined(separator: "&").utf8)
    let (d, res) = try await network.data(for: r)
    let code = (res as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200, let o = try JSONSerialization.jsonObject(with: d) as? [String: Any],
      let access = o["access_token"] as? String
    else {
      // Only a refused grant needs the owner. Anything else may pass, so the sign-in is kept.
      let reason = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["error"] as? String
      if code == 401 || code == 400 && [nil, "invalid_grant", "invalid_client", "unauthorized_client"].contains(reason) {
        throw MCPError.unauthorized(metadata: nil, scope: nil)
      }
      if code == 429 { throw MCPError.busy((res as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)) }
      throw MCPError.http(code)
    }
    let expiry = (o["expires_in"] as? Double).map { Date().addingTimeInterval($0) }
    return OAuthTokens(
      access: access, refresh: (o["refresh_token"] as? String) ?? previous, expires: expiry,
      tokenEndpoint: url.absoluteString, clientID: clientID, resource: resource)
  }

  static func canonical(_ u: URL) -> String {
    var c = URLComponents(url: u, resolvingAgainstBaseURL: false)!
    c.scheme = c.scheme?.lowercased()
    c.host = c.host?.lowercased()
    c.query = nil
    c.fragment = nil
    var s = c.url?.absoluteString ?? u.absoluteString
    if s.hasSuffix("/") && c.path != "/" { s.removeLast() }
    return s
  }

  static func random(_ n: Int) -> String {
    var bytes = [UInt8](repeating: 0, count: n)
    _ = SecRandomCopyBytes(kSecRandomDefault, n, &bytes)
    return Data(bytes).base64URL
  }
}

nonisolated extension Data {
  nonisolated var base64URL: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}
