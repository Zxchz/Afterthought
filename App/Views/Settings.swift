import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
  @Environment(Store.self) private var store
  @AppStorage("name") private var name = ""
  @AppStorage("appearance") private var appearance = Appearance.dark.rawValue
  @AppStorage("lock") private var lock = false
  @AppStorage("voices.enabled") private var voices = false
  @AppStorage(RecordingSpeech.preferenceKey) private var speechEngine = RecordingSpeech.apple
  @State private var confirmErase = false
  @State private var exportURL: URL?

  var body: some View {
    Form {
      Section {
        TextField("Your name", text: $name).textContentType(.givenName)
      } footer: {
        Text("Optional. Memo uses it in greetings.")
      }

      Section("Recordings") {
        NavigationLink { RecorderView() } label: {
          SettingRow("NotePin and imports", symbol: "waveform.badge.plus", value: store.plaudID != nil ? "Plaud" : store.folderName == nil ? "Set up" : store.folderPaused ? "Paused" : "On")
        }
        NavigationLink { TranscriptionView() } label: {
          SettingRow("Transcription", symbol: "text.word.spacing", value: speechEngine.title)
        }
        NavigationLink(value: Route.voices) {
          SettingRow("Speaker recognition", symbol: "person.wave.2", value: voices ? "On" : "Off")
        }
      }

      Section("Memo") {
        NavigationLink { IntelligenceView() } label: {
          SettingRow("AI model", symbol: "sparkle", value: store.provider.kind.name)
        }
        NavigationLink(value: Route.apps) {
          SettingRow("Connected apps", symbol: "square.grid.2x2", value: connectedApps)
        }
        NavigationLink(value: Route.rules) {
          SettingRow("Automations", symbol: "bolt", value: store.rules.contains(where: \.enabled) ? "\(store.rules.filter(\.enabled).count) on" : "Off")
        }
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
        Text("Your library stays on this iPhone. Audio is kept until you delete it or confirm a matching copy in Plaud.")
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
      } footer: {
        Text("The readable copy is an unencrypted JSON file with transcripts, conversations, notes, memories and chats. It leaves out audio, keys and voice profiles.")
      }

      Section {
        LabeledContent("Version", value: version)
      } footer: {
        Text("No Afterthought account and no analytics. Speaker recognition uses FluidAudio (Apache 2.0).")
      }
    }
    .formStyle()
    .navigationTitle("Settings")
    .onDisappear { store.scheduleBackup() }
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: Binding(get: { exportURL.map(Shared.init) }, set: { exportURL = $0?.url })) { s in
      ShareSheet(url: s.url)
    }
    .confirmationDialog("Erase everything?", isPresented: $confirmErase, titleVisibility: .visible) {
      Button("Erase everything", role: .destructive) { store.eraseEverything() }
    } message: {
      Text("Deletes all recordings, transcripts, memories, conversations, connections, keys and voice profiles from this iPhone. This can’t be undone. External backups, exported files and changes sent to other apps stay there. Keep your recovery key.")
    }
  }

  private var version: String {
    let info = Bundle.main.infoDictionary
    return [(info?["CFBundleShortVersionString"] as? String), (info?["CFBundleVersion"] as? String).map { "(\($0))" }]
      .compactMap { $0 }.joined(separator: " ")
  }

  private var connectedApps: String {
    let n = store.connections.filter { $0.enabled && $0.kind != .apple }.count + (store.connections.contains { $0.kind == .apple && $0.enabled } ? 1 : 0)
    return n == 0 ? "None" : "\(n)"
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
        if let value { Text(value).lineLimit(size.isAccessibilitySize ? 3 : 1).multilineTextAlignment(.trailing) }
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
        Text("On this iPhone is recommended. Search, reminders and confirmed memories work even when Apple Intelligence is unavailable.")
          .font(Typeface.callout)
        ForEach(ProviderKind.allCases.filter { $0 == .onDevice || $0 == config.kind || advanced }) { k in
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
        Button(advanced ? "Hide other providers" : "Choose another provider") { advanced.toggle() }
      } footer: {
        Text("ChatGPT plans connect with Continue with ChatGPT, and Ollama Pro or Max with an Ollama key. Claude, Gemini and GitHub Copilot subscriptions can’t be used by other apps, so use an API key from Claude Console or another provider. Recording, search and review work without a model.")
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
            Text("This model may send requests to its cloud provider. Context sharing and recording summaries were turned off when you selected it.")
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
            ? "Ollama Pro and Max include monthly cloud usage. Requests use that allowance, then any pay-as-you-go billing you set up at ollama.com. Your key stays in this iPhone’s Keychain and is sent to ollama.com. Requests and enabled context go to Ollama."
            : config.kind == .computer
            ? "Run Ollama or LM Studio on a computer you control. Plain HTTP is allowed for private Wi‑Fi addresses only. Cloud-tagged Ollama models may send requests beyond that computer."
            : "Use a provider you trust. API keys stay in this iPhone’s Keychain and are sent to \(URL(string: config.base.isEmpty ? config.kind.defaultBase : config.base)?.host() ?? "the configured service"). Requests and enabled context go to that service.")
        }
      }

      if !config.kind.leavesDevice || !config.processRecordings {
        Section {
          Toggle("Summarize on this iPhone", isOn: Binding(get: { !summariesOff }, set: { summariesOff = !$0 }))
        } footer: {
          Text("Uses Apple Intelligence when available for new titles, summaries and memory suggestions. Transcription and request review always work separately.")
        }
      }
      if config.kind.leavesDevice {
        Section {
          Toggle("Include chat, library and app context", isOn: $config.shareContext)
          Toggle("Summarize new recordings with this service", isOn: $config.processRecordings)
        } header: {
          Text("What leaves this iPhone")
        } footer: {
          Text(config.kind == .privateCloud
            ? "Requests go to Apple Private Cloud Compute. Chat context sharing and recording summaries are controlled separately above."
            : "Chat sharing includes recent chat, library excerpts and enabled app context. Recording summaries can also suggest titles and memories. With it off, chats send only your new message and Memo’s instructions. Recording summaries are controlled separately above.")
        }
      }
    }
    .formStyle()
    .alert("You’re using your ChatGPT plan", isPresented: $welcome) {
      Button("Got it") {}
    } message: {
      Text("Eligible usage in this app uses your ChatGPT plan. Manage usage in your ChatGPT settings.")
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
          Text("Plan usage wasn’t allowed, so Memo can’t use this account’s plan.")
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
      Text("Go, Plus, Pro and Business plans can be used here. Usage counts against your plan’s limits, and you can cap this app in ChatGPT’s usage settings. If the limit is reached, Memo stops; it never switches to paid billing. Afterthought can’t see your ChatGPT chats or memories. Sign-in stays in this iPhone’s Keychain. Requests and enabled context go to OpenAI.")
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
    case .privateCloud: AppleModel.cloudReady ? nil : "Needs iOS 27 and Apple Intelligence."
    default: nil
    }
  }

  private var valid: Bool {
    if config.kind.apple { return config.kind == .onDevice || AppleModel.cloudReady }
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
  @AppStorage("alias") private var alias = "Memo"
  @State private var choosing = false
  @State private var confirmHistory = false
  @State private var importingAudio = false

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
      Section {
        if store.plaudID != nil {
          if store.plaudConnection != nil {
            Button("Check now") { store.startPlaudImport() }
              .disabled(store.checkingPlaud)
            Button("Import existing recordings") { confirmHistory = true }
              .disabled(store.checkingPlaud)
              .confirmationDialog("Import your personal Plaud library?", isPresented: $confirmHistory, titleVisibility: .visible) {
                Button("Import existing recordings") { store.startPlaudImport(history: true) }
              } message: {
                Text("Downloads older audio from all devices, including recordings you may have removed locally. Matching audio is skipped. Older requests stay in review. If you switch apps, it continues while iOS allows and resumes when you return.")
              }
            Button("Import latest recording") { store.startPlaudImport(latest: true) }
              .disabled(store.checkingPlaud)
          } else {
            Text("Reconnect Plaud in Apps and check list_files and get_file permissions.")
          }
          Button("Stop automatic imports") { store.resetPlaud() }
        } else if store.plaudConnection != nil {
          Button("Start automatic imports") { store.startPlaudImport(start: true) }
            .disabled(store.checkingPlaud)
        } else {
          Text("Connect Plaud in Apps with recording and audio access. Leave list_files and get_file available.")
        }
        if let status = store.plaudStatus, store.batch == nil {
          Text(status).font(Typeface.callout).foregroundStyle(Palette.secondary)
        }
        // The cost warning stays visible where the decision is made.
        Text("Turn off Plaud generation rules and Routines to avoid using minutes.")
          .font(Typeface.callout)
        DisclosureGroup("How automatic imports work") {
          Text("Starting skips existing recordings. On return and every five minutes while active, Afterthought reads your personal Plaud list and downloads new compatible recordings from all devices. This permission is separate from Memo chat.")
            .font(Typeface.callout)
        }
      } header: { Text("Plaud Cloud") }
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
      } header: { Text("Audio inbox") } footer: {
        Text("For a local-only copy, create a folder under Files → On My iPhone, then choose it here. Memo imports audio while Afterthought is open and checks again when you return. Or import one file directly. Originals stay in Files.")
      }

      Section("Optional folder setup") {
        step(1, "Stop recording. Open Plaud on your nearby iPhone and wait for the recording to appear after transfer.")
        step(2, "Open the recording menu → Export as → Audio. Choose MP3 or WAV, then Save to Files and select your inbox folder.")
        step(3, "Return here and tap Check now, or use Import an audio file. Memo transcribes on this iPhone; review requests before approving.")
        Link("Plaud’s audio export instructions", destination: URL(string: "https://support.plaud.ai/hc/en-us/articles/63429911054617-Export-transcripts-notes-and-audio-for-v4-0-x-or-later")!)
          .font(Typeface.callout)
      }
      Section {
        DisclosureGroup("Can I skip the export?") {
          Text("Afterthought can’t pair directly with the original NotePin. Charging sync on supported firmware uploads to Plaud over configured Wi-Fi. It doesn’t put files in this inbox.")
          Text("Enable Plaud Cloud above for automatic imports. Afterthought checks when opened and needs supported NotePin audio. The import itself does not send links to Memo.")
        }
        DisclosureGroup("Storage and privacy") {
          Text("The NotePin transfers recordings to the Plaud app. Plaud cloud sync is a separate setting. Cloud imports use Plaud MCP. Folder imports use Files. For local storage, save under On My iPhone; iCloud Drive and other providers may upload another copy. Deleting here won’t delete those copies. Turning off Plaud Private Cloud Sync can delete cloud recordings.")
          Text("Plaud’s automatic transcription and summary settings can use its transcription minutes. To avoid that processing, review Plaud’s current generation rules before transferring; a generated transcript is not required to export audio.")
          Link("Plaud’s automatic generation settings", destination: URL(string: "https://support.plaud.ai/hc/en-us/articles/63429935495065-Automatic-transcription-and-summaries-settings-for-v4-3-0-or-later")!)
            .font(Typeface.callout)
        }
      }
      Section {
        TextField("Request phrase", text: $alias).autocorrectionDisabled()
      } header: { Text("Request phrase") } footer: {
        Text("Say “\(alias), remind me to call Sam.” Memo looks for the phrase after transcription. It doesn’t listen live.")
      }
    }
    .formStyle()
    .navigationTitle("NotePin imports")
    .navigationBarTitleDisplayMode(.inline)
    .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
      if case .success(let url) = result { store.setFolder(url) }
    }
    .fileImporter(isPresented: $importingAudio, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result else { return }
      Task {
        for url in urls {
          let scoped = url.startAccessingSecurityScopedResource()
          await store.ingest(url, origin: "Plaud export", batched: true)
          if scoped { url.stopAccessingSecurityScopedResource() }
        }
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
        Text("All three run on this iPhone without paid transcription credits. Downloads contain model files only. Your choice applies to new transcripts.")
      }

      Section {
        LabeledContent("Apple Speech model", value: appleStatus ?? "Checking…")
        if engine != .apple {
          Link("Parakeet model and license", destination: engine == .parakeetEnglish
            ? URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml")!
            : URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml")!)
        }
      } footer: {
        Text("Parakeet English is the accuracy choice based on our short English test. Long-recording speed and battery use vary by device. If Parakeet fails during a recording, Afterthought resumes that portion with Apple Speech.")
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
