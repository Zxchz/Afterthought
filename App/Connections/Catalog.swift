import Foundation

/// Curated starting points. Endpoints were checked against the MCP registry on 12 December 2026.
/// They are volatile: a service may change its address or stop accepting new apps at any time.
nonisolated struct CatalogItem: Identifiable, Hashable, Sendable {
  enum Setup: Hashable, Sendable {
    /// Hosted server with browser sign-in.
    case oauth(String)
    /// Hosted server that works without an account.
    case open(String)
    /// The user pastes their own server address and, optionally, a token.
    case address(placeholder: String)
    /// A personal access token for a fixed address.
    case token(String, help: String)
    case apple
    case google
    case ticktick
  }
  enum Group: String, CaseIterable, Sendable {
    case apple = "Calendars and reminders"
    case work = "Tasks and projects"
    case notes = "Notes and meetings"
    case hubs = "Automation services"
    case more = "More"
  }
  let id: String
  let name: String
  let summary: String
  let group: Group
  let setup: Setup
  var help: String?
  var symbol: String
}

nonisolated enum Catalog {
  static let tickTickEndpoint = "https://mcp.ticktick.com/"

  static let items: [CatalogItem] = [
    CatalogItem(
      id: "activepieces", name: "Activepieces",
      summary: "Connect workflows on your own server or in the cloud.",
      group: .hubs, setup: .address(placeholder: "https://…/api/v1/mcp"),
      help: "In Activepieces open your project’s MCP settings, choose the pieces Afterthought may use, then copy the server address and token here.",
      symbol: "point.3.connected.trianglepath.dotted"),
    CatalogItem(
      id: "zapier", name: "Zapier", summary: "Actions in thousands of apps through your Zapier account.",
      group: .hubs, setup: .oauth("https://mcp.zapier.com/api/v1/connect"),
      help: "Choose which actions Afterthought may use in Zapier. Zapier may count actions against your plan.",
      symbol: "bolt"),
    CatalogItem(
      id: "n8n", name: "n8n", summary: "Workflows from your own n8n server.", group: .hubs,
      setup: .address(placeholder: "https://…/mcp/…"),
      help: "Add an MCP Server Trigger to a workflow, expose only the tools Afterthought needs and paste its production address here.",
      symbol: "flowchart"),
    CatalogItem(
      id: "apple", name: "Apple Calendar and Reminders",
      summary: "iCloud and on-device calendars and reminders on this iPhone.",
      group: .apple, setup: .apple, symbol: "calendar"),
    CatalogItem(
      id: GoogleCalendarAuth.catalogID, name: "Google Calendar",
      summary: "Your Google calendars through Google’s own Calendar server.",
      group: .apple, setup: .google,
      help: "Afterthought reads and proposes events through Google’s hosted Calendar MCP server. Every change asks first.",
      symbol: "calendar.badge.clock"),
    CatalogItem(
      id: "todoist", name: "Todoist", summary: "Tasks and projects.", group: .work,
      setup: .oauth("https://ai.todoist.net/mcp"), symbol: "checkmark.circle"),
    CatalogItem(
      id: "ticktick-mcp", name: "TickTick",
      summary: "Sign in to TickTick to find and manage tasks.",
      group: .work, setup: .oauth(tickTickEndpoint), symbol: "checklist"),
    CatalogItem(
      id: "ticktick", name: "TickTick with API token", summary: "Tasks with verified delivery to a private list.",
      group: .work, setup: .ticktick, symbol: "checklist"),
    CatalogItem(
      id: "notion", name: "Notion", summary: "Search and update pages and databases.", group: .notes,
      setup: .oauth("https://mcp.notion.com/mcp"), symbol: "doc.text"),
    CatalogItem(
      id: "linear", name: "Linear", summary: "Issues, projects and cycles.", group: .work,
      setup: .oauth("https://mcp.linear.app/mcp"), symbol: "square.stack"),
    CatalogItem(
      id: "asana", name: "Asana", summary: "Tasks, projects and goals.", group: .work,
      setup: .oauth("https://mcp.asana.com/v2/mcp"), symbol: "circle.grid.2x1"),
    CatalogItem(
      id: "clickup", name: "ClickUp", summary: "Tasks, docs and workspaces.", group: .work,
      setup: .oauth("https://mcp.clickup.com/mcp"), symbol: "arrow.up.circle"),
    CatalogItem(
      id: "plaud", name: "Plaud",
      summary: "Read uploaded recordings and generated transcripts or notes from your Plaud account.",
      group: .notes, setup: .oauth("https://mcp.plaud.ai/mcp"),
      help: "Requires Plaud Cloud Sync. Plaud says remote MCP requests pass through its US-hosted service; returned content enters this conversation and may be sent to the selected model when context sharing is enabled. To enable automatic audio imports separately, use Settings → NotePin and imports.",
      symbol: "waveform"),
    CatalogItem(
      id: "granola", name: "Granola", summary: "Meeting notes and transcripts.", group: .notes,
      setup: .oauth("https://mcp.granola.ai/mcp"), symbol: "note.text"),
    CatalogItem(
      id: "atlassian", name: "Jira and Confluence", summary: "Issues and pages with your Atlassian access.",
      group: .work, setup: .oauth("https://mcp.atlassian.com/v2/mcp"), symbol: "ticket"),
    CatalogItem(
      id: "github", name: "GitHub", summary: "Issues, pull requests and code.", group: .more,
      setup: .token("https://api.githubcopilot.com/mcp/", help: "Create a fine-grained personal access token with only the repositories and permissions you want Afterthought to use."),
      symbol: "chevron.left.forwardslash.chevron.right"),
    CatalogItem(
      id: "huggingface", name: "Hugging Face", summary: "Search models, papers and datasets. No account needed.",
      group: .more, setup: .open("https://huggingface.co/mcp"), symbol: "magnifyingglass"),
    CatalogItem(
      id: "sentry", name: "Sentry", summary: "Errors and releases.", group: .more,
      setup: .oauth("https://mcp.sentry.dev/mcp"), symbol: "exclamationmark.triangle"),
  ]
  static func item(_ id: String?) -> CatalogItem? { items.first { $0.id == id } }
}
