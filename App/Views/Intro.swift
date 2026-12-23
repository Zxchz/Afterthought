import SwiftUI
import UniformTypeIdentifiers

// The first-run introduction.
//
// Research it follows: tutorials people page through don't improve later success (NN/g), so
// this shows the core loop by letting you do it once, then asks only for setup that changes how
// the app works. Each screen holds one decision with a sensible default, and everything except
// the welcome can be skipped (Apple HIG: fast, fun, optional). The microphone is requested only
// on the voice step, after saying why. The last screen reports what is really ready instead of
// assuming it.
//
// Motion is louder here than anywhere else in the app because it is seen once. The blue dot is
// the character throughout: it lands as the period of the wordmark, carries
// a file to your folder, reacts to your voice and finally opens onto the home screen. Reduce
// Motion replaces all of it with plain fades.

enum IntroStep: Int, CaseIterable {
  case welcome, name, notepin, voice, ready
}

struct Intro: View {
  let finish: () -> Void
  @Environment(Store.self) private var store
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var step = IntroStep.welcome
  @State private var forward = true
  @State private var reveal: CGFloat = 0
  @State private var leaving = false
  @State private var restoring = false
  @State private var stepped = 0

  var body: some View {
    GeometryReader { geo in
      let origin = CGPoint(x: geo.size.width / 2, y: geo.size.height - 60)
      ZStack {
        Palette.canvas.ignoresSafeArea()
        VStack(spacing: 0) {
          if step != .welcome {
            header.transition(.opacity)
          }
          ZStack {
            page
              .id(step)
              .transition(reduce ? AnyTransition.opacity : AnyTransition(StepSlide(direction: forward ? 1 : -1)))
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .scaleEffect(leaving && !reduce ? 1.05 : 1)
        .blur(radius: leaving && !reduce ? 6 : 0)
      }
      .hole(diameter: reveal, at: origin)
      .opacity(leaving && reduce ? 0 : 1)
      .sensoryFeedback(.selection, trigger: stepped)
      .sheet(isPresented: $restoring) {
        NavigationStack {
          BackupView()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { restoring = false } } }
        }
      }
      .onChange(of: store.restoring) { was, now in
        // A restored library doesn't need setting up.
        if was && !now && !store.rows.isEmpty {
          restoring = false
          leave(geo.size)
        }
      }
      .environment(\.introLeave, { leave(geo.size) })
    }
  }

  // MARK: Chrome

