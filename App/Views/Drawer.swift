import SwiftUI

struct Drawer: View {
  @Environment(Store.self) private var store
  @Binding var conversation: String?
  let go: (Route) -> Void
  let select: (String?) -> Void
  /// Symbol column and initial scale with text, so large sizes never clip them.
  @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 24
  @ScaledMetric(relativeTo: .body) private var avatar: CGFloat = 30
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var deleting: Conversation?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: Space.xs) {
        MemoMark(size: 9)
        Text("Afterthought").font(Typeface.headline).hyphenationOff()
      }
      .padding(.horizontal, Space.page)
      .padding(.top, Space.s)
      .padding(.bottom, Space.l)

      ScrollView {
      VStack(alignment: .leading, spacing: 2) {
        item("New chat", "square.and.pencil") { select(nil) }
        item("Library", "waveform") { go(.library) }
        item("People", "person.2") { go(.people) }
        item("Memory", "circle.dotted.circle", count: store.suggestedMemories) { go(.memory) }
        item("Activity", "tray", count: store.attention.count) { go(.activity) }
        item("Apps", "square.grid.2x2") { go(.apps) }
      }
      .padding(.horizontal, Space.xs)

      SectionLabel("Chats").padding(.horizontal, Space.page).padding(.top, Space.xl).padding(.bottom, Space.xs)
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(store.chats) { c in
            Button { select(c.id) } label: {
              Text(c.title)
                .font(Typeface.callout)
                .foregroundStyle(c.id == conversation ? Palette.ink : Palette.secondary)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, Space.s)
                .background(c.id == conversation ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .contextMenu {
              Button("Delete chat", systemImage: "trash", role: .destructive) { deleting = c }
            }
          }
          if store.conversations.isEmpty {
            Text("Your chats with Afterthought appear here.")
              .font(Typeface.meta).foregroundStyle(Palette.tertiary).padding(.horizontal, Space.s)
          }
        }
        .padding(.horizontal, Space.xs)
      }
      .scrollIndicators(.hidden)

      Hairline()
      Button { go(.settings) } label: {
        HStack(spacing: Space.s) {
          Text(String((store.name.isEmpty ? "You" : store.name).prefix(1)).uppercased())
            .font(Typeface.label).foregroundStyle(Palette.canvas)
            .frame(width: avatar, height: avatar).background(Palette.secondary, in: Circle())
          Text(store.name.isEmpty ? "Settings" : store.name).font(Typeface.body).hyphenationOff()
          Spacer()
          if store.backup.failure != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.caution) }
          Image(systemName: "gearshape").foregroundStyle(Palette.secondary)
        }
        .padding(.horizontal, Space.page)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
      }
      .buttonStyle(.press)
      .accessibilityLabel(store.backup.failure == nil ? "Settings" : "Settings, backup needs attention")
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Palette.canvas)
    .confirmationDialog("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { c in
      Button("Delete chat", role: .destructive) { delete(c) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("The conversation is removed from this iPhone. This can’t be undone.")
    }
  }

  private func item(_ title: String, _ symbol: String, count: Int? = nil, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: Space.s) {
        Image(systemName: symbol).frame(width: symbolWidth).foregroundStyle(Palette.secondary)
        Text(title).font(Typeface.body).foregroundStyle(Palette.ink)
          .lineLimit(1).hyphenationOff()
        Spacer()
        if let count, count > 0 {
          Text("\(count)").font(Typeface.mono).foregroundStyle(Palette.secondary)
        }
      }
      .padding(.horizontal, Space.s)
      .frame(minHeight: 46)
      .contentShape(Rectangle())
    }
    .buttonStyle(.press)
  }

  private func delete(_ c: Conversation) {
    store.deleteConversation(c.id)
    if conversation == c.id { conversation = nil }
  }
}

private extension View {
  /// Single-word labels must never break mid-word at large text sizes.
  /// Shrinks a long word to fit rather than letting the layout hyphenate it.
  /// One-word labels shrink to fit instead of breaking mid-word at large text sizes.
  func hyphenationOff() -> some View { self.lineLimit(1).minimumScaleFactor(0.5) }
}
