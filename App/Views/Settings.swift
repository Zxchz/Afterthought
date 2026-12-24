import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
  @Environment(Store.self) private var store
  @AppStorage("name") private var name = ""
  @AppStorage("appearance") private var appearance = Appearance.system.rawValue
  @AppStorage("lock") private var lock = false
  @AppStorage(AudioKeeping.key) private var keepDays = AudioKeeping.days(.standard)
  @AppStorage("voices.enabled") private var voices = false
  @AppStorage(RecordingSpeech.preferenceKey) private var speechEngine = RecordingSpeech.apple
  @State private var confirmErase = false
  @State private var confirmReprocess = false
  @State private var exportURL: URL?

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
          SettingRow("Transcription", symbol: "text.word.spacing", value: (store.speech.installed.contains(speechEngine) ? speechEngine : .apple).title)
        }
        NavigationLink(value: Route.voices) {
          SettingRow("Speaker recognition", symbol: "person.wave.2", value: voices ? "On" : "Off")
        }
      }

      Section {
        NavigationLink(value: Route.intelligence) {
          SettingRow("AI model", symbol: "sparkle", value: store.provider.kind.name)
        }
        NavigationLink(value: Route.apps) {
          SettingRow("Apps", symbol: "square.grid.2x2", value: store.linked.isEmpty ? "Add" : "\(store.linked.count) connected",
                     warning: store.linked.contains { store.health($0).needsOwner })
        }
      } header: {
        Text("AI and apps")
      } footer: {
        Text("Nothing is added anywhere until you approve it.")
      }

      Section {
        NavigationLink { BackupView() } label: {
          SettingRow("Backups", symbol: "externaldrive", value: store.backupLabel, warning: store.backup.failure != nil)
        }
        Toggle(isOn: $lock) {
          Label("Require Face ID", systemImage: "faceid").labelStyle(SettingLabel())
        }
        Picker(selection: $keepDays) {
          Text("Until transcribed").tag(0)
          Text("7 days").tag(7)
          Text("30 days").tag(30)
          Text("Always").tag(AudioKeeping.always)
        } label: {
          Label("Keep Plaud audio", systemImage: "waveform").labelStyle(SettingLabel())
        }
      } header: {
        Text("Privacy and data")
      } footer: {
        Text(keepFooter)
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
          if let run = store.reprocessRun {
            HStack {
              Text(store.reprocessing == nil ? "Paused · \(run.done) of \(run.total)" : store.importLine ?? "Transcribing again").monospacedDigit()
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
    .navigationTitle("Settings")
    .onDisappear { store.scheduleBackup() }
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: Binding(get: { exportURL.map(Shared.init) }, set: { exportURL = $0?.url })) { s in
      ShareSheet(url: s.url)
    }
    .confirmationDialog("Reprocess all recordings?", isPresented: $confirmReprocess, titleVisibility: .visible) {
      Button("Reprocess") { store.startReprocessAll() }
    } message: {
      Text(reprocessMessage)
    }
    .confirmationDialog("Erase everything?", isPresented: $confirmErase, titleVisibility: .visible) {
      Button("Erase everything", role: .destructive) { store.eraseEverything() }
    } message: {
      Text("Deletes all your data and keys from this iPhone. This can’t be undone, and backups and other apps keep their copies.")
    }
  }

  private var keepFooter: String {
    let more = " About 14 MB for each hour. Plaud keeps the original, and audio you record here always stays."
    switch keepDays {
    case 0: return "Audio from Plaud is removed once it’s transcribed." + more
    case AudioKeeping.always: return "Audio from Plaud stays on this iPhone." + more
    default: return "Audio from Plaud is removed when the recording is \(keepDays) days old." + more
    }
  }

  private var reprocessMessage: String {
    let speech = store.speech.installed.contains(speechEngine) ? speechEngine : .apple
    let missing = store.recordings.filter { $0.state == .ready && $0.evidence == nil && AudioReturn.isFromPlaud($0) }
    var text = "Transcribes every recording again with \(speech.title)."
    if !missing.isEmpty {
      let bytes = Int64(missing.compactMap(\.duration).reduce(0, +) * AudioKeeping.bytesPerSecond)
      text += " Audio for \(missing.count) of them comes from Plaud again, about \(bytes.formatted(.byteCount(style: .file)))."
    }
    return text + " Names, titles, requests and memories stay. It can take a while, and continues where it stopped."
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
        Text("On this iPhone, answers are the moments it heard, and nothing leaves. A cloud model writes answers, titles and insights, and can use your apps.")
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
          Toggle("Answer from my recordings", isOn: $config.shareContext)
          Toggle("Read new recordings", isOn: $config.processRecordings)
        } header: {
          Text("What leaves this iPhone")
        } footer: {
          Text(config.kind == .privateCloud
            ? "Requests go to Apple Private Cloud Compute."
            : "\(config.kind.name) gets transcript text, never audio: the parts that fit your question, and new recordings for titles, summaries and insights. Turn either off to stop it.")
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
        config.shareContext = !Guards.routedOff(config.model)
        config.processRecordings = config.shareContext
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
      // Choosing a service is the owner's yes to it reading transcripts, and this page says so
      // before they save. Both can be turned off below.
      c.shareContext = true
      c.processRecordings = k.leavesDevice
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
    let changed = store.provider != config
    if changed { store.cancelReply() }
    UserDefaults.standard.set(summariesOff, forKey: "summaries.off")
    store.scheduleBackup()
    ProviderConfig.current = config
    store.provider = config
    if changed { store.readAgain() }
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
      if let run = store.reprocessRun {
        Section("Transcribing again") {
          Text(store.reprocessing == nil ? "Paused · \(run.done) of \(run.total)" : store.importLine ?? "Transcribing again")
            .font(Typeface.callout).monospacedDigit()
          Button("Stop", role: .destructive) { store.stopReprocessing() }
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
  @State private var deleting: RecordingSpeech?
  @State private var appleStatus: String?
  private var models: SpeechModels { store.speech }
  /// What new recordings really use: the choice, unless its model isn't here.
  private var current: RecordingSpeech { models.installed.contains(engine) ? engine : .apple }

  var body: some View {
    Form {
      Section {
        ForEach(RecordingSpeech.allCases) { row($0) }
        if let error = models.error { Text(error).font(Typeface.callout) }
      } header: {
        Text("Speech recognizer")
      } footer: {
        Text("All of them run on this iPhone, in English. Your choice applies to new transcripts.")
      }

      Section {
        Text("Transcribing continues when you switch to another app, for as long as iOS allows. Locking the iPhone pauses it, and it picks up where it stopped when you’re back in Afterthought.")
          .font(Typeface.callout)
      } header: {
        Text("In the background")
      }

      Section {
        LabeledContent("Apple Speech model", value: appleStatus ?? "Checking…")
        ForEach(RecordingSpeech.allCases.filter { models.installed.contains($0) && $0.source != nil }) { model in
          Link("\(model.title) model and license", destination: model.source!)
        }
      } footer: {
        Text("If a downloaded model fails on a recording, Apple Speech finishes it. Nano is Cohere Transcribe 2 Nano.")
      }
    }
    .formStyle()
    .navigationTitle("Transcription")
    .navigationBarTitleDisplayMode(.inline)
    .task { appleStatus = await Audio.modelStatus() }
    .task { await models.refresh() }
  }

  private func row(_ model: RecordingSpeech) -> some View {
    let ready = models.installed.contains(model)
    return VStack(alignment: .leading, spacing: Space.s) {
      if ready {
        Button { engine = model } label: { name(model, chosen: current == model) }
          .buttonStyle(.plain)
          .accessibilityAddTraits(current == model ? .isSelected : [])
      } else {
        name(model, chosen: false).accessibilityElement(children: .combine)
      }

      if models.downloading == model {
        HStack(spacing: Space.s) {
          // Parakeet's download reports no overall progress.
          if models.progress > 0 { ProgressView(value: models.progress) } else { ProgressView(); Spacer(minLength: 0) }
          Button("Cancel") { models.cancel() }.buttonStyle(.chip).fixedSize()
        }
        Text("Keep Afterthought open while it downloads.").font(Typeface.caption).foregroundStyle(Palette.secondary)
      } else if model != .apple {
        // Side by side, or stacked when the text is large.
        ViewThatFits(in: .horizontal) {
          HStack(spacing: Space.s) { status(model, ready: ready); Spacer(minLength: 0); actions(model, ready: ready) }
          VStack(alignment: .leading, spacing: Space.s) { status(model, ready: ready); actions(model, ready: ready) }
        }
      }
    }
    .padding(.vertical, 2)
  }

  private func status(_ model: RecordingSpeech, ready: Bool) -> some View {
    Text(size(model, ready: ready)).font(Typeface.caption).foregroundStyle(Palette.secondary)
  }

  @ViewBuilder private func actions(_ model: RecordingSpeech, ready: Bool) -> some View {
    if ready || partial(model) != nil {
      Button("Delete", role: .destructive) { deleting = model }
        .buttonStyle(.chip)
        .fixedSize()
        .disabled(store.hearing == model)
        .accessibilityLabel("Delete \(model.title)")
        .accessibilityHint(store.hearing == model ? "In use. Available when this transcription finishes." : "")
        .confirmationDialog(
          "Delete \(model.title)?",
          isPresented: Binding(get: { deleting == model }, set: { if !$0 { deleting = nil } }),
          titleVisibility: .visible
        ) {
          Button("Delete \(model.title)", role: .destructive) {
            Task { await models.delete(model, idle: store.hearing == nil) }
          }
        } message: {
          Text(deleteMessage(model))
        }
    }
    if !ready {
      Button("Download") { models.download(model) }
        .buttonStyle(.chip)
        .fixedSize()
        .disabled(models.downloading != nil || !store.canProcess)
        .accessibilityLabel("Download \(model.title)")
    }
  }

  private func name(_ model: RecordingSpeech, chosen: Bool) -> some View {
    HStack(spacing: Space.s) {
      VStack(alignment: .leading, spacing: 4) {
        Text(model.title)
        Text(model.purpose).font(Typeface.caption).foregroundStyle(Palette.secondary)
      }
      Spacer(minLength: 0)
      if chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
    }
    .contentShape(.rect)
  }

  /// Left over from a download that failed. Downloading again continues from here.
  private func partial(_ model: RecordingSpeech) -> Int64? {
    guard !models.installed.contains(model), let bytes = models.sizes[model], bytes > 1_000_000 else { return nil }
    return bytes
  }

  private func size(_ model: RecordingSpeech, ready: Bool) -> String {
    if let partial = partial(model) { return "Partly downloaded · " + partial.formatted(.byteCount(style: .file)) }
    guard ready else { return "About \(model.downloadBytes.formatted(.byteCount(style: .file)))" }
    if store.hearing == model { return "Transcribing now" }
    let bytes = models.sizes[model] ?? model.downloadBytes
    return "On this iPhone · " + bytes.formatted(.byteCount(style: .file))
  }

  private func deleteMessage(_ model: RecordingSpeech) -> String {
    let bytes = (models.sizes[model] ?? model.downloadBytes).formatted(.byteCount(style: .file))
    var text = "This frees at least \(bytes). Your transcripts stay, and you can download it again."
    if current == model { text += " New recordings will use \(models.successor(of: model).title)." }
    return text
  }
}
