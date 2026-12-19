import AVFoundation
import SwiftUI

/// What Memo knows. Suggestions wait for a yes; confirmed facts are grouped by kind and each one
/// shows where it came from.
struct MemoryView: View {
  @Environment(Store.self) private var store
  @State private var query = ""
  @State private var adding = false
  @State private var importing = false
  @State private var questions = [PersonQuestion]()
  @State private var lastReview: Memory?
  @State private var accepted = false
  @State private var forgetting: Memory?

  private func review(_ m: Memory, keep: Bool) {
    guard store.memories.contains(m) else { return }
    lastReview = m
    accepted = keep
    if keep {
      store.confirm(m, basis: m.effectiveBasis == .heardUnattributed ? .told : nil)
    } else {
      store.remove(Memory.self, m.id)
      if !store.memories.contains(where: { $0.id == m.id }) {
        store.skippedQuestions.insert(Memory.dismissal(m.text, subject: m.subject))
      }
    }
  }

  private var pending: [PersonQuestion] {
    let known = Set(store.memories.filter { $0.status == .confirmed }.compactMap { $0.subject.map(PeopleIndex.key) })
    return questions.filter { q in
      !known.contains(PeopleIndex.key(q.name)) && !store.skippedQuestions.contains(q.id)
        && !store.isOwner(q.name) && PeopleIndex.key(q.name) != PeopleIndex.key(store.name)
        && (query.isEmpty || q.name.localizedCaseInsensitiveContains(query))
    }
  }

  private var filtered: [Memory] {
    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
    return store.memories.filter { q.isEmpty || $0.text.lowercased().contains(q) || ($0.subject ?? "").lowercased().contains(q) }
  }

