import Foundation
import Security

/// Synthetic checks for subscription sign-in: PKCE, Sign in with ChatGPT URLs and callbacks,
/// token handling, ID token checks with a locally generated RSA key, plan usage errors, the
/// Responses stream fold, and OpenRouter's PKCE start. No network, account or real token.
@main struct SubscriptionAuth {
  static func check(_ value: Bool, _ message: String) {
    guard value else { fatalError("FAILED: \(message)") }
  }
  static func query(_ url: URL) -> [String: String] {
    Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
  }
  static func jwt(_ header: [String: Any], _ claims: [String: Any], sign: (Data) -> Data = { _ in Data([1]) }) -> String {
    let h = PKCE.b64url(try! JSONSerialization.data(withJSONObject: header))
    let c = PKCE.b64url(try! JSONSerialization.data(withJSONObject: claims))
    return h + "." + c + "." + PKCE.b64url(sign(Data((h + "." + c).utf8)))
  }

  static func main() async throws {
    // MARK: PKCE (expected value computed with openssl dgst -sha256 | base64url)
    check(PKCE.challenge("synthetic-verifier-0123456789-abcdefghijklmnop") == "DLUqig3dIOexSCW_nqqTHG9cbgfUzfLkhDU0UEuJHKs", "S256 challenge")
    check(PKCE.random() != PKCE.random() && !PKCE.random().contains("="), "random verifiers are unique and unpadded")

    // MARK: Authorize URLs
    let first = ChatGPTAuth.begin(clientID: nil, hostID: "host-1")
    var q = query(first.url)
    check(first.url.absoluteString.hasPrefix("https://auth.openai.com/api/accounts/authorize?"), "authorize endpoint")
    check(q["client_id"] == "dynamic_agent_client" && q["agent_name_hint"] == "Afterthought" && q["ext_agent_host_id"] == "host-1", "first registration parameters")
    check(q["redirect_uri"] == "http://127.0.0.1:1455/auth/callback", "loopback redirect uses 127.0.0.1")
    check(q["scope"]!.split(separator: " ").contains("chatgpt.tokens.use.direct") && q["resource"] == "https://api.openai.com/v1", "plan scope and resource")
    check(q["code_challenge"] == PKCE.challenge(first.verifier) && q["code_challenge_method"] == "S256", "challenge matches verifier")
    check(q["state"] == first.state && q["nonce"] == first.nonce && q["prompt"] == nil, "state and nonce")
    let again = ChatGPTAuth.begin(clientID: "oaiapp_123", hostID: "host-1", reconsent: true)
    q = query(again.url)
    check(q["client_id"] == "oaiapp_123" && q["agent_name_hint"] == nil && q["prompt"] == "consent", "reauthorization parameters")
    check(again.state != first.state && again.verifier != first.verifier, "fresh values per attempt")

    // MARK: Host ID (OpenAI rejected a bare UUID on a real phone)
    let fresh = ChatGPTAuth.hostID(saved: nil)
    check(fresh.hasPrefix("urn:uuid:") && UUID(uuidString: String(fresh.dropFirst(9)))?.uuidString.lowercased() == String(fresh.dropFirst(9)), "new host ID is urn:uuid")
    check(ChatGPTAuth.hostID(saved: "3F2B7C1E-0D4A-4E8B-9C2F-1A2B3C4D5E6F") == "urn:uuid:3f2b7c1e-0d4a-4e8b-9c2f-1a2b3c4d5e6f", "bare UUID migrates to the same host")
    check(ChatGPTAuth.hostID(saved: fresh) == fresh, "saved host ID is reused")
    check(ChatGPTAuth.hostID(saved: "garbage") != "garbage", "invalid saved value replaced")
    let urn = ChatGPTAuth.begin(clientID: nil, hostID: fresh)
    check(urn.url.absoluteString.contains("ext_agent_host_id=urn%3Auuid%3A"), "host ID colons are encoded")
    check(urn.url.absoluteString.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback"), "redirect is encoded")
    check(query(urn.url)["ext_agent_host_id"] == fresh, "host ID decodes unchanged")

    // MARK: Callbacks
    let path = ChatGPTAuth.path
    check(LoopbackCallback.parse(target: "/favicon.ico", path: path) == .failed("Unexpected callback."), "other paths rejected")
    let good = LoopbackCallback.parse(target: "\(path)?code=abc&scope=openid+chatgpt.tokens.use.direct&state=\(first.state)&client_id=oaiapp_9", path: path)
    check(ChatGPTAuth.resolve(good, attempt: first) == .exchange(code: "abc", clientID: "oaiapp_9"), "registration returns the issued client ID")
    let noClient = LoopbackCallback.parse(target: "\(path)?code=abc&state=\(first.state)", path: path)
    check(ChatGPTAuth.resolve(noClient, attempt: first) == .failed("ChatGPT didn’t issue a client ID."), "registration without a client ID fails")
    let reauth = LoopbackCallback.parse(target: "\(path)?code=xyz&state=\(again.state)", path: path)
    check(ChatGPTAuth.resolve(reauth, attempt: again) == .exchange(code: "xyz", clientID: "oaiapp_123"), "reauthorization keeps the saved client ID")
    let forged = LoopbackCallback.parse(target: "\(path)?code=abc&state=other&client_id=oaiapp_9", path: path)
    if case .failed = ChatGPTAuth.resolve(forged, attempt: first) {} else { check(false, "state mismatch rejected") }
    let stateless = LoopbackCallback.parse(target: "\(path)?code=abc&client_id=oaiapp_9", path: path)
    if case .failed = ChatGPTAuth.resolve(stateless, attempt: first) {} else { check(false, "missing state rejected") }
    let denied = LoopbackCallback.parse(target: "\(path)?error=access_denied&state=\(first.state)", path: path)
    check(ChatGPTAuth.resolve(denied, attempt: first) == .cancelled, "declined consent is a cancel")

    // MARK: Token bodies and sessions
    let body = String(decoding: ChatGPTAuth.exchangeBody(code: "a+b/c=", clientID: "oaiapp_1", verifier: "v"), as: UTF8.self)
    check(body.contains("code=a%2Bb%2Fc%3D") && body.contains("grant_type=authorization_code") && body.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback"), "form encoding")
    let refreshBody = String(decoding: ChatGPTAuth.refreshBody(refresh: "r1", clientID: "oaiapp_1"), as: UTF8.self)
    check(refreshBody.contains("grant_type=refresh_token") && refreshBody.contains("client_id=oaiapp_1") && !refreshBody.contains("scope="), "refresh keeps the grant without scope")
    check(!refreshBody.contains("dynamic_agent_client"), "refresh never uses the registration client")
    let now = Date(timeIntervalSince1970: 1_900_000_000)
    let tokens = try JSONSerialization.data(withJSONObject: ["access_token": "a1", "refresh_token": "r1", "expires_in": 3600, "scope": "openid offline_access chatgpt.tokens.use.direct"])
    var session = try PlanSession.from(tokens, clientID: "oaiapp_1", now: now)
    check(session.planUsage && session.expires == now.addingTimeInterval(3600), "session from token response")
    check(!session.needsRefresh(now: now) && session.needsRefresh(now: now.addingTimeInterval(3500)), "refresh two minutes early")
    session.email = "synthetic@example.invalid"
    session.subject = "user-1"
    let rotated = try PlanSession.from(try JSONSerialization.data(withJSONObject: ["access_token": "a2", "refresh_token": "r2", "expires_in": 3600]), clientID: "oaiapp_1", previous: session, now: now)
    check(rotated.refresh == "r2" && rotated.scope == session.scope && rotated.email == session.email && rotated.subject == "user-1", "rotation keeps identity and scope")
    let declined = try PlanSession.from(try JSONSerialization.data(withJSONObject: ["access_token": "a", "refresh_token": "r", "scope": "openid profile email"]), clientID: "c")
    check(!declined.planUsage, "identity alone grants no plan usage")
    do { _ = try PlanSession.from(try JSONSerialization.data(withJSONObject: ["access_token": "a"]), clientID: "c"); check(false, "missing refresh rejected") }
    catch { check(error as? PlanAuthError == .noRefresh, "missing refresh error") }
    let stored = try JSONDecoder().decode(PlanSession.self, from: try JSONEncoder().encode(rotated))
    check(stored == rotated, "session round trip")

    // MARK: ID token claims
    let claims: [String: Any] = ["iss": "https://auth.openai.com", "aud": "oaiapp_9", "exp": now.timeIntervalSince1970 + 600, "nonce": first.nonce, "sub": "user-1", "email": "synthetic@example.invalid"]
    let token = try IDToken(jwt(["alg": "RS256", "kid": "k1"], claims))
    check(try token.validate(clientID: "oaiapp_9", nonce: first.nonce, now: now) == "user-1" && token.email == "synthetic@example.invalid", "valid claims")
    func rejects(_ change: [String: Any], _ why: String) {
      var c = claims
      for (k, v) in change { c[k] = v }
      let t = try! IDToken(jwt(["alg": "RS256"], c))
      do { _ = try t.validate(clientID: "oaiapp_9", nonce: first.nonce, now: now); check(false, why) } catch {}
    }
    rejects(["iss": "https://evil.example"], "issuer")
    rejects(["aud": "oaiapp_other"], "audience")
    rejects(["exp": now.timeIntervalSince1970 - 120], "expiry")
    rejects(["nonce": "replayed"], "nonce")
    rejects(["sub": ""], "subject")
    check(try IDToken(jwt(["alg": "RS256"], claims.merging(["aud": ["x", "oaiapp_9"]]) { _, b in b })).validate(clientID: "oaiapp_9", nonce: first.nonce, now: now) == "user-1", "audience array")
    do { _ = try IDToken("not.a"); check(false, "malformed token rejected") } catch {}

    // MARK: RS256 signature with a JWK built the app's way
    let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
    var err: Unmanaged<CFError>?
    guard let priv = SecKeyCreateRandomKey(attrs as CFDictionary, &err), let pub = SecKeyCopyPublicKey(priv),
      let der = SecKeyCopyExternalRepresentation(pub, nil) as Data?
    else { fatalError("FAILED: test key") }
    // Read n and e back out of the PKCS#1 DER the system produced.
    var bytes = [UInt8](der), i = 0
    func len() -> Int {
      let b = Int(bytes[i]); i += 1
      guard b & 0x80 != 0 else { return b }
      var n = 0
      for _ in 0..<(b & 0x7f) { n = n << 8 | Int(bytes[i]); i += 1 }
      return n
    }
    func int() -> Data { i += 1; let n = len(); defer { i += n }; return Data(bytes[i..<i + n]) }
    i = 1; _ = len()
    let n = int(), e = int()
    check(RSAKeyDER.pkcs1(n: n, e: e) == der, "JWK encodes to the same PKCS#1 key")
    bytes = []
    let rebuilt = SecKeyCreateWithData(RSAKeyDER.pkcs1(n: n, e: e) as CFData,
      [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)!
    let signed = try IDToken(jwt(["alg": "RS256", "kid": "k1"], claims) { input in
      SecKeyCreateSignature(priv, .rsaSignatureMessagePKCS1v15SHA256, input as CFData, nil)! as Data
    })
    check(SecKeyVerifySignature(rebuilt, .rsaSignatureMessagePKCS1v15SHA256, signed.signingInput as CFData, signed.signature as CFData, nil), "signature verifies")
    var tampered = claims
    tampered["sub"] = "someone-else"
    let forgedToken = jwt(["alg": "RS256"], tampered)
    let signature = jwt(["alg": "RS256", "kid": "k1"], claims) { input in SecKeyCreateSignature(priv, .rsaSignatureMessagePKCS1v15SHA256, input as CFData, nil)! as Data }.split(separator: ".")[2]
    let swapped = try IDToken(forgedToken.split(separator: ".")[0...1].joined(separator: ".") + "." + signature)
    check(!SecKeyVerifySignature(rebuilt, .rsaSignatureMessagePKCS1v15SHA256, swapped.signingInput as CFData, swapped.signature as CFData, nil), "changed claims fail")
    check(RSAKeyDER.length(0x7f) == Data([0x7f]) && RSAKeyDER.length(0x100) == Data([0x82, 0x01, 0x00]), "DER lengths")

    // MARK: Plan usage errors
    check(PlanIssue.from(code: "subscription_sharing_usage_limit_exceeded", status: 429) == .limit, "limit")
    check(PlanIssue.from(code: "subscription_sharing_user_not_eligible", status: 403) == .notEligible, "eligibility")
    check(PlanIssue.from(code: "subscription_sharing_usage_unavailable", status: 503) == .unavailable, "unavailable")
    check(PlanIssue.from(code: "chatpass_v2_scope_not_authorized", status: 403) == .signInAgain, "scope")
    check(PlanIssue.from(body: Data(#"{"detail":"no"}"#.utf8), status: 401) == .signInAgain, "bare 401")
    check(PlanIssue.from(body: Data(#"{"error":{"code":"subscription_sharing_unsupported_capability","param":"tools[0]"}}"#.utf8), status: 400) == .unsupported(param: "tools[0]"), "unsupported with param")
    check(PlanIssue.limit.message.contains("Manage usage") && !PlanIssue.limit.message.contains("API key"), "limit message points to ChatGPT settings")

    // MARK: Responses stream
    var fold = ResponsesFold()
    check(try fold.feed(["type": "response.created"]) == .none, "ignored event")
    check(try fold.feed(["type": "response.output_text.delta", "delta": "Hel"]) == .text("Hel"), "delta")
    _ = try fold.feed(["type": "response.output_text.delta", "delta": "lo"])
    check(!fold.completed && fold.text == "Hello", "text before completion is not success")
    _ = try fold.feed(["type": "response.completed", "response": ["output": [
      ["type": "reasoning", "summary": []],
      ["type": "function_call", "call_id": "c1", "name": "search", "arguments": #"{"query":"keys"}"#],
      ["type": "message", "content": [["type": "output_text", "text": "Hello"]]],
    ]]])
    check(fold.completed && fold.calls == [.init(id: "c1", name: "search", arguments: #"{"query":"keys"}"#)], "function calls from completion")
    var quiet = ResponsesFold()
    _ = try quiet.feed(["type": "response.completed", "response": ["output": [["type": "message", "content": [["type": "output_text", "text": "From output"]]]]]])
    check(quiet.text == "From output", "text recovered from output")
    var failing = ResponsesFold()
    do { _ = try failing.feed(["type": "response.failed", "response": ["error": ["code": "subscription_sharing_usage_limit_exceeded"]]]); check(false, "failed throws") }
    catch { check(error as? ResponsesFailure == ResponsesFailure(issue: .limit), "failed maps the plan issue") }
    do { _ = try failing.feed(["type": "response.incomplete"]); check(false, "incomplete throws") }
    catch { check(error as? ResponsesFailure == ResponsesFailure(issue: nil), "incomplete ends early") }

    // MARK: OpenRouter
    let or = OpenRouterAuth.begin()
    q = query(or.url)
    check(or.url.absoluteString.hasPrefix("https://openrouter.ai/auth?") && q["callback_url"] == "http://localhost:3000/openrouter/callback", "OpenRouter start")
    check(q["code_challenge"] == PKCE.challenge(or.verifier) && q["state"] == or.state, "OpenRouter PKCE")
    let exchange = try JSONSerialization.jsonObject(with: OpenRouterAuth.exchangeBody(code: "k", verifier: or.verifier)) as! [String: String]
    check(exchange == ["code": "k", "code_verifier": or.verifier, "code_challenge_method": "S256"], "OpenRouter exchange body")

    print("SubscriptionAuth passed")
  }
}
