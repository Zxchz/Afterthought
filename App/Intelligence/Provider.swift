import Foundation
import Security

// MARK: Secrets

/// Device-only Keychain storage. Secrets never enter the database, exports, logs or prompts.
nonisolated enum Secrets {
  static let service = "Afterthought.Secrets"
  private static func query(_ key: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: key,
    ]
  }
  static func get(_ key: String) -> String? {
    var q = query(key)
    q[kSecReturnData as String] = true
    var data: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &data) == errSecSuccess, let d = data as? Data
    else { return nil }
    return String(data: d, encoding: .utf8)
  }
  @discardableResult static func set(_ key: String, _ value: String?) -> Bool {
    guard let value, !value.isEmpty else {
      let rc = SecItemDelete(query(key) as CFDictionary)
      return rc == errSecSuccess || rc == errSecItemNotFound
    }
    let patch = [kSecValueData as String: Data(value.utf8)]
    let rc = SecItemUpdate(query(key) as CFDictionary, patch as CFDictionary)
    guard rc == errSecItemNotFound else { return rc == errSecSuccess }
    var q = query(key)
    q[kSecValueData as String] = Data(value.utf8)
    q[kSecAttrAccessible as String] = key == "recovery.v1" ? kSecAttrAccessibleWhenUnlockedThisDeviceOnly : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }
  static func removeAll() {
    SecItemDelete(
      [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        as CFDictionary)
  }
}

// MARK: Providers

nonisolated enum ProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
  case onDevice, privateCloud, computer, chatGPT, ollamaCloud, openRouter, openAI, anthropic, custom
  var id: String { rawValue }
  var name: String {
    switch self {
    case .onDevice: "On this iPhone"
    case .privateCloud: "Apple Private Cloud"
    case .computer: "Your computer"
    case .chatGPT: "ChatGPT plan"
    case .ollamaCloud: "Ollama Cloud"
    case .openRouter: "OpenRouter"
    case .openAI: "OpenAI"
    case .anthropic: "Anthropic"
    case .custom: "Other service"
    }
  }
  var detail: String {
    switch self {
    case .onDevice: "Apple Intelligence on this iPhone when available."
    case .privateCloud: "Apple Intelligence through Private Cloud Compute. Requires iOS 27."
    case .computer: "Ollama or LM Studio on your Mac or PC over Wi‑Fi."
    case .chatGPT: "Use your ChatGPT Go, Plus, Pro or Business plan. No API key or extra bill."
    case .ollamaCloud: "Use your Ollama Pro or Max plan’s monthly usage with an Ollama key."
    case .openRouter: "Sign in or paste a key. Many models, including free ones."
    case .openAI: "Your OpenAI API key. Billed by OpenAI, separately from ChatGPT."
    case .anthropic: "Your Claude Console API key. Max, Ultra and Team monthly API credits can cover it."
    case .custom: "Any OpenAI‑compatible endpoint."
    }
  }
  var defaultBase: String {
    switch self {
    case .onDevice, .privateCloud: ""
    case .chatGPT: ChatGPTAuth.resource
    case .ollamaCloud: "https://ollama.com/v1"
    case .computer: "http://localhost:11434/v1"
    case .openRouter: "https://openrouter.ai/api/v1"
    case .openAI: "https://api.openai.com/v1"
    case .anthropic: "https://api.anthropic.com/v1"
    case .custom: "https://"
    }
  }
  var needsKey: Bool { [.ollamaCloud, .openRouter, .openAI, .anthropic].contains(self) }
  /// Billed to a subscription through the provider's own sign-in, not a pasted key.
  var signIn: Bool { self == .chatGPT }
  var leavesDevice: Bool { self != .onDevice }
  var apple: Bool { self == .onDevice || self == .privateCloud }
  var free: Bool { apple || self == .computer }
}

