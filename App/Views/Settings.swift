import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
  @Environment(Store.self) private var store
  @AppStorage("name") private var name = ""
  @AppStorage("appearance") private var appearance = Appearance.system.rawValue
  @AppStorage("lock") private var lock = false
  @AppStorage(Store.keepAudioKey) private var keepAudio = false
  @AppStorage("voices.enabled") private var voices = false
  @AppStorage(RecordingSpeech.preferenceKey) private var speechEngine = RecordingSpeech.apple
  @State private var confirmErase = false
  @State private var confirmReprocess = false
  @State private var exportURL: URL?
  @State private var connecting = false

  var body: some View {
    Form {
      Section {
        TextField("Your name", text: $name).textContentType(.givenName)
      } footer: {
        Text("Optional. Helps Afterthought notice when someone asks you for something by name.")
      }

      Section("Recordings") {
        NavigationLink(value: Route.recorder) {
          SettingRow("Plaud and imports", symbol: "waveform.badge.plus", value: importState.0, warning: importState.1)
        }
        NavigationLink { TranscriptionView() } label: {
          SettingRow("Transcription", symbol: "text.word.spacing", value: speechEngine.title)
        }
        NavigationLink(value: Route.people) {
          SettingRow("People and voices", symbol: "person.wave.2", value: voices ? "On" : "Off")
        }
      }

      Section {
        NavigationLink(value: Route.intelligence) {
          SettingRow("AI model", symbol: "sparkle", value: store.provider.kind.name)
        }
        if let apple = store.connections.first(where: { $0.kind == .apple && $0.enabled }) {
          NavigationLink(value: Route.connection(apple.id)) {
            SettingRow("Calendar and Reminders", symbol: "calendar", value: store.health(apple).short, warning: store.health(apple).needsOwner)
          }
        } else {
          Button { connecting = true } label: { SettingRow("Calendar and Reminders", symbol: "calendar", value: "Off") }
        }
        if !store.otherApps.isEmpty {
          let trouble = store.otherApps.contains { store.health($0).needsOwner }
          NavigationLink(value: Route.apps) {
            SettingRow("Other apps", symbol: "square.grid.2x2", value: "\(store.otherApps.count)", warning: trouble)
          }
        }
      } header: {
        Text("Answers and reminders")
      } footer: {
        Text("Nothing is added anywhere until you approve it.")
      }

      Section("Kept on this iPhone") {
        NavigationLink(value: Route.chats) { SettingRow("Questions", symbol: "text.magnifyingglass", value: store.chats.isEmpty ? "" : "\(store.chats.count)") }
        NavigationLink(value: Route.memory) { SettingRow("Things you told it", symbol: "bookmark", value: "") }
        NavigationLink(value: Route.activity) { SettingRow("History", symbol: "clock", value: "") }
      }

      Section {
        NavigationLink { BackupView() } label: {
          SettingRow("Backups", symbol: "externaldrive", value: store.backupLabel, warning: store.backup.failure != nil)
        }
        Toggle(isOn: $lock) {
          Label("Require Face ID", systemImage: "faceid").labelStyle(SettingLabel())
        }
      } header: {
        Text("Privacy and data")
      } footer: {
        Text(keepAudio ? "Audio stays on this iPhone until you delete it." : "Audio from Plaud is removed once it’s transcribed. Plaud keeps the original.")
      }

      Section("Appearance") {
        Picker("Appearance", selection: $appearance) {
          ForEach(Appearance.allCases) { Text($0.label).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
      }

      Section {
        Button("Replay introduction") { UserDefaults.standard.set(false, forKey: "onboarded") }
        Button("Export readable copy") { export() }
        Button("Erase everything", role: .destructive) { confirmErase = true }
        DisclosureGroup("Advanced") {
          Toggle("Keep audio after transcribing", isOn: $keepAudio)
          if let run = store.reprocessing {
            HStack {
              Text("Reprocessing \(min(run.done + 1, run.total)) of \(run.total)").monospacedDigit()
              Spacer()
              Button("Stop") { store.stopReprocessing() }
            }
          } else {
            Button("Reprocess all recordings") { confirmReprocess = true }
          }
        }
      } footer: {
        Text("Unencrypted JSON of transcripts, notes, memories and chats, without audio or keys.")
      }

      Section {
        LabeledContent("Version", value: version)
      } footer: {
        Text("No account and no analytics. Speaker recognition uses FluidAudio (Apache 2.0).")
      }
    }
    .formStyle()
    .sheet(isPresented: $connecting) { ConnectSheet(item: Catalog.apple) }
    .navigationTitle("Settings")
    .onDisappear { store.scheduleBackup() }
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: Binding(get: { exportURL.map(Shared.init) }, set: { exportURL = $0?.url })) { s in
      ShareSheet(url: s.url)
    }
    .confirmationDialog("Reprocess all recordings?", isPresented: $confirmReprocess, titleVisibility: .visible) {
      Button("Reprocess") { store.startReprocessAll() }
    } message: {
      Text("Transcribes every recording again with the current settings. Names you gave people, edited titles, requests and memories stay. This can take a long time.")
    }
    .confirmationDialog("Erase everything?", isPresented: $confirmErase, titleVisibility: .visible) {
      Button("Erase everything", role: .destructive) { store.eraseEverything() }
    } message: {
      Text("Deletes all your data and keys from this iPhone. This can’t be undone, and backups and other apps keep their copies.")
    }
  }

  private var version: String {
    let info = Bundle.main.infoDictionary
    return [(info?["CFBundleShortVersionString"] as? String), (info?["CFBundleVersion"] as? String).map { "(\($0))" }]
      .compactMap { $0 }.joined(separator: " ")
  }

  /// How recordings arrive, and whether that needs the owner.
  private var importState: (String, Bool) {
    if let c = store.plaudLink { return (store.health(c).short, store.health(c).needsOwner) }
    if store.folderName != nil { return (store.folderPaused ? "Paused" : "Folder", store.folderProblem) }
    return ("Set up", false)
  }

  private struct Shared: Identifiable {
    var id: String { url.path }
    let url: URL
  }

  private func export() {
    let url = FileManager.default.temporaryDirectory.appending(path: "Afterthought Export.json")
    do {
      try store.exportBundle().write(to: url, options: [.atomic, .completeFileProtection])
      exportURL = url
    } catch { store.error = "Couldn’t create the export." }
  }
}

