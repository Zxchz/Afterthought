import Foundation

/// Keeps Apple and Google calendars apart. EventKit shows every account added to the iPhone,
/// including Google accounts synced over CalDAV. Apple Calendar uses only the accounts the owner
/// leaves on; Google accounts start off, so Google calendars go through the Google Calendar
/// connection instead.
nonisolated enum CalendarAccounts {
  static let overridesKey = "calendar.accounts"

  /// iOS names a Google account "Gmail" unless the owner renames it, so a renamed account needs
  /// the switch in Apple Calendar's settings.
  static func looksGoogle(_ title: String) -> Bool {
    let t = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    return t.contains("gmail") || t.contains("google") || t.hasSuffix("@googlemail.com")
  }

  static func included(id: String, title: String, overrides: [String: Bool]) -> Bool {
    overrides[id] ?? !looksGoogle(title)
  }

  static var overrides: [String: Bool] {
    get { UserDefaults.standard.dictionary(forKey: overridesKey) as? [String: Bool] ?? [:] }
    set { UserDefaults.standard.set(newValue, forKey: overridesKey) }
  }
}

/// Google Calendar through Google's hosted MCP server. Google has no dynamic client registration,
/// so the build needs its own OAuth client: an iOS client ID marked for AI agents, set as the
/// `GOOGLE_IOS_CLIENT_ID` build setting. No secret is used or stored.
nonisolated enum GoogleCalendarAuth {
  static let catalogID = "google-calendar"
  static let endpoint = "https://calendarmcp.googleapis.com/mcp/v1"
  static let authorizeURL = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
  static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
  static let revokeURL = URL(string: "https://oauth2.googleapis.com/revoke")!
  /// The scopes Google lists for the Calendar MCP server.
  static let scopes = [
    "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
    "https://www.googleapis.com/auth/calendar.events.freebusy",
    "https://www.googleapis.com/auth/calendar.events.readonly",
    "https://www.googleapis.com/auth/calendar.events",
  ]

  static func validClient(_ id: String?) -> String? {
    guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), id.hasSuffix(".apps.googleusercontent.com"),
      !id.contains("$(")
    else { return nil }
    return id
  }
  /// Google's iOS redirect scheme is the client ID reversed.
  static func scheme(_ client: String) -> String { client.split(separator: ".").reversed().joined(separator: ".") }
  static func redirect(_ client: String) -> String { scheme(client) + ":/oauthredirect" }

  struct Start: Sendable, Equatable { var url: URL; var state: String; var verifier: String; var client: String }

  static func begin(client: String) -> Start {
    let state = PKCE.random(24), verifier = PKCE.random(48)
    var c = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)!
    c.queryItems = [
      URLQueryItem(name: "client_id", value: client),
      URLQueryItem(name: "redirect_uri", value: redirect(client)),
      URLQueryItem(name: "response_type", value: "code"),
      URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
      URLQueryItem(name: "access_type", value: "offline"),
      URLQueryItem(name: "prompt", value: "consent"),
      URLQueryItem(name: "include_granted_scopes", value: "false"),
      URLQueryItem(name: "state", value: state),
      URLQueryItem(name: "code_challenge", value: PKCE.challenge(verifier)),
      URLQueryItem(name: "code_challenge_method", value: "S256"),
    ]
    return Start(url: c.url!, state: state, verifier: verifier, client: client)
  }

  enum Reply: Equatable { case code(String), cancelled, failed(String) }

  static func parse(_ callback: URL, start: Start) -> Reply {
    guard callback.scheme == scheme(start.client), callback.path == "/oauthredirect" else { return .failed("Unexpected sign-in reply.") }
    let q = Dictionary((URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    guard q["state"] == start.state else { return .failed("Sign-in response didn’t match this request.") }
    if let e = q["error"] { return e == "access_denied" ? .cancelled : .failed("Google sign-in failed (\(e)).") }
    guard let code = q["code"], !code.isEmpty else { return .failed("Google returned no code.") }
    return .code(code)
  }

  /// Scopes Google actually granted. With granular consent the owner can leave some unchecked.
  static func missing(granted: String?) -> [String] {
    guard let granted else { return [] }
    let have = Set(granted.split(separator: " ").map(String.init))
    return scopes.filter { !have.contains($0) }
  }
}
