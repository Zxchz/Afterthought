import Foundation

// Connections against a fake service: every failure a real one produces, with no network or account.

/// Answers each request from a script. Thread-safe because URLSession calls it from its own queue.
final class FakeService: URLProtocol, @unchecked Sendable {
  enum Answer { case json(Int, [String: Any], [String: String]), fail(URLError.Code) }
  struct Call { var url: URL; var method: String; var token: String?; var body: [String: Any]; var form: String }
  nonisolated(unsafe) static var script: (Call, Int) -> Answer = { _, _ in .fail(.unknown) }
  nonisolated(unsafe) private static var log = [Call]()
  private static let lock = NSLock()

  static var calls: [Call] { lock.withLock { log } }
  static func count(_ method: String) -> Int { calls.filter { $0.method == method }.count }
  static func reset(_ script: @escaping (Call, Int) -> Answer) { lock.withLock { log = []; Self.script = script } }
  static let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [FakeService.self]
    return URLSession(configuration: c)
  }()

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    var data = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
      stream.open()
      var buffer = [UInt8](repeating: 0, count: 4096)
      while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: 4096); if n <= 0 { break }; data.append(contentsOf: buffer[..<n]) }
      stream.close()
    }
    let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    var method = body["method"] as? String ?? "token"
    if method == "tools/call" { method = (body["params"] as? [String: Any])?["name"] as? String ?? method }
    let call = Call(url: request.url!, method: method, token: request.value(forHTTPHeaderField: "Authorization"), body: body, form: String(decoding: data, as: UTF8.self))
    let answer = Self.lock.withLock { () -> Answer in
      Self.log.append(call)
      return Self.script(call, Self.log.filter { $0.method == method }.count)
    }
    switch answer {
    case .fail(let code): client?.urlProtocol(self, didFailWithError: URLError(code))
    case .json(let status, var object, var headers):
      if status == 200, let id = body["id"] { object = ["jsonrpc": "2.0", "id": id, "result": object] }
      headers["Content-Type"] = "application/json"
      client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: object))
      client?.urlProtocolDidFinishLoading(self)
    }
  }
}

actor Box<T: Sendable> { var value: T; init(_ v: T) { value = v }; func set(_ v: T) { value = v } }
final class Shelfbox: @unchecked Sendable {
  private let lock = NSLock()
  private var tokens: OAuthTokens?
  private var refuse = false
  private var waits = [Double]()
  init(_ t: OAuthTokens?) { tokens = t }
  var current: OAuthTokens? { lock.withLock { tokens } }
  var paused: [Double] { lock.withLock { waits } }
  func save(_ t: OAuthTokens) -> Bool { lock.withLock { if refuse { return false }; tokens = t; return true } }
  func failSaves(_ on: Bool) { lock.withLock { refuse = on } }
  func pause(_ s: Double) { lock.withLock { waits.append(s) } }
}

@main struct ConnectionTests {
  static func check(_ ok: Bool, _ what: String) { precondition(ok, what); print("ok  " + what) }

  static func tokens(_ access: String, _ refresh: String?, valid: Bool) -> OAuthTokens {
    OAuthTokens(access: access, refresh: refresh, expires: Date().addingTimeInterval(valid ? 3_600 : -60),
                tokenEndpoint: "https://auth.example.com/token", clientID: "synthetic", resource: "https://mcp.example.com")
  }

  static func keeper(_ box: Shelfbox) -> TokenKeeper {
    TokenKeeper(load: { _ in box.current }, save: { _, t in box.save(t) }, renew: { try await OAuth.refresh($0, network: FakeService.session) })
  }

  static func client(_ box: Shelfbox, _ keeper: TokenKeeper? = nil, endpoint: String = "https://mcp.example.com/mcp") -> MCPClient {
    let k = keeper ?? Self.keeper(box)
    return MCPClient(endpoint: URL(string: endpoint)!, network: FakeService.session, pause: { box.pause($0) }) { try await k.token("c", rejected: $0) }
  }

