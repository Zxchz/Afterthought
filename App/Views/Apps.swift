import AuthenticationServices
import SwiftUI

/// Connected apps and the catalog. Memo reaches apps through MCP servers, so one open standard
/// covers hosted services, automation hubs like Activepieces and anything the user runs themselves.
struct AppsView: View {
  @Environment(Store.self) private var store
  @State private var connecting: Target?
  @State private var query = ""
  @State private var requestedRegistry = ""
  @State private var showAdvanced = false
  @State private var results = [Registry.Server]()
  @State private var searching = false
  @State private var searchError: String?

  struct Target: Identifiable {
    var id: String { item.id }
    var item: CatalogItem
  }

  private var connectedIDs: Set<String> {
    Set(store.connections.filter { $0.kind != .apple || $0.enabled }.compactMap(\.catalog))
  }

  var body: some View {
    List {
      let live = store.connections.filter { ($0.kind != .apple || $0.enabled) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.tools.contains { $0.label.localizedCaseInsensitiveContains(query) }) }
      if !live.isEmpty {
        Section {
          ForEach(live) { c in
            NavigationLink(value: Route.connection(c.id)) {
              Row(c.name, detail: status(c)) {
                if c.problem != nil || c.tools.contains(where: \.changed) {
                  Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.caution)
                    .accessibilityLabel("Needs attention")
                }
              }
            }
            .listRowBackground(Color.clear)
          }
        } header: { header("Connected") }
      }

      if query.isEmpty {
        ForEach(CatalogItem.Group.allCases.filter { $0 == .apple || $0 == .work || $0 == .notes || showAdvanced }, id: \.self) { group in
          let items = Catalog.items.filter { $0.group == group && !connectedIDs.contains($0.id) }
          if !items.isEmpty {
            Section {
              ForEach(items) { item in
                Button { connecting = Target(item: item) } label: {
                  HStack(spacing: Space.s) {
                    Image(systemName: item.symbol).frame(width: 26).foregroundStyle(Palette.ember).accessibilityHidden(true)
                    Row(item.name, detail: item.summary) {
                    Image(systemName: "plus.circle").foregroundStyle(Palette.secondary)
                    }
                  }
                }
                .buttonStyle(.press)
                .listRowBackground(Color.clear)
              }
            } header: { header(group.rawValue) }
          }
        }
        Section {
          Button(showAdvanced ? "Hide advanced connections" : "More apps and automation services") { showAdvanced.toggle() }
          if showAdvanced {
            Button {
              connecting = Target(item: CatalogItem(id: "custom-" + UUID().uuidString, name: "", summary: "", group: .more, setup: .address(placeholder: "https://example.com/mcp"), symbol: "link"))
            } label: {
              Row("Add a server by address", detail: "Any MCP server: hosted, self-hosted or on your computer")
            }
            .buttonStyle(.press)
            .listRowBackground(Color.clear)
          }
        } footer: {
          Text("Search stays on this iPhone unless you choose the public registry. Memo only sees the tools you allow, and anything that sends, deletes or shares always asks first.")
            .font(Typeface.meta).foregroundStyle(Palette.secondary).pinnedHeader()
        }
      } else {
        let q = query.lowercased().replacingOccurrences(of: " ", with: "")
        let matches = Catalog.items.filter {
          !connectedIDs.contains($0.id)
            && ($0.name.lowercased().replacingOccurrences(of: " ", with: "").contains(q)
              || $0.summary.lowercased().contains(query.lowercased()))
        }
        if !matches.isEmpty {
          Section {
            ForEach(matches) { item in
              Button { connecting = Target(item: item) } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: item.symbol).frame(width: 26).foregroundStyle(Palette.ember).accessibilityHidden(true)
                    Row(item.name, detail: item.summary) {
                  Image(systemName: "plus.circle").foregroundStyle(Palette.secondary)
                    }
                }
              }
              .buttonStyle(.press)
              .listRowBackground(Color.clear)
            }
          } header: { header("Apps") }
        }
        Section {
          if requestedRegistry != query {
            Button("Search public MCP Registry for “\(query)”") { requestedRegistry = query }
              .disabled(query.trimmingCharacters(in: .whitespaces).count < 2)
          } else if searching {
            HStack { ProgressView(); Text("Searching the MCP Registry").font(Typeface.callout).foregroundStyle(Palette.secondary) }
              .listRowBackground(Color.clear)
          } else if let searchError {
            Text(searchError).font(Typeface.callout).foregroundStyle(Palette.secondary).listRowBackground(Color.clear)
          } else if results.isEmpty {
            Text("No hosted servers match “\(query)”.").font(Typeface.callout).foregroundStyle(Palette.secondary).listRowBackground(Color.clear)
          }
          ForEach(results) { r in
            Button {
              connecting = Target(item: CatalogItem(id: "registry:" + r.name, name: r.title, summary: r.summary, group: .more, setup: .open(r.url), help: "Listed in the MCP Registry as \(r.name). Afterthought hasn’t reviewed this server: check what each tool does before allowing it.", symbol: "link"))
            } label: {
              Row(r.title, detail: r.summary + "\n" + (URL(string: r.url)?.host() ?? r.url))
            }
            .buttonStyle(.press)
            .listRowBackground(Color.clear)
          }
        } header: { header("MCP Registry") }
      }
    }
    .plainRows()
    .searchable(text: $query, prompt: "Find an app or server")
    .onChange(of: query) { requestedRegistry = "" }
    .task(id: requestedRegistry) { await search() }
    .navigationTitle("Apps")
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $connecting) { t in ConnectSheet(item: t.item) }
  }

  private func search() async {
    let q = requestedRegistry.trimmingCharacters(in: .whitespaces)
    results = []; searchError = nil; searching = false
    guard q.count >= 2 else { return }
    try? await Task.sleep(for: .milliseconds(350))
    guard !Task.isCancelled else { return }
    searching = true
    searchError = nil
    defer { if !Task.isCancelled { searching = false } }
    do { let found = try await Registry.search(q); if !Task.isCancelled { results = found } } catch {
      if !Task.isCancelled { searchError = "Couldn’t reach the MCP Registry. Check your connection." }
    }
  }

  private func status(_ c: Connection) -> String {
    if let p = c.problem { return p }
    if c.tools.contains(where: \.changed) { return "Tools changed · review before use" }
    if !c.enabled { return "Paused" }
    let allowed = c.tools.filter { $0.permission != .off }.count
    return "\(allowed) of \(c.tools.count) tools on" + (c.useInChat ? "" : " · not used in chat")
  }

  private func header(_ s: String) -> some View {
    Text(s).font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
  }
}