/// A settings row: symbol, title and current value. The value says what is true now, so most people
/// never need to open the screen behind it.
struct SettingRow: View {
  let title: String
  let symbol: String
  var value: String?
  var warning = false
  @Environment(\.dynamicTypeSize) private var size
  init(_ title: String, symbol: String, value: String? = nil, warning: Bool = false) {
    self.title = title; self.symbol = symbol; self.value = value; self.warning = warning
  }
  var body: some View {
    LabeledContent {
      HStack(spacing: 6) {
        if warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.caution).accessibilityLabel("Needs attention") }
        if let value { Text(value).lineLimit(size.isAccessibilitySize ? 3 : 1).multilineTextAlignment(size.isAccessibilitySize ? .leading : .trailing) }
      }
    } label: {
      Label(title, systemImage: symbol).labelStyle(SettingLabel())
    }
    // At accessibility sizes the value moves under the title instead of being cut off.
    .labeledContentStyle(StackedWhenLarge(stacked: size.isAccessibilitySize))
  }
}

struct SettingLabel: LabelStyle {
  /// Scales with text so large sizes don't clip the symbol.
  @ScaledMetric(relativeTo: .body) private var width: CGFloat = 24
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: Space.s) {
      configuration.icon.foregroundStyle(Palette.secondary).frame(width: width).accessibilityHidden(true)
      configuration.title.foregroundStyle(Palette.ink)
    }
  }
}

private struct StackedWhenLarge: LabeledContentStyle {
  let stacked: Bool
  func makeBody(configuration: Configuration) -> some View {
    if stacked {
      VStack(alignment: .leading, spacing: 4) {
        configuration.label
        configuration.content.foregroundStyle(Palette.secondary)
      }
    } else {
      LabeledContent { configuration.content } label: { configuration.label }
    }
  }
}

private struct ShareSheet: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: UIViewControllerRepresentableContext<ShareSheet>) -> UIActivityViewController {
    let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
    vc.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
    return vc
  }
  func updateUIViewController(_ vc: UIActivityViewController, context: UIViewControllerRepresentableContext<ShareSheet>) {}
}

// MARK: Intelligence

