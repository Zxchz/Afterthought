import SwiftUI

extension Entry {
  /// User-facing state. “Verified” is reserved for readback; everything else says what is known.
  var badge: (text: String, symbol: String, tone: Status.Tone) {
    switch state {
    case .review: ("Needs approval", "hand.raised", .caution)
    case .queued: ("Queued", "arrow.up.circle", .neutral)
    case .checking:
      connector == "apple" || kind == .task ? ("Needs verification", "arrow.triangle.2.circlepath", .caution) : ("Not confirmed", "questionmark.circle", .caution)
    case .verified: (archivedState == nil ? "Verified" : "Past receipt", "checkmark.circle.fill", .positive)
    case .submitted: isAppleRead ? ("Read complete", "doc.text", .neutral) : ("Sent · not verified", "paperplane", .neutral)
    case .blocked: ("Didn’t go through", "exclamationmark.circle", .critical)
    case .declined: ("Declined", "xmark.circle", .neutral)
    case .closed: archivedState == nil ? ("Marked as handled", "checkmark.circle", .neutral) : ("Restored · inactive", "archivebox", .neutral)
    case .shadow: ("Preview · would run", "eye", .neutral)
    case .processing: ("Transcribing", "waveform", .live)
    case .failed: ("Paused", "pause.circle", .caution)
    case .ready: ("Saved", "checkmark", .neutral)
    }
  }
  /// "17 sec", "4 min", "1 hr, 5 min".
  static func length(_ d: Double) -> String {
    let units: Set<Duration.UnitsFormatStyle.Unit> = d < 60 ? [.seconds] : [.hours, .minutes]
    return Duration.seconds(d.rounded()).formatted(.units(allowed: units, width: .abbreviated, maximumUnitCount: 2))
  }
  /// When the change takes effect, from the due date or the exact arguments that will be sent.
  var when: String? {
    let o = ToolCall(id: id, name: tool ?? "", arguments: arguments ?? "{}").object
    let style = { (d: Date) in d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()) }
    if let start = AppleConnector.date(o["start"] as? String) {
      guard let end = AppleConnector.date(o["end"] as? String), end > start else { return style(start) }
      return style(start) + " – " + (Calendar.current.isDate(start, inSameDayAs: end) ? end.formatted(date: .omitted, time: .shortened) : style(end))
    }
    if let d = due ?? AppleConnector.date(o["due"] as? String) { return "Due " + style(d) }
    return nil
  }

  func destination(_ store: Store) -> String {
    switch connector {
    case "apple": tool == "create_event" || tool == "calendar_events" ? "Calendar" : "Reminders"
    case "ticktick": "TickTick"
    case "note": "Afterthought note"
    case "memory": "Memory"
    case "rules": "Automation"
    case let c?: store.connections.first { $0.id == c }?.name ?? "App"
    case nil: kind == .task ? "TickTick" : "Afterthought"
    }
  }
}

extension View {
  /// Settings, in the same corner of every tab.
  func settingsButton() -> some View {
    toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        NavigationLink(value: Route.settings) { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
      }
    }
  }
}

