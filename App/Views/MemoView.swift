import SwiftUI
import UniformTypeIdentifiers

/// The home screen: a conversation with Memo. Capture, approvals and recent context live here so
/// the everyday loop never leaves this screen.
struct MemoView: View {
  @Environment(Store.self) private var store
  @Binding var conversation: String?
  let openDrawer: () -> Void
  @State private var text = ""
  @State private var importing = false
  @State private var example = false
  @State private var writingNote = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  @FocusState private var focused: Bool

  private var thread: [Message] {
    var t = store.thread(conversation)
    if let p = store.pending, p.conversation == conversation, !t.contains(where: { $0.id == p.id }) { t.append(p) }
    return t
  }
  /// The model goes under the question it answered, once a model is answering it. Replies made
  /// without one (a saved fact, a typed rule) show none. Messages sent before 0.5 kept the label
  /// on the reply only, so theirs comes from the reply.
  private func modelLabel(_ rows: [Message], at i: Int) -> String? {
    guard rows[i].role == .user, rows.indices.contains(i + 1), rows[i + 1].role == .assistant else { return nil }
    let reply = rows[i + 1]
    guard reply.provider != nil || store.thinking == reply.id else { return nil }
    return rows[i].provider ?? reply.provider.map { $0.replacingOccurrences(of: "Using ", with: "") }
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        if thread.isEmpty, let person = store.conversations.first(where: { $0.id == conversation })?.person {
          PersonStart(name: person, ask: { submit($0) })
            .padding(.horizontal, Space.page)
            .padding(.top, Space.l)
        } else if thread.isEmpty && !store.launched {
          // Until the first read finishes, show nothing rather than an empty-library state.
          Color.clear.frame(height: 1)
        } else if thread.isEmpty {
          Home(importAudio: { importing = true }, draft: { text = "Remind me to "; focused = true }, example: { example = true }, ask: { submit($0) })
            .padding(.horizontal, Space.page)
            .padding(.top, Space.l)

        } else {
          LazyVStack(alignment: .leading, spacing: Space.xl) {
            let rows = thread
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, m in
              Bubble(message: m, model: modelLabel(rows, at: i)).id(m.id).transition(reduce ? .opacity : .rise)
            }
            Color.clear.frame(height: 1).id("end")
          }
          .padding(.horizontal, Space.page)
          .padding(.vertical, Space.l)
          
        }
      }
      .scrollDismissesKeyboard(.interactively)
      .defaultScrollAnchor(thread.isEmpty ? .top : .bottom)
      // Streaming text grows the content many times a second; keep the bottom pinned by anchor
      // instead of scrolling on every token.
      .defaultScrollAnchor(.bottom, for: .sizeChanges)
      .onChange(of: thread.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
      .onChange(of: conversation) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) { composer }
    .canvas()
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button(action: openDrawer) { Image(systemName: "line.3.horizontal") }
          .accessibilityLabel("Menu")
      }
      ToolbarItem(placement: .principal) {
        NavigationLink(value: Route.intelligence) {
        VStack(spacing: 1) {
          Text("Afterthought").font(Typeface.headline).lineLimit(1)
          HStack(spacing: 3) {
            Text(store.provider.label).lineLimit(1)
            Image(systemName: "chevron.down").imageScale(.small)
          }.font(Typeface.caption).foregroundStyle(Palette.secondary)
        }
        }
        .frame(maxWidth: 175)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("Choose intelligence, " + store.provider.label)
      }
      ToolbarItem(placement: .topBarTrailing) {
        if conversation == nil {
          NavigationLink(value: Route.library) { Image(systemName: "books.vertical") }
            .accessibilityLabel("Library")
        } else {
          Button { conversation = nil } label: { Image(systemName: "square.and.pencil") }
            .accessibilityLabel("New conversation")
        }
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result else { return }
      Task {
        for url in urls {
          let scoped = url.startAccessingSecurityScopedResource()
          await store.ingest(url, batched: true)
          if scoped { url.stopAccessingSecurityScopedResource() }
        }
      }
    }
    .sheet(isPresented: $example) { ExampleView() }
    .sheet(isPresented: $writingNote) { NoteSheet() }

  }

  private func submit(_ prompt: String) {
    let t = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, store.thinking == nil else { return }
    text = ""
    conversation = store.send(t, in: conversation)
  }

  // MARK: Composer

  private var composer: some View {
    VStack(spacing: Space.xs) {
      if let notice = store.notice {
        HStack {
        Text(notice).font(Typeface.meta).foregroundStyle(Palette.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
        Button("Dismiss", systemImage: "xmark") { store.notice = nil }
          .labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
      }
      ImportLine()
      if store.recording {
        RecordingBar()
          .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottom)))
      } else {
        HStack(alignment: .bottom, spacing: Space.xs) {
          Menu {
            Button("Import recordings", systemImage: "square.and.arrow.down") { importing = true }
            NavigationLink(value: Route.recorder) { Label("NotePin imports", systemImage: "folder") }
            Button("Write a note", systemImage: "note.text") { writingNote = true }
          } label: {
            Image(systemName: "plus")
              .font(.system(size: 17, weight: .medium))
              .frame(width: 44, height: 44)
              .contentShape(Circle())
          }
          .accessibilityLabel("Add")


          TextField("Ask Afterthought", text: $text, axis: .vertical)
            .lineLimit(1...6)
            .font(Typeface.body)
            // Scales with Dynamic Type, but stops where six lines would cover the conversation.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .focused($focused)
            .padding(.vertical, 11)
            .submitLabel(.send)
            .onSubmit { submit(text) }

          Group {
            if store.thinking != nil {
              Button { store.cancelReply() } label: {
                Image(systemName: "stop.fill").frame(width: 44, height: 44)
              }.accessibilityLabel("Stop reply")
            } else if text.trimmingCharacters(in: .whitespaces).isEmpty {
              Button { Task { await store.record() } } label: {
                Image(systemName: "mic.fill")
                  .font(.system(size: 15, weight: .semibold))
                  .foregroundStyle(Palette.ember)
                  .frame(width: 36, height: 36)
                  .background(Palette.fill, in: Circle())
                  .frame(width: 44, height: 44).contentShape(Rectangle())
              }
              .accessibilityLabel("Record")
              .disabled(store.busy)
            } else {
              Button { submit(text) } label: {
                Image(systemName: "arrow.up")
                  .font(.system(size: 15, weight: .bold))
                  .foregroundStyle(Palette.canvas)
                  .frame(width: 36, height: 36)
                  .background(Palette.ember, in: Circle())
                  .frame(width: 44, height: 44).contentShape(Rectangle())
              }
              .accessibilityLabel("Send")
              .disabled(store.thinking != nil)
            }
          }
          .buttonStyle(.press)
          .frame(minWidth: 44, minHeight: 44)
          .contentShape(Rectangle())

        }

        .padding(.leading, Space.xxs)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.composer, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.composer, style: .continuous).strokeBorder(Palette.hairline))
      }
    }
    .padding(.horizontal, Space.s)
    .padding(.top, Space.xs)
    .padding(.bottom, Space.xs)
    .background(Palette.canvas)
    .animation(Motion.snap, value: store.recording)
    .animation(Motion.fade, value: store.notice)
  }
}

