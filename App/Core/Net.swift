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

// MARK: Network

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
