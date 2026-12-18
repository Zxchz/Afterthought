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
  case library, memory, apps, activity, settings, rules, voices, recorder, intelligence, people
  case passage(String, Double)
  case topic(String), person(String), chatSource(String)
  case recording(String), note(String), fact(String), connection(String), rule(String), action(String)
}

/// Memo is the home. A drawer reaches everything else; destinations push onto one stack.
struct Root: View {
  @Environment(Store.self) private var store
  @State private var path = [Route]()
  @State private var drawer = false
  @State private var conversation: String?
  @State private var drag: CGFloat = 0
  /// Resets by itself when the system cancels a swipe, so a half-open drawer can't stay stuck
  /// with touches disabled underneath it.
  @GestureState private var dragging = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    GeometryReader { geo in
      // Accessibility text sizes need nearly the whole width for labels to stay readable.
      let width = typeSize.isAccessibilitySize ? geo.size.width * 0.92 : min(geo.size.width * 0.82, 340)
      let open = drawer ? width : 0
      let offset = max(0, min(width, open + drag))
      ZStack(alignment: .leading) {
        Drawer(
          conversation: $conversation,
          go: { route in show { path = [route] } },
          select: { id in
            show {
              path = []
              conversation = id
            }
          }
        )
        .frame(width: width)
        .offset(x: reduce ? 0 : (offset - width) * 0.25)
        .opacity(offset / width)
        // Collapsed into one hidden element while closed. Hiding alone left the drawer's title and
        // Settings button readable off screen on iOS 27.
        .accessibilityElement(children: drawer ? .contain : .ignore)
        .accessibilityHidden(!drawer)
        .allowsHitTesting(offset > 0)

        NavigationStack(path: $path) {
          MemoView(conversation: $conversation, openDrawer: { withAnimation(reduce ? nil : Motion.panel) { drawer = true } })
            .navigationDestination(for: Route.self) { destination($0) }
        }
        // Rounded only while the drawer shows. A closed stack is not clipped at all, so enlarged
        // toolbar buttons keep their full pressed outline.
        .clipShape(DrawerMask(open: offset > 0))
        .offset(x: offset)
        // UIKit-backed navigation keeps its touch area in place when offset, so it must not take
        // touches while the drawer is showing.
        .allowsHitTesting(offset == 0)
        .accessibilityHidden(drawer)

        if offset > 0 {
          Color.black.opacity(0.35 * offset / width)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .ignoresSafeArea()
            .offset(x: offset)
            .onTapGesture { close() }
            .accessibilityLabel("Close menu")
            .accessibilityAddTraits(.isButton)
        }
      }
      .gesture(
        DragGesture(minimumDistance: 16)
          .updating($dragging) { v, active, _ in
            if tracks(v) { active = true }
          }
          .onChanged { v in
            guard tracks(v) else { return }
            drag = v.translation.width
          }
          .onEnded { v in
            guard drag != 0 else { return }
            let projected = (drawer ? width : 0) + v.predictedEndTranslation.width
            withAnimation(reduce ? nil : Motion.panel) {
              drawer = projected > width / 2
              drag = 0
            }
          }
      )
      // A cancelled gesture never calls onEnded. Settle to whichever side is showing.
      .onChange(of: dragging) { _, active in
        guard !active, drag != 0 else { return }
        withAnimation(reduce ? nil : Motion.panel) {
          drawer = (drawer ? width : 0) + drag > width / 2
          drag = 0
        }
      }
      .safeAreaInset(edge: .top, spacing: 0) {
        if store.recording && !path.isEmpty { LiveBanner() }
      }
      .onChange(of: store.requestedChat) { _, id in
        guard let id else { return }
        store.requestedChat = nil
        show {
          path = []
          conversation = id
        }
      }
    }
    .canvas()
  }

  private func tracks(_ v: DragGesture.Value) -> Bool {
    guard path.isEmpty, abs(v.translation.width) > abs(v.translation.height) else { return false }
    return drawer || v.startLocation.x <= 40
  }

  /// Puts the destination in place without its own push animation, then closes the drawer over
  /// it. One movement, and the screen that ends up visible is the one that takes the next tap.
  private func show(_ change: () -> Void) {
    var instant = Transaction()
    instant.disablesAnimations = true
    withTransaction(instant, change)
    close()
  }

  private func close() {
    withAnimation(reduce ? nil : Motion.panel) {
      drawer = false
      drag = 0
    }
  }

  @ViewBuilder private func destination(_ r: Route) -> some View {
    switch r {
    case .library: LibraryView()
    case .recorder: RecorderView()
    case .intelligence: IntelligenceView()
    case .passage(let id, let offset): RecordingView(id: id, focusOffset: offset)
    case .memory: MemoryView()
    case .apps: AppsView()
    case .activity: ActivityView()
    case .settings: SettingsView()
    case .rules: RulesView()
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
    case .people: PeopleView()
    case .person(let name): PersonView(name: name)
    case .note(let id): NoteView(id: id)
    case .fact(let id): FactView(id: id)
    case .connection(let id): ConnectionView(id: id)
    case .rule(let id): RuleView(id: id)
    case .action(let id): ActionView(id: id)
    }
  }
}

/// Rounds the navigation stack while the drawer is visible and leaves it unclipped otherwise.
/// One shape type for both states keeps the stack's identity, so nothing is rebuilt mid-gesture.
private nonisolated struct DrawerMask: Shape {
  var open: Bool
  func path(in rect: CGRect) -> Path {
    open
      ? Path(roundedRect: rect, cornerRadius: 28, style: .continuous)
      : Path(rect.insetBy(dx: -2000, dy: -2000))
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
