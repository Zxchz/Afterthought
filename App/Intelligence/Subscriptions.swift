import AuthenticationServices
import Foundation
import Network
import Security
import UIKit

// Subscription and account sign-in for model providers that document it for third-party apps:
// Sign in with ChatGPT (plan usage) and OpenRouter (user-owned key). Both return to a one-shot
// HTTP listener on this iPhone's loopback interface while the sign-in sheet is open.

// MARK: Loopback listener

/// Accepts one matching `GET` on the loopback interface, answers it, and stops.
nonisolated final class LoopbackListener: @unchecked Sendable {
  private let listener: NWListener
  private let path: String
  private let queue = DispatchQueue(label: "Afterthought.Loopback")
  private let lock = NSLock()
  private var ready: CheckedContinuation<Void, Error>?
  private var waiting: CheckedContinuation<String, Error>?
  private var result: Result<String, Error>?

  init(port: UInt16, path: String) throws {
    let p = NWParameters.tcp
    p.requiredInterfaceType = .loopback
    p.acceptLocalOnly = true
    guard let port = NWEndpoint.Port(rawValue: port) else { throw ModelError.unavailable("Sign-in port unavailable.") }
    listener = try NWListener(using: p, on: port)
    self.path = path
  }

  func start() async throws {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      lock.withLock { ready = c }
      listener.stateUpdateHandler = { [weak self] state in
        guard let self else { return }
        switch state {
        case .ready: self.lock.withLock { let r = self.ready; self.ready = nil; return r }?.resume()
        case .failed(let e):
          self.lock.withLock { let r = self.ready; self.ready = nil; return r }?.resume(throwing: e)
          self.finish(.failure(ModelError.unavailable("Sign-in couldn’t listen for its reply. Close other apps using port \(self.listener.port?.rawValue ?? 0) and try again.")))
        default: break
        }
      }
      listener.newConnectionHandler = { [weak self] conn in self?.serve(conn) }
      listener.start(queue: queue)
    }
  }

  /// The request target, for example `/auth/callback?code=…`.
  func next() async throws -> String {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
        let done: Result<String, Error>? = lock.withLock {
          if let result { return result }
          waiting = c
          return nil
        }
        if let done { c.resume(with: done) }
      }
    } onCancel: { [weak self] in self?.finish(.failure(CancellationError())) }
  }

  func cancel() { listener.cancel() }
  /// Stops waiting. Has no effect once a reply arrived.
  func abandon(_ error: Error) { finish(.failure(error)) }

  private func finish(_ r: Result<String, Error>) {
    let c: CheckedContinuation<String, Error>? = lock.withLock {
      guard result == nil else { return nil }
      result = r
      let c = waiting
      waiting = nil
      return c
    }
    c?.resume(with: r)
  }

  private func serve(_ conn: NWConnection) {
    conn.start(queue: queue)
    conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
      guard let self else { conn.cancel(); return }
      let head = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
      let line = head.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
      let parts = line.split(separator: " ")
      let matches = parts.count >= 2 && parts[0] == "GET" && parts[1].split(separator: "?").first.map(String.init) == self.path
      let page = matches
        ? "<!doctype html><meta name=viewport content='width=device-width'><title>Afterthought</title><body style='font:17px -apple-system;padding:2em'>Signed in. You can return to Afterthought.</body>"
        : "Not found"
      let response = "HTTP/1.1 \(matches ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: \(page.utf8.count)\r\n\r\n\(page)"
      conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in conn.cancel() })
      if matches { self.finish(.success(String(parts[1]))) }
    }
  }
}

// MARK: Browser sheet

/// Shows the provider's sign-in page in the system authentication sheet. The reply arrives on the
/// loopback listener, so the sheet's own callback scheme is never used.
@MainActor final class BrowserSheet: NSObject, ASWebAuthenticationPresentationContextProviding {
  private var session: ASWebAuthenticationSession?

  func run(_ url: URL) async throws {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      let s = ASWebAuthenticationSession(url: url, callback: .customScheme("afterthought")) { _, error in
        c.resume(throwing: error ?? CancellationError())
      }
      s.prefersEphemeralWebBrowserSession = true
      s.presentationContextProvider = self
      session = s
      if !s.start() { session = nil; c.resume(throwing: ModelError.unavailable("Couldn’t open the sign-in page.")) }
    }
  }

  func cancel() { session?.cancel(); session = nil }

  nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    MainActor.assumeIsolated {
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows).first { $0.isKeyWindow }
        ?? ASPresentationAnchor(windowScene: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!)
    }
  }
}

