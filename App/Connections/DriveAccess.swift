import CryptoKit
import Foundation

nonisolated enum DriveAccess {
  static let key = "backup.google"
  static let scope = "https://www.googleapis.com/auth/drive.file"
  static let token = URL(string: "https://oauth2.googleapis.com/token")!
  static var client: String? {
    guard let id = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String,
      id.hasSuffix(".apps.googleusercontent.com")
    else { return nil }
    return id
  }
  static func scheme(_ id: String) -> String { id.split(separator: ".").reversed().joined(separator: ".") }
  static func begin(_ id: String) throws -> PendingAuth {
    let verifier = OAuth.random(48)
    let state = OAuth.random(24)
    var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    let fields = [
      "client_id": id, "redirect_uri": scheme(id) + ":/oauthredirect", "response_type": "code",
      "scope": scope, "access_type": "offline", "prompt": "consent", "state": state,
      "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL, "code_challenge_method": "S256",
    ]
    c.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
    guard let url = c.url else { throw BackupError.destination }
    return PendingAuth(url: url, verifier: verifier, state: state, tokenEndpoint: token, clientID: id, resource: scope)
  }
  static func finish(_ session: PendingAuth, callback: URL) async throws -> OAuthTokens {
    let scheme = scheme(session.clientID)
    let values = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
    guard callback.scheme == scheme, callback.host == nil, callback.path == "/oauthredirect",
      values.first(where: { $0.name == "state" })?.value == session.state,
      let code = values.first(where: { $0.name == "code" })?.value
    else { throw BackupError.destination }
    return try await OAuth.exchange(
      token,
      [
        "grant_type": "authorization_code", "code": code,
        "redirect_uri": scheme + ":/oauthredirect", "client_id": session.clientID, "code_verifier": session.verifier,
      ],
      clientID: session.clientID, resource: scope, previous: nil)
  }
  static func save(_ grant: OAuthTokens) throws {
    guard grant.refresh != nil, Secrets.set(key, String(decoding: try JSONEncoder().encode(grant), as: UTF8.self))
    else { throw BackupError.destination }
  }
  static func open() async throws -> Drive {
    guard let client, let raw = Secrets.get(key),
      let grant = try? JSONDecoder().decode(OAuthTokens.self, from: Data(raw.utf8)),
      grant.clientID == client, let refresh = grant.refresh
    else { throw BackupError.drive }
    let bearer: String
    if let expires = grant.expires, expires.timeIntervalSinceNow > 120 {
      bearer = grant.access
    } else {
      let updated = try await OAuth.exchange(
        token,
        [
          "grant_type": "refresh_token", "refresh_token": refresh,
          "client_id": client,
        ], clientID: client, resource: scope, previous: refresh)
      try Task.checkCancellation()
      try save(updated)
      bearer = updated.access
    }
    return Drive { request, file in
      var r = request
      r.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
      let pair: (Data, URLResponse)
      if let file {
        pair = try await Net.session.upload(for: r, fromFile: file)
      } else {
        pair = try await Net.session.data(for: r)
      }
      guard let response = pair.1 as? HTTPURLResponse else { throw BackupError.drive }
      return Drive.Reply(
        status: response.statusCode, data: pair.0, location: response.value(forHTTPHeaderField: "Location"))
    }
  }
}