  static let hello: [String: Any] = ["protocolVersion": "2025-11-25", "serverInfo": ["name": "Fake"]]
  static func tool(_ name: String, _ about: String = "Reads things") -> [String: Any] {
    ["name": name, "description": about, "inputSchema": ["type": "object"], "annotations": ["readOnlyHint": true]]
  }
  /// The ordinary answers; tests override the one that goes wrong.
  static func normal(_ c: FakeService.Call) -> FakeService.Answer {
    switch c.method {
    case "initialize": .json(200, hello, ["Mcp-Session-Id": "s"])
    case "notifications/initialized": .json(202, [:], [:])
    case "tools/list": .json(200, ["tools": [tool("list_files"), tool("get_file")]], [:])
    case "token": .json(200, ["access_token": "new", "refresh_token": "r2", "expires_in": 3600], [:])
    default: .json(200, ["content": [["type": "text", "text": "done"]]], [:])
    }
  }

  static func failure<T>(_ work: () async throws -> T) async -> Error? {
    do { _ = try await work(); return nil } catch { return error }
  }

  static func main() async throws {
    // Expired sign-in: an access token that ran out is renewed without asking.
    var box = Shelfbox(tokens("old", "r1", valid: false))
    FakeService.reset { c, _ in normal(c) }
    var found = try await client(box).tools()
    check(found.count == 2 && FakeService.count("token") == 1, "an expired token is renewed before the call")
    check(box.current?.access == "new" && box.current?.refresh == "r2", "the replaced refresh token is saved")
    check(FakeService.calls.last?.token == "Bearer new", "the call uses the new token")

    // Rejected early: the service turned away a token that still looked valid.
    box = Shelfbox(tokens("old", "r1", valid: true))
    FakeService.reset { c, _ in c.method != "token" && c.token == "Bearer old" ? .json(401, [:], ["WWW-Authenticate": "Bearer"]) : normal(c) }
    found = try await client(box).tools()
    check(found.count == 2 && FakeService.count("token") == 1, "a rejected token is renewed once and the call repeated")

    // Sign-in that can't be renewed ends in one clear state and does not loop.
    box = Shelfbox(tokens("old", "r1", valid: false))
    FakeService.reset { c, _ in c.method == "token" ? .json(400, ["error": "invalid_grant"], [:]) : normal(c) }
    var error = await failure { try await client(box).tools() }
    check(error.map(Health.from) == .signIn && Health.signIn.needsOwner, "a refused renewal asks the owner to sign in")
    check(FakeService.count("token") == 1 && box.current?.refresh == "r1", "a refused renewal is tried once and nothing is erased")

    // A token service having a bad moment must not look like being signed out.
    for (status, state) in [(503, Health.down), (429, .busy)] {
      FakeService.reset { c, _ in c.method == "token" ? .json(status, [:], [:]) : normal(c) }
      error = await failure { try await client(box).tools() }
      check(error.map(Health.from) == state && !state.needsOwner, "renewal answering \(status) is waited out, not a sign-out")
    }

    // Simultaneous refresh with a rotating token: using "r1" twice would sign the owner out.
    box = Shelfbox(tokens("old", "r1", valid: false))
    FakeService.reset { c, n in
      if c.method == "token" { Thread.sleep(forTimeInterval: 0.05); return n == 1 ? normal(c) : .json(400, ["error": "invalid_grant"], [:]) }
      return normal(c)
    }
    let shared = keeper(box)
    let access = try await withThrowingTaskGroup(of: String.self) { group in
      for _ in 0..<12 { group.addTask { try await shared.token("c") } }
      return try await group.reduce(into: Set<String>()) { $0.insert($1) }
    }
    check(access == ["new"] && FakeService.count("token") == 1, "twelve simultaneous calls share one renewal")

    // A new token that couldn't be saved is kept and saved later, not lost.
    box = Shelfbox(tokens("old", "r1", valid: false))
    box.failSaves(true)
    FakeService.reset { c, _ in normal(c) }
    let holding = keeper(box)
    _ = try await holding.token("c")
    check(box.current?.refresh == "r1", "the save failed")
    box.failSaves(false)
    let again = try await holding.token("c")
    check(again == "new" && box.current?.refresh == "r2" && FakeService.count("token") == 1, "an unsaved token is used and saved on the next call")

    // Offline and timeout.
    box = Shelfbox(tokens("good", "r1", valid: true))
    FakeService.reset { _, _ in .fail(.notConnectedToInternet) }
    error = await failure { try await client(box).tools() }
    check(error.map(Health.from) == .offline && !Health.offline.needsOwner, "offline waits and asks nothing")
    FakeService.reset { c, n in c.method == "tools/list" && n == 1 ? .fail(.timedOut) : normal(c) }
    found = try await client(box).tools()
    check(found.count == 2, "one timeout on a read is retried")
    FakeService.reset { c, _ in c.method == "tools/list" ? .fail(.timedOut) : normal(c) }
    error = await failure { try await client(box).tools() }
    check(error.map(Health.from) == .down && FakeService.count("tools/list") == 2, "repeated timeouts stop after one retry")

    // 429 honours the wait it was given; 5xx backs off.
    box = Shelfbox(tokens("good", "r1", valid: true))
    FakeService.reset { c, n in c.method == "tools/list" && n == 1 ? .json(429, [:], ["Retry-After": "7"]) : normal(c) }
    found = try await client(box).tools()
    check(found.count == 2 && box.paused == [7], "429 waits as long as it was told")
    FakeService.reset { c, _ in c.method == "tools/list" ? .json(429, [:], ["Retry-After": "600"]) : normal(c) }
    error = await failure { try await client(box).tools() }
    check(error.map(Health.from) == .busy && FakeService.count("tools/list") == 1, "a long 429 is not hammered")
    FakeService.reset { c, n in c.method == "tools/list" && n < 3 ? .json(502, [:], [:]) : normal(c) }
    found = try await client(box).tools()
    check(found.count == 2 && FakeService.count("tools/list") == 3, "5xx on a read is retried with a pause")
    FakeService.reset { c, _ in c.method == "tools/list" ? .json(503, [:], [:]) : normal(c) }
    error = await failure { try await client(box).tools() }
    check(error.map(Health.from) == .down && !Health.down.needsOwner, "a lasting outage waits and asks nothing")

    // A forgotten session is reopened, once.
    FakeService.reset { c, n in c.method == "create_thing" && n == 1 ? .json(404, [:], [:]) : normal(c) }
    let reopened = try await client(box).call("create_thing", arguments: "{}")
    check(reopened.text == "done" && FakeService.count("initialize") == 2, "a forgotten session is reopened and the call repeated")
    FakeService.reset { c, _ in normal(c) }
    let busy = client(box)
    async let a = busy.tools()
    async let b = busy.tools()
    _ = try await (a, b)
    check(FakeService.count("initialize") == 1, "simultaneous first calls open one session")

    // Lost reply: something that may have happened is never sent twice.
    for answer in [FakeService.Answer.fail(.networkConnectionLost), .fail(.timedOut), .json(502, [:], [:])] {
      FakeService.reset { c, _ in c.method == "create_thing" ? answer : normal(c) }
      error = await failure { try await client(box).call("create_thing", arguments: "{}") }
      check(FakeService.count("create_thing") == 1 && Delivery.from(error!, name: "Fake") == .unknown, "a lost reply is not repeated and stays unconfirmed")
    }
    FakeService.reset { c, _ in c.method == "create_thing" ? .json(429, [:], [:]) : normal(c) }
    error = await failure { try await client(box).call("create_thing", arguments: "{}") }
    check(FakeService.count("create_thing") == 1 && Delivery.from(error!, name: "Fake") == .notSent("Not sent. Fake was busy."), "a write turned away says it wasn’t sent")

    // Changed tool.
    FakeService.reset { c, _ in normal(c) }
    let before = try await client(box).tools()
    FakeService.reset { c, _ in c.method == "tools/list" ? .json(200, ["tools": [tool("list_files", "Now also deletes things"), tool("get_file")]], [:]) : normal(c) }
    let after = try await client(box).tools()
    check(before[0].digest != after[0].digest && before[1].digest == after[1].digest, "a changed tool is noticed and an unchanged one isn’t")
    check(Health.changed.needsOwner && Health.changed.text == "Changed since you allowed it", "a changed tool has a visible state")

    // Approvals outlast an ordinary dead spot, not a day.
    let now = Date()
    check(Delivery.stands(now.addingTimeInterval(-3 * 3_600), now: now), "an approval given offline still stands hours later")
    check(!Delivery.stands(now.addingTimeInterval(-2 * 86_400), now: now) && !Delivery.stands(nil, now: now), "a two-day-old approval is asked again")

    try await plaud(box)
    plan()
    print("Connections passed")
  }

