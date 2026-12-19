import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Everything captured: recordings and notes, newest first, with literal search that works offline.
struct LibraryView: View {
  @Environment(Store.self) private var store
  @State private var query = ""
  @State private var importing = false
  @State private var writing = false
  @State private var pendingDelete: Entry?

  /// Search results for `query`; nil while the first search for it runs.
  @State private var results: [LibraryDay]?
  @State private var searched = ""

  private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }
  /// While a newer search runs, the previous results stay up instead of flashing empty.
  private var days: [LibraryDay] { trimmed.isEmpty ? store.libraryDays : results ?? [] }
  private var isEmpty: Bool { days.isEmpty }

  private func route(_ line: LibraryLine) -> Route {
    if let m = line.match { return .passage(line.entry.id, m.offset) }
    if let t = line.topic { return .topic(t.id) }
    return line.entry.kind == .recording ? .recording(line.entry.id) : .note(line.entry.id)
  }

  var body: some View {
    List {
      if let folder = store.folderName, query.isEmpty, !isEmpty {
        Section {
          NavigationLink(value: Route.recorder) {
            Status(text: store.folderPaused ? "Folder paused" : store.checkingFolder ? "Checking folder…" : store.folderStatus ?? folder, symbol: "folder", tone: .neutral)
          }
          .accessibilityHint("Opens NotePin and import settings")
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      }
      ForEach(days) { day in
        Section {
          ForEach(day.lines) { line in
            NavigationLink(value: route(line)) {
              if let t = line.topic {
                // A long recording reads as the conversations it contains.
                TopicRow(topic: t, query: trimmed).padding(.leading, Space.m)
                  .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2).padding(.vertical, 2) }
              } else {
                LibraryRow(e: line.entry, match: line.match.map { ($0, trimmed) }, listsTopics: true)
              }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(line.topic == nil ? .automatic : .hidden)
            .listRowSeparatorTint(Palette.hairline)
            .swipeActions(allowsFullSwipe: false) {
              if line.topic == nil {
                Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = line.entry }
              }
            }
          }
        } header: {
          Text(day.id.dayHeading).font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
        }
      }
    }
    .plainRows()
    .task(id: SearchKey(query: trimmed, revision: store.revision)) {
      guard !trimmed.isEmpty else { results = nil; return }
      // Typing replaces this task; the pause skips searches for letters typed in quick succession.
      if searched != trimmed { try? await Task.sleep(for: .milliseconds(120)) }
      guard !Task.isCancelled else { return }
      let found = await store.librarySearch(trimmed)
      guard !Task.isCancelled else { return }
      results = found
      searched = trimmed
    }
    .overlay {
      if isEmpty && (trimmed.isEmpty || searched == trimmed) {
        Group {
          if query.isEmpty {
            Quiet(
              title: "Nothing here yet",
              message: "Record with the microphone in Afterthought, or import audio. To bring in NotePin recordings, export them from the Plaud app to Files, then import them or watch that folder.",
              action: "Import recordings", perform: { importing = true })
          } else {
            Quiet(title: "No matches", message: "Nothing in your recordings or notes contains “\(query)”.")
          }
        }
        .padding(.horizontal, Space.page)
      }
    }
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search recordings, conversations and notes")
    .navigationTitle("Library")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          NavigationLink(value: Route.recorder) { Label("NotePin imports", systemImage: "folder") }
          Button("Import recordings", systemImage: "square.and.arrow.down") { importing = true }
          Button("Write a note", systemImage: "note.text") { writing = true }
        } label: { Image(systemName: "plus") }
          .accessibilityLabel("Add")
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
    .sheet(isPresented: $writing) { NoteSheet() }
    .refreshable { await store.syncFolder() }
    .confirmationDialog("Delete this \(pendingDelete?.kind == .note ? "note" : "recording")?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
      Button("Delete", role: .destructive) { if let e = pendingDelete { store.delete(e) } }
    } message: {
      Text("Removes it with its transcript, conversations and memories that came only from it. Anything already sent to other apps stays there.")
    }
  }
}