  var body: some View {
    let suggested = filtered.filter(store.canReview).sorted { $0.created > $1.created }
    let confirmed = filtered.filter { $0.status == .confirmed }
    let asks = pending
    let lines = store.rows.filter { $0.kind == .span && !store.ignoredRecordings.contains($0.source ?? "") }
    List {
      if let progress = store.memoryScanProgress { ProgressView(progress).listRowBackground(Color.clear) }
      if let last = lastReview {
        HStack {
          Text(accepted ? "Memory confirmed" : "Memory dismissed").font(Typeface.callout)
          Spacer()
          Button("Undo") {
            if last.sources.allSatisfy({ $0.entry == nil || store.entry($0.entry) != nil }),
               !accepted || store.memories.contains(where: { $0.id == last.id && $0.text == last.text }) {
              if store.put(last) {
                store.skippedQuestions.remove(Memory.dismissal(last.text, subject: last.subject))
              }
            }
            lastReview = nil
          }.buttonStyle(.chip)
        }.listRowBackground(Color.clear)
      }
      if !asks.isEmpty {
        Section {
          ForEach(asks) { q in
            MemoryQuestions(question: q).listRowBackground(Color.clear)
          }
        } header: {
          header("Questions", detail: "Names heard more than once. Answers appear in People and Memory.")
        }
      }
      let batches = store.importBatches.filter { $0.suggested > 0 }
      if !batches.isEmpty && query.isEmpty {
        Section {
          ForEach(batches) { ImportBatchRow(batch: $0).listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline) }
        } header: {
          header("Imports")
        }
      }
      if !suggested.isEmpty {
        Section {
          ForEach(suggested) { m in
            Suggestion(memory: m) { review(m, keep: $0) }
              .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Keep", systemImage: "checkmark") { review(m, keep: true) }.tint(.green)
              }
              .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button("Dismiss", systemImage: "xmark") { review(m, keep: false) }.tint(.red)
              }
              .listRowBackground(Color.clear)
              .listRowSeparatorTint(Palette.hairline)
          }
        } header: {
          header("To review", detail: "Keep what Afterthought should remember.")
        }
      }
      ForEach(MemoryKind.allCases, id: \.self) { kind in
        let items = confirmed.filter { $0.kind == kind }.sorted { $0.updated > $1.updated }
        if !items.isEmpty {
          Section {
            ForEach(items) { m in
              NavigationLink(value: Route.fact(m.id)) {
                Row(m.text, detail: [m.subject.map { "About " + $0 }, m.sources.first.map { "From " + $0.label }].compactMap { $0 }.joined(separator: " · "), lines: 3)
              }
              .listRowBackground(Color.clear)
              .listRowSeparatorTint(Palette.hairline)
              .swipeActions(allowsFullSwipe: false) {
                Button("Forget", systemImage: "trash", role: .destructive) { forgetting = m }
              }
            }
          } header: {
            header(kind.label)
          }
        }
      }
    }
    .plainRows()
    .overlay {
      if store.memoryScanProgress == nil && store.memories.isEmpty && asks.isEmpty && lastReview == nil && query.isEmpty {
        Quiet(
          title: "Afterthought hasn’t learned anything yet",
          message: "Tell Afterthought something, record a conversation, or import what another assistant knows about you.",
          action: "Import memory", perform: { importing = true })
        .padding(.horizontal, Space.page)
        .padding(.top, 80)
        .frame(maxHeight: .infinity, alignment: .top)
      }
    }
    .task(id: lines) {
      questions = []
      let excluded = Set([UserDefaults.standard.string(forKey: "name") ?? "", store.ownerName ?? ""].filter { !$0.isEmpty })
      let task = Task.detached(priority: .utility) { PeopleIndex.questions(lines, excluding: excluded) }
      let found = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
      if !Task.isCancelled && store.canProcess { questions = found }
    }
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search memory")
    .navigationTitle("Memory")
    .confirmationDialog("Forget this memory?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible, presenting: forgetting) { m in
      Button("Forget", role: .destructive) { store.remove(Memory.self, m.id) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("Afterthought stops using it, and answers that cited it are redacted. This can’t be undone.")
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button("Add a memory", systemImage: "square.and.pencil") { adding = true }
          Button("Import from another assistant", systemImage: "square.and.arrow.down") { importing = true }
        } label: {
          Image(systemName: "plus").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Add")
      }
    }
    .sheet(isPresented: $adding) { AddMemory() }
    .sheet(isPresented: $importing) { MemoryImportView() }
  }

  private func header(_ title: String, detail: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(Typeface.label).foregroundStyle(Palette.secondary)
      if let detail { Text(detail).font(Typeface.meta).foregroundStyle(Palette.tertiary) }
    }
    .pinnedHeader()
  }
}

private struct Suggestion: View {
  @Environment(Store.self) private var store
  let memory: Memory
  let decide: (Bool) -> Void
  var body: some View {
    let basis = memory.effectiveBasis
    VStack(alignment: .leading, spacing: Space.xs) {
      Text(memory.text).font(Typeface.body).foregroundStyle(Palette.ink)
      Status(text: basis == .imported ? (memory.sources.first?.label ?? basis.label) : basis.label, symbol: symbol(basis),
             tone: basis == .heardUnattributed || basis == .summarized ? .caution : .neutral)
      if basis == .imported, let old = MemoryImport.conflict(memory.text, with: store.memories.filter { $0.status == .confirmed }) {
        Text("Afterthought has: “\(old.text)”").font(Typeface.meta).foregroundStyle(Palette.caution)
      } else if basis == .imported {
        EmptyView()
      } else if let s = memory.sources.first {
        if let span = store.entry(s.entry), let rec = span.source {
          NavigationLink(value: Route.passage(rec, span.offset)) {
            Text("“\(s.quote)” · \(s.label) · \(Entry.stamp(span.offset))")
              .font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(2).multilineTextAlignment(.leading)
          }
          .buttonStyle(.press)
          .accessibilityHint("Opens the moment it was said")
        } else {
          Text("“\(s.quote)” · \(s.label)").font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(2)
        }
      }
      // Wraps onto two lines when the actions don't fit at large text sizes.
      ViewThatFits(in: .horizontal) {
        HStack(spacing: Space.xs) { decisionButtons; Spacer(); editLink }
        VStack(alignment: .leading, spacing: Space.xxs) {
          HStack(spacing: Space.xs) { decisionButtons }
          editLink
        }
      }
      .padding(.top, 2)
    }
    .padding(.vertical, 6)
  }