  static func plaud(_ box: Shelfbox) async throws {
    let utc = ISO8601DateFormatter().date(from: "2026-12-18T14:02:11Z")!
    for value in ["2026-12-18T14:02:11Z", "2026-12-18T14:02:11.250Z", "2026-12-18T14:02:11", "2026-12-18 14:02:11", "2026-12-18T09:02:11-05:00", "2026-12-18T09:02:11-0500", "1797602531", "1797602531000"] {
      check(PlaudImport.date(value).map { abs($0.timeIntervalSince(utc)) < 1 } == true, "date " + value)
    }
    check(PlaudImport.date(NSNumber(value: 1_797_602_531_000)) == utc, "date as a number")
    for value in ["", "yesterday", "0", "1970-01-01", "2099-01-01 10:00:00", "2026-13-40 10:00:00"] { check(PlaudImport.date(value) == nil, "no date from “\(value)”") }
    check(PlaudImport.title("2026-12-18 14:02:11") == nil && PlaudImport.title("New recording 12") == nil, "placeholder names are not titles")
    check(PlaudImport.title("12-18 Housing meeting") != nil && PlaudImport.title("2026-12-18 Econ lecture") == "Econ lecture", "real names are kept without the date")

    let list: [String: Any] = ["page": 1, "page_size": 100, "data": [
      ["id": "a", "name": "Econ lecture", "start_time": 1_797_602_531_000, "is_team_file": false],
      ["id": "b", "filename": "2026-12-19 10:00:00", "created_at": "2026-12-20 03:00:00"],
      ["id": "c", "is_team_file": true], ["id": "d"], ["id": "a"],
    ]]
    FakeService.reset { c, _ in c.method == "list_files" ? .json(200, ["structuredContent": list], [:]) : normal(c) }
    let items = try await client(box, endpoint: PlaudImport.endpoint).plaudList()
    check(items.map(\.id) == ["a", "b", "d"], "team files and repeats are skipped, undated recordings are not")
    check(items[0].recorded == utc && items[0].title == "Econ lecture", "Plaud’s date and name are read")
    let day = Calendar.current.dateComponents([.day, .hour], from: items[1].recorded!)
    check(day.day == 19 && day.hour == 10, "a time in the name is the owner’s own clock and wins over the upload time")
    check(PlaudHistory.newest(items) == "b", "the newest is found by date")

    var old = Entry(kind: .recording, text: "Recording")
    old.importKey = InboxFile.fingerprint("a")
    var edited = old
    edited.id = "edited"; edited.text = "My own title"; edited.captured = Date(timeIntervalSince1970: 1_700_000_000)
    let filled = PlaudHistory.fill([old, edited], from: items) { $0.hasPrefix("Recording") }
    check(filled.count == 1 && filled[0].captured == utc && filled[0].text == "Econ lecture", "older imports get their date and name")
    check(PlaudHistory.fill(filled, from: items) { $0.hasPrefix("Recording") }.isEmpty, "filling twice changes nothing")
  }

  static func plan() {
    check(PlanIssue.from(code: nil, status: 429) == .busy, "an ordinary 429 is not called a usage limit")
    check(PlanIssue.from(code: "subscription_sharing_usage_limit_exceeded", status: 429) == .limit, "a real plan limit still is")
    check(PlanIssue.from(code: nil, status: 502) == .unavailable && PlanIssue.from(code: nil, status: 401) == .signInAgain, "outage and sign-in are told apart")
  }
}