/// Where Memo thinks. Free options come first; paid services use the user's own key.
struct IntelligenceView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(Store.self) private var store
  @State private var config = ProviderConfig.current
  @State private var key = ""
  @State private var summariesOff = UserDefaults.standard.bool(forKey: "summaries.off")
  @State private var advanced = false
  @State private var customEndpoint = ""
  @State private var models = [String]()
  @State private var checking = false
  @State private var check: (ok: Bool, text: String)?
  @State private var plan = ChatGPTAccount.current
  @State private var planNames = [String: String]()
  @State private var signingIn = false
  @State private var welcome = false

  var body: some View {
    Form {
      Section {
        Text("On this iPhone, answers are the moments it heard, and nothing leaves. A cloud model writes an answer from them.")
          .font(Typeface.callout)
        ForEach(ProviderKind.allCases.filter { $0 != .privateCloud && ($0 == .onDevice || $0 == config.kind || advanced) }) { k in
          Button {
            withAnimation(Motion.snap) { select(k) }
          } label: {
            HStack(alignment: .firstTextBaseline) {
              VStack(alignment: .leading, spacing: 3) {
                Text(k.name).foregroundStyle(Palette.ink)
                Text(k.detail).font(Typeface.meta).foregroundStyle(Palette.secondary)
                if let problem = problem(k) {
                  Text(problem).font(Typeface.meta).foregroundStyle(Palette.caution)
                }
              }
              Spacer()
              if config.kind == k {
                Image(systemName: "checkmark").foregroundStyle(Palette.ember).fontWeight(.semibold)
                  .accessibilityLabel("Selected")
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.press)
        }
        Button(advanced ? "Hide other providers" : "Choose another provider") { withAnimation(Motion.panel) { advanced.toggle() } }
      } footer: {
        Text("Claude, Gemini and Copilot subscriptions don’t work here; use an API key.")
      }

      if config.kind == .chatGPT {
        chatGPTSection
      } else if !config.kind.apple {
        Section {
          if config.kind == .computer || config.kind == .custom {
            TextField("Address", text: $config.base, prompt: Text(config.kind.defaultBase))
              .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
          }
          if config.kind.needsKey || config.kind == .custom {
            SecureField(config.kind == .custom ? "API key (optional)" : "API key", text: $key)
              .textContentType(.password).autocorrectionDisabled()
          }
          if config.kind == .openRouter {
            Button(signingIn ? "Waiting for OpenRouter…" : key.isEmpty ? "Sign in with OpenRouter" : "Sign in again for a new key") {
              Task { await openRouterSignIn() }
            }
            .disabled(signingIn)
          }
          if config.kind == .ollamaCloud {
            Link("Create an Ollama key", destination: URL(string: "https://ollama.com/settings/keys")!)
          }
          modelField
          if config.kind == .computer && Guards.routedOff(config.model) {
            Text("This model may send requests to its cloud provider, so sharing is off.")
              .font(Typeface.meta).foregroundStyle(Palette.caution)
          }
          Button(checking ? "Checking…" : "Check connection") { Task { await test() } }
            .disabled(checking || !canCheck)
          if let check {
            Status(text: check.text, symbol: check.ok ? "checkmark.circle" : "exclamationmark.circle", tone: check.ok ? .positive : .critical)
          }
        } header: {
          Text(config.kind.name)
        } footer: {
          Text(config.kind == .ollamaCloud
            ? "Requests use your Ollama plan, then any pay-as-you-go billing, and go to ollama.com."
            : config.kind == .computer
            ? "Plain HTTP works on private Wi‑Fi only; cloud-tagged models may send requests elsewhere."
            : "Your key stays in the Keychain. Requests go to \(URL(string: config.base.isEmpty ? config.kind.defaultBase : config.base)?.host() ?? "this service").")
        }
      }

      if !config.kind.leavesDevice || !config.processRecordings {
        Section {
          Toggle("Summarize on this iPhone", isOn: Binding(get: { !summariesOff }, set: { summariesOff = !$0 }))
        } footer: {
          Text("Uses Apple Intelligence, when available, for titles and summaries.")
        }
      }
      if config.kind.leavesDevice {
        Section {
          Toggle("Include chat, library and app context", isOn: $config.shareContext)
          Toggle("Let this service read new recordings", isOn: $config.processRecordings)
        } header: {
          Text("What leaves this iPhone")
        } footer: {
          Text(config.kind == .privateCloud
            ? "Requests go to Apple Private Cloud Compute."
            : "Sharing adds recent chat, library excerpts and app context; off sends only your message. Reading new recordings sends excerpts to name them, summarize them and check what’s worth showing you.")
        }
      }
    }
    .formStyle()
    // Picking another service opens and closes its settings in place.
    .animation(Motion.panel, value: config.kind)
    .animation(Motion.panel, value: plan?.planUsage)
    .alert("You’re using your ChatGPT plan", isPresented: $welcome) {
      Button("Got it") {}
    } message: {
      Text("Afterthought now uses your ChatGPT plan. Manage usage in ChatGPT settings.")
    }
    .navigationTitle("Intelligence")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      key = Secrets.get(config.keyName) ?? ""
      customEndpoint = config.base
      if config.kind == .computer && Guards.routedOff(config.model) {
        config.shareContext = false
        config.processRecordings = false
      }
    }
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") { save() }
          .disabled(checking || !valid)
      }
    }
    .onChange(of: config.base) { old, new in
      if (config.kind == .custom || config.kind == .computer) && new != customEndpoint {
        key = ""
        config.shareContext = false
        config.processRecordings = false
      }
      customEndpoint = new
      models = []; check = nil
    }
    .onChange(of: config.model) { _, _ in
      if config.kind == .computer && Guards.routedOff(config.model) {
        config.shareContext = false
        config.processRecordings = false
      }
    }
    .onChange(of: key) { _, _ in check = nil }
  }

  @ViewBuilder private var modelField: some View {
    if models.isEmpty {
      TextField("Model", text: $config.model, prompt: Text(config.kind == .computer ? "Model name from your server" : "Exact model ID"))
        .textInputAutocapitalization(.never).autocorrectionDisabled()
    } else {
      Picker("Model", selection: $config.model) {
        Text("Choose a model").tag("")
        ForEach(models, id: \.self) { m in
          Text(config.kind == .computer && Guards.routedOff(m) ? m + " · leaves your computer" : planNames[m] ?? m).tag(m)
        }
      }
    }
  }

  /// Sign in with ChatGPT, following OpenAI's interface guidelines for plan usage.
  @ViewBuilder private var chatGPTSection: some View {
    Section {
      if let plan {
        LabeledContent("Signed in", value: plan.email ?? "ChatGPT account")
        if plan.planUsage {
          modelField
          Button(checking ? "Checking…" : "Refresh models") { Task { await test() } }
            .disabled(checking)
          Link("Manage usage", destination: ChatGPTAuth.manageUsage)
        } else {
          Text("Plan usage wasn’t allowed, so Afterthought can’t use this account’s plan.")
            .font(Typeface.meta).foregroundStyle(Palette.caution)
          Button(signingIn ? "Waiting for ChatGPT…" : "Use your ChatGPT plan") { Task { await signIn(reconsent: true) } }
            .disabled(signingIn)
        }
        Button("Sign out of ChatGPT", role: .destructive) { Task { await signOut() } }
          .disabled(signingIn)
      } else {
        Button {
          Task { await signIn() }
        } label: {
          Label(signingIn ? "Waiting for ChatGPT…" : "Continue with ChatGPT", systemImage: "person.crop.circle")
        }
        .disabled(signingIn)
      }
      if let check {
        Status(text: check.text, symbol: check.ok ? "checkmark.circle" : "exclamationmark.circle", tone: check.ok ? .positive : .critical)
      }
      Link("Learn more", destination: ChatGPTAuth.learnMore)
    } header: {
      Text("Use your ChatGPT plan")
    } footer: {
      Text("Uses your plan’s limits, never paid billing; requests go to OpenAI.")
    }
  }

  private func signIn(reconsent: Bool = false) async {
    signingIn = true
    check = nil
    defer { signingIn = false }
    do {
      let s = try await ChatGPTAccount.signIn(reconsent: reconsent)
      plan = s
      guard s.planUsage else { return }
      if !UserDefaults.standard.bool(forKey: "chatgpt.welcomed") {
        UserDefaults.standard.set(true, forKey: "chatgpt.welcomed")
        welcome = true
      }
      await test()
    } catch is CancellationError {
    } catch {
      check = (false, error.localizedDescription)
    }
  }

  private func signOut() async {
    signingIn = true
    await ChatGPTAccount.signOut()
    signingIn = false
    plan = nil
    models = []
    planNames = [:]
    config.model = ""
    check = nil
  }

  private func openRouterSignIn() async {
    signingIn = true
    check = nil
    defer { signingIn = false }
    do {
      key = try await OpenRouterSignIn.run()
      await test()
    } catch is CancellationError {
    } catch {
      check = (false, "OpenRouter sign-in didn’t finish. " + error.localizedDescription)
    }
  }

  private func problem(_ k: ProviderKind) -> String? {
    switch k {
    case .onDevice: AppleModel.onDeviceProblem
    case .privateCloud: AppleModel.onDeviceProblem
    default: nil
    }
  }

  private var valid: Bool {
    if config.kind.apple { return AppleModel.onDeviceReady }
    if config.kind == .chatGPT {
      return plan?.planUsage == true && !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    let base = config.base.isEmpty ? config.kind.defaultBase : config.base
    return (!config.kind.needsKey || !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      && !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (try? ProviderAddress.endpoint(base, path: "models", allowsLocalHTTP: config.kind == .computer)) != nil
  }

  private var canCheck: Bool {
    if config.kind == .chatGPT { return plan?.planUsage == true }
    guard !config.kind.apple,
      !config.kind.needsKey || !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return false }
    let base = config.base.isEmpty ? config.kind.defaultBase : config.base
    return (try? ProviderAddress.endpoint(base, path: "models", allowsLocalHTTP: config.kind == .computer)) != nil
  }

  private func select(_ k: ProviderKind) {
    guard k != config.kind else { return }
    var c = config
    c.kind = k
    if c.kind != config.kind {
      c.model = ""
      c.base = ""
      // Personal context goes to a third-party service only after the owner turns it on.
      c.shareContext = !k.leavesDevice
      c.processRecordings = false
    }
    if k == store.provider.kind { c = store.provider }
    else if let data = UserDefaults.standard.data(forKey: "profile." + k.rawValue),
            let saved = try? JSONDecoder().decode(ProviderConfig.self, from: data), saved.kind == k {
      c = saved
    }
    config = c
    customEndpoint = c.base
    key = k == .custom && c.base.isEmpty ? "" : Secrets.get(c.keyName) ?? ""
    models = []
    check = nil
  }

  private func save() {
    guard valid else { return }
    config.base = config.base.trimmingCharacters(in: .whitespacesAndNewlines)
    config.model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
    let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
    if !config.kind.apple && !config.kind.signIn && !Secrets.set(config.keyName, secret.isEmpty ? nil : secret) {
      check = (false, "Couldn’t save the key. Unlock your iPhone and try again.")
      return
    }
    for choice in [store.provider, config] {
      UserDefaults.standard.set(try? JSONEncoder().encode(choice), forKey: "profile." + choice.kind.rawValue)
    }
    if store.provider != config { store.cancelReply() }
    UserDefaults.standard.set(summariesOff, forKey: "summaries.off")
    store.scheduleBackup()
    ProviderConfig.current = config
    store.provider = config
    dismiss()
  }

  private func test() async {
    let testedConfig = config
    let testedKey = key
    checking = true
    defer { checking = false }
    do {
      if testedConfig.kind == .chatGPT {
        let rows = try await ChatGPTAccount.models()
        planNames = Dictionary(rows.map { ($0.slug, $0.name) }, uniquingKeysWith: { a, _ in a })
      }
      let list = testedConfig.kind == .chatGPT ? Array(planNames.keys) : try await Models.list(testedConfig, key: testedKey)
      guard config == testedConfig, key == testedKey else { return }
      // Ollama can proxy "cloud" models that send prompts to its servers. On "Your computer" they
      // go last and are never picked for the owner.
      models = list.sorted { (Guards.routedOff($0) ? 1 : 0, $0) < (Guards.routedOff($1) ? 1 : 0, $1) }
      if !list.isEmpty && !list.contains(config.model) {
        config.model = config.kind == .computer ? models.first { !Guards.routedOff($0) } ?? "" : ""
      }
      check = list.isEmpty ? (false, "No models listed. Enter a model ID manually.") : (true, "Connected · \(list.count) models")
    } catch {
      guard config == testedConfig, key == testedKey else { return }
      check = (false, error.localizedDescription)
    }
  }
}

