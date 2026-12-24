import SwiftUI

// MARK: People

/// People the owner has named or added. Each page gathers what the owner knows about them, their
/// conversations and questions about them. Nothing here is inferred about anyone.
struct PeopleView: View {
  @Environment(Store.self) private var store
  let open: (Route) -> Void
  @State private var adding = false
  @AppStorage("voices.enabled") private var voices = false
  @State private var query = ""

  @State private var results = [String]()
  @State private var searching = false
  @State private var documents = [String: [String]]()
  @State private var generation = 0

  var body: some View {
    let all = store.people
    let people = query.isEmpty ? all : results.compactMap { name in all.first { $0.name == name } }
    List {
      if !store.voiceQueue.isEmpty {
        ProgressView("Checking your voice · \(store.voiceQueue.count) recordings left")
      }
      if query.isEmpty {
        NavigationLink(value: Route.you) {
          HStack(spacing: Space.s) {
            Initial(name: store.ownerName ?? "You")
            VStack(alignment: .leading, spacing: 3) {
              Text("You").font(Typeface.body.weight(.medium)).foregroundStyle(Palette.ink)
              Text("What Afterthought knows about you").font(Typeface.meta).foregroundStyle(Palette.secondary)
            }
          }
          .padding(.vertical, 6)
          .accessibilityElement(children: .combine)
        }
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        if all.isEmpty {
          Quiet(
            title: "No one else here yet",
            message: "Add someone, or tap a speaker label such as “Speaker 2” in a recording to say who it is. Their conversations gather here, and you can ask about them.",
            action: "Add someone", perform: { adding = true }
          )
          .padding(.top, Space.l).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
      }
      if searching { ProgressView("Searching people") }
      else if !query.isEmpty && people.isEmpty { Text("No matches in people, memories or conversations.") }
      if !people.isEmpty {
        Section {
          ForEach(people) { p in
            NavigationLink(value: Route.person(p.name)) { PersonRow(person: p) }
          }
        }
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(Palette.hairline)
        if query.isEmpty {
          NavigationLink(value: Route.voices) { Row("Speaker recognition", detail: speakerDetail) }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
      }
    }
    .plainRows()
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search people")
    .task(id: SearchInput(names: all.map(\.name), memories: store.memories, topics: store.topics, rows: store.rows)) {
      documents = [:]
      results = []
      let names = all.map(\.name)
      let facts = store.memories
      let topics = store.topics
      let rows = store.rows
      let task = Task.detached(priority: .utility) {
        PeopleIndex.documents(names: names, facts: facts, topics: topics, rows: rows)
      }
      let index = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
      guard !Task.isCancelled else { return }
      documents = index
      generation += 1
    }
    .task(id: "\(generation)|\(query)") {
      results = []
      searching = !query.isEmpty
      guard !query.isEmpty else { return }
      do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
      let q = query
      let docs = documents
      let job = Task.detached(priority: .userInitiated) {
        PeopleIndex.rank(q, documents: docs)
      }
      let ranked = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
      guard !Task.isCancelled else { return }
      results = ranked
      searching = false
    }
    .navigationTitle("People")
    .navigationBarTitleDisplayMode(.inline)
    .settingsButton()
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button("Add someone", systemImage: "plus") { adding = true }
      }
    }
    .sheet(isPresented: $adding) { AddPerson { open(.person($0)) } }
  }

  private struct SearchInput: Equatable {
    let names: [String]
    let memories: [Memory]
    let topics: [Topic]
    let rows: [Entry]
  }

  private var speakerDetail: String {
    guard voices else { return "Off · new recordings won’t separate speakers" }
    return store.voices.contains(where: \.isOwner) ? "On · your voice is set up" : "On · set up your voice"
  }
}

private struct PersonRow: View {
  let person: Person
  var body: some View {
    HStack(spacing: Space.s) {
      Initial(name: person.name)
      VStack(alignment: .leading, spacing: 3) {
        Text(person.name).font(Typeface.body.weight(.medium)).foregroundStyle(Palette.ink)
        Text(detail).font(Typeface.meta).foregroundStyle(Palette.secondary)
      }
      Spacer(minLength: 0)
    }
    .padding(.vertical, 6)
    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    .accessibilityElement(children: .combine)
  }
  private var detail: String {
    var parts = [String]()
    if person.conversations > 0 { parts.append(person.conversations == 1 ? "1 conversation" : "\(person.conversations) conversations") }
    if let last = person.lastHeard { parts.append("last heard " + last.relative) }
    if person.voice != nil { parts.append("voice recognized") }
    return parts.isEmpty ? "No conversations yet" : parts.joined(separator: " · ")
  }
}