  @ViewBuilder private var decisionButtons: some View {
    Button("Keep") { decide(true) }.buttonStyle(.chip)
    Button { decide(false) } label: {
      Text("Dismiss").frame(minHeight: 44).contentShape(Rectangle())
    }
    .font(Typeface.callout).foregroundStyle(Palette.secondary).buttonStyle(.press).padding(.horizontal, Space.xs)
  }

  private var editLink: some View {
    NavigationLink(value: Route.fact(memory.id)) {
      Text("Edit").font(Typeface.callout).foregroundStyle(Palette.secondary).frame(minWidth: 44, minHeight: 44)
    }
    .buttonStyle(.press)
  }

  private func symbol(_ b: Basis) -> String {
    switch b {
    case .told: "text.bubble"
    case .heardFromYou: "person.wave.2"
    case .heardUnattributed: "person.fill.questionmark"
    case .heardFromOther: "person.2"
    case .summarized: "sparkles"
    case .imported: "square.and.arrow.down"
    }
  }
}

private struct AddMemory: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @State private var kind = MemoryKind.fact
  @FocusState private var focused: Bool
  var body: some View {
    NavigationStack {
      Form {
        TextField("Something Afterthought should know", text: $text, axis: .vertical)
          .lineLimit(2...6)
          .focused($focused)
        Picker("Kind", selection: $kind) {
          ForEach(MemoryKind.allCases, id: \.self) { Text($0.label).tag($0) }
        }
      }
      .formStyle()
      .navigationTitle("Add a memory")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            _ = store.remember(text, kind: kind, source: SourceRef(entry: nil, quote: text, label: "Added by you"), confirmed: true, basis: .told)
            dismiss()
          }
          .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      .onAppear { focused = true }
    }
    .presentationDetents([.medium])
  }
}

/// One memory: edit it, see every source and earlier version, or forget it.
struct FactView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let id: String
  @State private var text = ""
  @State private var kind = MemoryKind.fact
  @State private var loaded = false
  @State private var subject = ""

  var body: some View {
    Group {
      if let m = store.memories.first(where: { $0.id == id }) {
        Form {
          Section {
            TextField("Memory", text: $text, axis: .vertical).lineLimit(2...8)
            TextField("About whom? Blank for yourself", text: $subject)
              .textInputAutocapitalization(.words)
            Picker("Kind", selection: $kind) {
              ForEach(MemoryKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
          } footer: {
            Text((m.subject.map { "About \($0) · " } ?? "") + m.effectiveBasis.label + " · " + (m.status == .suggested ? "Suggested. Keeping it lets Afterthought use it." : "Updated " + m.updated.formatted(date: .abbreviated, time: .shortened)))
          }
          if !m.sources.isEmpty {
            Section("Sources") {
              ForEach(Array(m.sources.enumerated()), id: \.offset) { _, s in
                if let e = store.entry(s.entry) {
                  NavigationLink(value: e.kind == .note ? Route.note(e.id) : Route.passage(e.source ?? e.id, s.offset ?? e.offset)) {
                    source(s)
                  }
                } else {
                  source(s)
                }
              }
            }
          }
          if !m.history.isEmpty {
            Section("Earlier versions") {
              ForEach(Array(m.history.reversed().enumerated()), id: \.offset) { _, r in
                VStack(alignment: .leading, spacing: 2) {
                  Text(r.text).foregroundStyle(Palette.secondary)
                  Text(r.reason + " · " + r.until.formatted(date: .abbreviated, time: .omitted)).font(Typeface.meta).foregroundStyle(Palette.tertiary)
                }
              }
            }
          }
          Section {
            Button("Forget this", role: .destructive) {
              store.remove(Memory.self, m.id)
              dismiss()
            }
          }
        }
        .formStyle()
        .onAppear {
          if !loaded { text = m.text; kind = m.kind; subject = m.subject ?? ""; loaded = true }
        }
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button(m.status == .suggested ? "Keep" : "Save") {
              let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
              var updated = m
              let who = subject.trimmingCharacters(in: .whitespacesAndNewlines)
              let person = store.people.first { PeopleIndex.key($0.name) == PeopleIndex.key(who) }?.name ?? who
              updated.subject = who.isEmpty || store.isOwner(person) || ["me","you"].contains(PeopleIndex.key(who)) ? nil : person
              if t != m.text || updated.subject != m.subject {
                updated.history.append(Revision(text: m.text, until: Date(), reason: "Edited by you"))
                updated.basis = .told
              }
              updated.text = t
              updated.kind = updated.subject == nil ? kind : .person
              updated.status = .confirmed
              updated.updated = Date()
              guard store.put(updated) else { return }
              dismiss()
            }
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
          }
        }
      } else {
        Quiet(title: "This memory was forgotten").padding(Space.page).frame(maxHeight: .infinity, alignment: .top)
      }
    }
    .canvas()
    .navigationTitle("Memory")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func source(_ s: SourceRef) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text("“\(s.quote)”").font(Typeface.callout).lineLimit(4)
      Text(s.label + (s.offset.map { " · " + Entry.stamp($0) } ?? "") + " · " + s.date.formatted(date: .abbreviated, time: .omitted))
        .font(Typeface.meta).foregroundStyle(Palette.secondary)
    }
  }
}