private struct SearchKey: Hashable {
  var query: String
  var revision: Int
}

// MARK: Recording

@MainActor @Observable final class Player: NSObject, AVAudioPlayerDelegate {
  var playing = false
  var time: Double = 0
  var duration: Double = 0
  private var player: AVAudioPlayer?
  private var timer: Timer?

  func load(_ url: URL?) {
    guard let url, player == nil else { return }
    player = try? AVAudioPlayer(contentsOf: url)
    player?.delegate = self
    duration = player?.duration ?? 0
  }
  func toggle() {
    guard let player else { return }
    if player.isPlaying {
      player.pause()
      stopTimer()
    } else {
      try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
      try? AVAudioSession.sharedInstance().setActive(true)
      player.play()
      timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.time = self?.player?.currentTime ?? 0 }
      }
    }
    playing = player.isPlaying
  }
  /// Plays from a moment, as a transcript line or a linked passage asks.
  func seek(_ t: Double) {
    player?.currentTime = max(0, t)
    time = t
    if player?.isPlaying == false { toggle() }
  }
  /// Moves the position without changing whether audio plays: the slider's release.
  func move(to t: Double) {
    guard let player else { return }
    player.currentTime = max(0, min(t, player.duration))
    time = player.currentTime
  }
  func stop() {
    player?.stop()
    stopTimer()
    playing = false
  }
  private func stopTimer() {
    timer?.invalidate()
    timer = nil
  }
  nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor in
      self.playing = false
      self.stopTimer()
    }
  }
}