/// The single import status line above the composer. Its own view, so stage changes redraw
/// only this line and not the conversation or Home behind it.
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

// MARK: Home

private struct Home: View {
  @Environment(Store.self) private var store
  let importAudio: () -> Void
  let draft: () -> Void
  let example: () -> Void
  let ask: (String) -> Void
  /// Home staggers in once per launch, not every time it comes back into view.
  private static var played = false
  @State private var shown = Home.played

  private var greeting: String {
    let hour = Calendar.current.component(.hour, from: Date())
    let part = (5..<12).contains(hour) ? "Good morning" : (12..<18).contains(hour) ? "Good afternoon" : "Good evening"
    return store.name.isEmpty ? part : part + ", " + store.name
  }

  var body: some View {
    let recent = Array(store.rows.lazy.filter { $0.kind == .recording || $0.kind == .note }.prefix(3))
    // Conversations are what people remember, so they lead. Recordings still processing show as such.
    let conversations = store.recentTopics
    let unorganized = recent.filter { e in e.kind == .note || store.topics(in: e.id).isEmpty }
    let review = store.attention.count
    let empty = recent.isEmpty && store.attention.isEmpty && store.memories.isEmpty
    VStack(alignment: .leading, spacing: Space.xl) {
      VStack(alignment: .leading, spacing: Space.xs) {
        Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
          .font(Typeface.label).foregroundStyle(Palette.secondary)
        Text(empty ? "Meet Afterthought" : greeting).font(.title.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
        if empty {
          Text("Ask about what you heard, find any moment and see what’s coming up.")
            .font(Typeface.body).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }.padding(.top, Space.s)
      .entrance(shown)

      if empty {
        VStack(spacing: 0) {
          if store.folderName == nil {
          NavigationLink(value: Route.recorder) {
            StartRow("Set up NotePin imports", "folder.badge.plus", detail: "Automatically pick up new audio from Files")
          }
          Hairline()
          }
          Button(action: importAudio) { StartRow("Import recordings", "square.and.arrow.down") }
          Hairline()
          Button(action: draft) { StartRow("Type a task", "checklist") }
          Hairline()
          Button(action: example) { StartRow("Try an example", "play.circle") }
        }.buttonStyle(.press)
      }

      if !empty { Heard(ask: ask).entrance(shown, delay: 0.1) }

      if store.folderName != nil && (store.folderPaused || store.checkingFolder || recent.isEmpty || store.folderStatus?.contains("waiting") == true || store.folderStatus?.contains("unavailable") == true) {
        NavigationLink(value: Route.recorder) {
          StartRow("NotePin imports", "folder", detail: store.folderPaused ? "Paused" : store.checkingFolder ? "Checking folder…" : store.folderStatus)
        }.buttonStyle(.press)
      }
      // One line, not a stack of cards. Evidence, edits and approvals stay in Activity.
      if review > 0 {
        NavigationLink(value: Route.activity) {
          StartRow(review == 1 ? "1 request to review" : "\(review) requests to review", "tray",
                   detail: "Nothing is sent until you approve")
        }.buttonStyle(.press)
      }
      if let receipt = store.entry(store.latestReceipt), receipt.state == .verified {
        NavigationLink(value: Route.action(receipt.id)) {
          HStack(spacing: Space.xs) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.positive)
            Text(receipt.text).font(Typeface.callout).lineLimit(2)
            Spacer()
            Text("Verified").font(Typeface.label).foregroundStyle(Palette.secondary)
            Image(systemName: "chevron.right").font(.caption)
          }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.press)
      }
      if let id = store.scanning, let e = store.entry(id) {
        NavigationLink(value: Route.recording(id)) {
          HStack(spacing: Space.s) {
            MemoMark(size: 8, active: true)
            VStack(alignment: .leading, spacing: 2) {
              Text(e.text).font(Typeface.body.weight(.medium)).lineLimit(1)
              ScanProgress()
            }
            Spacer(minLength: 0)
          }
          .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine)
      }
      if !conversations.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Text("Recent conversations").font(Typeface.headline)
            Spacer()
            NavigationLink("Library", value: Route.library).font(Typeface.label).foregroundStyle(Palette.ember).buttonStyle(.press)
          }
          .padding(.bottom, Space.xxs)
          ForEach(conversations) { t in
            NavigationLink(value: Route.topic(t.id)) { TopicRow(topic: t, showDate: true) }.buttonStyle(.press)
            if t.id != conversations.last?.id { Hairline() }
          }
        }
        .entrance(shown, delay: 0.2)
      }
      let others = unorganized.filter { $0.id != store.scanning }
      if !others.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          if conversations.isEmpty { Text("Recent").font(Typeface.headline).padding(.bottom, Space.xs) }
          ForEach(others) { e in
            NavigationLink(value: e.kind == .recording ? Route.recording(e.id) : Route.note(e.id)) {
              LibraryRow(e: e)
            }.buttonStyle(.press)
            if e.id != others.last?.id { Hairline() }
          }
        }
      }
      if !empty && review == 0 && recent.isEmpty {
        NavigationLink(value: Route.library) { StartRow("Add a recording or note", "plus.circle") }.buttonStyle(.press)
      }
      let suggestions = store.suggestedMemories
      if suggestions > 0 {
        NavigationLink(value: Route.memory) {
          StartRow(suggestions == 1 ? "Review a suggested memory" : "Review \(suggestions) suggested memories", "circle.dotted.circle")
        }.buttonStyle(.press)
      } else if store.memories.contains(where: { $0.status == .confirmed }) {
        Button { ask("What do you remember about me?") } label: {
          StartRow("What do you remember about me?", "text.bubble")
        }.buttonStyle(.press)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
    .onAppear {
      Home.played = true
      shown = true
    }
  }
}

