import CryptoKit
import Foundation

nonisolated enum MCPError: LocalizedError {
  case address
  case unauthorized(metadata: URL?, scope: String?)
  case http(Int)
  case format(String)
  case tooLarge
  case server(String)
  var errorDescription: String? {
    switch self {
    case .address: "Enter an HTTPS address without credentials in it."
    case .unauthorized: "This service needs you to sign in."
    case .http(let c): c == 404 ? "Nothing answered at that address." : "The service returned an error (\(c))."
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
actor MCPClient {
  static let versions = ["2025-11-25", "2025-06-18", "2025-03-26"]
  let endpoint: URL
  private let bearer: @Sendable () async throws -> String?
  private var session: String?
  private var version: String?
  private var nextID = 1
  private(set) var serverName: String?

  init(endpoint: URL, bearer: @escaping @Sendable () async throws -> String?) {
    self.endpoint = endpoint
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

  private func rpc(_ method: String, _ params: [String: Any], notify: Bool = false) async throws
    -> [String: Any]
  {
    var request = URLRequest(url: endpoint, timeoutInterval: 45)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    if let version { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
    if let session { request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
    if let token = try await bearer(), !token.isEmpty {
      request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    }
    var payload: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
    let id = nextID
    if !notify {
      payload["id"] = id
      nextID += 1
    }
    request.httpBody = try JSONSerialization.data(withJSONObject: payload)
    let (bytes, res) = try await Net.session.bytes(for: request)
    guard let http = res as? HTTPURLResponse else { throw MCPError.format("No HTTP response.") }
    if http.statusCode == 401 || http.statusCode == 403 {
      let header = http.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
      throw MCPError.unauthorized(
        metadata: OAuth.param("resource_metadata", in: header).flatMap(URL.init(string:)),
        scope: OAuth.param("scope", in: header))
    }
    if http.statusCode == 404, session != nil {
      // The server forgot our session. Start over once.
      session = nil
      version = nil
      throw MCPError.server("Session expired. Try again.")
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

  private func ensure() async throws {
    guard session == nil && version == nil else { return }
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
  func call(_ name: String, arguments: String) async throws -> (text: String, isError: Bool) {
    try await ensure()
    guard let args = try JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any] else { throw MCPError.format("Invalid arguments.") }
    let r = try await rpc("tools/call", ["name": name, "arguments": args])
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
  static func prepare(endpoint: URL, metadata: URL?, scope: String?, connection: String) async throws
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
    var clientID = Secrets.get(issuerKey)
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

  static func refresh(_ t: OAuthTokens) async throws -> OAuthTokens {
    guard let refresh = t.refresh, let url = URL(string: t.tokenEndpoint) else {
      throw MCPError.unauthorized(metadata: nil, scope: nil)
    }
    var form = ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": t.clientID]
    // Google's token endpoint has no resource parameter; those grants store it empty.
    if !t.resource.isEmpty { form["resource"] = t.resource }
    return try await exchange(url, form, clientID: t.clientID, resource: t.resource, previous: refresh)
  }

  static func exchange(
    _ url: URL, _ form: [String: String], clientID: String, resource: String, previous: String?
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
    let (d, res) = try await Net.session.data(for: r)
    let code = (res as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200, let o = try JSONSerialization.jsonObject(with: d) as? [String: Any],
      let access = o["access_token"] as? String
    else {
      if code == 400 || code == 401 { throw MCPError.unauthorized(metadata: nil, scope: nil) }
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

// MARK: Directory

/// Searches the official MCP Registry for services with a hosted endpoint. Discovery only:
/// nothing is installed or run, and every connection still goes through review.
nonisolated enum Registry {
  struct Server: Identifiable, Hashable, Sendable {
    var id: String { url }
    var name: String
    var title: String
    var summary: String
    var url: String
    var website: String?
  }
  static func search(_ q: String) async throws -> [Server] {
    var out = [Server]()
    var seen = Set<String>()
    for v in Guards.variants(q) {
      for s in try await page(v) where seen.insert(s.url).inserted && !out.contains(where: { $0.name == s.name }) {
        out.append(s)
      }
      if out.count >= 8 { break }
    }
    return out
  }

  private static func page(_ q: String) async throws -> [Server] {
    var c = URLComponents(string: "https://registry.modelcontextprotocol.io/v0/servers")!
    c.queryItems = [.init(name: "search", value: q), .init(name: "limit", value: "40"), .init(name: "version", value: "latest")]
    var r = URLRequest(url: c.url!, timeoutInterval: 15)
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    let (d, res) = try await Net.session.data(for: r)
    guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw MCPError.http((res as? HTTPURLResponse)?.statusCode ?? 0) }
    let o = try JSONSerialization.jsonObject(with: d) as? [String: Any]
    var out = [Server]()
    var seen = Set<String>()
    for item in o?["servers"] as? [[String: Any]] ?? [] {
      let s = (item["server"] as? [String: Any]) ?? item
      guard let name = s["name"] as? String else { continue }
      for remote in s["remotes"] as? [[String: Any]] ?? [] {
        guard (remote["type"] as? String) == "streamable-http", let url = remote["url"] as? String,
          url.hasPrefix("https://"), !url.contains("{"), seen.insert(url).inserted
        else { continue }
        let title = (s["title"] as? String) ?? name.split(separator: "/").last.map(String.init) ?? name
        out.append(
          Server(
            name: name, title: title, summary: (s["description"] as? String) ?? "", url: url,
            website: s["websiteUrl"] as? String))
        break
      }
    }
    return out
  }
}

// Keep recording inventories and signed URLs out of Memo, history and tool receipts.
extension MCPClient {
  private func plaudResult<T: Decodable & Sendable>(_ name: String, _ args: [String: Any], as: T.Type) async throws -> T {
    guard endpoint.absoluteString == "https://mcp.plaud.ai/mcp" else { throw MCPError.address }
    try await ensure()
    let result = try await rpc("tools/call", ["name": name, "arguments": args])
    guard result["isError"] as? Bool != true, let object = result["structuredContent"] as? [String: Any]
    else { throw Issue.audio }
    return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
  }

  func plaudList() async throws -> [PlaudItem] {
    var items = [PlaudItem]()
    var seen = Set<String>()
    for index in 1...100 {
      let page = try await plaudResult("list_files", ["page": index, "page_size": 100], as: PlaudPage.self)
      guard page.page == index, page.page_size > 0 else { throw Issue.audio }
      for item in page.data where item.is_team_file != true {
        guard !item.id.isEmpty, seen.insert(item.id).inserted else { throw Issue.audio }
        items.append(item)
      }
      if page.data.count < page.page_size { return items }
    }
    throw MCPError.tooLarge
  }

  func plaudDownload(_ id: String) async throws -> URL {
    let info = try await plaudResult("get_file", ["file_id": id], as: PlaudInventory.self)
    guard let url = URL(string: info.presigned_url), url.scheme == "https",
          url.host?.hasSuffix(".amazonaws.com") == true, url.user == nil,
          url.password == nil, url.port == nil, url.fragment == nil else { throw Issue.audio }
    let (tmp, response) = try await Net.session.download(from: url)
    defer { try? FileManager.default.removeItem(at: tmp) }
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          response.expectedContentLength > 0, response.expectedContentLength <= 536870912,
          Int64(try tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) == response.expectedContentLength
    else { throw Issue.audio }
    let target = FileManager.default.temporaryDirectory.appending(path: "NotePin-" + UUID().uuidString + ".caf")
    try PlaudAudio.wrap(tmp, at: target)
    return target
  }
}

nonisolated struct PlaudItem: Decodable, Sendable {
  let id: String
  let created_at: String?
  let is_team_file: Bool?
}
nonisolated struct PlaudPage: Decodable, Sendable {
  let data: [PlaudItem]
  let page: Int
  let page_size: Int
}
nonisolated struct PlaudInventory: Decodable, Sendable {
  let presigned_url: String
}
