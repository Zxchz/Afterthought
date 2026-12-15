import AuthenticationServices
import Foundation
import SwiftUI

/// Google Calendar sign-in. Tokens are saved like any OAuth connection (`conn.<id>.oauth`) so the
/// MCP client refreshes them. Google's token endpoint takes no `resource`, so it is left empty.
nonisolated enum GoogleCalendarAccess {
  /// The build's iOS OAuth client ID, from the `GOOGLE_IOS_CLIENT_ID` build setting.
  static var client: String? {
    GoogleCalendarAuth.validClient(Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String)
  }

  static func exchange(_ start: GoogleCalendarAuth.Start, code: String) async throws -> OAuthTokens {
    var r = URLRequest(url: GoogleCalendarAuth.tokenURL, timeoutInterval: 20)
    r.httpMethod = "POST"
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    r.httpBody = ChatGPTAuth.form([
      ("grant_type", "authorization_code"), ("code", code), ("client_id", start.client),
      ("redirect_uri", GoogleCalendarAuth.redirect(start.client)), ("code_verifier", start.verifier),
    ])
    let (data, res) = try await Net.session.data(for: r)
    let status = (res as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200, let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let access = o["access_token"] as? String
    else { throw MCPError.server("Google sign-in failed (HTTP \(status)).") }
    let missing = GoogleCalendarAuth.missing(granted: o["scope"] as? String)
    guard missing.isEmpty else {
      await revoke(access)
      throw MCPError.server("Google Calendar needs every requested permission. Sign in again and leave all calendar boxes checked.")
    }
    guard let refresh = o["refresh_token"] as? String else {
      throw MCPError.server("Google didn’t allow staying signed in. Try again.")
    }
    return OAuthTokens(
      access: access, refresh: refresh,
      expires: (o["expires_in"] as? Double).map { Date().addingTimeInterval($0) },
      tokenEndpoint: GoogleCalendarAuth.tokenURL.absoluteString, clientID: start.client, resource: "")
  }

  /// Best effort. Revoking either token ends the grant at Google.
  static func revoke(_ token: String) async {
    var r = URLRequest(url: GoogleCalendarAuth.revokeURL, timeoutInterval: 15)
    r.httpMethod = "POST"
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    r.httpBody = ChatGPTAuth.form([("token", token)])
    _ = try? await Net.session.data(for: r)
  }
}

@MainActor enum GoogleCalendarSignIn {
  /// Opens Google's consent page in the system sheet and returns a full calendar grant.
  /// Throws `CancellationError` when the owner closes it or declines.
  static func run(_ webAuth: WebAuthenticationSession) async throws -> OAuthTokens {
    guard let client = GoogleCalendarAccess.client else {
      throw MCPError.server("This build has no Google OAuth client. See SETUP.md → Google Calendar.")
    }
    let start = GoogleCalendarAuth.begin(client: client)
    let callback: URL
    do {
      callback = try await webAuth.authenticate(
        using: start.url, callback: .customScheme(GoogleCalendarAuth.scheme(client)),
        preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
    } catch { throw CancellationError() }
    switch GoogleCalendarAuth.parse(callback, start: start) {
    case .cancelled: throw CancellationError()
    case .failed(let why): throw MCPError.server(why)
    case .code(let code): return try await GoogleCalendarAccess.exchange(start, code: code)
    }
  }
}
