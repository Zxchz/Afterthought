import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

@main struct AfterthoughtApp: App {
  @State private var store = Store()
  @Environment(\.scenePhase) private var phase
  @AppStorage("lock") private var lock = false
  @AppStorage("appearance") private var appearance = Appearance.system.rawValue
  @State private var unlocked = false
  @State private var authentication: LAContext?
  @State private var attemptedUnlock = false
  private var needsUnlock: Bool { lock && !unlocked }
  @AppStorage("onboarded") private var onboarded = false
  /// Decided once the library has loaded, so files imported during setup can't dismiss it.
  @State private var intro = false

  init() {
    RecordingSpeech.configureRegistry()
    RecordingSpeech.retireMultilingual()
    BackgroundImport.register()
  }

  var body: some Scene {
    WindowGroup {
      ZStack {
        Root()
          .disabled(store.restoring || needsUnlock)
          .accessibilityHidden(intro || needsUnlock)
        if intro {
          Intro {
            onboarded = true
            intro = false
          }
          .zIndex(1)
        }
      }
      .background {
        PrivacyWindow(covered: phase != .active || needsUnlock, cover: AnyView(
          VStack(spacing: Space.l) {
            MemoMark(size: 14)
            if phase == .active && needsUnlock && attemptedUnlock && authentication == nil {
              Button("Try Face ID again", action: authenticate).buttonStyle(.chip)
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .canvas()
          .preferredColorScheme((Appearance(rawValue: appearance) ?? .system).scheme)
        ))
      }
      .environment(store)
      .tint(Palette.ink)
      // Switches need a color of their own: an ink track reads as "off" in dark mode.
      .toggleStyle(SwitchToggleStyle(tint: Palette.ember))
      .preferredColorScheme((Appearance(rawValue: appearance) ?? .system).scheme)
      .task { activate() }
      .task(id: phase == .active && store.canProcess && store.plaudID != nil && (!lock || unlocked)) {
        guard phase == .active, store.canProcess, store.plaudID != nil, !lock || unlocked else { return }
        while !Task.isCancelled {
          do { try await Task.sleep(for: .seconds(300)) } catch { return }
          await store.syncPlaud()
        }
      }
      .onChange(of: store.launched) { _, launched in
        guard launched, !onboarded else { return }
        // Someone with a library already knows the app.
        if store.rows.isEmpty && store.memories.isEmpty && store.conversations.isEmpty { intro = true } else { onboarded = true }
      }
      .onChange(of: onboarded) { _, done in
        // Settings › Replay introduction, or erasing everything.
        if !done && store.launched { intro = true }
      }
      .onChange(of: lock) { _, enabled in
        // The owner is already in the app when enabling the setting.
        if enabled { unlocked = true }
        else { resetAuthentication() }
      }
      .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
        store.stopBackupWork()
        store.canProcess = false
        store.pauseForSystem()
        store.stopWatching()
        store.cancelReply()
        resetAuthentication()
      }
      .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
        activate()
      }
      .onOpenURL { url in
        guard url.isFileURL else { return }
        if let type = UTType(filenameExtension: url.pathExtension),
           MemoryImportView.types.contains(where: { type.conforms(to: $0) }), !type.conforms(to: .audio) {
          store.memoryImportFile = url
          return
        }
        store.pendingURLs.append(url)
        if !lock || unlocked { Task { await store.processShared() } }
      }
      .onChange(of: phase) { _, p in
        if p == .background {
          store.stopBackupWork()
          store.stopWatching()
          // The app lock covers the screen. Transcription keeps its checkpoint and continues
          // while the phone stays unlocked. Locking the phone removes protected data and stops it.
          resetAuthentication()
        }
        if p == .active { activate() }
      }
      .sheet(isPresented: Binding(get: { store.memoryImportFile != nil && (!lock || unlocked) }, set: { if !$0 { store.memoryImportFile = nil } })) {
        MemoryImportView(file: store.memoryImportFile)
      }
      .alert(
        "Couldn’t finish that",
        isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
      ) {
        Button("OK") {}
      } message: {
        Text(store.error ?? "")
      }
    }
  }

