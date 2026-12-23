import CryptoKit
import Foundation

// Subscription sign-in that providers document for third-party apps. Pure logic only: URLs,
// callback parsing, token and ID token checks, and plan error codes. Network and UI live in
// App/Intelligence/Subscriptions.swift. Checked against OpenAI's Sign in with ChatGPT docs
// (open-source plan usage) and OpenRouter's PKCE docs on 14 December 2026.

nonisolated enum PKCE {
  static func random(_ bytes: Int = 32) -> String {
    var g = SystemRandomNumberGenerator()
    return b64url(Data((0..<bytes).map { _ in UInt8.random(in: 0...255, using: &g) }))
  }
  static func challenge(_ verifier: String) -> String { b64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }
  static func b64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  static func unb64url(_ s: String) -> Data? {
    var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while t.count % 4 != 0 { t += "=" }
    return Data(base64Encoded: t)
  }
}

/// What a loopback callback carried. The listener hands over the request target only.
nonisolated enum LoopbackCallback: Equatable, Sendable {
  case code(code: String, state: String, clientID: String?, scope: String?)
  case denied(state: String?)
  case failed(String)

  /// Parses `GET <target>`. Anything other than the expected path is `.failed`.
  static func parse(target: String, path: String) -> LoopbackCallback {
    guard let parts = URLComponents(string: "http://127.0.0.1" + target), parts.path == path else {
      return .failed("Unexpected callback.")
    }
    let q = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    if let error = q["error"] {
      return error == "access_denied" ? .denied(state: q["state"]) : .failed(error)
    }
    guard let code = q["code"], !code.isEmpty else { return .failed("The callback had no code.") }
    // A missing state is kept empty, so a flow that sent one rejects it.
    return .code(code: code, state: q["state"] ?? "", clientID: q["client_id"].flatMap { $0.isEmpty ? nil : $0 }, scope: q["scope"])
  }
}

// MARK: Sign in with ChatGPT

