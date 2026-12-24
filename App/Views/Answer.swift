import SwiftUI

/// A question and what was found: the answer first, then the words it rests on, one tap from the
/// moment they were said.
struct AnswerView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduce
  let id: String
  @State private var text = ""
  @State private var confirmDelete = false
  /// The height left for reading, so the newest question can always sit at the top of the page.
  @State private var page: CGFloat = 0
  @FocusState private var focused: Bool

  /// A question with everything found for it.
  private struct Exchange: Identifiable {
    let id: String
    var rows: [(index: Int, message: Message)]
  }

  private func exchanges(_ rows: [Message]) -> [Exchange] {
    var out = [Exchange]()
    for (i, m) in rows.enumerated() {
      if m.role == .user || out.isEmpty { out.append(Exchange(id: m.id, rows: [])) }
      out[out.count - 1].rows.append((i, m))
    }
    return out
  }

  private var thread: [Message] {
    var t = store.thread(id)
    if let p = store.pending, p.conversation == id, !t.contains(where: { $0.id == p.id }) { t.append(p) }
    return t
  }

  /// Shown under a question only when an online model answered it, because that is when recordings
  /// left the iPhone.
  private func sentTo(_ rows: [Message], at i: Int) -> String? {
    guard rows[i].role == .user, rows.indices.contains(i + 1), rows[i + 1].role == .assistant else { return nil }
    let label = rows[i + 1].provider?.replacingOccurrences(of: "Using ", with: "") ?? rows[i].provider
    return [ProviderConfig().label, ProviderKind.onDevice.name].contains(label) ? nil : label
  }

  var body: some View {
    let rows = thread
    let asked = exchanges(rows)
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: Space.l) {
          ForEach(asked) { exchange in
            VStack(alignment: .leading, spacing: Space.l) {
              ForEach(exchange.rows, id: \.message.id) { i, m in
                if m.role == .user {
                  Question(text: m.text, sentTo: sentTo(rows, at: i), first: i == 0)
                } else {
                  Reply(message: m)
                }
              }
            }
            .frame(minHeight: asked.count > 1 && exchange.id == asked.last?.id ? page : nil, alignment: .top)
            .id(exchange.id)
          }
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.m)
      }
      .scrollDismissesKeyboard(.interactively)
      .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom - Space.m * 2 } action: { _, now in page = max(0, now) }
      // A new question moves to the top of the page, and its answer fills in below it.
      .onChange(of: asked.count) { old, now in
        guard now > old, old > 0, let newest = asked.last?.id else { return }
        withAnimation(reduce ? nil : Motion.panel) { proxy.scrollTo(newest, anchor: .top) }
      }
    }
    .overlay {
      if rows.isEmpty && store.launched {
        Quiet(title: "This question was deleted").padding(Space.page).frame(maxHeight: .infinity, alignment: .top)
      }
    }
    .safeAreaBar(edge: .bottom, spacing: 0) {
      Composer(text: $text, focused: $focused, prompt: "Ask something else", send: submit) { EmptyView() }
    }
    .canvas()
    .navigationTitle(store.conversations.first { $0.id == id }?.person.map { "About " + $0 } ?? "")
    .toolbarVisibility(.hidden, for: .tabBar)
    .navigationBarTitleDisplayMode(.inline)
    // A solid bar, so earlier questions don't show through behind Back and More.
    .toolbarBackground(.visible, for: .navigationBar)
    .toolbarBackground(Palette.canvas, for: .navigationBar)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          if let last = rows.last(where: { $0.role == .assistant }), !last.text.isEmpty {
            ShareLink(item: last.text) { Label("Share answer", systemImage: "square.and.arrow.up") }
          }
          Button("Delete question", systemImage: "trash", role: .destructive) { confirmDelete = true }
        } label: { Image(systemName: "ellipsis") }
          .accessibilityLabel("More")
      }
    }
    .confirmationDialog("Delete this question and its answers?", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("Delete", role: .destructive) { store.deleteConversation(id); dismiss() }
    } message: {
      Text("Your recordings stay. This can’t be undone.")
    }
  }

  private func submit() {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, store.thinking == nil else { return }
    text = ""
    focused = false
    _ = store.send(t, in: id)
  }
}

