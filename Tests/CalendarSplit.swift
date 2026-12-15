import Foundation

/// Synthetic checks for keeping Apple and Google calendars apart and for Google Calendar sign-in.
/// No network, account or real client ID.
@main struct CalendarSplit {
  static func check(_ value: Bool, _ message: String) {
    guard value else { fatalError("FAILED: \(message)") }
  }

  static func main() {
    // MARK: Accounts
    for t in ["Gmail", "gmail", "Google", "Work (Google)", "someone@googlemail.com"] {
      check(CalendarAccounts.looksGoogle(t), "\(t) looks like Google")
    }
    for t in ["iCloud", "On My iPhone", "Exchange", "Outlook", "Subscribed Calendars", "Holidays"] {
      check(!CalendarAccounts.looksGoogle(t), "\(t) is not Google")
    }
    check(CalendarAccounts.included(id: "a", title: "iCloud", overrides: [:]), "Apple accounts start on")
    check(!CalendarAccounts.included(id: "g", title: "Gmail", overrides: [:]), "Google accounts start off")
    check(CalendarAccounts.included(id: "g", title: "Gmail", overrides: ["g": true]), "owner can turn Google on")
    check(!CalendarAccounts.included(id: "a", title: "iCloud", overrides: ["a": false]), "owner can turn Apple off")
    check(!CalendarAccounts.included(id: "w", title: "Work", overrides: ["w": false]), "renamed Google account can be turned off")

    // MARK: Client ID
    check(GoogleCalendarAuth.validClient(nil) == nil && GoogleCalendarAuth.validClient("") == nil, "no client")
    check(GoogleCalendarAuth.validClient("$(GOOGLE_IOS_CLIENT_ID)") == nil, "unexpanded build setting")
    let client = "123-abc.apps.googleusercontent.com"
    check(GoogleCalendarAuth.validClient(" " + client + " ") == client, "trimmed client")
    check(GoogleCalendarAuth.scheme(client) == "com.googleusercontent.apps.123-abc", "reversed client scheme")

    // MARK: Authorize
    let start = GoogleCalendarAuth.begin(client: client)
    let q = Dictionary((URLComponents(url: start.url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    check(start.url.absoluteString.hasPrefix("https://accounts.google.com/o/oauth2/v2/auth?"), "Google authorize endpoint")
    check(q["redirect_uri"] == "com.googleusercontent.apps.123-abc:/oauthredirect" && q["client_id"] == client, "redirect")
    check(q["access_type"] == "offline" && q["prompt"] == "consent" && q["code_challenge_method"] == "S256", "offline PKCE")
    check(q["code_challenge"] == PKCE.challenge(start.verifier) && q["state"] == start.state, "challenge and state")
    check(Set(q["scope"]!.split(separator: " ").map(String.init)) == Set(GoogleCalendarAuth.scopes) && GoogleCalendarAuth.scopes.count == 4, "calendar MCP scopes")
    check(q["client_secret"] == nil, "no secret")

    // MARK: Replies
    let scheme = GoogleCalendarAuth.scheme(client)
    check(GoogleCalendarAuth.parse(URL(string: "\(scheme):/oauthredirect?state=\(start.state)&code=c1")!, start: start) == .code("c1"), "code")
    check(GoogleCalendarAuth.parse(URL(string: "\(scheme):/oauthredirect?state=\(start.state)&error=access_denied")!, start: start) == .cancelled, "declined")
    if case .failed = GoogleCalendarAuth.parse(URL(string: "\(scheme):/oauthredirect?state=other&code=c1")!, start: start) {} else { check(false, "state mismatch") }
    if case .failed = GoogleCalendarAuth.parse(URL(string: "afterthought://oauth/callback?state=\(start.state)&code=c1")!, start: start) {} else { check(false, "wrong scheme") }
    if case .failed = GoogleCalendarAuth.parse(URL(string: "\(scheme):/oauthredirect?state=\(start.state)")!, start: start) {} else { check(false, "missing code") }

    // MARK: Granular consent
    check(GoogleCalendarAuth.missing(granted: GoogleCalendarAuth.scopes.joined(separator: " ")).isEmpty, "all granted")
    check(GoogleCalendarAuth.missing(granted: "openid " + GoogleCalendarAuth.scopes.dropLast().joined(separator: " ")) == ["https://www.googleapis.com/auth/calendar.events"], "unchecked write scope found")

    print("CalendarSplit passed")
  }
}