// MARK: Voices

/// Voice enrollment. Samples are recorded here, turned into an embedding on this iPhone and deleted.
struct VoicesView: View {
  @Environment(Store.self) private var store
  @AppStorage("voices.enabled") private var enabled = false
  @State private var enrolling: Enrollment?
  @State private var deletingVoice: Voice?

  struct Enrollment: Identifiable {
    let id = UUID()
    var owner: Bool
  }

  var body: some View {
    Form {
      Section {
        Toggle("Tell speakers apart", isOn: $enabled)
      } footer: {
        Text("Labels each part of a transcript by speaker after transcription. The first time, Afterthought downloads about 30 MB of open speaker models from Hugging Face. Audio never leaves this iPhone.")
      }
      if enabled {
        Section {
          if !store.voiceQueue.isEmpty {
            ProgressView("Checking your voice · \(store.voiceQueue.count) recordings left")
          }
          if let owner = store.voices.first(where: \.isOwner) {
            HStack {
              Row(owner.name, detail: "You · \(owner.samples) sample\(owner.samples == 1 ? "" : "s")")
              Spacer()
              Button("Add sample") { enrolling = Enrollment(owner: true) }.buttonStyle(.chip)
            }
          } else {
            Button("Set up your voice") { enrolling = Enrollment(owner: true) }
          }
        } header: {
          Text("Your voice")
        } footer: {
          Text("Voice labels are estimates. Recorded requests always need review or stay in preview.")
        }
        Section("Other people") {
          ForEach(store.voices.filter { !$0.isOwner }) { v in
            Row(v.name, detail: "\(v.samples) sample\(v.samples == 1 ? "" : "s")")
              .swipeActions(allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", role: .destructive) { deletingVoice = v }
              }
          }
          Button("Add someone") { enrolling = Enrollment(owner: false) }
        }
        if !store.voices.isEmpty {
          Section {
            Button("Delete all voice profiles", role: .destructive) {
              for v in store.voices { store.remove(Voice.self, v.id) }
            }
          } footer: {
            Text("Voice profiles are numeric summaries, not recordings. Only add someone who agreed to it.")
          }
        }
      }
    }
    .formStyle()
    .navigationTitle("Voices")
    .navigationBarTitleDisplayMode(.inline)
    .confirmationDialog("Delete this voice profile?", isPresented: Binding(get: { deletingVoice != nil }, set: { if !$0 { deletingVoice = nil } }), titleVisibility: .visible, presenting: deletingVoice) { v in
      Button("Delete", role: .destructive) { store.remove(Voice.self, v.id) }
      Button("Cancel", role: .cancel) {}
    } message: { v in
      Text("Afterthought stops recognising \(v.name) by voice.")
    }
    .sheet(item: $enrolling) { e in EnrollSheet(owner: e.owner) }
  }
}

