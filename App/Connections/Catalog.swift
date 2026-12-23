import Foundation

/// The connections this app can set up. Anything else connected in an earlier version keeps working
/// under Other apps, but there is no directory to browse. Endpoints are volatile.
nonisolated struct CatalogItem: Identifiable, Hashable, Sendable {
  enum Setup: Hashable, Sendable {
    /// Hosted server with browser sign-in.
    case oauth(String)
    case apple
    case google
    case ticktick
  }
  let id: String
  let name: String
  let summary: String
  let setup: Setup
  var help: String?
}

nonisolated enum Catalog {
  static let tickTickEndpoint = "https://mcp.ticktick.com/"

  static let plaud = CatalogItem(
    id: "plaud", name: "Plaud", summary: "Brings your NotePin recordings here after the Plaud app uploads them.",
    setup: .oauth(PlaudImport.endpoint),
    help: "Needs Plaud’s Cloud Sync turned on. Afterthought downloads the audio and transcribes it on this iPhone.")
  static let apple = CatalogItem(
    id: "apple", name: "Calendar and Reminders",
    summary: "Lets you turn a moment into a reminder, and ask about your calendar.", setup: .apple)

  static let items: [CatalogItem] = [
    plaud, apple,
    CatalogItem(
      id: GoogleCalendarAuth.catalogID, name: "Google Calendar",
      summary: "Your Google calendars through Google’s own Calendar server.", setup: .google,
      help: "Every change asks first."),
    CatalogItem(id: "ticktick", name: "TickTick", summary: "Tasks with verified delivery to a private list.", setup: .ticktick),
  ]
  static func item(_ id: String?) -> CatalogItem? { items.first { $0.id == id } }
}
