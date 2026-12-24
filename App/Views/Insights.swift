import SwiftUI

/// The few things from recordings worth telling the owner. A short list to glance at, not one to finish:
/// nothing is counted or ticked off, and what isn't touched leaves by itself.
struct InsightsView: View {
  @Environment(Store.self) private var store
  @Environment(\.scenePhase) private var phase
  let open: (Route) -> Void
  /// The last one dismissed, so it can be brought back.
  @State private var dismissed: Find?
  /// The reminder made on this visit.
  @State private var reminder: String?

  private var made: Entry? {
    store.entry(reminder).flatMap { [.review, .declined, .blocked].contains($0.state) ? nil : $0 }
  }

  var body: some View {
    List {
      ForEach(store.currentFinds) { f in
        FindCard(find: f, open: { open(.moment(f.recording, f.offset)) }, remind: {
          if let draft = store.reminder(from: f) { dismissed = nil; reminder = draft.id; open(.action(draft.id)) }
        }, dismiss: {
          withAnimation(Motion.panel) { store.dismiss(f); dismissed = f; reminder = nil }
          AccessibilityNotification.Announcement("Dismissed").post()
        })
        .zoomSource(.moment(f.recording, f.offset))
        .onAppear { store.markShown(f) }
        .listRowInsets(EdgeInsets(top: Space.xs, leading: Space.m, bottom: Space.xs, trailing: Space.m))
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
      }
      if !store.currentFinds.isEmpty, let offer {
        offer.padding(.top, Space.s).listRowBackground(Color.clear).listRowSeparator(.hidden)
      }
    }
    .plainRows()
    .animation(Motion.panel, value: store.currentFinds)
    .overlay {
      if store.currentFinds.isEmpty && store.launched {
        VStack(alignment: .leading, spacing: Space.xl) {
          Quiet(title: "Nothing right now", message: "When something from your recordings is worth bringing back up, it appears here. Most days that’s nothing.")
          offer
        }
        .padding(.horizontal, Space.page)
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) { status }
    .onChange(of: phase) { _, now in
      if now == .background { dismissed = nil; reminder = nil }
      if now == .active { store.settleFinds() }
    }
    .navigationTitle("Insights")
    .navigationBarTitleDisplayMode(.inline)
    .settingsButton()
  }

  /// What just happened, above the tabs, with a way back.
  private var status: some View {
    ZStack {
      if let f = dismissed {
        bar {
          Text("Dismissed").font(Typeface.callout).foregroundStyle(Palette.ink)
          Spacer(minLength: Space.s)
          Button("Undo") { withAnimation(Motion.panel) { store.restore(f); dismissed = nil } }
            .font(Typeface.callout.weight(.semibold)).foregroundStyle(Palette.ember).frame(minWidth: 44, minHeight: 44).buttonStyle(.press)
        }
      } else if let made {
        Button { open(.action(made.id)) } label: {
          bar {
            Status(text: made.state == .verified ? "Added to Reminders" : "Adding to Reminders", symbol: made.state == .verified ? "checkmark.circle" : "clock", tone: .neutral)
              .contentTransition(.opacity).frame(minHeight: 44)
            Spacer(minLength: 0)
          }
        }
        .buttonStyle(.press)
      }
    }
    .animation(Motion.panel, value: dismissed)
    .animation(Motion.panel, value: made?.state)
  }

  private func bar(@ViewBuilder _ content: () -> some View) -> some View {
    HStack { content() }
      .padding(.horizontal, Space.m).padding(.vertical, 2)
      .glassEffect(.regular, in: .capsule)
      .padding(.horizontal, Space.m).padding(.bottom, Space.xs)
      .transition(.opacity)
  }

  /// What would make these better, when something would.
  private var offer: Offer? {
    let p = store.provider
    if !p.kind.leavesDevice {
      return Offer(text: "On this iPhone alone it only catches plain requests and plans. A cloud AI model can weigh what matters to you.", action: "Choose a cloud AI model") { open(.intelligence) }
    }
    if !p.processRecordings && !Guards.routedOff(p.model) {
      return Offer(text: "\(p.kind.name) answers your questions but doesn’t read new recordings yet. Letting it adds insights and better titles. It gets the transcript, never the audio.", action: "Let it read recordings") { withAnimation(Motion.panel) { store.allowReading() } }
    }
    return nil
  }

  private struct Offer: View {
    let text: String
    let action: String
    let perform: () -> Void
    var body: some View {
      VStack(alignment: .leading, spacing: Space.xs) {
        Text(text).font(Typeface.callout).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        Button(action, action: perform).buttonStyle(.chip)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}


/// One insight: what it is, why it matters, and the words it came from. Quoted words are always the
/// recording's own, so a mishearing shows as one.
struct FindCard: View {
  @Environment(Store.self) private var store
  @Environment(\.dynamicTypeSize) private var size
  let find: Find
  let open: () -> Void
  let remind: () -> Void
  let dismiss: () -> Void
  @State private var pressed = false

  var body: some View {
    VStack(alignment: .leading, spacing: Space.s) {
      HStack(alignment: .firstTextBaseline) {
        if let suggestion = find.suggestion {
          Button(action: open) {
            Text(suggestion).font(.title3).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
          }
          .buttonStyle(PressReport(pressed: $pressed))
          .accessibilityAddTraits(.isHeader)
        } else {
          Text(heading).font(Typeface.label).foregroundStyle(Palette.secondary).accessibilityAddTraits(.isHeader)
        }
        Spacer(minLength: Space.s)
        Button(action: dismiss) {
          Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Palette.secondary)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("Dismiss")
        .padding(.trailing, -14).padding(.vertical, -14)
      }
      Button(action: open) {
        VStack(alignment: .leading, spacing: Space.xs) {
          if find.suggestion != nil {
            if let why = find.why {
              Text(why).font(Typeface.callout).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            Text("“\(find.text)”").font(Typeface.callout).foregroundStyle(Palette.secondary).lineLimit(size.isAccessibilitySize ? nil : 2)
              .fixedSize(horizontal: false, vertical: true)
          } else {
            Text("“\(find.text)”").font(.title3).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
          }
          if find.suggestion == nil, let context = find.context {
            Text("Just before: “\(context)”").font(Typeface.callout).foregroundStyle(Palette.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          if let day { Text(day).font(Typeface.callout.weight(.medium)).foregroundStyle(Palette.ink) }
          HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(source).font(Typeface.meta).foregroundStyle(Palette.secondary)
            Spacer(minLength: Space.xs)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.tertiary).accessibilityHidden(true)
          }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(PressReport(pressed: $pressed))
      .accessibilityHint("Opens the moment it was said")
      Button("Remind me", action: remind).buttonStyle(.chip)
    }
    .block()
    .modifier(Pressable(pressed: pressed))
  }

  private var heading: String {
    let named = find.speaker.flatMap { Segmenter.isAnonymous($0) || store.isOwner($0) ? nil : $0 }
    switch find.kind {
    case .asked: return find.sure ? "\(named ?? "Someone") asked you" : "\(named ?? "Someone") may have asked you"
    case .promised: return find.sure ? "You said you’d do this" : "You may have said you’d do this"
    case .reminder: return "You asked to be reminded"
    case .idea: return "You could"
    case .date: return find.speaker.map(store.isOwner) == true ? "You mentioned a date" : "\(named ?? "Someone") mentioned a date"
    }
  }

  private var day: String? {
    guard let full = find.dayText, find.dayClear, let date = find.day else { return find.dayText }
    if Calendar.current.isDateInToday(date) { return "Today, " + full }
    if Calendar.current.isDateInTomorrow(date) { return "Tomorrow, " + full }
    return full
  }

  private var source: String {
    let title = store.entry(find.recording).map(store.title(of:)) ?? "Recording"
    guard let heard = find.heard else { return title + " · recording date unknown" }
    return title + " · recorded " + heard.relative.lowercasedFirstWord
  }
}

private extension String {
  /// "Yesterday" reads as "yesterday" mid-sentence; weekday and month names keep their capital.
  var lowercasedFirstWord: String { self == "Yesterday" ? "yesterday" : self }
}