struct RecordingView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let id: String
  var focusOffset: Double? = nil
  /// When set, the screen shows one conversation: its range of the transcript and its own title.
  var topic: String? = nil
  @State private var player = Player()
  @State private var focusedSpan: String?
  @State private var identifying: String?
  @State private var renamingTopic = false
  @State private var topicTitle = ""
  @State private var editingTitle = false
  @State private var titleText = ""
  @State private var confirmDelete = false
  @State private var confirmReorganize = false
  @State private var confirmation: Confirmation?
  @State private var transcriptPreview: TranscriptPreview.Selection?
  @State private var dismissedHint = false

  var body: some View {
    if let e = store.entry(id) {
      content(e)
    } else {
      Quiet(title: "This recording was deleted").padding(Space.page).frame(maxHeight: .infinity, alignment: .top).canvas()
    }
  }

  private func content(_ e: Entry) -> some View {
    let parts = store.topics.filter { $0.recording == e.id }.sorted { $0.start < $1.start }
    let current = parts.first { $0.id == topic }
    let all = store.spans(of: e)
    let spans = current.map { t in all.filter { t.contains($0.offset) } } ?? all
    let engines = RecordingSpeech.allCases.filter { engine in spans.contains(where: { ($0.speechEngine ?? "apple") == engine.rawValue }) }
    let speakers = Array(Set(spans.compactMap(\.speaker))).sorted { (store.isOwner($0) ? 0 : 1, $0) < (store.isOwner($1) ? 0 : 1, $1) }
    let requests = store.rows.filter { ($0.kind == .task || $0.kind == .action) && $0.source == e.id && (current?.contains($0.offset) ?? true) }
    let bookmarks = Set(store.rows.filter { $0.kind == .bookmark && $0.source == e.id }.map(\.offset))
    let mostlyUnclear = Clarity.mostlyUnclear(all)
    let title: String = current?.title ?? e.text
    let starts = current == nil && parts.count > 1 ? Dictionary(parts.map { ($0.start, $0) }, uniquingKeysWith: { a, _ in a }) : [:]
    let scroll = AnyView(ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: Space.xl) {
          VStack(alignment: .leading, spacing: Space.xs) {
            if let current {
              Text(current.title).font(Typeface.title).foregroundStyle(Palette.ink)
                .onTapGesture { topicTitle = current.title; renamingTopic = true }
                .accessibilityHint("Double tap to rename")
              NavigationLink(value: Route.passage(e.id, current.start)) {
                Text(topicMeta(current, in: e)).font(Typeface.meta).foregroundStyle(Palette.secondary)
                  .multilineTextAlignment(.leading)
              }
              .buttonStyle(.press)
              .accessibilityHint("Opens the full recording")
            } else {
              Text(e.text).font(Typeface.title).foregroundStyle(Palette.ink)
                .onTapGesture { titleText = e.text; editingTitle = true }
                .accessibilityHint("Double tap to rename")
              Text(meta(e, speakers: speakers.count, kind: store.brief(of: e)?.kind)).font(Typeface.meta).foregroundStyle(Palette.secondary)
            }
            if !engines.isEmpty {
              Text(engines.map(\.title).joined(separator: " + "))
                .font(Typeface.meta).foregroundStyle(Palette.secondary)
                .accessibilityLabel("Transcribed with " + engines.map(\.title).joined(separator: " and "))
            }
            if store.isIgnored(e) {
              Text("Ignored by Afterthought").font(Typeface.meta).foregroundStyle(Palette.secondary)
            }
            AudioStorageRow(entry: e)
            if current == nil, !dismissedHint, let near = store.wearerHint(in: e) {
              WearerQuestion(speaker: near, confirm: { Task { await store.confirmWearer(near, in: e) } },
                             decline: {
                               store.wearerHints[e.id] = nil
                               dismissedHint = true
                             }, open: { identifying = near })
            }
            if e.state == .ready, e.evidence != nil, store.ownerName != nil,
               speakers.contains(where: { $0.hasPrefix("Speaker ") }),
               UserDefaults.standard.bool(forKey: "voices.enabled") {
              Button("Check my voice again") { Task { await store.checkOwner(in: e) } }
                .buttonStyle(.chip).disabled(store.busy || store.recording)
            }
            scanStatus(e)
          }

          if let brief = current == nil ? store.brief(of: e) : nil, !brief.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
              SectionLabel("Heard in this recording").padding(.bottom, Space.xxs)
              let items = Array((brief.dates + brief.asks + brief.promises).sorted { $0.offset < $1.offset }.prefix(8))
              ForEach(items) { item in
                Button {
                  focusedSpan = item.line
                  withAnimation(Motion.panel) { proxy.scrollTo(item.line, anchor: .center) }
                } label: {
                  HeardRow(heard: HeardItem(item: item, recording: e), showSource: false)
                }
                .buttonStyle(.press)
                .accessibilityHint("Shows the line in the transcript")
                if item.id != items.last?.id { Hairline() }
              }
            }
          }

          if !requests.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
              SectionLabel("Requests")
              ForEach(requests) { r in ActionCard(id: r.id) }
            }
          }

          summarySection(e, current: current, parts: parts)

          if store.organizeUndo?.recording == e.id {
            HStack {
              Text("Reorganized").font(Typeface.callout)
              Spacer()
              Button("Undo") { store.undoOrganize() }.buttonStyle(.chip)
            }
          }
          conversationsSection(current: current, parts: parts)

          speakersSection(speakers)

          LazyVStack(alignment: .leading, spacing: 0) {
            SectionLabel("Transcript").padding(.bottom, Space.xs)
            if mostlyUnclear {
              HStack {
                Status(text: "Mostly unclear background audio", symbol: "waveform.slash", tone: .caution)
                if !store.isIgnored(e) {
                  Spacer(minLength: Space.s)
                  Button("Ignore") { store.setIgnored(e, true) }
                    .buttonStyle(.chip).frame(minHeight: 44)
                    .accessibilityHint("Afterthought stops using this recording")
                }
              }
              .padding(.bottom, Space.xs)
            }
            if spans.isEmpty {
              Text(store.scanning == e.id ? "The transcript appears here as each part finishes." : e.state == .ready ? "No speech was found." : "Not transcribed yet.")
                .font(Typeface.callout).foregroundStyle(Palette.secondary)
            }
            ForEach(Array(spans.enumerated()), id: \.element.id) { index, s in
              transcriptLine(index, s, spans: spans, parts: parts, starts: starts, bookmarks: bookmarks, in: e)
            }
          }
        }
        .padding(.horizontal, Space.page)
        .padding(.top, Space.s)
        .padding(.bottom, Space.l)
      }
      .onAppear {
        if let focusOffset, let span = spans.min(by: { abs($0.offset - focusOffset) < abs($1.offset - focusOffset) }) {
          focusedSpan = span.id
          proxy.scrollTo(span.id, anchor: .center)
        }
      }
    })
    return scroll
    .canvas()
    .navigationBarTitleDisplayMode(.inline)
    .navigationTitle(title)
    // A solid bar, so the transcript scrolls under it and Back and More are always hit-testable.
    .toolbarBackground(.visible, for: .navigationBar)
    .toolbarBackground(Palette.canvas, for: .navigationBar)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          moreItems(e, current: current, parts: parts, all: all, spans: spans)
        } label: { Image(systemName: "ellipsis") }
          .accessibilityLabel("More")
      }
    }
    .safeAreaInset(edge: .bottom) {
      if let file = store.file(e), FileManager.default.fileExists(atPath: file.path) {
        PlayerBar(player: player).onAppear { player.load(store.file(e)) }
      }
    }
    .confirmation($confirmation)
    .sheet(item: $transcriptPreview) { selection in
      TranscriptPreview(recordingID: e.id, selection: selection)
    }
    .onChange(of: e.evidence) { player.stop(); player = Player() }
    .onDisappear { player.stop() }
    .sheet(item: Binding(get: { identifying.map(Speaking.init) }, set: { identifying = $0?.id })) { s in
      SpeakerSheet(speaker: s.id, recording: e)
    }
    .confirmationDialog("Reorganize conversations?", isPresented: $confirmReorganize, titleVisibility: .visible) {
      Button("Reorganize", role: .destructive) { Task { await store.organize(e, force: true) } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Afterthought splits this recording again and replaces the automatic conversations. Titles you edited stay. You can undo this right after.")
    }
    .alert("Rename conversation", isPresented: $renamingTopic) {
      TextField("Title", text: $topicTitle)
      Button("Cancel", role: .cancel) {}
      Button("Save") { if let current { store.rename(topic: current, to: topicTitle) } }
    }
    .alert("Rename recording", isPresented: $editingTitle) {
      TextField("Title", text: $titleText)
      Button("Cancel", role: .cancel) {}
      Button("Save") {
        var c = e
        let t = titleText.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { c.text = t; store.commit([c]) }
      }
    }
    .confirmationDialog("Delete this recording?", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("Delete recording and transcript", role: .destructive) {
        store.delete(e)
        if store.entry(e.id) == nil { dismiss() }
      }
    } message: {
      Text("Removes the audio, transcript and memories that came only from it. Anything already sent to other apps stays there.")
    }
  }

  @ViewBuilder private func summarySection(_ e: Entry, current: Topic?, parts: [Topic]) -> some View {
          if let s = current?.summary ?? (parts.count > 1 ? nil : e.summary), !s.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
              SectionLabel(current == nil && e.summaryPartial == true ? "Summary of the opening · written by Afterthought" : "Summary · written by Afterthought")
              Text(s).font(Typeface.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
          }
  }

  @ViewBuilder private func conversationsSection(current: Topic?, parts: [Topic]) -> some View {
          if current == nil && parts.count > 1 {
            VStack(alignment: .leading, spacing: 0) {
              SectionLabel("\(parts.count) conversations").padding(.bottom, Space.xxs)
              ForEach(parts) { t in
                NavigationLink(value: Route.topic(t.id)) { TopicRow(topic: t) }
                  .buttonStyle(.press)
                if t.id != parts.last?.id { Hairline() }
              }
            }
          }
  }

  @ViewBuilder private func speakersSection(_ speakers: [String]) -> some View {
          if !speakers.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
              SectionLabel("Speakers")
              ScrollView(.horizontal) {
                HStack(spacing: Space.xs) {
                  ForEach(speakers, id: \.self) { s in
                    Button { identifying = s } label: {
                      HStack(spacing: 5) {
                        if Segmenter.isAnonymous(s) { Image(systemName: "questionmark.circle").imageScale(.small).foregroundStyle(Palette.tertiary) }
                        Text(store.isOwner(s) ? "You" : s)
                      }
                    }
                    .buttonStyle(.chip)
                    .accessibilityHint("Say who this is")
                  }
                }
              }
              .scrollIndicators(.hidden)
            }
          }
  }

  @ViewBuilder private func scanStatus(_ e: Entry) -> some View {
            if store.scanning == e.id {
              Status(text: store.stage + (store.progress > 0 && store.stage == "Transcribing" ? " · " + store.progress.formatted(.percent.precision(.fractionLength(0))) : ""), symbol: "waveform", tone: .live)
                .padding(.top, Space.xxs)
            } else if e.evidence != nil && (e.state == .failed || e.state == .processing) {
              HStack {
                Status(text: "Transcription paused at \(e.stamp)", symbol: "pause.circle", tone: .caution)
                Spacer()
                Button("Resume") { Task { await store.resumeRecording(e) } }.buttonStyle(.chip).disabled(store.busy)
              }
              .padding(.top, Space.xxs)
              if (e.speechEngine.flatMap(RecordingSpeech.init(rawValue:))
                  ?? (e.offset > 0 ? .apple : RecordingSpeech.preferred)) != .apple {
                Button("Resume with Apple Speech") {
                  Task { await store.resumeRecording(e, usingApple: true) }
                }
                .buttonStyle(.chip)
                .disabled(store.busy)
              }
            }
  }

  @ViewBuilder private func transcriptLine(_ index: Int, _ s: Entry, spans: [Entry], parts: [Topic], starts: [Double: Topic], bookmarks: Set<Double>, in e: Entry) -> some View {
              let end = index + 1 < spans.count ? spans[index + 1].offset : player.duration
              if let t = starts.first(where: { $0.key <= s.offset && (index == 0 || $0.key > spans[index - 1].offset) })?.value, index > 0 || t.start > 0 || parts.count > 1 {
                NavigationLink(value: Route.topic(t.id)) {
                  HStack(spacing: Space.xs) {
                    Text(t.title).font(Typeface.label).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer(minLength: Space.xs)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Palette.tertiary)
                  }
                  .padding(.top, index == 0 ? 0 : Space.l)
                  .padding(.bottom, Space.xxs)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityAddTraits(.isHeader)
              }
              let turn = index == 0 || spans[index - 1].speaker != s.speaker || starts.keys.contains { $0 > spans[index - 1].offset && $0 <= s.offset }
                || s.offset - spans[index - 1].offset > 30
              Line(span: s, active: player.playing ? player.time >= s.offset && player.time < end : focusedSpan == s.id, marked: bookmarks.contains(s.offset), turn: turn, owner: store.isOwner(s.speaker), clear: Clarity.isClear(s)) {
                guard let file = store.file(e), FileManager.default.fileExists(atPath: file.path) else {
                  store.error = "Import the matching audio file to play this timestamp."
                  return
                }
                player.load(file)
                player.seek(s.offset)
              }
              .background(focusedSpan == s.id && !player.playing ? Palette.ember.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
              .id(s.id)
              .contextMenu { menu(for: s, in: e) }
  }

  @ViewBuilder private func moreItems(_ e: Entry, current: Topic?, parts: [Topic], all: [Entry], spans: [Entry]) -> some View {
          if let current {
            Button("Rename conversation", systemImage: "pencil") { topicTitle = current.title; renamingTopic = true }
            if parts.last?.id != current.id {
              Button("Merge with next conversation", systemImage: "arrow.triangle.merge") { store.mergeWithNext(current) }
            }
            NavigationLink(value: Route.recording(e.id)) { Label("Show full recording", systemImage: "waveform") }
            Divider()
          } else {
            Button("Rename", systemImage: "pencil") { titleText = e.text; editingTitle = true }
            if e.state == .ready && !all.isEmpty {
              Button("Reorganize conversations", systemImage: "rectangle.split.3x1") { confirmReorganize = true }
            }
          }
          if let url = store.file(e) {
            if e.state == .ready {
              previewMenu(for: e, current: current)
            }
            ShareLink(item: url) { Label("Share audio", systemImage: "square.and.arrow.up") }
          }
          ShareLink(item: transcript(e, spans)) { Label("Share transcript", systemImage: "text.quote") }
          if current == nil && e.state == .ready {
            Button(store.isIgnored(e) ? "Include again" : "Ignore this recording",
                   systemImage: store.isIgnored(e) ? "eye" : "eye.slash") { store.setIgnored(e, !store.isIgnored(e)) }
          }
          Divider()
          Button("Delete recording", systemImage: "trash", role: .destructive) { confirmDelete = true }
  }

  private func previewMenu(for e: Entry, current: Topic?) -> some View {
    Menu("Preview transcript", systemImage: "text.magnifyingglass") {
      ForEach(RecordingSpeech.allCases.filter(\.installed)) { engine in
        Button(engine.title) {
          let floor: Double = max(player.time, current?.start ?? 0)
          let ceiling: Double = (e.duration ?? .infinity) - 1
          transcriptPreview = .init(engine: engine, start: max(0, min(floor, ceiling)))
        }
      }
    }
    .disabled(store.busy || store.recording)
  }

  @ViewBuilder private func menu(for s: Entry, in e: Entry) -> some View {
    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = s.text }
    let labels = Array(Set(store.spans(of: e).compactMap(\.speaker) + [Store.ownerLabel])).sorted()
    Menu("Who said this?", systemImage: "person.wave.2") {
      ForEach(labels.filter { $0 != s.speaker }, id: \.self) { n in
        Button(store.isOwner(n) ? "Me" : n) { store.assign(s, to: n) }
      }
      Button("Not sure") { store.assign(s, to: "Unidentified") }
    }
    Button("Remember this", systemImage: "circle.dotted.circle") {
      let other = s.speaker.flatMap { Segmenter.isAnonymous($0) || store.isOwner($0) ? nil : $0 }
      let saved = store.remember(other.map { $0 + ": " + s.text } ?? s.text, kind: other == nil ? .fact : .person,
        source: SourceRef(entry: s.id, offset: s.offset, quote: s.text, label: e.text), confirmed: true, basis: .told, subject: other)
      confirmation = saved == nil ? .failed("Not saved to memory. A memory needs at least three characters.") : .done("Saved to memory")
    }
    if store.topics.contains(where: { $0.recording == e.id && $0.start < s.offset && $0.contains(s.offset) }) || !store.topics.contains(where: { $0.recording == e.id }) {
      Button("Start a new conversation here", systemImage: "scissors") { store.split(e, at: s.offset) }
    }
    Button("Save as note", systemImage: "note.text") {
      let note = Entry(kind: .note, text: s.text, source: e.id, offset: s.offset, evidence: s.text, anchor: s.id)
      confirmation = store.commit([note]) ? .done("Saved a linked note in Library") : .failed("The note wasn’t saved.")
    }
    Button("Bookmark", systemImage: "bookmark") {
      store.commit([Entry(kind: .bookmark, text: s.text, source: e.id, offset: s.offset)])
    }
    Button("Make a reminder", systemImage: "checklist") {
      var a = Entry(kind: .action, text: Review.title(s.text), source: e.id, offset: s.offset, state: .review)
      a.connector = "apple"
      a.tool = "create_reminder"
      a.arguments = Store.json(["title": a.text])
      a.evidence = s.text
      a.speaker = s.speaker
      store.commit([a])
    }
  }

  private func meta(_ e: Entry, speakers: Int, kind: Brief.Kind? = nil) -> String {
    let source = e.origin == "Recorded here" ? "" : e.captured == nil ? "Imported " : "Estimated "
    var parts = [source + (e.captured ?? e.created).formatted(date: .abbreviated, time: .shortened)]
    if let kind, kind != .recording { parts.insert(kind.title, at: 0) }
    if let d = e.duration { parts.append(Duration.seconds(d).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))) }
    if speakers > 1 { parts.append("\(speakers) speakers") }
    if let o = e.origin, o != "Imported" { parts.append(o) }
    return parts.joined(separator: " · ")
  }

  private func topicMeta(_ t: Topic, in e: Entry) -> String {
    var parts = [store.date(of: t).formatted(date: .abbreviated, time: e.captured == nil ? .omitted : .shortened)]
    parts.append(Entry.stamp(t.start) + "–" + Entry.stamp(t.end) + " of " + e.text)
    return parts.joined(separator: " · ")
  }

  private struct Speaking: Identifiable { let id: String }

  private func transcript(_ e: Entry, _ spans: [Entry]) -> String {
    ([e.text, ""] + spans.map { "[\($0.stamp)] " + ($0.speaker.map { $0 + ": " } ?? "") + $0.text }).joined(separator: "\n")
  }
}