nonisolated enum WebSignIn {
  /// Opens `url` and returns the loopback request target. Throws `CancellationError` when closed.
  @MainActor static func run(_ url: URL, port: UInt16, path: String) async throws -> String {
    let listener = try LoopbackListener(port: port, path: path)
    defer { listener.cancel() }
    try await listener.start()
    let sheet = BrowserSheet()
    let browser = Task { @MainActor in
      var failure: Error = CancellationError()
      do { try await sheet.run(url) } catch {
        if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin && !(error is CancellationError) { failure = error }
      }
      // The sheet closed. A reply that arrives in the same moment still wins.
      try? await Task.sleep(for: .milliseconds(400))
      listener.abandon(failure)
    }
    defer { browser.cancel(); sheet.cancel() }
    return try await listener.next()
  }
}

// MARK: ChatGPT plan

/// The ChatGPT sign-in for plan usage. Tokens stay in this iPhone's Keychain only.
actor ChatGPTAccount {
  static let shared = ChatGPTAccount()
  private static let sessionKey = "chatgpt.session"
  private static let clientKey = "chatgpt.client"
  private static let hostKey = "chatgpt.host"
  private var refreshing: Task<PlanSession, Error>?

  nonisolated static var current: PlanSession? {
    Secrets.get(sessionKey).flatMap { try? JSONDecoder().decode(PlanSession.self, from: Data($0.utf8)) }
  }
  private nonisolated static func save(_ s: PlanSession?) -> Bool {
    Secrets.set(sessionKey, s.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) })
  }
  /// One opaque ID per install, sent as `ext_agent_host_id`. Not derived from the device.
  private nonisolated static func hostID() -> String {
    let saved = Secrets.get(hostKey)
    let id = ChatGPTAuth.hostID(saved: saved)
    if id != saved { Secrets.set(hostKey, id) }
    return id
  }

  /// Runs Continue with ChatGPT. `reconsent` asks again after plan usage was declined.
  @MainActor static func signIn(reconsent: Bool = false) async throws -> PlanSession {
    let attempt = ChatGPTAuth.begin(clientID: Secrets.get(clientKey), hostID: hostID(), reconsent: reconsent)
    let target = try await WebSignIn.run(attempt.url, port: ChatGPTAuth.port, path: ChatGPTAuth.path)
    switch ChatGPTAuth.resolve(LoopbackCallback.parse(target: target, path: ChatGPTAuth.path), attempt: attempt) {
    case .cancelled: throw CancellationError()
    case .failed(let why): throw ModelError.unavailable(why)
    case .exchange(let code, let clientID):
      var r = URLRequest(url: ChatGPTAuth.tokenURL, timeoutInterval: 30)
      r.httpMethod = "POST"
      r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      r.httpBody = ChatGPTAuth.exchangeBody(code: code, clientID: clientID, verifier: attempt.verifier)
      let (data, res) = try await Net.session.data(for: r)
      let status = (res as? HTTPURLResponse)?.statusCode ?? 0
      guard status == 200 else {
        let e = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
        if e == "invalid_client" { Secrets.set(clientKey, nil) }
        throw ModelError.unavailable("ChatGPT sign-in failed (\(e ?? "HTTP \(status)")). Try again.")
      }
      guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
        let jwt = o["id_token"] as? String
      else { throw PlanAuthError.badResponse }
      let token = try IDToken(jwt)
      let subject = try token.validate(clientID: clientID, nonce: attempt.nonce)
      try await verifySignature(token)
      var s = try PlanSession.from(data, clientID: clientID)
      s.subject = subject
      s.email = token.email
      guard Secrets.set(clientKey, clientID), save(s) else {
        throw ModelError.unavailable("Couldn’t save the sign-in. Unlock your iPhone and try again.")
      }
      return s
    }
  }

  /// A current access token, refreshing at most once at a time.
  func accessToken(force: Bool = false) async throws -> String {
    guard let s = Self.current else { throw PlanAuthError.signedOut }
    guard force || s.needsRefresh() else { return s.access }
    if let refreshing { return try await refreshing.value.access }
    let t = Task { try await Self.refresh(s) }
    refreshing = t
    defer { refreshing = nil }
    return try await t.value.access
  }

  private static func refresh(_ s: PlanSession) async throws -> PlanSession {
    var r = URLRequest(url: ChatGPTAuth.tokenURL, timeoutInterval: 30)
    r.httpMethod = "POST"
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    r.httpBody = ChatGPTAuth.refreshBody(refresh: s.refresh, clientID: s.clientID)
    let (data, res) = try await Net.session.data(for: r)
    let status = (res as? HTTPURLResponse)?.statusCode ?? 0
    if status == 400 || status == 401 {
      // invalid_grant, expired, invalidated or reused: the session is gone. The client ID stays.
      _ = save(nil)
      throw PlanAuthError.expired
    }
    guard status == 200 else { throw ModelError.http(status, "") }
    let next = try PlanSession.from(data, clientID: s.clientID, previous: s)
    guard save(next) else { throw ModelError.unavailable("Couldn’t save the refreshed sign-in. Unlock your iPhone.") }
    return next
  }

  /// Revokes the refresh token when possible and forgets the session.
  static func signOut() async {
    if let s = current, let endpoint = try? await discovery()["revocation_endpoint"] as? String,
      let url = URL(string: endpoint), url.scheme == "https"
    {
      var r = URLRequest(url: url, timeoutInterval: 15)
      r.httpMethod = "POST"
      r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      r.httpBody = ChatGPTAuth.revokeBody(refresh: s.refresh, clientID: s.clientID)
      _ = try? await Net.session.data(for: r)
    }
    _ = save(nil)
  }

  struct PlanModel: Hashable, Sendable { var slug: String; var name: String }

  /// Models the signed-in account may use, as listed for it.
  static func models() async throws -> [PlanModel] {
    let token = try await shared.accessToken()
    var r = URLRequest(url: URL(string: ChatGPTAuth.resource + "/models")!, timeoutInterval: 15)
    r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    let (data, res) = try await Net.session.data(for: r)
    let status = (res as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw ModelError.plan(PlanIssue.from(body: data, status: status)) }
    let rows = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]]) ?? []
    return rows.compactMap { row in
      if let v = row["visibility"] as? String, v != "list" { return nil }
      guard let slug = (row["slug"] as? String) ?? (row["id"] as? String) else { return nil }
      return PlanModel(slug: slug, name: (row["display_name"] as? String) ?? slug)
    }
  }

  private static func discovery() async throws -> [String: Any] {
    let (data, _) = try await Net.session.data(from: ChatGPTAuth.discoveryURL)
    return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
  }

  /// Checks the ID token's RS256 signature against the issuer's published keys.
  private static func verifySignature(_ token: IDToken) async throws {
    guard token.header["alg"] as? String == "RS256" else { throw PlanAuthError.idToken("algorithm") }
    guard let jwks = try await discovery()["jwks_uri"] as? String, let url = URL(string: jwks),
      url.scheme == "https", url.host()?.hasSuffix("openai.com") == true
    else { throw PlanAuthError.idToken("keys") }
    let (data, _) = try await Net.session.data(from: url)
    let keys = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["keys"] as? [[String: Any]]) ?? []
    let kid = token.header["kid"] as? String
    guard let jwk = keys.first(where: { $0["kty"] as? String == "RSA" && (kid == nil || $0["kid"] as? String == kid) }),
      let n = (jwk["n"] as? String).flatMap(PKCE.unb64url), let e = (jwk["e"] as? String).flatMap(PKCE.unb64url),
      let key = SecKeyCreateWithData(
        RSAKeyDER.pkcs1(n: n, e: e) as CFData,
        [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
    else { throw PlanAuthError.idToken("keys") }
    guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, token.signingInput as CFData, token.signature as CFData, nil)
    else { throw PlanAuthError.idToken("signature") }
  }
}