  private var header: some View {
    ZStack {
      Progress(current: step.rawValue)
      HStack {
        Button { go(to: IntroStep(rawValue: step.rawValue - 1) ?? .welcome) } label: {
          Image(systemName: "chevron.left").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .foregroundStyle(Palette.ink)
        .accessibilityLabel("Back")
        Spacer()
        Button("Skip setup") { go(to: .ready) }
          .font(Typeface.callout.weight(.medium))
          .foregroundStyle(Palette.secondary)
          .frame(minWidth: 44, minHeight: 44)
          .buttonStyle(.press)
          .opacity(step == .ready ? 0 : 1)
          .disabled(step == .ready)
          .accessibilityHint("Goes to the summary. Everything can be set up later in Settings.")
      }
    }
    .padding(.horizontal, Space.s)
    // Navigation chrome stays legible without crowding the page; long-press
    // shows the large content viewer at accessibility sizes.
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .accessibilityShowsLargeContentViewer()
  }

  @ViewBuilder private var page: some View {
    switch step {
    case .welcome: WelcomePage(start: { go(to: .name) }, restore: { restoring = true })
    case .name: NamePage(next: { go(to: .notepin) })
    case .notepin: NotePinPage(next: { go(to: .voice) })
    case .voice: VoicePage(next: { go(to: .ready) })
    case .ready: ReadyPage()
    }
  }

  private func go(to target: IntroStep) {
    guard target != step else { return }
    // Direction must render before the page changes, so the leaving page exits the right way.
    forward = target.rawValue > step.rawValue
    Task { @MainActor in
      await Task.yield()
      withAnimation(reduce ? .easeOut(duration: 0.2) : .spring(duration: 0.55, bounce: 0)) { step = target }
      stepped += 1
    }
  }

  private func leave(_ size: CGSize) {
    guard !leaving else { return }
    if reduce {
      withAnimation(.easeOut(duration: 0.3)) { leaving = true }
    } else {
      withAnimation(.easeInOut(duration: 0.8)) {
        leaving = true
        reveal = hypot(size.width, size.height) * 2.2
      }
    }
    Task {
      try? await Task.sleep(for: .seconds(reduce ? 0.3 : 0.8))
      finish()
    }
  }
}

private struct LeaveKey: EnvironmentKey {
  static let defaultValue: @MainActor () -> Void = {}
}
extension EnvironmentValues {
  var introLeave: @MainActor () -> Void {
    get { self[LeaveKey.self] }
    set { self[LeaveKey.self] = newValue }
  }
}

/// Where you are in the setup: the current step stretches into a bar.
private struct Progress: View {
  let current: Int
  @Environment(\.accessibilityReduceMotion) private var reduce
  var body: some View {
    HStack(spacing: 6) {
      ForEach(1..<IntroStep.allCases.count, id: \.self) { i in
        Capsule()
          .fill(i == current ? Palette.ember : i < current ? Palette.ink.opacity(0.55) : Palette.ink.opacity(0.18))
          .frame(width: i == current ? 22 : 6, height: 6)
      }
    }
    // Reduce Motion: the steps cross-fade instead of stretching.
    .animation(reduce ? Motion.fade : .spring(duration: 0.45, bounce: 0), value: current)
    .accessibilityElement()
    .accessibilityLabel("Step \(current) of \(IntroStep.allCases.count - 1)")
  }
}

// MARK: Page scaffold

/// One step: an illustration, a short title and sentence, optional detail, and actions in reach
/// of the thumb. Chunks arrive 100 ms apart.
private struct Page<Hero: View, Detail: View, Actions: View>: View {
  let title: String
  let message: String
  @ViewBuilder var hero: Hero
  @ViewBuilder var detail: Detail
  @ViewBuilder var actions: Actions
  @State private var shown = false
  /// Room for a primary and a secondary button, so the primary sits at the
  /// same height on every page whether or not a secondary exists.
  @ScaledMetric(relativeTo: .body) private var actionRoom: CGFloat = 104
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Space.l) {
        hero
          .frame(maxWidth: .infinity)
          .padding(.vertical, Space.m)
          .entrance(shown)
        VStack(alignment: .leading, spacing: Space.xs) {
          Text(title)
            .font(Typeface.greeting)
            .foregroundStyle(Palette.ink)
            .accessibilityAddTraits(.isHeader)
          Text(message)
            .font(Typeface.callout)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .entrance(shown, delay: 0.1)
        detail.entrance(shown, delay: 0.2)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, Space.page)
      .padding(.top, Space.xs)
      .padding(.bottom, Space.l)
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: Space.xs) { actions }
        .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? nil : actionRoom, alignment: .top)
        .padding(.horizontal, Space.page)
        .padding(.top, Space.s)
        .padding(.bottom, Space.xs)
        .background(Palette.canvas)
        .entrance(shown, delay: 0.3)
    }
    .onAppear { shown = true }
  }
}

/// The quiet way out of a step.
private struct Later: View {
  let title: String
  let action: () -> Void
  init(_ title: String, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }
  var body: some View {
    Button(title, action: action)
      .font(Typeface.callout.weight(.medium))
      .foregroundStyle(Palette.secondary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, minHeight: 44)
      .contentShape(Rectangle())
      .buttonStyle(.press)
      .accessibilityHidden(title.trimmingCharacters(in: .whitespaces).isEmpty)
  }
}

// MARK: 1 · Welcome

private struct WelcomePage: View {
  let start: () -> Void
  let restore: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var visible = false
  @State private var drop = 0
  @State private var landed = 0
  @State private var word = 0.0
  @State private var rest = false

  private struct Fall {
    var y: CGFloat = 0
    var sx: CGFloat = 1
    var sy: CGFloat = 1
  }