/// What Memo noticed in recent recordings: questions worth asking, dates that were mentioned and
/// what someone asked of you. Everything links to the moment it was said. Found without a model.
private struct Heard: View {
  @Environment(Store.self) private var store
  let ask: (String) -> Void

  var body: some View {
    let questions = store.suggestedQuestions()
    let coming = store.comingUp()
    let asks = store.openAsks()
    if !questions.isEmpty || !coming.isEmpty || !asks.isEmpty {
      VStack(alignment: .leading, spacing: Space.xl) {
        if !questions.isEmpty {
          VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(questions, id: \.self) { q in
              Button { ask(q) } label: {
                HStack(spacing: Space.xs) {
                  Image(systemName: "sparkle").font(.footnote.weight(.semibold)).foregroundStyle(Palette.ember)
                    .accessibilityHidden(true)
                  Text(q).font(Typeface.callout.weight(.medium)).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                  Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                .frame(minHeight: 44)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .contentShape(Rectangle())
              }
              .buttonStyle(.press)
              .accessibilityHint("Asks Afterthought")
            }
          }
        }
        if !coming.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            Text("Coming up").font(Typeface.headline).padding(.bottom, Space.xxs)
              .accessibilityAddTraits(.isHeader)
            ForEach(coming) { h in
              NavigationLink(value: Route.passage(h.recording.id, h.item.offset)) { HeardRow(heard: h) }
                .buttonStyle(.press)
              if h.id != coming.last?.id { Hairline() }
            }
          }
        }
        if !asks.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            Text("Follow-ups").font(Typeface.headline).padding(.bottom, Space.xxs)
              .accessibilityAddTraits(.isHeader)
            ForEach(asks) { h in
              NavigationLink(value: Route.passage(h.recording.id, h.item.offset)) { HeardRow(heard: h) }
                .buttonStyle(.press)
              if h.id != asks.last?.id { Hairline() }
            }
          }
        }
      }
    }
  }
}