nonisolated struct ProviderConfig: Codable, Hashable, Sendable {
  var kind: ProviderKind = .onDevice
  var base = ""
  var model = ""
  /// The user agreed that relevant memories and transcript excerpts may be sent with a question.
  var shareContext = true
  /// Background enrichment of recordings (titles, summaries, memories) through this provider.
  var processRecordings = false
  var keyName: String { "provider." + kind.rawValue }
  var label: String {
    kind == .onDevice ? "On‑device" : kind == .privateCloud ? "Private Cloud"
      : kind == .chatGPT ? "Using ChatGPT plan" : model.isEmpty ? kind.name : model
  }
  /// Shown under the owner's message: the service and the model it used, such as
  /// "ChatGPT plan – GPT-6 Luna".
  var chatLabel: String {
    switch kind {
    case .onDevice, .privateCloud: kind.name
    default: model.isEmpty ? kind.name : kind.name + " – " + ModelLabel.name(model)
    }
  }

  static var current: ProviderConfig {
    get {
      guard let d = UserDefaults.standard.data(forKey: "provider"),
        let c = try? JSONDecoder().decode(ProviderConfig.self, from: d)
      else { return ProviderConfig() }
      return c
    }
    set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "provider") }
  }
}

/// Builds provider endpoints without allowing credentials to travel over an insecure remote URL.
/// Plain HTTP is limited to private/local addresses for a user's own computer.
nonisolated enum ProviderAddress {
  static func endpoint(_ base: String, path: String, allowsLocalHTTP: Bool = false) throws -> URL {
    let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var parts = URLComponents(string: trimmed),
      let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(),
      !host.isEmpty, parts.user == nil, parts.password == nil,
      parts.query == nil, parts.fragment == nil
    else { throw ModelError.unavailable("Enter a complete provider address without a username, password, query or fragment.") }

    if scheme == "http" {
      guard allowsLocalHTTP, isLocal(host) else {
        throw ModelError.unavailable("Use HTTPS for remote providers. Plain HTTP is allowed only for a local computer address.")
      }
    } else if scheme != "https" {
      throw ModelError.unavailable("Provider addresses must use HTTPS, or local HTTP for your computer.")
    }

    parts.path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    parts.path = (parts.path.isEmpty ? "" : "/" + parts.path) + "/" + path
    guard let url = parts.url else { throw ModelError.unavailable("Check the provider address.") }
    return url
  }

  private static func isLocal(_ host: String) -> Bool {
    if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host == "::1" { return true }
    let octets = host.split(separator: ".").compactMap { UInt8($0) }
    guard octets.count == 4 else { return false }
    return octets[0] == 10 || octets[0] == 127 ||
      (octets[0] == 192 && octets[1] == 168) ||
      (octets[0] == 172 && (16...31).contains(octets[1])) ||
      (octets[0] == 169 && octets[1] == 254)
  }
}

// MARK: Agent protocol

nonisolated struct ToolParam: Sendable, Hashable {
  var name: String
  var type = "string"
  var summary: String
  var required = true
}

/// A tool Memo may call. `schema` is the JSON Schema object sent to the model.
nonisolated struct AgentTool: Sendable, Hashable {
  var name: String
  var summary: String
  var params: [ToolParam]
  var rawSchema: String?
  var schema: [String: Any] {
    if let rawSchema, let d = rawSchema.data(using: .utf8),
      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    {
      return o
    }
    var props = [String: Any]()
    for p in params { props[p.name] = ["type": p.type, "description": p.summary] }
    return [
      "type": "object", "properties": props,
      "required": params.filter(\.required).map(\.name),
    ]
  }
  static func == (a: AgentTool, b: AgentTool) -> Bool { a.name == b.name }
  func hash(into h: inout Hasher) { h.combine(name) }
}

nonisolated struct ToolCall: Sendable {
  var id: String
  var name: String
  var arguments: String
  var object: [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any]) ?? [:]
  }
  func string(_ k: String) -> String? {
    let v = object[k]
    if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
    if let n = v as? NSNumber { return n.stringValue }
    return nil
  }
}

nonisolated struct Turn: Sendable {
  enum Role: String, Sendable { case user, assistant }
  var role: Role
  var text: String
}