  var body: some View {
    VStack(spacing: 0) {
      Spacer()
      HStack(alignment: .lastTextBaseline, spacing: 3) {
        Text("Afterthought")
          .font(.system(size: 40, weight: .semibold))
          .tracking(-0.9)
          .foregroundStyle(Palette.ink)
          .textRenderer(GlyphReveal(progress: word, reversed: true))
          .lineLimit(1)
          .minimumScaleFactor(0.6)
        dot
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Afterthought")
      .accessibilityAddTraits(.isHeader)

      Text("Look up what you half-remember hearing. Your NotePin’s recordings stay on this iPhone.")
        .font(Typeface.callout)
        .foregroundStyle(Palette.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Space.m)
        .padding(.horizontal, Space.xl)
        .entrance(rest)
      Spacer()
      Spacer()
      VStack(spacing: Space.xs) {
        Button("Get started", action: start).buttonStyle(.primary)
        Later("Restore from a backup", action: restore)
      }
      .padding(.horizontal, Space.page)
      .padding(.bottom, Space.xs)
      .entrance(rest, delay: 0.12)
    }
    .sensoryFeedback(.impact(weight: .medium, intensity: 0.9), trigger: landed)
    .task { await play() }
  }

  private var dot: some View {
    ZStack {
      Ripple(trigger: landed, reach: 9)
      Circle().fill(Palette.ember)
        .keyframeAnimator(initialValue: Fall(), trigger: drop) { content, v in
          content
            .scaleEffect(x: v.sx, y: v.sy, anchor: .bottom)
            .offset(y: v.y)
        } keyframes: { _ in
          KeyframeTrack(\.y) {
            MoveKeyframe(-380)
            CubicKeyframe(0, duration: 0.46, startVelocity: 0, endVelocity: 1600)
            CubicKeyframe(-54, duration: 0.24)
            CubicKeyframe(0, duration: 0.22)
            CubicKeyframe(-12, duration: 0.12)
            CubicKeyframe(0, duration: 0.12)
          }
          KeyframeTrack(\.sx) {
            MoveKeyframe(0.8)
            LinearKeyframe(0.75, duration: 0.42)
            CubicKeyframe(1.6, duration: 0.06)
            SpringKeyframe(1, duration: 0.6, spring: .init(duration: 0.4, bounce: 0))
          }
          KeyframeTrack(\.sy) {
            MoveKeyframe(1.3)
            LinearKeyframe(1.35, duration: 0.42)
            CubicKeyframe(0.5, duration: 0.06)
            SpringKeyframe(1, duration: 0.6, spring: .init(duration: 0.4, bounce: 0))
          }
        }
    }
    .frame(width: 10, height: 10)
    .opacity(visible ? 1 : 0)
    .alignmentGuide(.lastTextBaseline) { $0[.bottom] }
  }

  private func play() async {
    if reduce {
      withAnimation(.easeOut(duration: 0.4)) {
        visible = true
        word = 1
        rest = true
      }
      return
    }
    try? await Task.sleep(for: .seconds(0.35))
    visible = true
    drop += 1
    try? await Task.sleep(for: .seconds(0.46))
    landed += 1
    try? await Task.sleep(for: .seconds(0.3))
    withAnimation(.easeOut(duration: 1.0)) { word = 1 }
    try? await Task.sleep(for: .seconds(0.75))
    rest = true
  }
}

// MARK: 2 · Name

private struct NamePage: View {
  let next: () -> Void
  @AppStorage("name") private var name = ""
  @FocusState private var focused: Bool

  private var greeting: String {
    let hour = Calendar.current.component(.hour, from: .now)
    let part = (5..<12).contains(hour) ? "Good morning" : (12..<18).contains(hour) ? "Good afternoon" : "Good evening"
    let n = name.trimmingCharacters(in: .whitespaces)
    return n.isEmpty ? part : part + ", " + n
  }

  var body: some View {
    Page(
      title: "What do people call you?",
      message: "So Afterthought can tell when someone in a recording is talking to you. It stays on this iPhone."
    ) {
      HStack(spacing: Space.s) {
        MemoMark(size: 12, active: focused)
        Text(greeting)
          .font(Typeface.greeting)
          .foregroundStyle(Palette.ink)
          .contentTransition(.numericText())
          .animation(.spring(duration: 0.35, bounce: 0), value: greeting)
          .lineLimit(2)
      }
      .frame(minHeight: 80)
      .accessibilityHidden(true)
    } detail: {
      TextField("First name", text: $name)
        .font(Typeface.body)
        .textContentType(.givenName)
        .textInputAutocapitalization(.words)
        .submitLabel(.continue)
        .focused($focused)
        .onSubmit(next)
        .padding(.horizontal, Space.m)
        .frame(minHeight: 52)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            .strokeBorder(focused ? Palette.ember.opacity(0.6) : Palette.hairline)
        )
        .animation(Motion.fade, value: focused)
    } actions: {
      Button("Continue", action: next).buttonStyle(.primary)
    }
    .task {
      try? await Task.sleep(for: .seconds(0.5))
      focused = true
    }
  }
}