  private func activate() {
    guard phase == .active, UIApplication.shared.isProtectedDataAvailable else { return }
    if needsUnlock {
      if !attemptedUnlock { authenticate() }
    } else {
      store.start()
    }
  }

  private func authenticate() {
    guard phase == .active, needsUnlock, authentication == nil else { return }
    attemptedUnlock = true
    let context = LAContext()
    authentication = context
    Task {
      let ok = (try? await context.evaluatePolicy(
        .deviceOwnerAuthentication, localizedReason: "Open your private library")) == true
      // A background transition or protected-data loss invalidates this attempt.
      guard authentication === context else { return }
      authentication = nil
      guard ok else { return }
      unlocked = true
      if phase == .active { store.start() }
    }
  }

  private func resetAuthentication() {
    attemptedUnlock = false
    authentication?.invalidate()
    authentication = nil
    unlocked = false
  }
}

/// A separate, non-key window covers presented sheets and the navigation stack without
/// dismissing either. System authentication and password-manager UI can still take focus.
@MainActor private struct PrivacyWindow: UIViewRepresentable {
  typealias Context = UIViewRepresentableContext<PrivacyWindow>
  var covered: Bool
  var cover: AnyView

  func makeUIView(context: Context) -> Anchor { Anchor() }

  func updateUIView(_ anchor: Anchor, context: Context) {
    anchor.cover = covered ? cover : nil
    anchor.updateCover()
  }

  static func dismantleUIView(_ anchor: Anchor, coordinator: ()) {
    anchor.cover = nil
    anchor.updateCover()
  }

  final class Anchor: UIView {
    var cover: AnyView?
    private var shield: UIWindow?
    private weak var underlying: UIWindow?
    private var previousAccessibilityHidden = false

    override func didMoveToWindow() {
      super.didMoveToWindow()
      updateCover()
    }

    func updateCover() {
      guard let cover, let window, let scene = window.windowScene else {
        shield?.isHidden = true
        shield = nil
        underlying?.accessibilityElementsHidden = previousAccessibilityHidden
        underlying = nil
        return
      }
      if let controller = shield?.rootViewController as? UIHostingController<AnyView> {
        controller.rootView = cover
        return
      }
      let controller = UIHostingController(rootView: cover)
      controller.view.accessibilityViewIsModal = true
      let overlay = UIWindow(windowScene: scene)
      overlay.windowLevel = .normal + 1
      overlay.rootViewController = controller
      underlying = window
      previousAccessibilityHidden = window.accessibilityElementsHidden
      window.accessibilityElementsHidden = true
      shield = overlay
      overlay.isHidden = false
    }
  }
}

enum Route: Hashable {
  case memory, apps, activity, settings, voices, recorder, intelligence, people, chats
  case chat(String)
  case passage(String, Double)
  /// The same place as `passage`, opened from a card that quotes it: the card grows into the page.
  case moment(String, Double)
  case topic(String), person(String), chatSource(String)
  case recording(String), note(String), fact(String), connection(String), action(String)
}

extension EnvironmentValues {
  /// Where cards that open into a page register themselves.
  @Entry var cards: Namespace.ID?
}

private struct ZoomSource: ViewModifier {
  @Environment(\.cards) private var cards
  let route: Route
  func body(content: Content) -> some View {
    if case .moment = route, let cards {
      content.matchedTransitionSource(id: route, in: cards) { $0.clipShape(.rect(cornerRadius: Radius.block, style: .continuous)) }
    } else {
      content
    }
  }
}

extension View {
  /// Marks the card a `.moment` opens from, and returns to.
  func zoomSource(_ route: Route) -> some View { modifier(ZoomSource(route: route)) }
}

/// The four places in the app. Each keeps its own path, so switching away and back loses nothing.
enum Place: String, CaseIterable {
  case home, people, suggestions, saved
}

struct Root: View {
  @Environment(Store.self) private var store
  @State private var place = Place.home
  @State private var paths = [Place: [Route]]()