/// One proposed or completed action. The only bordered block in the app.
struct ActionCard: View {
  @Environment(Store.self) private var store
  let id: String
  var compact = false
  var body: some View {
    if let e = store.entry(id) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline) {
          Text(e.destination(store)).font(Typeface.label).foregroundStyle(Palette.secondary)
          Spacer()
          Status(text: e.badge.text, symbol: e.badge.symbol, tone: e.badge.tone)
            .contentTransition(.opacity)
        }
        if e.connector == "memory", let old = e.original, e.tool == "update" {
          Text(old).font(Typeface.callout).strikethrough().foregroundStyle(Palette.tertiary)
        }
        if e.hasMeaningfulTitle {
          Text(e.text)
            .font(Typeface.body).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
        } else {
          // A cue was heard but no request could be read from it. Show what was said, never a
          // made-up title, and keep approval off until the owner writes one.
          Text("Needs a title before it can be approved")
            .font(Typeface.body).foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
          if compact, let quote = e.evidence, !quote.isEmpty {
            Text("“\(quote)”").font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(2)
          }
        }
        if e.isServerAction, e.state == .review, let fields = AppRequest.shown(e.arguments ?? "", heading: e.text) {
          // Everything that would be sent, so approving here is approving what is on screen.
          ForEach(Array(fields.enumerated()), id: \.offset) { _, f in
            Text("\(Text(f.name + "  ").foregroundStyle(Palette.tertiary))\(f.value)")
              .font(Typeface.callout).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
          }
        }
        if !e.isServerAction, let when = e.when {
          Text(when).font(Typeface.meta).foregroundStyle(Palette.secondary)
        }
        if compact, let recording = store.entry(e.source), recording.kind == .recording {
          NavigationLink(value: Route.passage(recording.id, e.offset)) {
            Label(store.title(of: recording) + " · " + e.stamp, systemImage: "waveform").font(Typeface.meta)
              .foregroundStyle(Palette.ember).frame(minHeight: 36)
          }.buttonStyle(.press)
        }
        if !compact, let quote = e.evidence, !quote.isEmpty {
          Text("“\(quote)”").font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(3)
        }
        if let reason = e.reason, [.review, .shadow].contains(e.state) {
          Text(reason).font(Typeface.meta).foregroundStyle(Palette.secondary)
        }
        if let result = e.result, [.blocked, .checking, .submitted].contains(e.state) {
          Text(result).font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(compact ? 2 : 6)
        }
        controls(e)
      }
      .block()
      .animation(Motion.snap, value: e.state)
      .sensoryFeedback(.success, trigger: e.state == .verified)
    }
  }

  @ViewBuilder private func controls(_ e: Entry) -> some View {
    switch e.state {
    case .review:
      if !store.quick(e) {
        NavigationLink(value: Route.action(e.id)) {
          Label("Review details", systemImage: "chevron.right").font(Typeface.label).foregroundStyle(Palette.ember)
            .frame(minHeight: 44)
        }.buttonStyle(.press)
      } else {
      ViewThatFits(in: .horizontal) {
      HStack(spacing: Space.xs) {
        Button(approveLabel(e)) { store.approve(e) }
          .buttonStyle(Secondary(compact: true))
          .disabled(!e.hasMeaningfulTitle || (e.kind == .task && Access.read() == nil))
        Button { withAnimation(Motion.panel) { store.decline(e) } } label: { Text("Decline").frame(minHeight: 44) }.buttonStyle(.press).font(Typeface.callout).foregroundStyle(Palette.secondary)
          .padding(.horizontal, Space.xs)
        Spacer()
        NavigationLink(value: Route.action(e.id)) {
          Text(e.isServerAction ? "Details" : "Edit").font(Typeface.callout).foregroundStyle(Palette.ember).frame(minWidth: 44, minHeight: 44)
        }.buttonStyle(.press)
      }
      NavigationLink("Review details", value: Route.action(e.id)).buttonStyle(.chip)
      }
      }
    case .checking:
      VStack(alignment: .leading, spacing: Space.xxs) {
        if e.connector == "apple" || e.kind == .task {
          Button("Check again") { Task { await store.drain() } }.buttonStyle(.chip).disabled(store.running)
        }
        Button("Mark handled without verification") { store.markHandled(e) }
          .buttonStyle(.press).font(Typeface.callout).foregroundStyle(Palette.secondary).disabled(store.running)
      }
    case .blocked:
      if e.result?.contains("in Settings") == true {
        // iOS access was refused: retrying can't help until it is allowed.
        HStack(spacing: Space.xs) {
          Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
          }.buttonStyle(.chip)
          Button("Review again") { store.retry(e) }.buttonStyle(.press).font(Typeface.callout)
            .foregroundStyle(Palette.secondary).frame(minHeight: 44)
        }
      } else {
        HStack(spacing: Space.xs) {
          Button("Review again") { store.retry(e) }.buttonStyle(.chip)
          Button("Dismiss") { store.markHandled(e) }.buttonStyle(.press).font(Typeface.callout)
            .foregroundStyle(Palette.secondary).frame(minHeight: 44)
        }
      }
    case .submitted:
      NavigationLink("View response", value: Route.action(e.id)).buttonStyle(.chip)
    default: EmptyView()
    }
  }

  private func approveLabel(_ e: Entry) -> String {
    switch e.connector {
    case "memory": e.tool == "forget" ? "Forget" : "Update"
    case "rules": "Save rule"
    default: "Approve"
    }
  }
}