// MARK: 3 · NotePin

private struct NotePinPage: View {
  let next: () -> Void
  @Environment(Store.self) private var store
  @State private var choosing = false
  @State private var connected = 0

  var body: some View {
    let folder = store.folderName
    Page(
      title: "Bring in your NotePin recordings",
      message: "Save them to a folder that Afterthought watches. Or connect Plaud later, in Settings › Plaud and imports."
    ) {
      Journey(connected: folder != nil, celebrate: connected)
    } detail: {
      VStack(alignment: .leading, spacing: Space.m) {
        step(1, "In Plaud, open a recording, then Export → Audio → Save to Files.")
        step(2, "Save into one folder, for example On My iPhone › NotePin. You can make it from the picker.")
        step(3, "Choose that folder below. Originals stay where they are.")
        if let folder {
          Status(text: "Watching “\(folder)”", symbol: "checkmark.circle.fill", tone: .positive)
            .transition(.blurReplace)
        }
      }
      .animation(.spring(duration: 0.4, bounce: 0), value: folder)
    } actions: {
      if folder == nil {
        Button("Choose the folder") { choosing = true }.buttonStyle(.primary)
        Later("Not now", action: next)
      } else {
        Button("Continue", action: next).buttonStyle(.primary)
        Later("Choose a different folder") { choosing = true }
      }
    }
    .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
      if case .success(let url) = result {
        store.setFolder(url)
        connected += 1
      }
    }
    .sensoryFeedback(.success, trigger: connected)
  }

  private func step(_ n: Int, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
      Text("\(n)").font(Typeface.mono).foregroundStyle(Palette.ember).frame(width: 14)
      Text(text).font(Typeface.callout).foregroundStyle(Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// NotePin → Plaud → Files → Memo. The dot hops along the way; once a folder is chosen the
/// last leg turns solid and the folder lights up.
private struct Journey: View {
  let connected: Bool
  let celebrate: Int
  @Environment(\.accessibilityReduceMotion) private var reduce

  private let stops: [(String, String?)] = [("NotePin", "capsule.portrait"), ("Plaud", "iphone"), ("Files", "folder"), ("Afterthought", nil)]

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let xs = (0..<4).map { w * (0.11 + 0.26 * CGFloat($0)) }
      let y: CGFloat = 34
      TimelineView(.animation(paused: reduce)) { timeline in
        let t = reduce ? 0 : (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.0)) / 3.0
        let leg = t * 3
        let i = min(2, Int(leg))
        let local = leg - Double(i)
        let eased = local < 0.5 ? 2 * local * local : 1 - pow(-2 * local + 2, 2) / 2
        let px = xs[i] + (xs[i + 1] - xs[i]) * eased
        let py = y - sin(local * .pi) * 22
        ZStack {
          Path { p in
            p.move(to: CGPoint(x: xs[0], y: y))
            p.addLine(to: CGPoint(x: xs[2], y: y))
          }
          .stroke(Palette.ink.opacity(0.22), style: StrokeStyle(lineWidth: 1.5, dash: [3, 5]))
          Path { p in
            p.move(to: CGPoint(x: xs[2], y: y))
            p.addLine(to: CGPoint(x: xs[3], y: y))
          }
          .stroke(connected ? Palette.ember : Palette.ink.opacity(0.22),
                  style: StrokeStyle(lineWidth: connected ? 2 : 1.5, dash: connected ? [] : [3, 5]))
          ForEach(0..<4, id: \.self) { n in
            let near = !reduce && abs(leg - Double(n)) < 0.14
            node(n).scaleEffect(near ? 1.12 : 1)
              .animation(.spring(duration: 0.3, bounce: 0), value: near)
              .position(x: xs[n], y: y)
            Text(stops[n].0).font(Typeface.caption).foregroundStyle(Palette.secondary)
              .position(x: xs[n], y: y + 44)
          }
          if !reduce {
            Circle().fill(Palette.ember).frame(width: 9, height: 9)
              .position(x: px, y: py)
          }
          Burst(trigger: celebrate, reach: 0.8).frame(width: 120, height: 120).position(x: xs[2], y: y)
        }
      }
    }
    .frame(height: 96)
    .accessibilityElement()
    .accessibilityLabel(connected
      ? "NotePin to Plaud app, to your folder in Files, to Afterthought. Folder connected."
      : "NotePin to Plaud app, to a folder in Files, to Afterthought.")
  }

  @ViewBuilder private func node(_ n: Int) -> some View {
    let lit = connected && n >= 2
    ZStack {
      Circle().fill(lit ? Palette.ember.opacity(0.16) : Palette.raised)
      Circle().strokeBorder(lit ? Palette.ember.opacity(0.5) : Palette.hairline)
      if let symbol = stops[n].1 {
        Image(systemName: lit && n == 2 ? "folder.fill" : symbol)
          .font(.system(size: 19, weight: .medium))
          .foregroundStyle(lit ? Palette.ember : Palette.ink)
          .contentTransition(.symbolEffect(.replace))
      } else {
        MemoMark(size: 12)
      }
    }
    .frame(width: 52, height: 52)
    .overlay(alignment: .topTrailing) {
      if lit && n == 2 {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 16))
          .foregroundStyle(Palette.positive, Palette.canvas)
          .transition(reduce ? .opacity : .scale(scale: 0.25).combined(with: .opacity))
      }
    }
    .animation(reduce ? Motion.fade : .spring(duration: 0.45, bounce: 0), value: connected)
  }
}