/// Someone the owner wants to keep track of before, or without, naming their voice.
private struct AddPerson: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let added: (String) -> Void
  @State private var name = ""
  @State private var note = ""
  @FocusState private var focused: Bool
  private var who: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var about: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name", text: $name).textInputAutocapitalization(.words).textContentType(.name).focused($focused)
          TextField("Who they are to you", text: $note, axis: .vertical).lineLimit(2...5)
        } footer: {
          Text("For example, “My chemistry lab partner”. Answers about them take it into account.")
        }
      }
      .formStyle()
      .navigationTitle("Add someone")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add") {
            let known = store.people.first { PeopleIndex.key($0.name) == PeopleIndex.key(who) }?.name ?? who
            guard store.remember(about, kind: .person, source: SourceRef(quote: about, label: "You"), confirmed: true, basis: .told, subject: known) != nil else { return }
            dismiss()
            added(known)
          }
          .disabled(who.count < 2 || about.count < 3 || store.isOwner(who) || Segmenter.isAnonymous(who))
        }
      }
      .onAppear { focused = true }
    }
    .presentationDetents([.medium])
  }
}

struct Initial: View {
  let name: String
  var size: CGFloat = 34
  var body: some View {
    Text(String(name.prefix(1)).uppercased())
      .font(.system(size: size * 0.42, weight: .semibold))
      .foregroundStyle(Palette.ink)
      .frame(width: size, height: size)
      .background(Palette.fill, in: Circle())
      .accessibilityHidden(true)
  }
}