/// One transcript line. Consecutive lines from the same speaker read as one turn: the speaker and
/// time appear once at the start, so the page reads like a conversation rather than a log.
private struct Line: View {
  let span: Entry
  let active: Bool
  let marked: Bool
  var turn = true
  var owner = false
  var clear = true
  let play: () -> Void
  var body: some View {
    Button(action: play) {
      VStack(alignment: .leading, spacing: 3) {
        if turn || marked {
          HStack(spacing: Space.xs) {
            if turn, let s = span.speaker {
              Text(owner ? "You" : s).font(Typeface.label)
                .foregroundStyle(Segmenter.isAnonymous(s) ? Palette.tertiary : owner ? Palette.ember : Palette.secondary)
            }
            if turn { Text(span.stamp).font(Typeface.mono).foregroundStyle(active ? Palette.ember : Palette.tertiary) }
            if marked {
              Image(systemName: "bookmark.fill").imageScale(.small).foregroundStyle(Palette.secondary)
                .accessibilityLabel("Bookmarked")
            }
          }
        }
        Text(span.text).font(Typeface.body).foregroundStyle(active ? Palette.ember : clear ? Palette.ink : Palette.tertiary)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, turn ? 12 : 2)
      .padding(.bottom, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.press)
    .accessibilityLabel((span.speaker.map { (owner ? "You" : $0) + ", " } ?? "") + (clear ? "" : "Unclear, ") + span.text)
    .accessibilityHint("Plays from \(span.stamp). Touch and hold for more.")
  }
}

private struct PlayerBar: View {
  let player: Player
  /// The thumb follows the finger here while dragging; the timer can't pull it back.
  @State private var scrub: Double?
  var body: some View {
    HStack(spacing: Space.s) {
      Button { player.toggle() } label: {
        Image(systemName: player.playing ? "pause.fill" : "play.fill")
          .contentTransition(.symbolEffect(.replace))
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(Palette.canvas)
          .frame(width: 40, height: 40)
          .background(Palette.ink, in: Circle())
      }
      .buttonStyle(.press)
      .accessibilityLabel(player.playing ? "Pause" : "Play")
      Slider(
        value: Binding(get: { scrub ?? player.time }, set: { scrub = $0 }),
        in: 0...max(player.duration, 1),
        onEditingChanged: { editing in
          if !editing, let target = scrub {
            player.move(to: target)
            scrub = nil
          }
        }
      )
      .tint(Palette.ember)
      .accessibilityLabel("Position")
      .accessibilityValue(Entry.stamp(scrub ?? player.time))
      Text(Entry.stamp(scrub ?? player.time)).font(Typeface.mono).foregroundStyle(Palette.secondary)
        .frame(minWidth: 44, alignment: .trailing)
    }
    .padding(.horizontal, Space.m)
    .padding(.vertical, 10)
    .background(Palette.raised, in: Capsule())
    .overlay(Capsule().strokeBorder(Palette.hairline))
    .padding(.horizontal, Space.s)
    .padding(.bottom, Space.xs)
  }
}

// MARK: Note

struct NoteView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let id: String
  @State private var text = ""
  @State private var loaded = false
  @State private var confirmation: Confirmation?
  @State private var confirmDelete = false