/// Everything asked so far, newest first.
struct ChatsView: View {
  @Environment(Store.self) private var store
  var body: some View {
    List {
      ForEach(store.chats) { c in
        NavigationLink(value: Route.chat(c.id)) { Row(c.title, detail: c.updated.relative) }
          .listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline)
          .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(Motion.panel) { store.deleteConversation(c.id) } } }
      }
    }
    .plainRows()
    .overlay {
      if store.chats.isEmpty { Quiet(title: "Nothing asked yet", message: "Questions you ask are kept here on this iPhone.").padding(.horizontal, Space.page) }
    }
    .navigationTitle("Questions")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct Question: View {
  let text: String
  let sentTo: String?
  let first: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: Space.xxs) {
      if !first { Hairline().padding(.bottom, Space.m) }
      Text(text).font(Typeface.title).foregroundStyle(Palette.ink).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      if let sentTo {
        Text("Answered by " + sentTo).font(Typeface.meta).foregroundStyle(Palette.tertiary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct Reply: View {
  @Environment(Store.self) private var store
  @Environment(\.accessibilityReduceMotion) private var reduce
  let message: Message

  var body: some View {
    // Only the reply being written reads the live draft, so each streamed word redraws one view.
    let streaming = store.thinking == message.id
    let body = streaming ? (store.drafts[message.id] ?? message.text) : message.text
    let waiting = streaming && body.isEmpty
    let arrival: AnyTransition = reduce ? .opacity : .rise
    VStack(alignment: .leading, spacing: Space.m) {
      if waiting {
        Looking()
          .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.1))))
      } else if !body.isEmpty {
        Prose(text: body).transition(arrival)
      }
      if message.failed {
        Button("Try again") { store.retry(message) }.buttonStyle(.chip).disabled(store.thinking != nil)
      }
      if let app = message.lookUpIn.flatMap({ id in store.connections.first { $0.id == id } }), app.lookUp != true {
        VStack(alignment: .leading, spacing: Space.xs) {
          Text("It may need to look things up in \(app.name). Adding or changing anything there still waits for you.")
            .font(Typeface.callout).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
          Button("Let it look in \(app.name)") { store.allowLookUp(in: app.id, retrying: message) }.buttonStyle(.chip).disabled(store.thinking != nil)
        }
      }
      ForEach(message.actions, id: \.self) { ActionCard(id: $0).transition(arrival) }
      let waiting = message.actions.compactMap { store.entry($0) }.filter(store.quick)
      if waiting.count > 1 {
        Button("Approve all \(waiting.count)") { for e in waiting { store.approve(e) } }.buttonStyle(.primary)
      }
      if !message.citations.isEmpty { Sources(citations: message.citations, quoted: !body.contains("[1]")).transition(arrival) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .animation(Motion.arrive, value: waiting)
    .animation(Motion.arrive, value: message.citations.count)
  }
}

/// Shown only once a wait is long enough to notice, so a quick answer doesn't flash it first.
private struct Looking: View {
  @State private var shown = false
  var body: some View {
    HStack(spacing: Space.xs) {
      MemoMark(size: 9, active: true)
      Text("Looking through your recordings").font(Typeface.callout).foregroundStyle(Palette.secondary)
    }
    .accessibilityElement(children: .combine)
    .opacity(shown ? 1 : 0)
    .task {
      try? await Task.sleep(for: .milliseconds(350))
      withAnimation(Motion.fade) { shown = true }
    }
  }
}

/// The words an answer rests on. The strongest is always in sight; the rest are one tap away. When
/// the answer is only the words themselves, all of them show.
private struct Sources: View {
  @Environment(Store.self) private var store
  let citations: [Citation]
  let quoted: Bool
  @State private var open = false

  var body: some View {
    let shown = quoted || open ? citations : Array(citations.prefix(1))
    VStack(alignment: .leading, spacing: Space.xs) {
      ForEach(Array(shown.enumerated()), id: \.element.id) { i, c in
        NavigationLink(value: route(c)) { quote(c, number: quoted ? nil : i + 1) }.buttonStyle(.press).zoomSource(route(c))
      }
      if shown.count < citations.count {
        Button(citations.count == 2 ? "1 more source" : "\(citations.count - 1) more sources") { withAnimation(Motion.snap) { open = true } }
          .font(Typeface.label).foregroundStyle(Palette.ember).frame(minHeight: 44).buttonStyle(.press)
      }
    }
  }

  private func quote(_ c: Citation, number: Int?) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if let words = c.quote, !words.isEmpty {
        Text(Self.turns(words, best: store.entry(c.id)?.text)).font(Typeface.callout)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
        if let number { Text("[\(number)]").font(Typeface.mono).foregroundStyle(Palette.tertiary) }
        Text([c.kind == "span" ? store.entry(store.entry(c.id)?.source).map(store.title(of:)) ?? c.label : c.label, c.detail].filter { !$0.isEmpty }.joined(separator: " · "))
          .font(Typeface.meta).foregroundStyle(Palette.secondary)
        Spacer(minLength: Space.xs)
        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.tertiary).accessibilityHidden(true)
      }
    }
    .multilineTextAlignment(.leading)
    .frame(maxWidth: .infinity, alignment: .leading)
    .block(padding: Space.s)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityHint("Opens the moment it was said")
  }

  /// One turn to a line, with the line that matched standing out from what was said around it.
  private static func turns(_ text: String, best: String?) -> AttributedString {
    var out = AttributedString()
    let lines = text.split(separator: "\n")
    let marked = lines.firstIndex { line in best.map { line.hasSuffix($0) } ?? false }
    for (i, line) in lines.enumerated() {
      if i > 0 { out += AttributedString("\n") }
      var turn = AttributedString(line)
      // What was noticed about a quote sits under it, in the app's voice.
      let note = marked == nil && i > 0 && lines[i - 1].hasSuffix("”")
      turn.foregroundColor = (marked == nil && !note) || marked == i ? Palette.ink : Palette.secondary
      if marked == i { turn.inlinePresentationIntent = .stronglyEmphasized }
      out += turn
    }
    return out
  }

  private func route(_ c: Citation) -> Route {
    if c.kind == "memory" { return .fact(c.id) }
    if c.kind == "chat" { return .chatSource(c.id) }
    if c.kind == "topic" { return .topic(c.id) }
    if c.kind == "app" { return .connection(store.connections.first { $0.kind == .apple }?.id ?? "apple") }
    if c.kind.hasPrefix("app:") { return .connection(String(c.kind.dropFirst(4))) }
    if let e = store.entry(c.id) {
      if e.kind == .recording { return .recording(e.id) }
      if e.kind == .note { return .note(e.id) }
      if let src = e.source { return .moment(src, e.offset) }
    }
    return .settings
  }
}
