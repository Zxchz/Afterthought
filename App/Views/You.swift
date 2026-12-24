import SwiftUI

/// What the app knows about its owner: what they told it, and what recordings seemed to show.
struct YouView: View {
  @Environment(Store.self) private var store
  @State private var adding = false

  var body: some View {
    let facts = store.memories.filter { $0.status == .confirmed && $0.subject == nil }.sorted { $0.updated > $1.updated }
    let noticed = store.noticed
    List {
      Section {
        if facts.isEmpty {
          note("Tell it what matters to you, like “My sister hates it when I’m late.” It uses this to answer you and to judge what’s worth bringing up.")
        }
        ForEach(facts.prefix(5)) { m in
          NavigationLink(value: Route.fact(m.id)) { Row(m.text, lines: 3) {} }
        }
        Button("Add something", systemImage: "plus") { adding = true }
          .foregroundStyle(Palette.ember).frame(minHeight: 44)
          .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        if store.memories.count > min(facts.count, 5) {
          NavigationLink(value: Route.memory) { Text("Everything it remembers").font(Typeface.callout).foregroundStyle(Palette.ember).frame(minHeight: 36) }
        }
      } header: { header("Things you told it") }
        .listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline)

      if !noticed.isEmpty {
        Section {
          note("These are guesses and can be wrong. They only help decide which insights matter. Remove any that aren’t true.")
          ForEach(noticed) { n in
            Row(n.idea.text, detail: n.heard.map { "Heard " + $0.relative }, lines: 4) {
              Button { withAnimation(Motion.panel) { store.forget(n) } } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Palette.secondary)
                  .frame(width: 44, height: 44).contentShape(Rectangle())
              }
              .buttonStyle(.press).accessibilityLabel("Remove, this is wrong")
            }
          }
        } header: { header("Noticed in recordings") }
        .listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline)
      }
    }
    .plainRows()
    .navigationTitle("You")
    .navigationBarTitleDisplayMode(.inline)
    .sheet(isPresented: $adding) { AddMemory() }
  }

  private func header(_ t: String) -> some View {
    Text(t).font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
  }
  private func note(_ t: String) -> some View {
    Text(t).font(Typeface.callout).foregroundStyle(Palette.secondary).listRowSeparator(.hidden)
  }
}
