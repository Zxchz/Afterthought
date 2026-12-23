import Foundation

/// What a connection can do right now, in words a person can act on. Trouble that passes by itself
/// never asks for anything; the rest always comes with one action.
nonisolated enum Health: Equatable, Sendable {
  case ready, off
  /// Needs the owner.
  case signIn, changed, access, broken(String)
  /// Passes by itself.
  case offline, busy, down

  var needsOwner: Bool {
    switch self {
    case .signIn, .changed, .access, .broken: true
    default: false
    }
  }
  var text: String {
    switch self {
    case .ready: "Working"
    case .off: "Off"
    case .signIn: "Needs you to sign in again"
    case .changed: "Changed since you allowed it"
    case .access: "Needs permission in iPhone Settings"
    case .broken(let why): why
    case .offline: "Waiting for an internet connection"
    case .busy: "Busy. Trying again by itself"
    case .down: "Not answering. Trying again by itself"
    }
  }
  var short: String {
    switch self {
    case .ready: "On"
    case .off: "Off"
    case .signIn: "Sign in"
    case .changed, .broken: "Check"
    case .access: "No access"
    case .offline: "Offline"
    case .busy, .down: "Waiting"
    }
  }

  static func from(_ error: Error) -> Health {
    if let e = error as? MCPError {
      switch e {
      case .unauthorized: return .signIn
      case .busy: return .busy
      case .http(let code): return code >= 500 || code == 408 ? .down : code == 429 ? .busy : .broken("Refused the request (\(code))")
      case .format, .tooLarge, .server: return .broken("Replied in a way Afterthought can’t read")
      case .address: return .broken("Its address isn’t valid")
      }
    }
    if let e = error as? URLError {
      return [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost, .dnsLookupFailed].contains(e.code) ? .offline : .down
    }
    return .down
  }
}

/// Keeps sign-ins alive. Services such as Plaud replace the refresh token every time it is used, so
/// two refreshes at once would spend it twice and sign the owner out. Here everyone waiting for the
/// same connection shares one refresh, and new tokens that couldn't be saved are kept and saved later.
actor TokenKeeper {
  private let load: @Sendable (String) -> OAuthTokens?
  private let save: @Sendable (String, OAuthTokens) -> Bool
  private let renew: @Sendable (OAuthTokens) async throws -> OAuthTokens
  private var refreshing = [String: Task<OAuthTokens, Error>]()
  private var unsaved = [String: OAuthTokens]()

  init(load: @escaping @Sendable (String) -> OAuthTokens?, save: @escaping @Sendable (String, OAuthTokens) -> Bool,
       renew: @escaping @Sendable (OAuthTokens) async throws -> OAuthTokens) {
    self.load = load; self.save = save; self.renew = renew
  }

  /// A token that should work now. `rejected` means the service just turned the current one away.
  func token(_ id: String, rejected: Bool = false) async throws -> String {
    if let running = refreshing[id] { return try await running.value.access }
    if let held = unsaved[id], save(id, held) { unsaved[id] = nil }
    guard let current = unsaved[id] ?? load(id) else { throw MCPError.unauthorized(metadata: nil, scope: nil) }
    guard rejected || (current.expires.map { $0.timeIntervalSinceNow < 60 } ?? false) else { return current.access }
    let renew = renew
    let task = Task { try await renew(current) }
    refreshing[id] = task
    defer { refreshing[id] = nil }
    let fresh = try await task.value
    if !save(id, fresh) { unsaved[id] = fresh }
    return fresh.access
  }

  func forget(_ id: String) {
    refreshing[id]?.cancel()
    refreshing[id] = nil
    unsaved[id] = nil
  }
}

/// How an approved request ended when the service didn't simply say yes.
nonisolated enum Delivery: Equatable, Sendable {
  /// It was turned away or never left, so nothing happened.
  case notSent(String)
  /// It may have happened. Never repeated automatically.
  case unknown

  /// How long an approval stands while the phone is offline or the service is down.
  static let standing: TimeInterval = 86_400
  static func stands(_ approved: Date?, now: Date = .now) -> Bool {
    approved.map { (-60...standing).contains(now.timeIntervalSince($0)) } ?? false
  }

  static func from(_ error: Error, name: String) -> Delivery {
    if let e = error as? MCPError {
      switch e {
      case .unauthorized: return .notSent("Not sent. Sign in to \(name) again, then review it.")
      case .busy: return .notSent("Not sent. \(name) was busy.")
      case .http(let code) where (400...499).contains(code) && code != 408: return .notSent("Not sent. \(name) refused it (\(code)).")
      default: return .unknown
      }
    }
    if let e = error as? URLError, [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed].contains(e.code) {
      return .notSent("Not sent. \(name) couldn’t be reached.")
    }
    return .unknown
  }
}