/// Renders model text with inline Markdown only. Links are shown but never opened automatically.
struct Prose: View {
  let text: String
  var body: some View {
    Text(Prose.attributed(text))
      .font(Typeface.body)
      .foregroundStyle(Palette.ink)
      .lineSpacing(4)
      .textSelection(.enabled)
      .fixedSize(horizontal: false, vertical: true)
  }
  static func attributed(_ s: String) -> AttributedString {
    let s = Guards.blocks(s)
    return (try? AttributedString(
      markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
  }

}

/// Five bars driven by the live input level.
struct Level: View {
  let value: Float
  @Environment(\.accessibilityReduceMotion) private var reduce
  var body: some View {
    HStack(spacing: 3) {
      ForEach(0..<5) { i in
        let weight: Float = [0.55, 0.8, 1, 0.8, 0.55][i]
        Capsule().fill(Palette.ember)
          .frame(width: 3, height: 6 + CGFloat(reduce ? 0.3 : max(0.08, value * weight)) * 18)
      }
    }
    .frame(height: 24)
    .animation(.easeOut(duration: 0.08), value: value)
    .accessibilityHidden(true)
  }
}

/// A recording or note in a list.
struct LibraryRow: View {
  @Environment(Store.self) private var store
  @Environment(\.dynamicTypeSize) private var size
  let e: Entry
  /// Set while searching: the line that matched replaces the description, and the day is shown
  /// because results aren't under a day.
  var hit: LibraryHit? = nil
  var query = ""
  /// Shows the day as well, in a list that isn’t grouped by day.
  var dated = false
  static func excerpt(_ line: Entry, _ query: String) -> AttributedString {
    var stamp = AttributedString(line.stamp + "  ")
    stamp.font = Typeface.mono
    stamp.foregroundColor = Palette.tertiary
    return stamp + highlighted(line.text, query)
  }
  static func highlighted(_ text: String, _ query: String) -> AttributedString {
    var a = AttributedString(text)
    // The phrase as typed, or each of its words when they were said apart.
    let whole = a.range(of: query, options: .caseInsensitive) != nil
    for part in whole ? [query] : query.split(separator: " ").map(String.init) where !part.isEmpty {
      guard let r = a.range(of: part, options: .caseInsensitive) else { continue }
      a[r].foregroundColor = Palette.ink
      a[r].inlinePresentationIntent = .stronglyEmphasized
    }
    return a
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      // At accessibility sizes the time moves under the title instead of squeezing it.
      let layout = size.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
      layout {
        Text(e.kind == .recording ? store.title(of: e) : String(e.text.prefix(80)))
          .font(Typeface.body.weight(e.kind == .recording ? .medium : .regular))
          .foregroundStyle(Palette.ink).lineLimit(size.isAccessibilitySize ? 4 : 2)
          .fixedSize(horizontal: false, vertical: true)
        if !size.isAccessibilitySize { Spacer(minLength: Space.s) }
        if let time = e.kind == .note ? e.created : e.captured {
          Text(hit == nil && !dated ? time.formatted(date: .omitted, time: .shortened) : time.dayLabel).font(Typeface.mono).foregroundStyle(Palette.tertiary)
        }
      }
      if e.kind == .recording {
        if store.scanning == e.id {
          ScanProgress()
        } else if store.isQueued(e) {
          Status(text: "Saved · waiting to transcribe", symbol: "clock", tone: .neutral)
        } else if e.state == .failed || e.state == .processing {
          Status(text: "Paused at " + e.stamp + " · tap to resume", symbol: "pause.circle", tone: .caution)
        } else if let line = hit?.line {
          Text(LibraryRow.excerpt(line, query))
            .font(Typeface.callout).foregroundStyle(Palette.secondary).lineLimit(3)
        } else if let s = store.gist(of: e) {
          Text(s).font(Typeface.callout).foregroundStyle(Palette.secondary).lineLimit(size.isAccessibilitySize ? nil : 2)
        }
        if !meta.isEmpty {
          HStack(spacing: 5) {
            Text(meta)
            // Says at a glance which recordings can be played.
            if e.state == .ready, e.evidence == nil {
              Image(systemName: "text.quote").imageScale(.small).accessibilityLabel("Transcript only")
            }
          }
          .font(Typeface.meta).foregroundStyle(Palette.tertiary)
        }
      } else {
        Text("Note").font(Typeface.meta).foregroundStyle(Palette.tertiary)
      }
    }
    .padding(.vertical, 6)
    .contentShape(Rectangle())
  }
  var meta: String {
    var parts = [String]()
    if let hit {
      if hit.more > 0 { parts.append("\(hit.more) more like it") }
      if e.captured == nil { parts.append("date unknown") }
    } else if let d = e.duration { parts.append(Entry.length(d)) }
    return parts.joined(separator: " · ")
  }
}

/// Stage and percentage for the recording being processed. Kept in its own view so a progress
/// tick redraws this line only, never the list or screen around it.
struct ScanProgress: View {
  @Environment(Store.self) private var store
  var body: some View {
    HStack(spacing: Space.xs) {
      Status(text: store.stage.isEmpty ? "Transcribing" : store.stage, symbol: "waveform", tone: .live)
      if store.progress > 0 && store.stage == "Transcribing" {
        Text(store.progress.formatted(.percent.precision(.fractionLength(0)))).font(Typeface.mono).foregroundStyle(Palette.secondary)
      }
    }
  }
}

/// A short result shown where the action happened. Fades in place, never moves, and never
/// blocks touches.
enum Confirmation: Equatable {
  case done(String), failed(String)
  var text: String { switch self { case .done(let t), .failed(let t): t } }
}

private struct ConfirmationOverlay: ViewModifier {
  @Binding var value: Confirmation?
  func body(content: Content) -> some View {
    content
      .overlay(alignment: .bottom) {
        if let value {
          let failed = if case .failed = value { true } else { false }
          Status(text: value.text, symbol: failed ? "exclamationmark.circle" : "checkmark.circle.fill",
                 tone: failed ? .caution : .positive)
            .padding(.horizontal, Space.m)
            .padding(.vertical, 10)
            .background(Palette.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.hairline))
            .padding(.bottom, 72)
            .padding(.horizontal, Space.page)
            .transition(.opacity)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.updatesFrequently)
        }
      }
      .animation(Motion.fade, value: value)
      .task(id: value) {
        guard let current = value else { return }
        AccessibilityNotification.Announcement(current.text).post()
        try? await Task.sleep(for: .seconds(failedDuration(current)))
        if value == current { value = nil }
      }
  }
  private func failedDuration(_ c: Confirmation) -> Double { if case .failed = c { 5 } else { 2.5 } }
}

extension View {
  func confirmation(_ value: Binding<Confirmation?>) -> some View { modifier(ConfirmationOverlay(value: value)) }
}