nonisolated enum ModelError: LocalizedError {
  case unavailable(String)
  case http(Int, String)
  case refused
  case plan(PlanIssue)
  case empty
  case incomplete
  var errorDescription: String? {
    switch self {
    case .unavailable(let s): s
    case .http(let code, _):
      code == 401 || code == 403
        ? "The provider rejected the key. Check it in Settings → Intelligence."
        : code == 429
          ? "The provider is rate limiting requests. Try again shortly."
          : "The provider returned an error (\(code)). Check its address, model and service status."
    case .refused: "The model declined this request."
    case .plan(let issue): issue.message
    case .incomplete: "The reply ended early. Check Activity before repeating a request."
    case .empty: "The model returned no answer."
    }
  }
}

nonisolated protocol ChatModel: Sendable {
  /// Runs one user turn, calling tools as the model requests, and returns the final text.
  /// `onText` receives the accumulated visible answer so far.
  func run(
    system: String, history: [Turn], prompt: String, tools: [AgentTool],
    onText: @escaping @Sendable (String) async -> Void,
    execute: @escaping @Sendable (ToolCall) async -> String
  ) async throws -> String
}

nonisolated enum Models {

  static func make(_ c: ProviderConfig) -> any ChatModel {
    switch c.kind {
    case .onDevice: AppleModel(cloud: false)
    // Private Cloud Compute needs a developer entitlement this app doesn't have (MEMO-20).
    // The case stays so saved settings still decode; it answers on device.
    case .privateCloud: AppleModel(cloud: false)
    case .chatGPT: ChatGPTPlanModel(model: c.model)
    case .anthropic:
      AnthropicModel(
        base: c.base.isEmpty ? c.kind.defaultBase : c.base,
        model: c.model, key: Secrets.get(c.keyName) ?? "")
    default:
      CompatibleModel(
        base: c.base.isEmpty ? c.kind.defaultBase : c.base, model: c.model,
        key: Secrets.get(c.keyName) ?? "", requiresKey: c.kind.needsKey,
        allowsLocalHTTP: c.kind == .computer)
    }
  }
  /// Lists model identifiers from an OpenAI-compatible or Anthropic `/models` endpoint.
  static func list(_ c: ProviderConfig, key: String) async throws -> [String] {
    if c.kind == .chatGPT { return try await ChatGPTAccount.models().map(\.slug) }
    let base = c.base.isEmpty ? c.kind.defaultBase : c.base
    let url = try ProviderAddress.endpoint(base, path: "models", allowsLocalHTTP: c.kind == .computer)
    var r = URLRequest(url: url, timeoutInterval: 12)
    if c.kind == .anthropic {
      r.setValue(key, forHTTPHeaderField: "x-api-key")
      r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
    } else if !key.isEmpty {
      r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
    }
    let (data, res) = try await Net.session.data(for: r)
    let code = (res as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200 else { throw ModelError.http(code, "") }
    let o = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    let rows = (o?["data"] as? [[String: Any]]) ?? (o?["models"] as? [[String: Any]]) ?? []
    return rows.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }.sorted()
  }
}

nonisolated enum Net {
  /// No cookies, no cache, no redirects to other hosts. Shared by providers and connectors.
  static let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.httpShouldSetCookies = false
    c.urlCache = nil
    c.timeoutIntervalForRequest = 60
    c.timeoutIntervalForResource = 180
    return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
  }()
}

nonisolated final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    // Keep credentials on the same host and scheme; never follow host changes or HTTPS downgrades.
    completionHandler(
      request.url?.host == task.originalRequest?.url?.host &&
        request.url?.scheme?.lowercased() == task.originalRequest?.url?.scheme?.lowercased() &&
        request.url?.port == task.originalRequest?.url?.port && task.originalRequest?.httpMethod == "GET"
        ? request : nil)
  }
}

/// Server-sent events reader shared by streaming providers and MCP.
nonisolated enum SSE {
  static func lines(_ bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { cont in
      let task = Task {
        do {
          for try await line in bytes.lines { cont.yield(line) }
          cont.finish()
        } catch { cont.finish(throwing: error) }
      }
      cont.onTermination = { _ in task.cancel() }
    }
  }
}