struct PersonView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let name: String
  let open: (Route) -> Void
  @State private var text = ""
  @FocusState private var focused: Bool
  @State private var query = ""
  @State private var renaming = false
  @State private var newName = ""
  @State private var merging = false
  @State private var confirmForget = false
  @State private var adding = false
  @State private var note = ""

  var body: some View {
    // One row for each recording, however many parts of it they are in.
    let parts = store.conversations(with: name).filter { query.isEmpty || matches($0) }
    var seen = Set<String>()
    let shown = parts.compactMap { seen.insert($0.recording).inserted ? store.entry($0.recording) : nil }
    let facts = store.memories.filter { $0.subject == name && $0.status == .confirmed }.sorted { $0.updated > $1.updated }
    let person = store.people.first { $0.name == name }
    let asked = store.chats.filter { $0.person == name && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
    let mentions = store.mentions(of: name).filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
    List {
      Section {
        VStack(alignment: .leading, spacing: Space.m) {
          HStack(spacing: Space.s) {
            Initial(name: name, size: 52)
            VStack(alignment: .leading, spacing: 3) {
              Text(name).font(Typeface.title)
              Text(summary(person)).font(Typeface.meta).foregroundStyle(Palette.secondary)
            }
          }
        }
        .padding(.vertical, Space.xs)
      }
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)

      Section {
        ForEach(facts) { m in
          NavigationLink(value: Route.fact(m.id)) {
            VStack(alignment: .leading, spacing: 3) {
              Text(m.text).font(Typeface.body).foregroundStyle(Palette.ink)
              if m.effectiveBasis != .told { Text(m.effectiveBasis.label).font(Typeface.meta).foregroundStyle(Palette.secondary) }
            }
            .padding(.vertical, 4)
          }
          .swipeActions(allowsFullSwipe: false) {
            Button("Forget", systemImage: "trash", role: .destructive) { withAnimation(Motion.panel) { _ = store.remove(Memory.self, m.id) } }
          }
        }
        Button("Add something to know", systemImage: "plus") { adding = true }
          .foregroundStyle(Palette.ember).frame(minHeight: 44).listRowSeparator(.hidden)
      } header: {
        Text("What to know").font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
      } footer: {
        if facts.isEmpty {
          Text("Who \(name) is, what matters to them, anything to remember. Every answer here takes it into account.")
            .font(Typeface.meta).foregroundStyle(Palette.tertiary)
        }
      }
      .listRowBackground(Color.clear)
      .listRowSeparatorTint(Palette.hairline)

      if !asked.isEmpty {
        Section {
          ForEach(asked.prefix(5)) { c in
            NavigationLink(value: Route.chat(c.id)) { Row(c.title, detail: c.updated.relative) }
          }
        } header: {
          Text("Asked before").font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
        }
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(Palette.hairline)
      }

      Section {
        if shown.isEmpty {
          Text(query.isEmpty ? "No conversations with \(name) yet." : "No conversations with \(name) mention “\(query)”.")
            .font(Typeface.callout).foregroundStyle(Palette.secondary)
        }
        ForEach(shown) { e in
          NavigationLink(value: Route.recording(e.id)) { LibraryRow(e: e, dated: true) }
        }
      } header: {
        Text("Conversations").font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
      }
      .listRowBackground(Color.clear)
      .listRowSeparatorTint(Palette.hairline)

      if !mentions.isEmpty {
        Section {
          ForEach(mentions.prefix(20)) { line in
            if let recording = line.source {
              NavigationLink(value: Route.passage(recording, line.offset)) {
                Row(line.text, detail: (store.entry(recording).map(store.title(of:)) ?? "Recording") + " · " + line.stamp, lines: 2)
              }
            }
          }
        } header: {
          Text("Mentioned in").font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
        }
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(Palette.hairline)
      }
    }
    .plainRows()
    .scrollEdgeEffectStyle(.hard, for: .bottom)
    .scrollDismissesKeyboard(.interactively)
    .safeAreaBar(edge: .bottom, spacing: 0) {
      Composer(text: $text, focused: $focused, prompt: "Ask about \(name)", send: ask) { EmptyView() }
    }
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search conversations with \(name)")
    .navigationTitle(name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button("Rename", systemImage: "pencil") { newName = name; renaming = true }
          Button("Merge with…", systemImage: "arrow.triangle.merge") { merging = true }
          Divider()
          Button("Remove \(name)", systemImage: "person.crop.circle.badge.minus", role: .destructive) { confirmForget = true }
        } label: { Image(systemName: "ellipsis") }
          .accessibilityLabel("More")
      }
    }
    .alert("Rename \(name)", isPresented: $renaming) {
      TextField("Name", text: $newName)
      Button("Cancel", role: .cancel) {}
      Button("Rename") {
        let n = newName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != name else { return }
        store.identify(name, as: n, in: nil)
        dismiss()
      }
    } message: {
      Text("Updates every transcript, conversation and memory that names \(name).")
    }
    .alert("Add to \(name)", isPresented: $adding) {
      TextField("For example, “Applying early to Michigan”", text: $note)
      Button("Cancel", role: .cancel) { note = "" }
      Button("Save") {
        let t = note.trimmingCharacters(in: .whitespaces)
        note = ""
        guard t.count >= 3 else { return }
        _ = store.remember(t, kind: .person, source: SourceRef(quote: t, label: "You"), confirmed: true, basis: .told, subject: name)
      }
    } message: {
      Text("Saved as something you told Afterthought about \(name).")
    }
    .confirmationDialog("Merge \(name) into", isPresented: $merging, titleVisibility: .visible) {
      ForEach(store.people.filter { $0.name != name }.prefix(8)) { p in
        Button(p.name) { store.identify(name, as: p.name, in: nil); dismiss() }
      }
    } message: {
      Text("Use this when the same person was saved under two names.")
    }
    .confirmationDialog("Remove \(name)?", isPresented: $confirmForget, titleVisibility: .visible) {
      Button("Remove \(name)", role: .destructive) { store.forget(person: name); dismiss() }
    } message: {
      Text("Deletes their voice profile and \(facts.count) memor\(facts.count == 1 ? "y" : "ies") about them. Their lines stay in transcripts as Unidentified.")
    }
  }

  private func ask() {
    let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty, store.thinking == nil else { return }
    text = ""
    focused = false
    open(.chat(store.send(q, in: nil, about: name)))
  }

  private func summary(_ p: Person?) -> String {
    guard let p else { return "" }
    var parts = [String]()
    if let last = p.lastHeard { parts.append("Last heard " + last.relative) }
    parts.append(p.voice == nil ? "Voice not saved" : "Voice recognized")
    return parts.joined(separator: " · ")
  }

  /// Natural search over titles and summaries, plus exact quotes from their transcript lines.
  private func matches(_ t: Topic) -> Bool {
    if t.title.localizedCaseInsensitiveContains(query) || (t.summary ?? "").localizedCaseInsensitiveContains(query) { return true }
    return store.rows.contains { $0.kind == .span && $0.source == t.recording && t.contains($0.offset) && $0.text.localizedCaseInsensitiveContains(query) }
  }
}