/// One heard date, ask or promise: a small calendar tile or symbol, the label, and where it was said.
struct HeardRow: View {
  @Environment(Store.self) private var store
  let heard: HeardItem
  /// Off inside the recording itself, where its title would repeat.
  var showSource = true
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let item = heard.item
    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(spacing: Space.s))
    layout {
      if let date = item.date, typeSize.isAccessibilitySize {
        // A fixed tile can't hold accessibility sizes; the date reads as text instead.
        Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
          .font(Typeface.meta.weight(.semibold)).foregroundStyle(Palette.ember)
          .accessibilityHidden(true)
      } else if let date = item.date {
        VStack(spacing: 0) {
          Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
            .font(.caption2.weight(.semibold)).foregroundStyle(Palette.ember)
          Text(date.formatted(.dateTime.day())).font(.title3.weight(.semibold).monospacedDigit())
            .foregroundStyle(Palette.ink)
        }
        .frame(width: 40, height: 44)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
      } else if !typeSize.isAccessibilitySize {
        Image(systemName: item.sort == .promise ? "arrow.uturn.right" : "person.wave.2")
          .font(.body).foregroundStyle(Palette.ember)
          .frame(width: 40, height: 44)
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(Typeface.body.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        Text(detail).font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
      }
      Spacer(minLength: 0)
    }
    .padding(.vertical, Space.s)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel([title, heard.item.date.map { $0.formatted(.dateTime.weekday(.wide).month(.wide).day()) }, detail]
      .compactMap { $0 }.joined(separator: ", "))
    .accessibilityHint("Opens the moment it was said")
  }

  /// The tile already shows the date, so the title is just what happens.
  private var title: String { heard.item.label }

  private var detail: String {
    let item = heard.item
    let who: String? = item.sort == .promise ? "You said" : item.speaker.map { store.isOwner($0) ? "You" : $0 }
    return [item.date.map(Self.relative), who, showSource ? heard.recording.text : nil, Entry.stamp(item.offset)]
      .compactMap { $0 }.joined(separator: " · ")
  }

  static func relative(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "Today" }
    if calendar.isDateInTomorrow(date) { return "Tomorrow" }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: date)).day ?? 0
    return days > 0 && days < 14 ? "In \(days) days" : date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// The start of a chat about one person: says what Memo will draw on and offers plain questions.