nonisolated enum ChatGPTAuth {
  static let issuer = "https://auth.openai.com"
  static let authorizeURL = URL(string: "https://auth.openai.com/api/accounts/authorize")!
  static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
  static let discoveryURL = URL(string: "https://auth.openai.com/.well-known/openid-configuration")!
  static let resource = "https://api.openai.com/v1"
  static let manageUsage = URL(string: "https://chatgpt.com/settings/usage")!
  static let learnMore = URL(string: "https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites")!
  /// First registration only. The issued `oaiapp_…` ID replaces it and is never this value.
  static let dynamicClient = "dynamic_agent_client"
  static let planScope = "chatgpt.tokens.use.direct"
  static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
  /// Only the port may vary; host must be 127.0.0.1, never localhost.
  static let port: UInt16 = 1455
  static let path = "/auth/callback"
  static var redirect: String { "http://127.0.0.1:\(port)\(path)" }

  /// OpenAI accepts `urn:uuid:<UUIDv4>`, a JWK thumbprint URN or `did:key`. A bare UUID saved by
  /// an earlier build is kept and given the prefix, so the host stays the same.
  static func hostID(saved: String?) -> String {
    if let saved, saved.hasPrefix("urn:uuid:"), UUID(uuidString: String(saved.dropFirst(9))) != nil { return saved.lowercased() }
    if let saved, UUID(uuidString: saved) != nil { return "urn:uuid:" + saved.lowercased() }
    return "urn:uuid:" + UUID().uuidString.lowercased()
  }

  struct Attempt: Sendable, Equatable {
    var state: String
    var nonce: String
    var verifier: String
    /// The issued client ID, or `dynamicClient` when registering.
    var clientID: String
    var url: URL
  }

  static func begin(clientID: String?, hostID: String, reconsent: Bool = false) -> Attempt {
    let state = PKCE.random(), nonce = PKCE.random(), verifier = PKCE.random(48)
    let client = clientID ?? dynamicClient
    var items = [
      URLQueryItem(name: "response_type", value: "code"),
      URLQueryItem(name: "client_id", value: client),
      URLQueryItem(name: "redirect_uri", value: redirect),
      URLQueryItem(name: "scope", value: scope),
      URLQueryItem(name: "resource", value: resource),
      URLQueryItem(name: "state", value: state),
      URLQueryItem(name: "nonce", value: nonce),
      URLQueryItem(name: "code_challenge_method", value: "S256"),
      URLQueryItem(name: "code_challenge", value: PKCE.challenge(verifier)),
      URLQueryItem(name: "ext_agent_host_id", value: hostID),
    ]
    if clientID == nil { items.append(URLQueryItem(name: "agent_name_hint", value: "Afterthought")) }
    if reconsent { items.append(URLQueryItem(name: "prompt", value: "consent")) }
    var c = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)!
    // Every value is percent-encoded, including ":" and "/", as the sign-in docs ask.
    c.percentEncodedQueryItems = items.map { URLQueryItem(name: $0.name, value: $0.value.map(strict)) }
    return Attempt(state: state, nonce: nonce, verifier: verifier, clientID: client, url: c.url!)
  }

  enum Outcome: Equatable, Sendable {
    /// Exchange `code` using `clientID`, the issued ID to persist.
    case exchange(code: String, clientID: String)
    case cancelled
    case failed(String)
  }

  /// Validates state and resolves the client ID. A first registration must return an issued ID.
  static func resolve(_ cb: LoopbackCallback, attempt: Attempt) -> Outcome {
    switch cb {
    case .denied(let state):
      return state == attempt.state ? .cancelled : .failed("Sign-in response didn’t match this request.")
    case .failed(let why): return .failed(why)
    case .code(let code, let state, let issued, _):
      guard state == attempt.state else { return .failed("Sign-in response didn’t match this request.") }
      if attempt.clientID == dynamicClient {
        guard let issued, issued != dynamicClient else { return .failed("ChatGPT didn’t issue a client ID.") }
        return .exchange(code: code, clientID: issued)
      }
      return .exchange(code: code, clientID: attempt.clientID)
    }
  }

  static func strict(_ s: String) -> String {
    var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    allowed.insert(charactersIn: "-._~")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
  }
  static func form(_ fields: [(String, String)]) -> Data {
    Data(fields.map { "\($0.0)=\(strict($0.1))" }.joined(separator: "&").utf8)
  }
  static func exchangeBody(code: String, clientID: String, verifier: String) -> Data {
    form([("grant_type", "authorization_code"), ("client_id", clientID), ("code", code),
          ("code_verifier", verifier), ("redirect_uri", redirect), ("resource", resource)])
  }
  /// Scope is omitted so the existing grant is kept.
  static func refreshBody(refresh: String, clientID: String) -> Data {
    form([("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", refresh), ("resource", resource)])
  }
  static func revokeBody(refresh: String, clientID: String) -> Data {
    form([("token", refresh), ("token_type_hint", "refresh_token"), ("client_id", clientID)])
  }
}

/// A signed-in ChatGPT plan session. Stored only in the device Keychain.
nonisolated struct PlanSession: Codable, Equatable, Sendable {
  var clientID: String
  var access: String
  var refresh: String
  var expires: Date
  var scope: String
  var email: String?
  var subject: String
  var planUsage: Bool { scope.split(separator: " ").contains { $0 == Substring(ChatGPTAuth.planScope) } }

  /// Builds a session from a token response. `previous` supplies values a refresh may omit.
  static func from(_ data: Data, clientID: String, previous: PlanSession? = nil, now: Date = Date()) throws -> PlanSession {
    guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let access = o["access_token"] as? String, !access.isEmpty
    else { throw PlanAuthError.badResponse }
    let refresh = (o["refresh_token"] as? String) ?? previous?.refresh
    guard let refresh, !refresh.isEmpty else { throw PlanAuthError.noRefresh }
    let lifetime = (o["expires_in"] as? NSNumber)?.doubleValue ?? 3600
    let scope = (o["scope"] as? String) ?? previous?.scope ?? ""
    return PlanSession(
      clientID: clientID, access: access, refresh: refresh, expires: now.addingTimeInterval(lifetime),
      scope: scope, email: previous?.email, subject: previous?.subject ?? "")
  }
  func needsRefresh(now: Date = Date()) -> Bool { now.addingTimeInterval(120) >= expires }
}

