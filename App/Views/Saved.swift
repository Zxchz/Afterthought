import SwiftUI

/// What the owner asked and what they told the app, in one place.
struct SavedView: View {
  @Environment(Store.self) private var store
  let open: (Route) -> Void
  @State private var adding = false

  var body: some View {
    let facts = store.memories.filter { $0.status == .confirmed && $0.subject == nil }.sorted { $0.updated > $1.updated }
    List {
      Section {
        if store.chats.isEmpty { empty("What you ask is kept here.") }
        ForEach(store.chats.prefix(5)) { c in
          NavigationLink(value: Route.chat(c.id)) { Row(c.title, detail: [c.person.map { "About " + $0 }, c.updated.relative].compactMap { $0 }.joined(separator: " · ")) }
            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(Motion.panel) { store.deleteConversation(c.id) } } }
        }
        if store.chats.count > 5 { more("All \(store.chats.count) questions", .chats) }
      } header: { header("Questions") }
        .listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline)

      Section {
        if facts.isEmpty { empty("Tell it something once, like “I’m allergic to peanuts”, and answers will take it into account.") }
        ForEach(facts.prefix(5)) { m in
          NavigationLink(value: Route.fact(m.id)) { Row(m.text, lines: 3) }
        }
        Button("Add something", systemImage: "plus") { adding = true }
          .foregroundStyle(Palette.ember).frame(minHeight: 44)
          .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        if store.memories.count > min(facts.count, 5) { more("Everything it remembers", .memory) }
      } header: { header("Things you told it") }
        .listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline)
    }
    .plainRows()
    .navigationTitle("Saved")
    .navigationBarTitleDisplayMode(.inline)
    .settingsButton()
    .sheet(isPresented: $adding) { AddMemory() }
  }

  private func header(_ t: String) -> some View {
    Text(t).font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
  }
  private func empty(_ t: String) -> some View {
    Text(t).font(Typeface.callout).foregroundStyle(Palette.secondary).listRowSeparator(.hidden)
  }
  private func more(_ t: String, _ r: Route) -> some View {
    NavigationLink(value: r) { Text(t).font(Typeface.callout).foregroundStyle(Palette.ember).frame(minHeight: 36) }
  }
}