private struct PersonStart: View {
  @Environment(Store.self) private var store
  let name: String
  let ask: (String) -> Void
  var body: some View {
    let heard = store.conversations(with: name).count
    VStack(alignment: .leading, spacing: Space.l) {
      VStack(alignment: .leading, spacing: Space.xs) {
        Text("About \(name)").font(Typeface.title)
        Text(heard == 0
          ? "Afterthought will use what you’ve confirmed about \(name). No recorded conversations name them yet."
          : "Afterthought will use what you’ve confirmed and what \(name) said in \(heard == 1 ? "1 conversation" : "\(heard) conversations"). It reports what was said and won’t guess how anyone feels.")
          .font(Typeface.meta).foregroundStyle(Palette.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      VStack(spacing: 0) {
        ForEach(["What have \(name) and I talked about recently?", "Did \(name) ask me to do anything?", "What plans did we make?"], id: \.self) { q in
          Button { ask(q) } label: { StartRow(q, "text.bubble") }
            .buttonStyle(.plain)
          Divider()
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct StartRow: View {
  let title: String
  let symbol: String
  var detail: String?
  init(_ title: String, _ symbol: String, detail: String? = nil) {
    self.title = title; self.symbol = symbol; self.detail = detail
  }
  var body: some View {
    HStack(spacing: Space.s) {
      Image(systemName: symbol).frame(width: 26).foregroundStyle(Palette.ember).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(Typeface.body.weight(.medium))
        if let detail { Text(detail).font(Typeface.meta).foregroundStyle(Palette.secondary) }
      }
      Spacer(minLength: 0)
      Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.tertiary)
    }
    .multilineTextAlignment(.leading).padding(.vertical, Space.m).contentShape(Rectangle())
  }
}

// MARK: Messages

private struct Bubble: View {
  @Environment(Store.self) private var store
  let message: Message
  var model: String?

  var body: some View {
    if message.role == .user {
      VStack(alignment: .trailing, spacing: Space.xs) {
        HStack {
          Spacer(minLength: 48)
          Text(message.text)
            .font(Typeface.body)
            .foregroundStyle(Palette.ink)
            .textSelection(.enabled)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        if let model {
          Text(model)
            .font(Typeface.caption).foregroundStyle(Palette.tertiary)
            .multilineTextAlignment(.trailing)
            .padding(.trailing, 14)
            .accessibilityLabel("Sent to " + model)
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    } else {
      VStack(alignment: .leading, spacing: Space.s) {
        // Only the reply being written reads the live draft, so each streamed word redraws one
        // bubble instead of every message in the chat.
        let streaming = store.thinking == message.id
        let body = streaming ? (store.drafts[message.id] ?? message.text) : message.text
        if streaming && body.isEmpty {
          HStack(spacing: Space.xs) {
            MemoMark(size: 9, active: true)
            Text("Thinking").font(Typeface.callout).foregroundStyle(Palette.secondary)
          }
          .accessibilityLabel("Afterthought is thinking")
        } else if !body.isEmpty {
          Prose(text: body)
        }
        if message.failed {
          HStack(spacing: Space.s) {
            Status(text: "Didn’t finish", symbol: "exclamationmark.circle", tone: .critical)
            Button("Try again") { store.retry(message) }.font(Typeface.label).buttonStyle(.press)
          }
        }
        ForEach(message.actions, id: \.self) { id in ActionCard(id: id) }
        if !message.citations.isEmpty { Sources(citations: message.citations) }
        // Older replies also listed memories they only read; a save always has this chat as a source.
        let saved = message.used.isEmpty ? [] : store.memories.filter { m in message.used.contains(m.id) && m.sources.contains { $0.label == "Chat" } }
        if !saved.isEmpty {
          NavigationLink(value: saved.count == 1 ? Route.fact(saved[0].id) : Route.memory) {
            Status(text: saved.contains(where: { $0.status == .suggested }) ? "Review suggested memory" : "Saved to memory", symbol: "circle.dotted.circle", tone: .neutral)
          }
          .buttonStyle(.press)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// Numbered sources under an answer. Each opens the recording, note or memory it came from.
private struct Sources: View {
  @Environment(Store.self) private var store
  let citations: [Citation]
  @State private var open = false
  var body: some View {
    VStack(alignment: .leading, spacing: Space.xs) {
      Button {
        withAnimation(Motion.snap) { open.toggle() }
      } label: {
        HStack(spacing: 4) {
          Text(citations.count == 1 ? "1 source" : "\(citations.count) sources")
          Image(systemName: "chevron.right").imageScale(.small).rotationEffect(.degrees(open ? 90 : 0))
        }
        .font(Typeface.label).foregroundStyle(Palette.secondary)
        .frame(minHeight: 44).contentShape(Rectangle())
      }
      .buttonStyle(.press)
      .accessibilityHint(open ? "Hides sources" : "Shows sources")
      if open {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(citations.enumerated()), id: \.element.id) { i, c in
            NavigationLink(value: route(c)) {
              HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("\(i + 1)").font(Typeface.mono).foregroundStyle(Palette.tertiary).frame(width: 16, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                  Text(c.label).font(Typeface.callout).foregroundStyle(Palette.ink).lineLimit(1)
                  Text(c.detail).font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
              }
              .padding(.vertical, 8)
              .contentShape(Rectangle())
            }
            .buttonStyle(.press)
          }
        }
        .transition(.opacity)
      }
    }
  }
  private func route(_ c: Citation) -> Route {
    if c.kind == "memory" { return .fact(c.id) }
    if c.kind == "chat" { return .chatSource(c.id) }
    if c.kind == "topic" { return .topic(c.id) }
    if c.kind == "app" { return .connection("apple") }
    if let e = store.entry(c.id) {
      if e.kind == .recording { return .recording(e.id) }
      if e.kind == .note { return .note(e.id) }
      if let src = e.source { return .passage(src, e.offset) }
    }
    return .library
  }
}

/// A plain note. Notes are searchable and feed Memo's memory like recordings do.
struct NoteSheet: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool
  var body: some View {
    NavigationStack {
      TextEditor(text: $text)
        .font(Typeface.body)
        .focused($focused)
        .scrollContentBackground(.hidden)
        .padding(.horizontal, Space.page - 5)
        .canvas()
        .navigationTitle("New note")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Save") {
              let note = Entry(kind: .note, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
              if store.commit([note]) { dismiss() }
            }
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
        .onAppear { focused = true }
    }
    .presentationDragIndicator(.visible)
  }
}