/// ChatGPT plan inference through the Responses API with `store: false` and streaming, as the
/// plan-usage preview requires. Usage errors stop here; nothing falls back to paid billing.
nonisolated struct ChatGPTPlanModel: ChatModel {
  let model: String

  func run(
    system: String, history: [Turn], prompt: String, tools: [AgentTool],
    onText: @escaping @Sendable (String) async -> Void,
    execute: @escaping @Sendable (ToolCall) async -> String
  ) async throws -> String {
    guard !model.isEmpty else { throw ModelError.unavailable("Choose a model in Settings → Intelligence.") }
    var input: [[String: Any]] = history.map { ["role": $0.role.rawValue, "content": $0.text] }
    input.append(["role": "user", "content": prompt])
    let toolDefs: [[String: Any]] = tools.map {
      ["type": "function", "name": $0.name, "description": $0.summary, "parameters": $0.schema, "strict": false]
    }
    var useTools = !toolDefs.isEmpty
    var answer = ""
    var seen = Set<String>()
    var round = 0
    var retriedAuth = false
    while round < Models.rounds {
      try Task.checkCancellation()
      var body: [String: Any] = ["model": model, "instructions": system, "input": input, "store": false, "stream": true]
      if useTools && round < Models.rounds - 1 { body["tools"] = toolDefs }
      var r = URLRequest(url: URL(string: ChatGPTAuth.resource + "/responses")!, timeoutInterval: 180)
      r.httpMethod = "POST"
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
      r.setValue("Bearer " + (try await ChatGPTAccount.shared.accessToken(force: retriedAuth)), forHTTPHeaderField: "Authorization")
      r.httpBody = try JSONSerialization.data(withJSONObject: body)
      let (bytes, res) = try await Net.session.bytes(for: r)
      let status = (res as? HTTPURLResponse)?.statusCode ?? 0
      guard status == 200 else {
        var raw = Data()
        for try await b in bytes { raw.append(b); if raw.count > 16_384 { break } }
        let issue = PlanIssue.from(body: raw, status: status)
        if issue == .signInAgain && !retriedAuth { retriedAuth = true; continue }
        if case .unsupported = issue, useTools { useTools = false; continue }
        throw ModelError.plan(issue)
      }
      var fold = ResponsesFold()
      do {
        for try await line in SSE.lines(bytes) {
          guard line.hasPrefix("data:"),
            let o = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
          else { continue }
          if case .text = try fold.feed(o) { await onText(answer + fold.text) }
          if fold.completed { break }
        }
      } catch let f as ResponsesFailure {
        if case .unsupported? = f.issue, useTools { useTools = false; continue }
        throw f.issue.map(ModelError.plan) ?? ModelError.incomplete
      }
      guard fold.completed else { throw ModelError.incomplete }
      round += 1
      if fold.calls.isEmpty {
        answer += fold.text
        return answer
      }
      if !fold.text.isEmpty { answer += fold.text + "\n\n" }
      for c in fold.calls {
        let args = c.arguments.isEmpty ? "{}" : c.arguments
        input.append(["type": "function_call", "call_id": c.id, "name": c.name, "arguments": args])
        let result = seen.insert(c.name + args).inserted
          ? await execute(ToolCall(id: c.id, name: c.name, arguments: args))
          : "Same call as before; its result is above. Answer the owner now."
        input.append(["type": "function_call_output", "call_id": c.id, "output": result])
      }
    }
    return answer
  }
}

// MARK: OpenRouter

nonisolated enum OpenRouterSignIn {
  /// Returns a new OpenRouter key owned by the signed-in user.
  @MainActor static func run() async throws -> String {
    let start = OpenRouterAuth.begin()
    let target = try await WebSignIn.run(start.url, port: OpenRouterAuth.port, path: OpenRouterAuth.path)
    switch LoopbackCallback.parse(target: target, path: OpenRouterAuth.path) {
    case .denied: throw CancellationError()
    case .failed(let why): throw ModelError.unavailable(why)
    case .code(let code, let state, _, _):
      guard state.isEmpty || state == start.state else { throw ModelError.unavailable("Sign-in response didn’t match this request.") }
      var r = URLRequest(url: OpenRouterAuth.keysURL, timeoutInterval: 30)
      r.httpMethod = "POST"
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      r.httpBody = OpenRouterAuth.exchangeBody(code: code, verifier: start.verifier)
      let (data, res) = try await Net.session.data(for: r)
      let status = (res as? HTTPURLResponse)?.statusCode ?? 0
      guard status == 200 || status == 201,
        let key = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["key"] as? String, !key.isEmpty
      else { throw ModelError.http(status, "") }
      return key
    }
  }
}
