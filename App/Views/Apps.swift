import AuthenticationServices
import SwiftUI

/// What's connected, and what could be.
struct AppsView: View {
  @Environment(Store.self) private var store
  @State private var adding: CatalogItem?

  private var available: [CatalogItem] {
    let taken = Set(store.linked.flatMap { [$0.catalog, $0.name] }.compactMap { $0 })
    return Catalog.items.filter { item in
      if item.setup == .google && GoogleCalendarAccess.client == nil { return false }
      return !taken.contains(item.id) && !taken.contains(item.name)
    }
  }

  /// Questions only reach apps through a cloud model that may see app context.
  private var unreachable: Bool {
    store.linked.contains { $0.kind != .apple && !$0.isPlaud } && !(store.provider.kind.leavesDevice && store.provider.shareContext)
  }

  var body: some View {
    ScrollViewReader { proxy in
    List {
      if !store.linked.isEmpty {
        Section {
          ForEach(store.linked) { c in
            NavigationLink(value: c.isPlaud ? Route.recorder : Route.connection(c.id)) { ConnectionRow(connection: c) }
              .listRowBackground(Color.clear)
          }
          if unreachable {
            NavigationLink(value: Route.intelligence) {
              Row("Choose a cloud AI model", detail: "Questions can’t reach these apps with the one you have now.") {}
            }
            .listRowBackground(Color.clear)
          }
        } header: { header("Connected") }
      }
      Section {
        ForEach(available) { item in
          Button { adding = item } label: { AddRow(name: item.name, detail: item.summary, symbol: item.symbol) }
            .buttonStyle(.press)
            .listRowBackground(Color.clear)
        }
        Button { adding = Catalog.custom } label: {
          AddRow(name: "Another app", detail: "Add it by its web address.", symbol: Catalog.custom.symbol)
        }
        .buttonStyle(.press)
        .listRowBackground(Color.clear)
      } header: { header("Add an app") } footer: {
        Text("Ask in your own words, like “Add my new assignments to TickTick.” Nothing is added or changed until you approve it.")
          .font(Typeface.meta).foregroundStyle(Palette.secondary).pinnedHeader()
      }
      if store.rows.contains(where: { ($0.kind == .task || $0.kind == .action) && [.verified, .queued, .checking, .blocked].contains($0.state) }) {
        NavigationLink(value: Route.activity) { Row("What you’ve sent") {} }.listRowBackground(Color.clear)
      }
    }
    .plainRows()
    .animation(Motion.panel, value: store.linked.map(\.id))
    // A newly connected app is listed at the top, so that's where the page returns.
    .onChange(of: store.linked.count) { old, new in
      if new > old, let c = store.linked.last { withAnimation(Motion.panel) { proxy.scrollTo(c.id, anchor: .center) } }
    }
    }
    .navigationTitle("Apps")
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $adding) { ConnectSheet(item: $0) }
  }

  private func header(_ s: String) -> some View {
    Text(s).font(Typeface.label).foregroundStyle(Palette.secondary).textCase(nil).pinnedHeader()
  }
}

private struct AddRow: View {
  let name: String
  let detail: String
  let symbol: String
  @ScaledMetric(relativeTo: .body) private var width: CGFloat = 26
  @Environment(\.dynamicTypeSize) private var size
  var body: some View {
    HStack(spacing: Space.s) {
      if !size.isAccessibilitySize {
        Image(systemName: symbol).foregroundStyle(Palette.secondary).frame(width: width).accessibilityHidden(true)
      }
      Row(name, detail: detail) { Image(systemName: "plus").foregroundStyle(Palette.ember).accessibilityHidden(true) }
    }
    .contentShape(Rectangle())
  }
}

/// A connection with its true state in words.
struct ConnectionRow: View {
  @Environment(Store.self) private var store
  let connection: Connection
  var body: some View {
    let state = store.health(connection)
    Row(connection.name, detail: state.text) {
      if state.needsOwner {
        Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.caution).accessibilityHidden(true)
      }
    }
  }
}

// MARK: Connect

