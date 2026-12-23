import SwiftUI
import UniformTypeIdentifiers

/// The one screen: a place to look something up, your recordings by day, and at most one find.
struct HomeView: View {
  @Environment(Store.self) private var store
  @Environment(\.scenePhase) private var phase
  let open: (Route) -> Void
  @State private var text = ""
  @State private var results = [LibraryHit]()
  @State private var searched = ""
  @State private var importing = false
  @State private var writing = false
  @State private var pendingDelete: Entry?
  /// The find dismissed on this visit, so it can be brought back.
  @State private var dismissed: Find?
  /// The reminder made on this visit. It confirms in the find’s place.
  @State private var reminder: String?
  @FocusState private var focused: Bool

  private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var empty: Bool { store.launched && store.libraryDays.isEmpty && store.batch == nil }

  var body: some View {
    List {
      if query.isEmpty { quietTop } else if !Finds.words(query).isEmpty { askRow }
      if query.isEmpty {
        ForEach(store.libraryDays) { day in
          Section {
            ForEach(day.entries) { e in row(e) { LibraryRow(e: e) } }
          } header: {
            Text(heading(day)).font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
          }
        }
      } else {
        // While a newer search runs, the previous results stay up instead of flashing empty.
        ForEach(results) { hit in row(hit.entry, at: hit.line) { LibraryRow(e: hit.entry, hit: hit, query: searched) } }
        if results.isEmpty, searched == query {
          Text("Nobody said “\(query)” in so many words. Asking also finds other ways of saying it.")
            .font(Typeface.callout).foregroundStyle(Palette.secondary)
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
      }
    }
    .plainRows()
    .scrollEdgeEffectStyle(.hard, for: .bottom)
    .scrollDismissesKeyboard(.interactively)
    .refreshable {
      await store.syncFolder()
      if store.plaudID != nil { await store.syncPlaud() }
    }
    .overlay { if empty && query.isEmpty { welcome } }
    .safeAreaBar(edge: .bottom, spacing: 0) {
      Composer(text: $text, focused: $focused, prompt: "Search or ask", send: ask) {
        Button("Record on this iPhone", systemImage: "mic") { Task { await store.record() } }.disabled(store.busy)
        Button("Import audio", systemImage: "square.and.arrow.down") { importing = true }
        Button("Write a note", systemImage: "note.text") { writing = true }
      }
    }
    .task(id: SearchKey(query: query, revision: store.revision)) { await search() }
    .task(id: store.revision) { await store.refreshFinds() }
    .onChange(of: phase) { _, now in
      if now == .background { dismissed = nil; reminder = nil }
      if now == .active { store.settleFinds() }
    }
    .navigationTitle("Afterthought")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        NavigationLink(value: Route.settings) { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
      }
    }
    .onAppear { store.dropDrafts() }
    .audioImporter($importing)
    .sheet(isPresented: $writing) { NoteSheet() }
    .confirmationDialog(
      "Delete this \(pendingDelete?.kind == .note ? "note" : "recording")?",
      isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) { if let e = pendingDelete { store.delete(e) } }
    } message: {
      Text("Removes it with its transcript, conversations and memories that came only from it. Anything already sent to other apps stays there.")
    }
  }

  private func row(_ e: Entry, at line: Entry? = nil, @ViewBuilder _ content: () -> some View) -> some View {
    NavigationLink(value: line.map { Route.passage(e.id, $0.offset) } ?? (e.kind == .recording ? .recording(e.id) : .note(e.id)), label: content)
      .listRowBackground(Color.clear)
      .listRowSeparatorTint(Palette.hairline)
      .swipeActions(allowsFullSwipe: false) {
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = e }
      }
  }

  private func heading(_ day: LibraryDay) -> String {
    guard !day.dated else { return day.day.dayHeading }
    let added = Calendar.current.isDateInToday(day.day) ? "today" : Calendar.current.isDateInYesterday(day.day) ? "yesterday" : day.day.dayHeading
    return "Added \(added) · recording date unknown"
  }

  // MARK: Above the recordings

  @ViewBuilder private var quietTop: some View {
    if let problem = store.homeNotice {
      NavigationLink(value: problem.route) { Status(text: problem.text, symbol: "exclamationmark.circle", tone: .caution).padding(.vertical, Space.xs) }
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
    if focused, !recentQuestions.isEmpty {
      Section {
        ForEach(recentQuestions) { c in
          Button { open(.chat(c.id)) } label: {
            Label(c.title, systemImage: "clock.arrow.circlepath").font(Typeface.body).foregroundStyle(Palette.ink).lineLimit(2)
              .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
          }
          .buttonStyle(.press)
          .listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline)
        }
        if store.chats.count > recentQuestions.count {
          Button("All questions") { open(.chats) }.font(Typeface.callout).foregroundStyle(Palette.ember)
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
      } header: {
        Text("Asked before").font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
      }
    } else if let f = dismissed {
      HStack {
        Text("You won’t see that again.").font(Typeface.callout).foregroundStyle(Palette.secondary)
        Spacer(minLength: Space.s)
        Button("Undo") { withAnimation(Motion.panel) { store.restore(f); dismissed = nil } }.buttonStyle(.chip)
      }
      .listRowBackground(Color.clear).listRowSeparator(.hidden)
    } else if let made = store.entry(reminder), made.state != .review, made.state != .declined {
      if made.state != .blocked {
        NavigationLink(value: Route.action(made.id)) {
          Status(text: made.state == .verified ? "Added to Reminders" : "Adding to Reminders", symbol: made.state == .verified ? "checkmark.circle" : "clock", tone: .neutral)
        }
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
      }
    } else if let f = store.find {
      FindCard(find: f, open: { open(.passage(f.recording, f.offset)) }, remind: {
        if let draft = store.reminder(from: f) { reminder = draft.id; open(.action(draft.id)) }
      }, dismiss: {
        withAnimation(Motion.panel) { store.dismiss(f); dismissed = f }
        AccessibilityNotification.Announcement("Dismissed").post()
      })
      .listRowInsets(EdgeInsets(top: Space.xs, leading: Space.m, bottom: Space.xs, trailing: Space.m))
      .listRowBackground(Color.clear).listRowSeparator(.hidden)
      .onAppear { store.markShown(f) }
    }
  }

  private var recentQuestions: [Conversation] { Array(store.chats.prefix(4)) }

  private var askRow: some View {
    Button { ask() } label: {
      Label {
        Text("Ask “\(query)”").font(Typeface.body.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(3)
      } icon: {
        Image(systemName: "text.magnifyingglass").foregroundStyle(Palette.ember)
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }
    .buttonStyle(.press)
    .accessibilityHint("Looks through every recording for the answer")
    .listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline)
  }

  private var welcome: some View {
    VStack(alignment: .leading, spacing: Space.l) {
      VStack(alignment: .leading, spacing: Space.xs) {
        Text("Nothing here yet").font(Typeface.title)
        Text("Bring in your NotePin recordings. Then ask about anything you half-remember hearing.")
          .font(Typeface.body).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Button("Bring in recordings") { open(.recorder) }.buttonStyle(.primary)
    }
    .padding(.horizontal, Space.page)
  }

  // MARK: Actions

  private func ask() {
    guard !query.isEmpty, store.thinking == nil else { return }
    let question = query
    text = ""
    focused = false
    open(.chat(store.send(question, in: nil)))
  }

  private func search() async {
    guard !query.isEmpty else { results = []; searched = ""; return }
    // Typing replaces this task; the pause skips searches for letters typed in quick succession.
    if searched != query { try? await Task.sleep(for: .milliseconds(120)) }
    guard !Task.isCancelled else { return }
    let wanted = query
    let found = await store.librarySearch(wanted)
    guard !Task.isCancelled else { return }
    results = found
    searched = wanted
  }
}

private struct SearchKey: Hashable {
  var query: String
  var revision: Int
}

// MARK: Find

/// One thing worth a few seconds: what was said, who said it and when. The words are always the
/// recording's own, so a mishearing shows as one.
struct FindCard: View {
  @Environment(Store.self) private var store
  let find: Find
  let open: () -> Void
  let remind: () -> Void
  let dismiss: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: Space.s) {
      HStack(alignment: .firstTextBaseline) {
        Text(heading).font(Typeface.label).foregroundStyle(Palette.secondary)
          .accessibilityAddTraits(.isHeader)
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
          Text("“\(find.text)”").font(.title3).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
          if let context = find.context {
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
      .buttonStyle(.press)
      .accessibilityHint("Opens the moment it was said")
      Button("Remind me", action: remind).buttonStyle(.chip)
    }
    .block()
  }

  private var heading: String {
    let named = find.speaker.flatMap { Segmenter.isAnonymous($0) || store.isOwner($0) ? nil : $0 }
    switch find.kind {
    case .asked: return find.sure ? "\(named ?? "Someone") asked you" : "\(named ?? "Someone") may have asked you"
    case .promised: return find.sure ? "You said you’d do this" : "You may have said you’d do this"
    case .reminder: return "You asked to be reminded"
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

// MARK: Composer

/// The one field: search as you type, ask with Return.
struct Composer<Add: View>: View {
  @Environment(Store.self) private var store
  @Binding var text: String
  var focused: FocusState<Bool>.Binding
  let prompt: String
  let send: () -> Void
  @ViewBuilder var add: Add

  private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  var body: some View {
    VStack(spacing: Space.xs) {
      if let notice = store.notice {
        HStack {
          Text(notice).font(Typeface.meta).foregroundStyle(Palette.secondary).frame(maxWidth: .infinity, alignment: .leading)
          Button("Dismiss", systemImage: "xmark") { store.notice = nil }.labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
        .padding(.horizontal, Space.xs)
      }
      ImportLine().padding(.horizontal, Space.xs)
      if store.recording {
        RecordingBar().transition(.opacity)
      } else {
        HStack(alignment: text.contains("\n") ? .bottom : .center, spacing: 0) {
          if Add.self != EmptyView.self {
            Menu { add } label: {
              Image(systemName: "plus").font(.body.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(minWidth: 44, minHeight: 44).frame(maxHeight: 60).contentShape(Circle())
            }
            .accessibilityLabel("Add")
          }
          TextField(prompt, text: $text, axis: .vertical)
            .lineLimit(1...5)
            .font(Typeface.body)
            // Scales with Dynamic Type, but stops where the field would cover the page.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .focused(focused)
            .submitLabel(.search)
            .padding(.vertical, 11)
            .padding(.leading, Add.self == EmptyView.self ? Space.m : 0)
            .onSubmit(send)
            // A multi-line field turns Return into a new line; here it always asks.
            .onChange(of: text) { _, new in
              guard new.hasSuffix("\n") else { return }
              text = String(new.dropLast())
              send()
            }
          if store.thinking != nil {
            Button { store.cancelReply() } label: { Image(systemName: "stop.fill").frame(width: 44, height: 44) }
              .accessibilityLabel("Stop").buttonStyle(.press)
          } else if !blank {
            Button(action: send) {
              Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.canvas)
                .frame(width: 34, height: 34).background(Palette.ember, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Ask").buttonStyle(.press)
          } else {
            Color.clear.frame(width: 12, height: 44)
          }
        }
        .padding(.horizontal, 3).padding(.vertical, 3)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 25))
      }
    }
    .padding(.horizontal, Space.s)
    .padding(.vertical, Space.xs)
    .animation(Motion.snap, value: store.recording)
    .animation(Motion.fade, value: store.notice)
  }
}

/// The single import status line above the field. Its own view, so stage changes redraw only this
/// line and not the list behind it.
private struct ImportLine: View {
  @Environment(Store.self) private var store
  var body: some View {
    if let line = store.importLine {
      NavigationLink(value: Route.recorder) {
        Status(text: line, symbol: store.batchPaused ? "pause.circle" : "arrow.down.circle", tone: store.batchPaused ? .caution : .live)
          .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
          .contentTransition(.opacity)
      }
      .buttonStyle(.press)
      .accessibilityHint("Opens import settings, where you can pause or stop")
      .animation(Motion.fade, value: line)
      .task(id: importResume) {
        guard store.canProcess, !store.batchPaused, store.batch != nil else { return }
        store.requestProcessing()
      }
    }
  }

  /// Restarts a stalled import when the app can work again. Omits the in-flight flag so
  /// starting the download does not cancel it.
  private var importResume: String {
    [
      store.canProcess, store.recording, store.restoring, store.batchPaused,
      store.batch != nil, store.batch?.downloading == true
    ].map { $0 ? "1" : "0" }.joined()
  }
}

/// Live recording state in place of the composer.
private struct RecordingBar: View {
  @Environment(Store.self) private var store
  var body: some View {
    HStack(spacing: Space.s) {
      Level(value: store.level)
      VStack(alignment: .leading, spacing: 1) {
        Text("Recording").font(Typeface.label)
        if let s = store.recordStart {
          Text(s, style: .timer).font(Typeface.mono).foregroundStyle(Palette.secondary)
        }
      }
      Spacer()
      Button { Task { await store.record() } } label: {
        Label("Stop", systemImage: "stop.fill").font(Typeface.label)
          .foregroundStyle(Palette.canvas)
          .padding(.horizontal, 16).frame(height: 40)
          .background(Palette.ink, in: Capsule())
      }
      .buttonStyle(.press)
    }
    .padding(.horizontal, Space.m)
    .frame(minHeight: 60)
    .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.composer, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: Radius.composer, style: .continuous).strokeBorder(Palette.ember.opacity(0.4)))
    .sensoryFeedback(.start, trigger: store.recording)
    .accessibilityElement(children: .contain)
  }
}

extension View {
  /// Picks audio files and brings them in.
  func audioImporter(_ shown: Binding<Bool>, origin: String? = nil) -> some View { modifier(AudioImporter(shown: shown, origin: origin)) }
}

private struct AudioImporter: ViewModifier {
  @Environment(Store.self) private var store
  @Binding var shown: Bool
  let origin: String?
  func body(content: Content) -> some View {
    content.fileImporter(isPresented: $shown, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result else { return }
      Task {
        for url in urls {
          let scoped = url.startAccessingSecurityScopedResource()
          if let origin { await store.ingest(url, origin: origin, batched: true) } else { await store.ingest(url, batched: true) }
          if scoped { url.stopAccessingSecurityScopedResource() }
        }
      }
    }
  }
}