  var body: some View {
    Group {
      if let e = store.entry(id) {
        TextEditor(text: $text)
          .font(Typeface.body)
          .scrollContentBackground(.hidden)
          .padding(.horizontal, Space.page - 5)
          .onAppear {
            if !loaded { text = e.text; loaded = true }
          }
          .onDisappear { save(e) }
          .safeAreaInset(edge: .bottom) {
            if let source = store.entry(e.source) {
              NavigationLink(value: Route.passage(source.id, e.offset)) {
                Label(source.text + " · " + e.stamp, systemImage: "waveform").font(Typeface.callout)
                  .foregroundStyle(Palette.ember).frame(minHeight: 44)
              }
            }
          }
          .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
              Menu {
                Button("Remember this", systemImage: "circle.dotted.circle") {
                  save(e)
                  let saved = store.remember(text, source: SourceRef(entry: e.id, quote: text, label: "Note"), confirmed: true)
                  confirmation = saved == nil ? .failed("Not saved to memory. A memory needs at least three characters.") : .done("Saved to memory")
                }
                ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
                Divider()
                Button("Delete note", systemImage: "trash", role: .destructive) { confirmDelete = true }
              } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("More")
            }
          }
      } else {
        Quiet(title: "This note was deleted").padding(Space.page).frame(maxHeight: .infinity, alignment: .top)
      }
    }
    .confirmation($confirmation)
    .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("Delete note", role: .destructive) {
        if let e = store.entry(id) {
          store.delete(e)
          if store.entry(id) == nil { dismiss() }
        }
      }
    } message: {
      Text("Anything already sent to other apps stays there.")
    }
    .canvas()
    .navigationTitle("Note")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func save(_ e: Entry) {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard loaded, !t.isEmpty, t != e.text, let current = store.entry(e.id) else { return }
    var c = current
    c.text = t
    store.commit([c])
  }
}