// MARK: Connect

struct ConnectSheet: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.webAuthenticationSession) private var webAuth
  let item: CatalogItem
  @State private var name = ""
  @State private var address = ""
  @State private var token = ""
  @State private var working = false
  @State private var failure: String?
  @State private var connected: String?
  @State private var projects = [Project]()
  @State private var project: Project?

  var body: some View {
    NavigationStack {
      Group {
        if let id = connected {
          ToolsReview(id: id, intro: "Mention the app by name in chat. Review requests before they run and check results in Activity.")
        } else {
          form
        }
      }
      .canvas()
      .navigationTitle(connected != nil ? "Permissions" : (item.name.isEmpty ? "Add a server" : item.name))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if connected != nil {
          ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        } else {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
      }
    }
    .interactiveDismissDisabled(working)
  }

  private var form: some View {
    Form {
      Section {
        if !item.summary.isEmpty { Text(item.summary).font(Typeface.body) }
        if let help = item.help { Text(help).font(Typeface.callout).foregroundStyle(Palette.secondary) }
      }
      switch item.setup {
      case .apple:
        Section {
          Button(working ? "Waiting…" : "Allow access") { Task { await apple() } }.disabled(working)
            .buttonStyle(.primary).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        } footer: {
          Text("Memo reads your Apple calendars and reminders on this iPhone. Google accounts added in iOS Settings stay off until you turn them on in this connection’s settings. New events and reminders always ask first, and each one is read back to confirm it was saved.")
        }
      case .google:
        Section {
          if GoogleCalendarAccess.client != nil {
            Button(working ? "Waiting for Google…" : "Sign in with Google") { Task { await google() } }.disabled(working)
              .buttonStyle(.primary).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
          } else {
            Text("Google sign-in isn’t set up in this build. Add a Google iOS OAuth client marked for AI agents as the GOOGLE_IOS_CLIENT_ID build setting, as described in SETUP.md.")
              .font(Typeface.callout).foregroundStyle(Palette.caution)
          }
        } footer: {
          Text("Separate from Apple Calendar. Sign-in stays in this iPhone’s Keychain. Calendar requests, and any context you allow, go to Google. Disconnecting revokes access at Google.")
        }
      case .ticktick:
        Section {
          SecureField("Personal API token", text: $token).textContentType(.password).autocorrectionDisabled()
          if !projects.isEmpty {
            Picker("List", selection: $project) {
              Text("Choose a list").tag(Project?.none)
              ForEach(projects) { Text($0.name).tag(Project?.some($0)) }
            }
          }
        } footer: {
          Text("On TickTick’s website, open Settings › Account & Security › API Token. It stays in this iPhone’s Keychain. Pick a private list for tasks from Memo.")
        }
        Section {
          Button(projects.isEmpty ? "Find my lists" : "Connect") { Task { await ticktick() } }
            .disabled(working || token.isEmpty || (!projects.isEmpty && project == nil))
            .buttonStyle(.primary).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        }
      case .address(let placeholder):
        Section {
          if item.name.isEmpty { TextField("Name", text: $name) }
          TextField(placeholder, text: $address)
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
          SecureField("Token (optional)", text: $token).textContentType(.password)
        } footer: {
          Text("Use an https address, or http on your local network. If the server supports sign-in, you’ll be sent to it.")
        }
        connectButton
      case .token(_, let help):
        Section {
          SecureField("Access token", text: $token).textContentType(.password).autocorrectionDisabled()
        } footer: { Text(help) }
        connectButton
      case .oauth, .open:
        connectButton
      }
      if let failure {
        Section { Status(text: failure, symbol: "exclamationmark.circle", tone: .critical) }
      }
    }
    .formStyle()
  }

  private var connectButton: some View {
    Section {
      Button {
        Task { await connect() }
      } label: {
        HStack(spacing: Space.s) {
          if working { ProgressView().tint(Palette.canvas) }
          Text(working ? "Connecting…" : item.id == "ticktick-mcp" ? "Sign in to TickTick" : "Connect")
        }
      }
      .disabled(working || !ready)
      .buttonStyle(.primary)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
    } footer: {
      if case .oauth = item.setup {
        Text("You’ll sign in on the service’s own page. Afterthought stores the resulting key in this iPhone’s Keychain.")
      }
    }
  }

  private var ready: Bool {
    switch item.setup {
    case .address: !address.trimmingCharacters(in: .whitespaces).isEmpty && (!item.name.isEmpty || !name.isEmpty)
    case .token: !token.isEmpty
    default: true
    }
  }

  private var endpoint: String {
    switch item.setup {
    case .oauth(let u), .open(let u), .token(let u, _): u
    default: address
    }
  }

  private func connect() async {
    working = true
    failure = nil
    defer { working = false }
    let isCatalog = Catalog.item(item.id) != nil
    var result = await store.connect(
      name: item.name.isEmpty ? name : item.name, endpoint: endpoint,
      token: token.isEmpty ? nil : token, catalog: isCatalog ? item.id : nil)
    if case .needsSignIn(let pending, let conn) = result {
      do {
        let callback = try await webAuth.authenticate(
          using: pending.url, callback: .customScheme("afterthought"),
          preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
        result = await store.finishSignIn(pending, callback: callback, connection: conn)
      } catch {
        if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { return }
        failure = "Sign-in didn’t finish. " + error.localizedDescription
        return
      }
    }
    switch result {
    case .connected(let c): withAnimation(Motion.panel) { connected = c.id }
    case .failed(let message): failure = message
    case .needsSignIn: failure = "The service asked to sign in again. Try once more."
    }
  }

  private func google() async {
    working = true
    failure = nil
    defer { working = false }
    do {
      let tokens = try await GoogleCalendarSignIn.run(webAuth)
      switch await store.connectGoogleCalendar(tokens) {
      case .connected(let c): withAnimation(Motion.panel) { connected = c.id }
      case .failed(let message): failure = message
      case .needsSignIn: failure = "Google asked to sign in again. Try once more."
      }
    } catch is CancellationError {
    } catch {
      failure = error.localizedDescription
    }
  }

  private func apple() async {
    working = true
    await store.enableApple()
    working = false
    if store.connections.first(where: { $0.kind == .apple })?.enabled == true {
      withAnimation(Motion.panel) { connected = "apple" }
    } else {
      failure = "Access wasn’t allowed. You can change this in Settings › Privacy & Security."
    }
  }

  private func ticktick() async {
    working = true
    failure = nil
    defer { working = false }
    if let project {
      store.connectTickTick(Access(token: token, project: project))
      if store.connections.contains(where: { $0.kind == .ticktick }) { withAnimation(Motion.panel) { connected = "ticktick" } }
      return
    }
    do {
      projects = try await TickTick(token).projects()
      if projects.isEmpty { failure = "TickTick returned no lists. Create a private list in the same account and try again." }
    } catch {
      failure = "TickTick didn’t accept this token."
    }
  }
}