@MainActor @Observable final class SampleRecorder {
  var active = false
  var elapsed: Double = 0
  var level: Float = 0
  private var recorder: AVAudioRecorder?
  private var timer: Timer?
  let url = FileManager.default.temporaryDirectory.appending(path: "voice-sample.m4a")

  func start() async -> Bool {
    guard await AVAudioApplication.requestRecordPermission() else { return false }
    do {
      try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement)
      try AVAudioSession.sharedInstance().setActive(true)
      try? FileManager.default.removeItem(at: url)
      let r = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1])
      r.isMeteringEnabled = true
      guard r.record() else { return false }
      recorder = r
      active = true
      elapsed = 0
      timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
        Task { @MainActor in
          guard let self, let r = self.recorder else { return }
          r.updateMeters()
          self.level = max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 50))
          self.elapsed = r.currentTime
        }
      }
      return true
    } catch { return false }
  }
  func stop() {
    recorder?.stop()
    recorder = nil
    timer?.invalidate()
    active = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
  func discard() {
    stop()
    try? FileManager.default.removeItem(at: url)
  }
}

struct EnrollSheet: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let owner: Bool
  @State private var name = ""
  @State private var consent = false
  @State private var rec = SampleRecorder()
  @State private var working = false
  @State private var failed: String?
  private let target = 20.0

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: Space.l) {
        if !owner {
          TextField("Their name", text: $name)
            .font(Typeface.body)
            .padding(.horizontal, Space.m).frame(minHeight: 48)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
          Toggle("They agreed to have their voice recognised", isOn: $consent).font(Typeface.callout)
        }
        Text(owner
          ? "Read this aloud in your normal voice for about 20 seconds:"
          : "Ask them to read this aloud for about 20 seconds:")
          .font(Typeface.callout).foregroundStyle(Palette.secondary)
        Text("“I keep a lot in my head during the day. Meetings, ideas, things people ask me to do. I want an assistant that listens, remembers what matters and helps me follow through, without me having to type everything out later.”")
          .font(Typeface.body).foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
        Spacer()
        if let failed { Status(text: failed, symbol: "exclamationmark.circle", tone: .critical) }
        HStack(spacing: Space.s) {
          if rec.active { Level(value: rec.level) }
          ProgressView(value: min(rec.elapsed, target), total: target).tint(Palette.ember)
            .accessibilityLabel("Sample length")
          Text(Entry.stamp(rec.elapsed)).font(Typeface.mono).foregroundStyle(Palette.secondary)
        }
        Button {
          Task { await toggle() }
        } label: {
          if working { ProgressView() } else { Text(rec.active ? "Done" : rec.elapsed > 0 ? "Record again" : "Start recording") }
        }
        .buttonStyle(.primary)
        .disabled(working || (!owner && (name.trimmingCharacters(in: .whitespaces).isEmpty || !consent)) || (rec.active && rec.elapsed < 6))
      }
      .padding(Space.page)
      .canvas()
      .navigationTitle(owner ? "Your voice" : "Add someone")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            rec.discard()
            dismiss()
          }
        }
      }
    }
    .interactiveDismissDisabled(rec.active || working)
    .onDisappear {
      if !working { rec.discard() }
    }
  }

  private func toggle() async {
    failed = nil
    if rec.active {
      rec.stop()
      working = true
      let n = owner ? (store.name.isEmpty ? "You" : store.name) : name.trimmingCharacters(in: .whitespaces)
      let ok = await store.enroll(name: n, owner: owner, sample: rec.url)
      working = false
      if ok { dismiss() } else { failed = store.error ?? "Couldn’t learn this voice. Try a quieter place."; store.error = nil }
    } else if !(await rec.start()) {
      failed = "Allow microphone access in Settings to record a sample."
    }
  }
}