/// One conversation found in a recording.
struct TopicRow: View {
  @Environment(Store.self) private var store
  let topic: Topic
  var query = ""
  var showDate = false
  @Environment(\.dynamicTypeSize) private var typeSize
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
      layout {
        Text(topic.name ?? store.entry(topic.recording).map(store.title(of:)) ?? topic.heading).font(Typeface.body).foregroundStyle(Palette.ink).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        if !typeSize.isAccessibilitySize { Spacer(minLength: Space.s) }
        Text(showDate ? store.date(of: topic).relative : Entry.stamp(topic.start))
          .font(Typeface.mono).foregroundStyle(Palette.tertiary)
      }
      if let line = quote {
        Text(LibraryRow.highlighted("“" + line + "”", query)).font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
      } else if !detail.isEmpty {
        Text(detail).font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
      }
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }
  private var quote: String? {
    guard !query.isEmpty, !topic.title.localizedCaseInsensitiveContains(query) else { return nil }
    return store.rows.first { $0.kind == .span && $0.source == topic.recording && topic.contains($0.offset) && $0.text.localizedCaseInsensitiveContains(query) }?.text
  }
  private var detail: String {
    var parts = [Duration.seconds(max(60, topic.end - topic.start)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))]
    let others = topic.people.filter { !store.isOwner($0) }
    if !others.isEmpty { parts.append("with " + others.joined(separator: ", ")) }
    if topic.unidentified > 0 { parts.append(topic.unidentified == 1 ? "1 unidentified speaker" : "\(topic.unidentified) unidentified speakers") }
    return parts.joined(separator: " · ")
  }
}

// MARK: Identify a speaker

/// Who is "Speaker 2"? Applies to one recording. Remembering a voice is a separate, consented choice.
struct SpeakerSheet: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @AppStorage("voices.enabled") private var voices = false
  let speaker: String
  let recording: Entry
  @State private var name = ""
  @State private var rememberVoice = true
  @State private var updateOwner = true
  @State private var working = false
  @FocusState private var typing: Bool

  var body: some View {
    let lines = store.spans(of: recording).filter { $0.speaker == speaker }
    let known = store.people.map(\.name).filter { $0 != speaker }
    NavigationStack {
      List {
        Section {
          ForEach(lines.prefix(2)) { s in
            VStack(alignment: .leading, spacing: 2) {
              Text(s.stamp).font(Typeface.mono).foregroundStyle(Palette.tertiary)
              Text(s.text).font(Typeface.callout).foregroundStyle(Palette.ink).lineLimit(3)
            }
          }
        } header: {
          Text("\(lines.count) line\(lines.count == 1 ? "" : "s") from \(speaker)")
        }
        if voices && !store.isOwner(speaker) {
          Section {
            Toggle("Recognize this voice next time", isOn: $rememberVoice)
          } footer: {
            Text("Later recordings then name them for you. Ask them first. It keeps a numeric summary of the voice on this iPhone, never audio.")
          }
        }
        Section {
          if !store.isOwner(speaker) {
            choice("Me", symbol: "person.crop.circle") { apply(Store.ownerLabel) }
            if voices && store.ownerName != nil {
              Toggle("If Me, improve my saved voice with these lines", isOn: $updateOwner)
            }
          }
          ForEach(known.filter { !store.isOwner($0) }.prefix(6), id: \.self) { n in
            choice(n, symbol: "person") { apply(n) }
          }
          HStack {
            TextField("Someone new", text: $name)
              .focused($typing)
              .textContentType(.name)
              .submitLabel(.done)
              .onSubmit { apply(name) }
            if !name.trimmingCharacters(in: .whitespaces).isEmpty {
              Button("Save") { apply(name) }.fontWeight(.semibold)
            }
          }
        } header: {
          Text("Who is this?")
        } footer: {
          Text("Choosing Me also checks other recordings against your saved voice. Named speakers are left alone.")
        }
      }
      .formStyle()
      .navigationTitle(store.isOwner(speaker) ? "You" : speaker)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
      .disabled(working)
      .overlay { if working { ProgressView() } }
    }
    .presentationDetents([.medium, .large])
  }

  private func choice(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: symbol).foregroundStyle(Palette.ink)
    }
  }

  private func apply(_ raw: String) {
    let n = raw.trimmingCharacters(in: .whitespaces)
    guard !n.isEmpty else { return }
    let target = ["me", "you"].contains(n.lowercased()) || store.isOwner(n) ? Store.ownerLabel : n
    let owner = target == Store.ownerLabel
    let learn = voices && (owner && store.ownerName != nil ? updateOwner : rememberVoice)
    let original = store.spans(of: recording)
    let ranges = Segmenter.lines(original).filter { $0.speaker == speaker }.map { ($0.start, $0.end) }
    store.identify(speaker, as: target, in: recording.id)
    guard learn, let r = store.entry(recording.id),
          original.filter({ $0.speaker == speaker }).allSatisfy({ store.entry($0.id)?.speaker == target }) else {
      store.dropVoiceprint(of: speaker, in: recording.id)
      if store.isOwner(target) { store.queueVoiceChecks() }
      dismiss()
      return
    }
    working = true
    Task {
      _ = await store.rememberVoice(of: target, in: r, ranges: ranges, speaker: speaker)
      store.dropVoiceprint(of: speaker, in: r.id)
      if store.isOwner(target) { store.queueVoiceChecks() }
      working = false
      dismiss()
    }
  }
}