// MARK: Tools and permissions

/// The permission matrix for one connection. Sensitive tools can never be set to run without asking.
struct ToolsReview: View {
  @Environment(Store.self) private var store
  let id: String
  var intro: String?

  var body: some View {
    if let c = store.connections.first(where: { $0.id == id }) {
      List {
        if let intro {
          Section { Text(intro).font(Typeface.callout).foregroundStyle(Palette.secondary) }
            .listRowBackground(Color.clear)
        }
        ToolSections(connection: c)
      }
      .plainRows()
    }
  }
}

struct ToolSections: View {
  @Environment(Store.self) private var store
  let connection: Connection
  var body: some View {
    ForEach([Risk.read, .write, .sensitive], id: \.self) { risk in
      let tools = connection.tools.filter { $0.risk == risk }.sorted { $0.name < $1.name }
      if !tools.isEmpty {
        Section {
          ForEach(tools) { t in
            ToolRow(tool: t, connection: connection)
              .listRowBackground(Color.clear)
          }
        } header: {
          HStack {
            Text(risk.label).font(Typeface.label).foregroundStyle(Palette.secondary).textCase(nil)
            Spacer()
            Menu {
              ForEach(Permission.allCases.filter { (risk == .read && connection.kind == .apple) || $0 != .allow }, id: \.self) { p in
                Button(p.label) { store.setAll(p, risk: risk, in: connection) }
              }
            } label: {
              Text("Set all").font(Typeface.label).foregroundStyle(Palette.secondary).textCase(nil)
            }
          }
          .pinnedHeader()
        } footer: {
          if risk == .sensitive {
            Text("These can send, delete or share. Memo always shows you the exact request first.").font(Typeface.meta)
          }
        }
      }
    }
  }
}

