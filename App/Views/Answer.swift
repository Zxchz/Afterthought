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
  @FocusState private var focused: Bool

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
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: Space.l) {
          ForEach(Array(rows.enumerated()), id: \.element.id) { i, m in
            if m.role == .user {
              Question(text: m.text, sentTo: sentTo(rows, at: i), first: i == 0)
            } else {
              Reply(message: m).id(m.id).transition(reduce ? .opacity : .rise)
            }
          }
          Color.clear.frame(height: 1).id("end")
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.m)
      }
      .scrollDismissesKeyboard(.interactively)
      // A first answer reads from the top. Later ones scroll to the newest question.
      .onChange(of: rows.count) { _, n in if n > 2 { withAnimation(reduce ? nil : Motion.panel) { proxy.scrollTo("end", anchor: .bottom) } } }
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
    .navigationTitle("")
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
          .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { store.deleteConversation(c.id) } }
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
  let message: Message

  var body: some View {
    // Only the reply being written reads the live draft, so each streamed word redraws one view.
    let streaming = store.thinking == message.id
    let body = streaming ? (store.drafts[message.id] ?? message.text) : message.text
    VStack(alignment: .leading, spacing: Space.m) {
      if streaming && body.isEmpty {
        HStack(spacing: Space.xs) {
          MemoMark(size: 9, active: true)
          Text("Looking through your recordings").font(Typeface.callout).foregroundStyle(Palette.secondary)
        }
        .accessibilityElement(children: .combine)
      } else if !body.isEmpty {
        Prose(text: body)
      }
      if message.failed {
        Button("Try again") { store.retry(message) }.buttonStyle(.chip).disabled(store.thinking != nil)
      }
      ForEach(message.actions, id: \.self) { ActionCard(id: $0) }
      if !message.citations.isEmpty { Sources(citations: message.citations, quoted: !body.contains("[1]")) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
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
        NavigationLink(value: route(c)) { quote(c, number: quoted ? nil : i + 1) }.buttonStyle(.press)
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
    if c.kind == "app" { return .connection("apple") }
    if let e = store.entry(c.id) {
      if e.kind == .recording { return .recording(e.id) }
      if e.kind == .note { return .note(e.id) }
      if let src = e.source { return .passage(src, e.offset) }
    }
    return .settings
  }
}