// MARK: Recorder

/// Getting recordings in from the original Plaud NotePin, using only supported paths.
struct RecorderView: View {
  @Environment(Store.self) private var store
  @State private var choosing = false
  @State private var confirmHistory = false
  @State private var importingAudio = false
  @State private var confirmStop = false
  @State private var connecting = false

  var body: some View {
    Form {
      if store.batch != nil {
        // Always reachable, including while a download or transcription runs.
        Section("Current import") {
          if let line = store.importLine {
            Text(line).font(Typeface.callout).contentTransition(.opacity).animation(Motion.fade, value: line)
          }
          if store.batchPaused {
            Button("Resume import") { store.resumeBatch() }
          } else if store.importStalled {
            Button("Resume import") { Task { await store.syncPlaud(resume: true) } }
              .disabled(store.checkingPlaud)
          } else {
            Button("Pause import") { store.pauseBatch() }
          }
          Button("Stop import", role: .destructive) { store.stopBatch() }
          if let status = store.plaudStatus, status != store.importLine {
            Text(status).font(Typeface.meta).foregroundStyle(Palette.secondary)
          }
        }
      }
      plaud
      Section {
        if let folder = store.folderName {
          LabeledContent("Folder", value: folder)
          Toggle("Automatic import", isOn: Binding(get: { !store.folderPaused }, set: { store.pauseFolder(!$0) }))
          if !store.folderPaused {
            Button { Task { await store.syncFolder() } } label: {
              HStack {
                Text(store.checkingFolder ? "Checking folder…" : "Check now")
                Spacer()
                if store.checkingFolder { ProgressView() }
              }
            }.disabled(store.busy || store.checkingFolder)
            if let status = store.folderStatus { Text(status).font(Typeface.meta).foregroundStyle(Palette.secondary) }
          }
        }
        Button { choosing = true } label: {
          Label(store.folderName == nil ? "Choose a folder" : "Change folder", systemImage: "folder.badge.plus")
            .foregroundStyle(Palette.ember)
        }
        Button { importingAudio = true } label: {
          Label("Import an audio file…", systemImage: "square.and.arrow.down")
        }
        if store.folderName != nil {
          Button("Disconnect folder", role: .destructive) { store.clearFolder() }
        }
      } header: { Text("From Files") } footer: {
        Text("Export audio from Plaud to a folder in Files, then choose it here. Originals stay in Files.")
      }

      Section {
        DisclosureGroup("Help with exports") {
          step(1, "In Plaud, open the recording menu and choose Export as, then Audio.")
          step(2, "Save to Files in the folder you chose above.")
          step(3, "Return here to import it.")
          Text("Afterthought can’t pair with the NotePin directly.")
            .font(Typeface.callout)
          Text("iCloud Drive and other providers may keep another copy; deleting here won’t remove it.")
            .font(Typeface.callout)
          Link("Plaud’s export instructions", destination: URL(string: "https://support.plaud.ai/hc/en-us/articles/63429911054617-Export-transcripts-notes-and-audio-for-v4-0-x-or-later")!)
            .font(Typeface.callout)
          Link("Plaud’s generation settings", destination: URL(string: "https://support.plaud.ai/hc/en-us/articles/63429935495065-Automatic-transcription-and-summaries-settings-for-v4-3-0-or-later")!)
            .font(Typeface.callout)
        }
      }
    }
    .formStyle()
    .sheet(isPresented: $connecting) { ConnectSheet(item: Catalog.plaud) }
    .navigationTitle("Plaud and imports")
    .navigationBarTitleDisplayMode(.inline)
    .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
      if case .success(let url) = result { store.setFolder(url) }
    }
    .audioImporter($importingAudio, origin: "Plaud export")
  }

  /// One clear action for whatever state Plaud is in.
  @ViewBuilder private var plaud: some View {
    if let c = store.plaudLink {
      let state = store.health(c)
      Section {
        Status(text: state.text, symbol: state.needsOwner ? "exclamationmark.circle" : "checkmark.circle", tone: state.needsOwner ? .caution : .neutral)
        if state == .signIn {
          Button("Sign in to Plaud") { connecting = true }.foregroundStyle(Palette.ember)
        } else if state == .changed {
          Text("Plaud changed how recordings are read. Afterthought only lists and downloads recordings.")
            .font(Typeface.callout).foregroundStyle(Palette.secondary)
          Button("Allow and continue") { store.acceptPlaudTools() }.foregroundStyle(Palette.ember)
        } else if store.plaudID == nil {
          Button("Bring in all my recordings") { store.startPlaudImport(start: true, history: true) }.foregroundStyle(Palette.ember)
          Button("Only new ones from now on") { store.startPlaudImport(start: true) }
        } else {
          Button { store.startPlaudImport(resume: true) } label: {
            HStack {
              Text(store.checkingPlaud ? "Checking…" : "Check now")
              Spacer()
              if store.checkingPlaud { ProgressView() }
            }
          }
          .disabled(store.checkingPlaud)
          Button("Bring in older recordings") { confirmHistory = true }
            .disabled(store.checkingPlaud)
            .confirmationDialog("Bring in your whole Plaud library?", isPresented: $confirmHistory, titleVisibility: .visible) {
              Button("Bring in older recordings") { store.startPlaudImport(history: true) }
            } message: {
              Text("Downloads older audio from all your devices and skips what’s already here.")
            }
        }
        if let status = store.plaudStatus, store.batch == nil, !state.needsOwner {
          Text(status).font(Typeface.meta).foregroundStyle(Palette.secondary)
        }
        Button("Disconnect Plaud", role: .destructive) { confirmStop = true }
          .confirmationDialog("Disconnect Plaud?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { store.disconnect(c) }
          } message: {
            Text("New recordings stop arriving. Everything already here stays.")
          }
      } header: { Text("Plaud") } footer: {
        Text("New recordings arrive when Afterthought is open, after the Plaud app uploads them.")
      }
    } else {
      Section {
        Button("Connect Plaud") { connecting = true }.foregroundStyle(Palette.ember)
      } header: { Text("Plaud") } footer: {
        Text("New NotePin recordings then come in when you open the app. Needs Plaud’s Cloud Sync.")
      }
    }
  }

  private func step(_ n: Int, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
      Text("\(n)").font(Typeface.mono).foregroundStyle(Palette.ember)
      Text(text).font(Typeface.callout)
    }
  }
}