private struct ToolRow: View {
  @Environment(Store.self) private var store
  let tool: ToolInfo
  let connection: Connection
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
      VStack(alignment: .leading, spacing: 3) {
        Text(tool.label)
          .font(Typeface.body).foregroundStyle(tool.permission == .off ? Palette.secondary : Palette.ink)
        if !tool.summary.isEmpty {
          Text(tool.summary).font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(3)
        }
        if tool.changed {
          Status(text: "Changed since you allowed it", symbol: "exclamationmark.triangle", tone: .caution)
        }
      }
      Spacer(minLength: 0)
      Menu {
        ForEach(Permission.allCases.filter { (tool.risk == .read && connection.kind == .apple) || $0 != .allow }, id: \.self) { p in
          Button { store.setPermission(p, tool: tool.name, in: connection) } label: {
            if p == tool.permission { Label(p.label, systemImage: "checkmark") } else { Text(p.label) }
          }
        }
      } label: {
        HStack(spacing: 3) {
          Text(connection.kind == .mcp && tool.permission == .allow ? "Ask first" : tool.permission.label)
          Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }
        .font(Typeface.callout)
        .foregroundStyle(tool.permission == .off ? Palette.tertiary : Palette.secondary)
      }
      .accessibilityLabel("\(tool.name): \(tool.permission.label)")
    }
    .padding(.vertical, 6)
  }
}

// MARK: Connection detail