nonisolated enum PlanAuthError: LocalizedError, Equatable {
  case badResponse, noRefresh, idToken(String), signedOut, expired
  var errorDescription: String? {
    switch self {
    case .badResponse: "ChatGPT returned an unexpected sign-in response."
    case .noRefresh: "ChatGPT didn’t allow staying signed in. Try again and allow offline access."
    case .idToken(let why): "ChatGPT’s identity token was rejected: \(why)."
    case .signedOut: "Continue with ChatGPT in Settings → AI model."
    case .expired: "Your ChatGPT sign-in expired. Continue with ChatGPT in Settings → AI model."
    }
  }
}

/// OpenID Connect ID token checks. The signature is checked separately against OpenAI's JWKS.
nonisolated struct IDToken {
  var header: [String: Any]
  var claims: [String: Any]
  var signingInput: Data
  var signature: Data

  init(_ jwt: String) throws {
    let p = jwt.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard p.count == 3, let h = PKCE.unb64url(p[0]), let c = PKCE.unb64url(p[1]), let s = PKCE.unb64url(p[2]),
      let header = try? JSONSerialization.jsonObject(with: h) as? [String: Any],
      let claims = try? JSONSerialization.jsonObject(with: c) as? [String: Any]
    else { throw PlanAuthError.idToken("malformed") }
    self.header = header
    self.claims = claims
    signingInput = Data((p[0] + "." + p[1]).utf8)
    signature = s
  }

  /// Issuer, audience, expiry and nonce. Returns the subject.
  func validate(clientID: String, nonce: String, now: Date = Date()) throws -> String {
    guard (claims["iss"] as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == ChatGPTAuth.issuer
    else { throw PlanAuthError.idToken("issuer") }
    let aud = (claims["aud"] as? [String]) ?? [(claims["aud"] as? String) ?? ""]
    guard aud.contains(clientID) else { throw PlanAuthError.idToken("audience") }
    guard let exp = (claims["exp"] as? NSNumber)?.doubleValue, Date(timeIntervalSince1970: exp + 60) > now
    else { throw PlanAuthError.idToken("expired") }
    guard claims["nonce"] as? String == nonce else { throw PlanAuthError.idToken("nonce") }
    guard let sub = claims["sub"] as? String, !sub.isEmpty else { throw PlanAuthError.idToken("subject") }
    return sub
  }
  var email: String? { claims["email"] as? String }
}

/// Encodes an RSA JWK (n, e) as a PKCS#1 RSAPublicKey for `SecKeyCreateWithData`.
nonisolated enum RSAKeyDER {
  static func pkcs1(n: Data, e: Data) -> Data {
    func integer(_ d: Data) -> Data {
      var b = Data(d.drop { $0 == 0 })
      if b.isEmpty { b = Data([0]) }
      if b.first! & 0x80 != 0 { b.insert(0, at: 0) }
      return Data([0x02]) + length(b.count) + b
    }
    let body = integer(n) + integer(e)
    return Data([0x30]) + length(body.count) + body
  }
  static func length(_ n: Int) -> Data {
    if n < 0x80 { return Data([UInt8(n)]) }
    var v = n, bytes = [UInt8]()
    while v > 0 { bytes.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
    return Data([0x80 | UInt8(bytes.count)] + bytes)
  }
}

/// Plan usage errors from OpenAI's errors-and-recovery table. Usage errors stop inference; OpenAI
/// never switches billing, and neither does Afterthought.
nonisolated enum PlanIssue: Equatable, Sendable {
  case limit, busy, notEligible, unavailable, unsupported(param: String?), signInAgain, other(String)

  static func from(code: String?, param: String? = nil, status: Int) -> PlanIssue {
    switch code ?? "" {
    case "subscription_sharing_usage_limit_exceeded": return .limit
    case "subscription_sharing_user_not_eligible": return .notEligible
    case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable": return .unavailable
    case "subscription_sharing_unsupported_capability": return .unsupported(param: param)
    case "subscription_sharing_invalid_user", "chatpass_v2_scope_not_authorized",
      "chatpass_v2_invalid_authorization_context":
      return .signInAgain
    default:
      if status == 401 { return .signInAgain }
      // Only the code above means the plan's limit. A bare 429 is a short pause.
      if status == 429 { return .busy }
      if status >= 500 { return .unavailable }
      return .other(code ?? "HTTP \(status)")
    }
  }

  /// Reads `{"error": {"code", "param"}}` or `{"detail": …}` from an error body.
  static func from(body: Data, status: Int) -> PlanIssue {
    let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    let e = o?["error"] as? [String: Any]
    return from(code: e?["code"] as? String, param: e?["param"] as? String, status: status)
  }

  var message: String {
    switch self {
    case .limit: "Usage limit reached. Your ChatGPT plan’s limit for this app is used up for now. Manage usage in your ChatGPT settings."
    case .busy: "ChatGPT is busy right now. Try again in a minute."
    case .notEligible: "This ChatGPT account can’t share its plan with other apps. Go, Plus, Pro and Business plans can."
    case .unavailable: "ChatGPT plan usage is temporarily unavailable. Try again shortly."
    case .unsupported: "ChatGPT plan usage doesn’t support part of this request."
    case .signInAgain: "Continue with ChatGPT again in Settings → AI model."
    case .other(let code): "ChatGPT returned an error (\(code))."
    }
  }
}

/// Folds OpenAI Responses streaming events. Only `response.completed` counts as success.
nonisolated struct ResponsesFold {
  struct Call: Equatable, Sendable { var id: String; var name: String; var arguments: String }
  enum Step: Equatable { case text(String), done, none }

  private(set) var text = ""
  private(set) var calls = [Call]()
  private(set) var completed = false

  mutating func feed(_ event: [String: Any]) throws -> Step {
    switch event["type"] as? String {
    case "response.output_text.delta":
      let d = event["delta"] as? String ?? ""
      text += d
      return d.isEmpty ? .none : .text(d)
    case "response.completed":
      let output = (event["response"] as? [String: Any])?["output"] as? [[String: Any]] ?? []
      calls = output.compactMap {
        guard $0["type"] as? String == "function_call", let id = $0["call_id"] as? String,
          let name = $0["name"] as? String
        else { return nil }
        return Call(id: id, name: name, arguments: ($0["arguments"] as? String) ?? "{}")
      }
      if text.isEmpty {
        text = output.filter { $0["type"] as? String == "message" }
          .flatMap { $0["content"] as? [[String: Any]] ?? [] }
          .compactMap { $0["type"] as? String == "output_text" ? $0["text"] as? String : nil }.joined()
      }
      completed = true
      return .done
    case "response.failed":
      let e = (event["response"] as? [String: Any])?["error"] as? [String: Any]
      throw ResponsesFailure(issue: PlanIssue.from(code: e?["code"] as? String, param: e?["param"] as? String, status: 0))
    case "response.incomplete":
      throw ResponsesFailure(issue: nil)
    case "error":
      let e = (event["error"] as? [String: Any]) ?? event
      throw ResponsesFailure(issue: PlanIssue.from(code: e["code"] as? String, param: e["param"] as? String, status: 0))
    default:
      return .none
    }
  }
}

/// `issue == nil` means the reply ended early.
nonisolated struct ResponsesFailure: Error, Equatable { var issue: PlanIssue? }

// MARK: OpenRouter PKCE

/// OpenRouter's sign-in returns a user-owned key billed to the user's OpenRouter credits.
nonisolated enum OpenRouterAuth {
  static let authURL = URL(string: "https://openrouter.ai/auth")!
  static let keysURL = URL(string: "https://openrouter.ai/api/v1/auth/keys")!
  static let port: UInt16 = 3000
  static let path = "/openrouter/callback"
  static var redirect: String { "http://localhost:\(port)\(path)" }

  static func begin() -> (state: String, verifier: String, url: URL) {
    let state = PKCE.random(), verifier = PKCE.random(48)
    var c = URLComponents(url: authURL, resolvingAgainstBaseURL: false)!
    c.queryItems = [
      URLQueryItem(name: "callback_url", value: redirect),
      URLQueryItem(name: "code_challenge", value: PKCE.challenge(verifier)),
      URLQueryItem(name: "code_challenge_method", value: "S256"),
      URLQueryItem(name: "key_label", value: "Afterthought"),
      URLQueryItem(name: "state", value: state),
    ]
    return (state, verifier, c.url!)
  }
  static func exchangeBody(code: String, verifier: String) -> Data {
    (try? JSONSerialization.data(withJSONObject: ["code": code, "code_verifier": verifier, "code_challenge_method": "S256"])) ?? Data()
  }
}