private struct TranscriptPreview: View {
  struct Selection: Identifiable {
    let id = UUID()
    let engine: RecordingSpeech
    let start: Double
  }

  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let recordingID: String
  let selection: Selection
  @State private var spans: [Entry]?
  @State private var failed = false

  var body: some View {
    NavigationStack {
      List {
        Section {
          if failed {
            Text("Couldn’t preview this audio with \(selection.engine.title).")
          } else if let spans {
            if spans.isEmpty { Text("No speech was transcribed in this excerpt.") }
            ForEach(spans) { span in
              VStack(alignment: .leading, spacing: 4) {
                Text(span.stamp).font(Typeface.meta).foregroundStyle(Palette.secondary)
                Text(span.text).textSelection(.enabled)
              }
            }
          } else {
            ProgressView("Transcribing excerpt")
          }
        } header: {
          Text(selection.engine.title + " · from " + Entry.stamp(selection.start))
        } footer: {
          Text("This local preview covers up to one minute. The saved transcript stays as it was.")
        }
      }
      .navigationTitle("Transcript preview")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
      .task {
        do {
          spans = try await store.previewTranscript(recordingID, start: selection.start, engine: selection.engine)
        } catch {
          if !Task.isCancelled { failed = true }
        }
      }
      .onChange(of: store.canProcess) { _, available in
        if !available { spans = nil; dismiss() }
      }
    }
  }
}

/// Asks whether the speaker who sounded closest to the NotePin was the owner. One tap names them
/// in this recording and teaches Memo the owner's voice as the NotePin hears it.
private struct WearerQuestion: View {
  @Environment(Store.self) private var store
  let speaker: String
  let confirm: () -> Void
  let decline: () -> Void
  let open: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: Space.s) {
      Button(action: open) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Is \(speaker) you?").font(Typeface.body.weight(.medium)).foregroundStyle(Palette.ink)
          Text("Their voice was closest to the NotePin.").font(Typeface.meta).foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.press)
      .accessibilityHint("Shows their lines and other choices")
      HStack(spacing: Space.xs) {
        Button("Yes, that’s me", action: confirm).buttonStyle(.chip)
        Button("No", action: decline).buttonStyle(.chip)
      }
      .disabled(store.busy)
    }
    .padding(Space.m)
    .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
  }
}