struct ConnectionView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.webAuthenticationSession) private var webAuth
  let id: String
  @State private var working = false
  @State private var confirm = false
  @State private var accounts = [AppleConnector.Account]()

  var body: some View {
    Group {
      if let c = store.connections.first(where: { $0.id == id }) {
        List {
          Section {
            VStack(alignment: .leading, spacing: Space.xs) {
              Text(c.name).font(Typeface.title)
              if let e = c.endpoint { Text(c.kind == .ticktick ? "List: " + e : URL(string: e)?.host() ?? e).font(Typeface.meta).foregroundStyle(Palette.secondary) }
              if let p = c.problem {
                Status(text: p, symbol: "exclamationmark.circle", tone: .caution)
              } else if let t = c.checked {
                Status(text: "Checked " + t.formatted(.relative(presentation: .named)), symbol: "checkmark.circle", tone: .neutral)
              }
            }
            .padding(.vertical, Space.xs)
            .listRowBackground(Color.clear)
            Toggle("Use in Memo chat", isOn: Binding(get: { c.useInChat && c.enabled }, set: { v in
              var copy = c
              copy.useInChat = v
              copy.enabled = true
              store.put(copy)
            }))
            .listRowBackground(Color.clear)
            if c.kind == .mcp {
              Button(working ? "Refreshing…" : "Refresh tools") { Task { await refresh(c) } }.disabled(working)
                .listRowBackground(Color.clear)
            }
          }
          if c.tools.contains(where: \.changed) {
            Section {
              Text("This server changed some tools since you last reviewed them. They’re off until you turn them back on.")
                .font(Typeface.callout).foregroundStyle(Palette.caution)
            }
            .listRowBackground(Color.clear)
          }
          if c.kind == .apple && !accounts.isEmpty {
            Section {
              ForEach(accounts) { a in
                Toggle(isOn: Binding(get: { a.included }, set: { on in
                  store.apple.setIncluded(on, account: a.id)
                  accounts = store.apple.accounts
                })) {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(a.title)
                    Text((a.calendars == 1 ? "1 calendar" : "\(a.calendars) calendars") + (a.google ? " · Google account" : ""))
                      .font(Typeface.meta).foregroundStyle(Palette.secondary)
                  }
                }
                .listRowBackground(Color.clear)
              }
            } header: {
              Text("Calendar accounts")
            } footer: {
              Text("Memo reads and adds events only in accounts that are on. Google accounts start off so Google calendars stay with the Google Calendar connection. Turn one on to use it here instead.")
                .font(Typeface.meta)
            }
          }
          ToolSections(connection: c)
          Section {
            Button(c.kind == .apple ? "Stop using Apple Calendar and Reminders" : "Disconnect", role: .destructive) { confirm = true }
              .listRowBackground(Color.clear)
          } footer: {
            Text(c.kind == .apple ? "To fully revoke access, also turn it off in iOS Settings." : "Removes the saved key from this iPhone. Requests that already went through stay in \(c.name).")
              .font(Typeface.meta)
          }
        }
        .plainRows()
        .confirmationDialog("Disconnect \(c.name)?", isPresented: $confirm, titleVisibility: .visible) {
          Button("Disconnect", role: .destructive) {
            if c.kind == .apple {
              var copy = c
              copy.enabled = false
              store.put(copy)
            } else {
              store.disconnect(c)
            }
            dismiss()
          }
        }
      } else {
        Quiet(title: "Disconnected").padding(Space.page).frame(maxHeight: .infinity, alignment: .top)
      }
    }
    .canvas()
    .navigationBarTitleDisplayMode(.inline)
    .onAppear { accounts = store.apple.accounts }
  }

  private func refresh(_ c: Connection) async {
    working = true
    defer { working = false }
    var result = await store.load(c)
    if c.catalog == GoogleCalendarAuth.catalogID {
      // Google has no dynamic registration, so an expired grant signs in with Google again.
      if case .needsSignIn = result {
        do { result = await store.connectGoogleCalendar(try await GoogleCalendarSignIn.run(webAuth)) }
        catch is CancellationError { return }
        catch { result = .failed(error.localizedDescription) }
      }
    } else if case .needsSignIn(let pending, let conn) = result {
      guard let callback = try? await webAuth.authenticate(using: pending.url, callback: .customScheme("afterthought"), preferredBrowserSession: .ephemeral, additionalHeaderFields: [:]) else { return }
      result = await store.finishSignIn(pending, callback: callback, connection: conn)
    }
    if case .failed(let m) = result { store.error = m }
  }
}