struct ConnectSheet: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.webAuthenticationSession) private var webAuth
  let item: CatalogItem
  @State private var token = ""
  @State private var working = false
  @State private var failure: String?
  @State private var connected: String?
  @State private var name = ""
  @State private var address = ""

  var body: some View {
    NavigationStack {
      Group {
        if let id = connected {
          ToolsReview(id: id, intro: "Connected. Ask for it in your own words. Nothing is added or changed until you approve it.")
        } else {
          form
        }
      }
      .canvas()
      .navigationTitle(connected != nil ? "Permissions" : item.name.isEmpty ? "Another app" : item.name)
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
          Text("Afterthought reads your calendars and reminders here; new items always ask first.")
        }
      case .google:
        Section {
          if GoogleCalendarAccess.client != nil {
            Button(working ? "Waiting for Google…" : "Sign in with Google") { Task { await google() } }.disabled(working)
              .buttonStyle(.primary).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
          } else {
            Text("Google Calendar isn’t available in this version.")
              .font(Typeface.callout).foregroundStyle(Palette.secondary)
          }
        } footer: {
          Text("Separate from Apple Calendar. Requests go to Google.")
        }
      case .address:
        Section {
          TextField("Name", text: $name).textInputAutocapitalization(.words)
          TextField("https://", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .accessibilityLabel("Web address")
          SecureField("Token, if it needs one", text: $token).textContentType(.password).autocorrectionDisabled()
        }
        connectButton
      case .oauth:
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
          Text(working ? "Connecting…" : item.setup == .address ? "Connect" : "Sign in to \(item.name)")
        }
      }
      .disabled(working || (item.setup == .address && (trimmed(name).isEmpty || trimmed(address).isEmpty)))
      .buttonStyle(.primary)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
    } footer: {
      Text(item.setup == .address ? "If it needs you to sign in, its own page opens next." : "You’ll sign in on \(item.name)’s own page.")
    }
  }

  private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func connect() async {
    working = true
    failure = nil
    defer { working = false }
    var result: Store.ConnectResult
    switch item.setup {
    case .oauth(let endpoint): result = await store.connect(name: item.name, endpoint: endpoint, catalog: item.id)
    case .address: result = await store.connect(name: trimmed(name), endpoint: trimmed(address), catalog: nil, token: trimmed(token).isEmpty ? nil : trimmed(token))
    case .apple, .google: return
    }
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
    case .connected(let c):
      if c.isPlaud { dismiss() } else { withAnimation(Motion.panel) { connected = c.id } }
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
      dismiss()
    } else {
      failure = "Access wasn’t allowed. You can change this in Settings › Privacy & Security."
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
    if connection.kind == .mcp, !connection.isPlaud, connection.tools.contains(where: { $0.risk == .read && AppRequest.looksUp($0.name) }) {
      Section {
        Toggle("Look things up without asking", isOn: Binding(get: { connection.lookUp == true }, set: { on in
          var c = connection
          c.lookUp = on
          store.put(c)
        }))
        .listRowBackground(Color.clear)
      } footer: {
        Text("Lets answers read from \(connection.name), such as finding the right list. What it searches for is sent there. Adding or changing anything always waits for you.").font(Typeface.meta)
      }
    }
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
            Text("These can send, delete or share, so Afterthought shows each request first.").font(Typeface.meta)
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
      .accessibilityLabel("\(tool.label): \(tool.permission.label)")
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
            Toggle("Use in chat", isOn: Binding(get: { c.useInChat && c.enabled }, set: { v in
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
              Text("Some tools changed since you reviewed them and are off until you turn them back on.")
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
              Text("Afterthought only uses accounts that are on. Google accounts start off.")
                .font(Typeface.meta)
            }
          }
          ToolSections(connection: c)
          Section {
            Button(c.kind == .apple ? "Stop using Apple Calendar and Reminders" : "Disconnect", role: .destructive) { confirm = true }
              .listRowBackground(Color.clear)
          } footer: {
            Text(c.kind == .apple ? "To fully revoke access, also turn it off in iOS Settings." : "Removes the saved key; requests already sent stay in \(c.name).")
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