  var body: some View {
    TabView(selection: $place) {
      Tab("Home", systemImage: "waveform", value: Place.home) {
        Stack(path: path(.home)) { HomeView(open: $0) }
      }
      Tab("People", systemImage: "person.2", value: Place.people) {
        Stack(path: path(.people)) { PeopleView(open: $0) }
      }
      Tab("Suggestions", systemImage: "lightbulb", value: Place.suggestions) {
        Stack(path: path(.suggestions), live: true) { SuggestionsView(open: $0) }
      }
      Tab("Saved", systemImage: "bookmark", value: Place.saved) {
        Stack(path: path(.saved), live: true) { SavedView(open: $0) }
      }
    }
    .tint(Palette.ember)
    .task(id: store.revision) { await store.refreshFinds() }
    .onChange(of: paths) { _, now in
      // A draft the owner opened and left is not something to come back to.
      let drafting = now.values.joined().contains { if case .action = $0 { true } else { false } }
      if !drafting { store.dropDrafts() }
    }
    .onChange(of: store.launched, initial: true) { _, launched in if launched { store.dropDrafts() } }
  }

  private func path(_ p: Place) -> Binding<[Route]> {
    Binding(get: { paths[p] ?? [] }, set: { paths[p] = $0 })
  }
}

/// One tab's screens.
private struct Stack<Content: View>: View {
  @Environment(Store.self) private var store
  @Binding var path: [Route]
  /// Whether the first screen needs the recording banner. Home and People show it with their field.
  var live = false
  @ViewBuilder var content: (@escaping (Route) -> Void) -> Content
  @Namespace private var cards

  var body: some View {
    NavigationStack(path: $path) {
      content { path.append($0) }
        .navigationDestination(for: Route.self) { destination($0) }
    }
    .environment(\.cards, cards)
    .tint(Palette.ink)
    .safeAreaInset(edge: .top, spacing: 0) {
      if store.recording && (live || !path.isEmpty) { LiveBanner() }
    }
    .canvas()
  }

  @ViewBuilder private func destination(_ r: Route) -> some View {
    switch r {
    case .chat(let id): AnswerView(id: id)
    case .chats: ChatsView()
    case .recorder: RecorderView()
    case .intelligence: IntelligenceView()
    case .passage(let id, let offset): RecordingView(id: id, focusOffset: offset)
    case .moment(let id, let offset): RecordingView(id: id, focusOffset: offset).navigationTransition(.zoom(sourceID: r, in: cards))
    case .memory: MemoryView()
    case .apps: AppsView()
    case .activity: ActivityView()
    case .settings: SettingsView()
    case .voices: VoicesView()
    case .recording(let id): RecordingView(id: id)
    case .chatSource(let id):
      ScrollView {
        if let message = store.messages.first(where: { $0.id == id && $0.role == .user }) {
          Text(message.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
        } else {
          Text("This message is no longer available.").padding()
        }
      }
      .navigationTitle("Earlier message")
      .navigationBarTitleDisplayMode(.inline)
    case .topic(let id): RecordingView(id: store.topics.first { $0.id == id }?.recording ?? "", topic: id)
    case .people: PeopleView { path.append($0) }
    case .person(let name): PersonView(name: name) { path.append($0) }
    case .note(let id): NoteView(id: id)
    case .fact(let id): FactView(id: id)
    case .connection(let id): ConnectionView(id: id)
    case .action(let id): ActionView(id: id)
    }
  }
}

/// Shown above pushed screens while a recording is running, so capture is never invisible.
struct LiveBanner: View {
  @Environment(Store.self) private var store
  var body: some View {
    HStack(spacing: Space.s) {
      MemoMark(size: 8, active: true)
      Text("Recording").font(Typeface.label)
      if let s = store.recordStart {
        Text(s, style: .timer).font(Typeface.mono).foregroundStyle(Palette.secondary)
      }
      Spacer()
      Button("Stop") { Task { await store.record() } }.font(Typeface.label).buttonStyle(.press)
    }
    .padding(.horizontal, Space.page)
    .padding(.vertical, 10)
    .background(Palette.raised)
    .overlay(alignment: .bottom) { Hairline() }
    .accessibilityElement(children: .combine)
  }
}
