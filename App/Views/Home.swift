import SwiftUI
import UniformTypeIdentifiers

/// Your recordings by day, and one field to look something up, ask, or have something done.
struct HomeView: View {
  @Environment(Store.self) private var store
  let open: (Route) -> Void
  @State private var text = ""
  @State private var results = [LibraryHit]()
  @State private var searched = ""
  @State private var importing = false
  @State private var writing = false
  @State private var pendingDelete: Entry?
  @FocusState private var focused: Bool
  @State private var searching = false
  @State private var looking = false
  /// Set while an answer slides over a search, so the page beneath doesn't change on its way out.
  @State private var leaving = false

  private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  /// Whether the page shows a search instead of the recordings. The recordings stay up until the
  /// first results are ready, so the page is never empty in between.
  private var shouldLook: Bool { leaving || (query.isEmpty ? focused && !recentQuestions.isEmpty : !searched.isEmpty) }
  private var empty: Bool { store.launched && store.libraryDays.isEmpty && store.batch == nil }

  var body: some View {
    ZStack {
      // Stays in place behind a search, so coming back finds it as it was left.
      library
        .opacity(store.launched && !looking ? 1 : 0)
        .allowsHitTesting(!looking)
        .accessibilityHidden(looking)
      if looking { lookup.transition(.opacity) }
    }
    // Focus changes switch animation off, so the change is made here instead of read directly.
    .onChange(of: shouldLook) { _, now in withAnimation(Motion.fade) { looking = now } }
    .animation(Motion.fade, value: store.launched)
    .overlay { if empty && query.isEmpty { welcome } }
    .safeAreaBar(edge: .bottom, spacing: 0) {
      Composer(text: $text, focused: $focused, prompt: "Search or ask", cancel: looking && !leaving ? { text = ""; focused = false } : nil, send: ask) {
        Button("Record on this iPhone", systemImage: "mic") { Task { await store.record() } }.disabled(store.busy)
        Button("Import audio", systemImage: "square.and.arrow.down") { importing = true }
        Button("Write a note", systemImage: "note.text") { writing = true }
        Divider()
        if !store.missingAudio.isEmpty { Button("Get missing audio", systemImage: "arrow.down.circle") { open(.audio) } }
        Button("Connect an app", systemImage: "square.grid.2x2") { open(.apps) }
      }
    }
    .onChange(of: SearchKey(query: query, revision: store.revision), initial: true) { if !searching { Task { await search() } } }
    .navigationTitle("Afterthought")
    .navigationBarTitleDisplayMode(.inline)
    .settingsButton()
    .onDisappear { leaving = false }
    .audioImporter($importing)
    .sheet(isPresented: $writing) { NoteSheet() }
    .confirmationDialog(
      "Delete this \(pendingDelete?.kind == .note ? "note" : "recording")?",
      isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) { if let e = pendingDelete { withAnimation(Motion.panel) { store.delete(e) } } }
    } message: {
      Text("Removes it with its transcript, conversations and memories that came only from it. Anything already sent to other apps stays there.")
    }
  }

  /// Recordings by day.
  private var library: some View {
    List {
      quietTop
      ForEach(store.libraryDays) { day in
        Section {
          ForEach(day.entries) { e in row(e) { LibraryRow(e: e) } }
        } header: {
          Text(heading(day)).font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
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
  }

  /// Earlier questions while the field is empty, then what matches as it fills.
  private var lookup: some View {
    List {
      if searched.isEmpty {
        recents
      } else {
        if !Finds.words(query).isEmpty { askRow }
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
  }

  private var recents: some View {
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
    leaving = looking
    text = ""
    focused = false
    open(.chat(store.send(question, in: nil)))
  }

  /// One search at a time. A search under way finishes and shows before the newest words are looked
  /// up, so results keep pace with fast typing instead of waiting for a pause.
  private func search() async {
    searching = true
    defer { searching = false }
    var done: SearchKey?
    while true {
      let wanted = SearchKey(query: query, revision: store.revision)
      if wanted == done { return }
      if wanted.query.isEmpty {
        // Cleared once the page has faded back, so it doesn't empty on the way out.
        while leaving { try? await Task.sleep(for: .milliseconds(100)) }
        if !searched.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
        if query.isEmpty { results = []; searched = "" }
      } else {
        let found = await store.librarySearch(wanted.query)
        if !query.isEmpty { results = found; searched = wanted.query }
      }
      done = wanted
    }
  }
}

private struct SearchKey: Hashable {
  var query: String
  var revision: Int
}

// MARK: Composer

/// The one field: search as you type, ask with Return.
struct Composer<Add: View>: View {
  @Environment(Store.self) private var store
  @Binding var text: String
  var focused: FocusState<Bool>.Binding
  let prompt: String
  /// Leaves a search. While there is one, this takes the place of the add menu.
  var cancel: (() -> Void)? = nil
  let send: () -> Void
  @ViewBuilder var add: Add
  @Environment(\.accessibilityReduceMotion) private var reduce

  private var swap: AnyTransition { reduce ? .opacity : .scale(scale: 0.6).combined(with: .opacity) }
  private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  private func glyph(_ name: String) -> some View {
    Image(systemName: name).font(.body.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(minWidth: 44, minHeight: 44).frame(maxHeight: 60).contentShape(Circle())
  }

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
            ZStack {
              if let cancel {
                Button(action: cancel) { glyph("xmark") }.accessibilityLabel("Cancel search").buttonStyle(.press).transition(swap)
              } else {
                Menu { add } label: { glyph("plus") }.accessibilityLabel("Add").transition(swap)
              }
            }
            .animation(Motion.snap, value: cancel == nil)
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
          ZStack {
            if store.thinking != nil {
              Button { store.cancelReply() } label: { Image(systemName: "stop.fill").frame(width: 44, height: 44) }
                .accessibilityLabel("Stop").buttonStyle(.press).transition(swap)
            } else if !blank {
              Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.canvas)
                  .frame(width: 34, height: 34).background(Palette.ember, in: Circle())
                  .frame(width: 44, height: 44).contentShape(Rectangle())
              }
              .accessibilityLabel("Ask").buttonStyle(.press).transition(swap)
            }
          }
          .frame(width: 44, height: 44)
          .animation(Motion.snap, value: blank)
          .animation(Motion.snap, value: store.thinking != nil)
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
    ZStack { content }.animation(Motion.fade, value: store.importLine == nil)
  }

  @ViewBuilder private var content: some View {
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
