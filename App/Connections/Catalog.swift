import Foundation

/// The apps this one can connect to. On 23 December 2026 each hosted address answered and let new
/// apps register, except where noted. Asana is left out because it no longer does. Volatile.
nonisolated struct CatalogItem: Identifiable, Hashable, Sendable {
  enum Setup: Hashable, Sendable {
    /// Hosted server with browser sign-in.
    case oauth(String)
    case apple
    case google
    /// The owner types the server’s address and, if it needs one, a token.
    case address
  }
  let id: String
  let name: String
  let summary: String
  let setup: Setup
  var help: String?
  var symbol = "link"
}

nonisolated enum Catalog {
  static let plaud = CatalogItem(
    id: "plaud", name: "Plaud", summary: "Brings your NotePin recordings here after the Plaud app uploads them.",
    setup: .oauth(PlaudImport.endpoint),
    help: "Needs Plaud’s Cloud Sync turned on. Afterthought downloads the audio and transcribes it on this iPhone.",
    symbol: "waveform")
  static let apple = CatalogItem(
    id: "apple", name: "Calendar and Reminders",
    summary: "Lets you turn a moment into a reminder, and ask about your calendar.", setup: .apple, symbol: "calendar")

  static let custom = CatalogItem(
    id: "custom", name: "", summary: "Any other service that offers an MCP server.", setup: .address,
    help: "Find the address in that service’s settings or help pages, usually under MCP. Only add services you trust.")

  static let items: [CatalogItem] = [
    plaud, apple,
    CatalogItem(
      id: GoogleCalendarAuth.catalogID, name: "Google Calendar", summary: "Your Google calendars.", setup: .google,
      help: "Every change asks first.", symbol: "calendar.badge.clock"),
    CatalogItem(id: "todoist", name: "Todoist", summary: "Tasks and projects.",
                setup: .oauth("https://ai.todoist.net/mcp"), symbol: "checkmark.circle"),
    CatalogItem(id: "ticktick-mcp", name: "TickTick", summary: "Tasks and lists.",
                setup: .oauth("https://mcp.ticktick.com/"), symbol: "checklist"),
    CatalogItem(id: "notion", name: "Notion", summary: "Pages and databases.",
                setup: .oauth("https://mcp.notion.com/mcp"), symbol: "doc.text"),
    CatalogItem(id: "granola", name: "Granola", summary: "Meeting notes and transcripts.",
                setup: .oauth("https://mcp.granola.ai/mcp"), symbol: "note.text"),
    CatalogItem(id: "linear", name: "Linear", summary: "Issues and projects.",
                setup: .oauth("https://mcp.linear.app/mcp"), symbol: "square.stack"),
    CatalogItem(id: "atlassian", name: "Jira and Confluence", summary: "Issues and pages.",
                setup: .oauth("https://mcp.atlassian.com/v2/mcp"), symbol: "ticket"),
    CatalogItem(id: "zapier", name: "Zapier", summary: "Reaches thousands of other apps.",
                setup: .oauth("https://mcp.zapier.com/api/v1/connect"),
                help: "Choose in Zapier what Afterthought may use. Zapier may count each action against your plan.", symbol: "bolt"),
  ]
}