// MARK: 4 · Your voice

private struct VoicePage: View {
  let next: () -> Void
  @Environment(Store.self) private var store
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var rec = SampleRecorder()
  @State private var state = Stage.idle
  @State private var pulses = 0
  @State private var lastPulse = Date.distantPast
  @State private var done = 0

  enum Stage: Equatable { case idle, recording, learning, learned, failed(String) }

  private let target = 20.0
  private let script = "I keep a lot in my head during the day. Meetings, ideas, things people ask me to do. I want an assistant that listens, remembers what matters and helps me follow through."
  private var words: [String] { script.split(separator: " ").map(String.init) }

  var body: some View {
    Page(
      title: state == .learned ? "Afterthought knows your voice" : "Teach Afterthought your voice",
      message: state == .learned
        ? "Your lines are labelled “You”."
        : "Optional. A 20-second sample labels your lines “You”."
    ) {
      orb
    } detail: {
      detail
    } actions: {
      actions
    }
    .onChange(of: rec.level) { _, level in
      guard state == .recording, level > 0.55, Date.now.timeIntervalSince(lastPulse) > 0.35 else { return }
      lastPulse = .now
      pulses += 1
    }
    .onChange(of: rec.elapsed) { _, t in
      if state == .recording && t >= target + 2 { Task { await finishRecording() } }
    }
    .sensoryFeedback(.success, trigger: done)
    .onDisappear { if state == .recording || state == .idle { rec.discard() } }
  }