// MARK: Transcription

struct TranscriptionView: View {
  @Environment(Store.self) private var store
  @AppStorage(RecordingSpeech.preferenceKey) private var engine = RecordingSpeech.apple
  @State private var downloading: RecordingSpeech?
  @State private var error: String?
  @State private var appleStatus: String?

  var body: some View {
    Form {
      Section {
        ForEach(RecordingSpeech.allCases) { option in
          Button {
            choose(option)
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(option.title)
                Text(detail(option)).font(Typeface.caption).foregroundStyle(Palette.secondary)
              }
              Spacer()
              if downloading == option {
                ProgressView().accessibilityLabel("Downloading speech model")
              } else if engine == option {
                Image(systemName: "checkmark").accessibilityHidden(true)
              } else if !option.installed {
                Image(systemName: "arrow.down.circle").accessibilityHidden(true)
              }
            }
          }
          .accessibilityAddTraits(engine == option ? .isSelected : [])
          .disabled(downloading != nil || !store.canProcess)
        }
        if let error { Text(error).font(Typeface.callout) }
      } header: {
        Text("Speech recognizer")
      } footer: {
        Text("All three run on this iPhone. Your choice applies to new transcripts.")
      }

      Section {
        LabeledContent("Apple Speech model", value: appleStatus ?? "Checking…")
        if engine != .apple {
          Link("Parakeet model and license", destination: engine == .parakeetEnglish
            ? URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml")!
            : URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml")!)
        }
      } footer: {
        Text("If Parakeet fails mid-recording, Apple Speech finishes it.")
      }
    }
    .formStyle()
    .navigationTitle("Transcription")
    .navigationBarTitleDisplayMode(.inline)
    .task { appleStatus = await Audio.modelStatus() }
  }

  private func detail(_ option: RecordingSpeech) -> String {
    if option == .apple || option.installed { return option.purpose }
    return option.purpose + " · Large download"
  }

  private func choose(_ option: RecordingSpeech) {
    error = nil
    if option.installed { engine = option; return }
    downloading = option
    Task {
      defer { downloading = nil }
      do {
        try await option.install()
        guard store.canProcess else { return }
        engine = option
      } catch {
        self.error = "Couldn’t download the speech model. Check your connection and free storage, then try again."
      }
    }
  }
}