  private var orb: some View {
    let progress = min(1, rec.elapsed / target)
    return ZStack {
      if !reduce { Ripple(trigger: pulses, count: 2, reach: 2.6).frame(width: 64, height: 64) }
      Circle().stroke(Palette.hairline, lineWidth: 3).frame(width: 140, height: 140)
      Circle()
        .trim(from: 0, to: state == .learned ? 1 : progress)
        .stroke(state == .learned ? Palette.positive : Palette.ink.opacity(0.85),
                style: StrokeStyle(lineWidth: 3, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .frame(width: 140, height: 140)
        .animation(.linear(duration: 0.1), value: progress)
      Circle()
        .fill(state == .learned ? Palette.positive : Palette.ember)
        .frame(width: 64, height: 64)
        .scaleEffect(state == .recording && !reduce ? 1 + CGFloat(rec.level) * 0.5 : 1)
        .animation(.spring(duration: 0.18, bounce: 0), value: rec.level)
        .phaseAnimator([false, true], trigger: state == .learning) { content, phase in
          content.scaleEffect(state == .learning && !reduce && phase ? 0.82 : 1)
        } animation: { _ in .easeInOut(duration: 0.6) }
      if state == .learned {
        DrawnCheck(progress: 1)
          .stroke(Palette.canvas, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
          .frame(width: 24, height: 20)
          .transition(reduce ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
      }
      if !reduce { Burst(trigger: done, reach: 1.3).frame(width: 220, height: 220) }
    }
    .frame(height: 170)
    .animation(.spring(duration: 0.5, bounce: 0), value: state)
    .accessibilityElement()
    .accessibilityLabel(state == .recording ? "Recording, \(Int(rec.elapsed)) of 20 seconds" : "Voice sample")
  }

  @ViewBuilder private var detail: some View {
    switch state {
    case .idle, .failed:
      VStack(alignment: .leading, spacing: Space.s) {
        point("lock", "Stays on this iPhone. The sample is deleted once Afterthought has learned from it.")
        point("number", "Afterthought keeps a voice profile, which is a set of numbers, not a recording.")
        point("hand.raised", "It only labels transcripts. It never unlocks or approves anything.")
        Text("iOS asks for the microphone, and about 30 MB of speaker models download.")
          .font(Typeface.meta).foregroundStyle(Palette.tertiary)
          .fixedSize(horizontal: false, vertical: true)
        if case .failed(let message) = state {
          Status(text: message, symbol: "exclamationmark.circle", tone: .critical)
        }
      }
    case .recording, .learning:
      VStack(alignment: .leading, spacing: Space.xs) {
        Text("Read this aloud in your normal voice").font(Typeface.label).foregroundStyle(Palette.secondary)
        let spoken = Int(rec.elapsed / target * Double(words.count) * 1.05)
        Flow(spacing: 5, lineSpacing: 4) {
          ForEach(Array(words.enumerated()), id: \.offset) { i, w in
            Text(w)
              .font(Typeface.body)
              .foregroundStyle(i == spoken ? Palette.ember : i < spoken ? Palette.ink : Palette.tertiary)
              .animation(.easeOut(duration: 0.2), value: spoken)
          }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(script)
      }
    case .learned:
      Status(text: "Change it any time in Settings › People and voices", symbol: "person.wave.2", tone: .neutral)
    }
  }

  @ViewBuilder private var actions: some View {
    switch state {
    case .idle:
      Button("Record a sample") { Task { await begin() } }.buttonStyle(.primary)
      Later("Not now", action: next)
    case .failed:
      Button("Try again") { Task { await begin() } }.buttonStyle(.primary)
      Later("Not now", action: next)
    case .recording:
      Button(rec.elapsed < 8 ? "Keep reading…" : "Done") { Task { await finishRecording() } }
        .buttonStyle(.primary)
        .disabled(rec.elapsed < 8)
      Later("Cancel") {
        rec.discard()
        state = .idle
      }
    case .learning:
      Button {} label: {
        HStack(spacing: Space.xs) {
          ProgressView().tint(Palette.canvas)
          Text("Learning your voice")
        }
      }
      .buttonStyle(.primary)
      .disabled(true)
    case .learned:
      Button("Continue", action: next).buttonStyle(.primary)
    }
  }

  private func point(_ symbol: String, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
      Image(systemName: symbol).font(.footnote.weight(.medium)).foregroundStyle(Palette.ember).frame(width: 18)
      Text(text).font(Typeface.callout).foregroundStyle(Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func begin() async {
    if await rec.start() {
      withAnimation(.spring(duration: 0.4, bounce: 0)) { state = .recording }
    } else {
      state = .failed("Allow the microphone in Settings › Afterthought to record a sample.")
    }
  }

  private func finishRecording() async {
    guard state == .recording else { return }
    rec.stop()
    withAnimation(.spring(duration: 0.4, bounce: 0)) { state = .learning }
    let ok = await store.enroll(name: store.name.isEmpty ? Store.ownerLabel : store.name, owner: true, sample: rec.url)
    if ok {
      state = .learned
      done += 1
    } else {
      let message = store.error ?? "Couldn’t learn this sample. Try somewhere quieter."
      store.error = nil
      state = .failed(message)
    }
  }
}

// MARK: 5 · Ready

private struct ReadyPage: View {
  @Environment(Store.self) private var store
  @Environment(\.introLeave) private var leave
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var speech: String?
  @State private var drawn: CGFloat = 0
  @State private var cheer = 0

  var body: some View {
    Page(
      title: store.name.isEmpty ? "You’re set" : "You’re set, \(store.name)",
      message: "There’s nothing to keep up with. Come back when you want to look something up."
    ) {
      ZStack {
        if !reduce {
          Ripple(trigger: cheer, reach: 2.1).frame(width: 72, height: 72)
          Burst(trigger: cheer, reach: 1.5).frame(width: 240, height: 200)
        }
        Circle().fill(Palette.ember).frame(width: 72, height: 72)
        DrawnCheck(progress: drawn)
          .stroke(Palette.canvas, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
          .frame(width: 28, height: 22)
      }
      .frame(height: 150)
      .accessibilityHidden(true)
    } detail: {
      VStack(spacing: 0) {
        let rows = items
        ForEach(Array(rows.enumerated()), id: \.offset) { i, item in
          ReadyRow(item: item, delay: 0.35 + Double(i) * 0.1)
          if i < rows.count - 1 { Hairline().padding(.leading, 44) }
        }
      }
    } actions: {
      Button("Open Afterthought") { leave() }.buttonStyle(.primary)
    }
    .sensoryFeedback(.success, trigger: cheer)
    .task {
      try? await Task.sleep(for: .seconds(0.25))
      withAnimation(reduce ? .easeOut(duration: 0.2) : .easeOut(duration: 0.45)) { drawn = 1 }
      try? await Task.sleep(for: .seconds(0.3))
      cheer += 1
    }
    .task { speech = await Audio.prepareModel() }
  }

  struct Item {
    var title: String
    var detail: String
    var symbol: String
    var tone: Status.Tone
    var pending = false
  }

  private var items: [Item] {
    var list = [Item]()
    if let speech {
      let ready = speech.hasPrefix("Ready")
      list.append(Item(
        title: "Transcription", detail: ready ? "Ready, on this iPhone" : speech == "Downloading" ? "iOS is downloading the speech model" : speech,
        symbol: ready ? "checkmark" : "arrow.down", tone: ready ? .positive : .neutral))
    } else {
      list.append(Item(title: "Transcription", detail: "Preparing the speech model", symbol: "waveform", tone: .neutral, pending: true))
    }
    if let problem = AppleModel.onDeviceProblem {
      list.append(Item(title: "Answers", detail: problem + " Search and answers in the recording’s own words still work.", symbol: "exclamationmark", tone: .caution))
    } else {
      list.append(Item(title: "Answers", detail: "The moments it heard, on this iPhone", symbol: "checkmark", tone: .positive))
    }
    if let folder = store.folderName {
      list.append(Item(title: "Recordings", detail: "Watching “\(folder)”", symbol: "checkmark", tone: .positive))
    } else {
      list.append(Item(title: "Recordings", detail: "Bring them in any time with +", symbol: "tray.and.arrow.down", tone: .neutral))
    }
    if store.voices.contains(where: \.isOwner) {
      list.append(Item(title: "Your voice", detail: "Your lines will say “You”", symbol: "checkmark", tone: .positive))
    } else {
      list.append(Item(title: "Your voice", detail: "Optional, in Settings › People and voices", symbol: "person.wave.2", tone: .neutral))
    }
    list.append(Item(title: "Backups", detail: "Turn on once you have recordings, in Settings › Backups", symbol: "externaldrive", tone: .neutral))
    return list
  }
}

private struct ReadyRow: View {
  let item: ReadyPage.Item
  let delay: Double
  @State private var shown = false

  var body: some View {
    HStack(spacing: Space.s) {
      ZStack {
        Circle().fill(color.opacity(0.14))
        if item.pending {
          ProgressView().controlSize(.small)
        } else {
          Image(systemName: item.symbol)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(color)
            .contentTransition(.symbolEffect(.replace))
        }
      }
      .frame(width: 32, height: 32)
      VStack(alignment: .leading, spacing: 2) {
        Text(item.title).font(Typeface.body).foregroundStyle(Palette.ink)
        Text(item.detail).font(Typeface.meta).foregroundStyle(Palette.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .contentTransition(.opacity)
      }
      Spacer(minLength: 0)
    }
    .padding(.vertical, 10)
    .animation(.spring(duration: 0.4, bounce: 0), value: item.pending)
    .entrance(shown, delay: delay)
    .onAppear { shown = true }
    .accessibilityElement(children: .combine)
  }

  private var color: Color {
    switch item.tone {
    case .positive: Palette.positive
    case .caution: Palette.caution
    case .critical: Palette.critical
    case .live: Palette.ember
    case .neutral: Palette.secondary
    }
  }
}
