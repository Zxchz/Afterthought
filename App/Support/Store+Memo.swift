import Foundation
import NaturalLanguage

nonisolated enum TickTickTools {
  static let all: [ToolInfo] = [
    ToolInfo(
      name: "create_task", title: "Add a task",
      summary: "Create a task in your chosen private TickTick list, verified by reading it back.",
      schema: #"{"type":"object","properties":{"title":{"type":"string"},"due":{"type":"string","description":"Optional ISO 8601 due time with offset"}},"required":["title"]}"#,
      digest: "ticktick.1", risk: .write, permission: .ask)
  ]
}

nonisolated extension Gist {
  /// How much of a transcript a service gets. The big hosted models take the longest recordings
  /// whole. Others get what fits a small context.
  static func budget(_ kind: ProviderKind) -> Int {
    switch kind {
    case .onDevice, .privateCloud: 3_000
    case .computer, .custom: 16_000
    case .openRouter, .ollamaCloud: 48_000
    case .chatGPT, .openAI, .anthropic: 160_000
    }
  }
}

extension Store {
  // MARK: Retrieval

  /// Bytes of evidence per question. The on-device model has a small context window and local
  /// servers often default to a few thousand tokens. Hosted models read whole conversations.
  static func evidenceBudget(_ kind: ProviderKind) -> Int {
    switch kind {
    case .onDevice, .privateCloud: Evidence.budget(onDevice: true, local: true)
    case .computer, .custom: Evidence.budget(onDevice: false, local: true)
    default: Evidence.budget(onDevice: false, local: false)
    }
  }

  /// A read-only copy of the library for work off the main actor.
  var shelf: Shelf {
    Shelf(rows: rows, memories: memories, topics: topics, ownerName: ownerName, ignoring: ignoredRecordings)
  }

  /// Evidence for a question (`Evidence.gather`), gathered off the main actor on a read-only
  /// connection so asking never stalls the interface. `question` scopes dates ("today's class").
  /// When the words used find little and a model may answer, it is asked once for other words
  /// people might have said, and the search runs again.
  func retrieve(_ query: String, budget: Int, question: String? = nil, rephrase: Bool = false,
                priority: TaskPriority = .userInitiated, joining: Bool = true) async -> Evidence.Found {
    // Asked before the warm-up finished: join it, which also speeds it up, rather than repeat it.
    if joining, let warming { await warming.value }
    guard let dir = vault?.dir else { return Evidence.Found(contexts: [], computed: [:], solid: false) }
    let library = shelf, noticed = found.mapValues(\.finds)
    func gather(_ extra: [String]) async -> Evidence.Found {
      let cache = vectors
      let result = await Task.detached(priority: priority) {
        Evidence.gather(library, directory: dir, query: query, budget: budget, question: question, vectors: cache, extra: extra,
                        finds: { noticed[$0.id] ?? library.finds(in: $0) })
      }.value
      for (id, vector) in result.computed { vectors[id] = vector }
      return result
    }
    var out = await gather([])
    if rephrase, !out.solid, !Task.isCancelled {
      let words = await otherWords(for: question ?? query)
      if !words.isEmpty, !Task.isCancelled { out = await gather(words) }
    }
    if vectors.count > 2_400 {
      let keep = Set(memories.map(\.id) + topics.map(\.id) + rows.filter { $0.kind == .note || $0.kind == .recording }.map(\.id))
      vectors = vectors.filter { keep.contains($0.key) }
    }
    return out
  }

  /// Works out quietly, just after opening, what the first question would otherwise wait for.
  /// Local only.
  func warmSearch() async {
    guard canProcess, vectors.isEmpty, warming == nil else { return }
    let work = Task(priority: .utility) { _ = await retrieve("recordings", budget: 1_000, priority: .utility, joining: false) }
    warming = work
    await work.value
    warming = nil
  }

  /// Words a model suggests for a search that came up thin. Only the question is sent.
  private func otherWords(for question: String) async -> [String] {
    guard modelReady else { return [] }
    let reply = try? await Models.make(provider).run(
      system: Prompts.otherWords, history: [], prompt: question, tools: [], onText: { _ in }, execute: { _ in "" })
    return Prompts.words(from: reply ?? "")
  }

  /// Whether a question is about upcoming dates, deadlines or plans.
  static func asksAboutDates(_ query: String) -> Bool { Evidence.asksAboutDates(query) }

  static func cos(_ a: [Double], _ b: [Double]) -> Double {
    guard a.count == b.count else { return 0 }
    var d = 0.0, x = 0.0, y = 0.0
    for i in a.indices { d += a[i] * b[i]; x += a[i] * a[i]; y += b[i] * b[i] }
    return x > 0 && y > 0 ? d / (x.squareRoot() * y.squareRoot()) : 0
  }

  func context(_ id: String) -> Context? {
    Evidence.context(id, memory: { id in memories.first { $0.id == id } }, topic: { id in topics.first { $0.id == id } },
                     entry: entry, spans: spans(of:), topicDate: date(of:))
  }

  // MARK: Memory

  @discardableResult
  func remember(_ text: String, kind: MemoryKind = .fact, source: SourceRef, confirmed: Bool, basis: Basis = .told, subject: String? = nil) -> Memory? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard t.count >= 3 else { return nil }
    if !confirmed && skippedQuestions.contains(Memory.dismissal(t, subject: subject)) { return nil }
    if !confirmed && memories.contains(where: { $0.subject == subject && $0.history.contains { $0.text.caseInsensitiveCompare(t) == .orderedSame } }) { return nil }
    if let existing = memories.first(where: { $0.subject == subject && $0.text.caseInsensitiveCompare(t) == .orderedSame }) {
      var m = existing
      if !m.sources.contains(where: { $0.entry == source.entry && $0.quote == source.quote }) { m.sources.append(source) }
      if confirmed { m.status = .confirmed }
      m.updated = Date()
      return put(m) ? m : nil
    }
    var m = Memory(text: t, kind: kind, status: confirmed ? .confirmed : .suggested, subject: subject, sources: [source])
    m.basis = basis
    return put(m) ? m : nil
  }

  func confirm(_ m: Memory, basis: Basis? = nil) {
    var c = m
    if let basis { c.basis = basis }
    c.status = .confirmed
    c.updated = Date()
    put(c)
  }

  func correct(_ m: Memory, to text: String, reason: String) {
    var c = m
    c.history.append(Revision(text: m.text, until: Date(), reason: reason))
    c.text = text
    c.status = .confirmed
    c.updated = Date()
    put(c)
  }

  /// The model that may read recordings now: one the owner chose and allowed, else the iPhone's own.
  /// It only ever gets transcript text. Audio is transcribed here and never sent.
  private var reader: Int? {
    if readsRecordings { return Gist.allowed }
    return !UserDefaults.standard.bool(forKey: "summaries.off") && AppleModel.onDeviceReady ? Gist.onDevice : nil
  }

  /// Names a recording, sums it up in a sentence and, with an allowed model, notes what might matter later.
  /// Returns false when the model couldn't be reached.
  @discardableResult
  func enrich(_ recording: Entry) async -> Bool {
    let spans = spans(of: recording)
    guard canProcess, !Task.isCancelled, !spans.isEmpty, let by = reader else { return true }
    let p = provider
    let model: any ChatModel = by == Gist.allowed ? Models.make(p) : AppleModel(cloud: false)
    if scanning == recording.id { stage = "Summarizing" }
    let library = shelf
    let lines = spans.enumerated().map { "\($0 + 1) " + Gist.line($1, library) }
    let notes = by == Gist.allowed && Gist.recent(recording)
    let most = Gist.budget(by == Gist.allowed ? p.kind : .onDevice)
    var evidence = MemoRecall.recordingEvidence(lines, budget: most)
    guard evidence.text.count > 40 else { return true }
    func read() async throws -> String {
      try await model.run(
        system: notes ? Prompts.readerSystem : Prompts.topicSystem, history: [],
        prompt: Gist.prompt(evidence.text, notes: notes, recorded: recording.captured, ownerName: library.ownerName), tools: [],
        onText: { _ in }, execute: { _ in "" })
    }
    do {
      let reply: String
      do { reply = try await read() } catch {
        // A long recording may be more than this model takes. Try once with excerpts of it, so one
        // recording can't hold up the rest.
        guard evidence.text.utf8.count > 16_000, canProcess, !Task.isCancelled, p == provider else { throw error }
        evidence = MemoRecall.recordingEvidence(lines, budget: 16_000)
        reply = try await read()
      }
      let out = Gist.read(reply), transcript = evidence.text
      guard canProcess, p == provider, reader == by, var rec = entry(recording.id), self.spans(of: rec) == spans else { return true }
      if let t = out.title, Store.isGeneric(rec.text), (3..<70).contains(t.count), Segmenter.grounded(t, in: transcript) { rec.text = t }
      if let line = out.summary, !line.isEmpty {
        rec.summaryPartial = evidence.indices.count < lines.count
        rec.summary = String(line.prefix(300))
      }
      if notes {
        let said = spans.map { ($0.offset, $0.text) }, given = transcript + " " + (library.ownerName ?? "")
        rec.ideas = Gist.notes(out.ideas, lines: said, shown: evidence.indices, given: given)
        rec.background = Gist.notes(out.background, lines: said, shown: evidence.indices, given: given)
      }
      rec.gistBy = by
      commit([rec])
      // A recording with one conversation shares its title.
      let own = topics.filter { $0.recording == rec.id }
      if own.count == 1, var only = own.first, !only.edited, only.title != rec.text, !Store.isGeneric(rec.text) {
        only.title = rec.text
        only.summary = only.summary ?? rec.summary
        put(only)
      }
      return true
    } catch {
      return by == Gist.onDevice
    }
  }

  /// Reads recordings that have no name or summary yet, newest first, one at a time. Stops when the
  /// service can't be reached and picks up again the next time something changes or the app opens.
  func catchUp() {
    guard gistJob == nil, canProcess, scanning == nil, let by = reader else { return }
    guard recordings.contains(where: { waits($0, by) || by == Gist.allowed && unweighed($0) }) else { return }
    gistJob = Task {
      defer { gistJob = nil }
      while canProcess, !Task.isCancelled, scanning == nil, reader == by, let next = recordings.first(where: { waits($0, by) }) {
        gistTried.insert(next.id)
        guard await enrich(next) else { break }
      }
      await weigh()
      settleFinds()
    }
  }

  /// Notes nobody has weighed yet, unless weighing them already failed since the app opened.
  func unweighed(_ e: Entry) -> Bool {
    e.state == .ready && !ignoredRecordings.contains(e.id) && Gist.recent(e) && !gistTried.contains("weigh " + e.id) && (e.ideas ?? []).contains { $0.told == nil }
  }

  private func waits(_ e: Entry, _ by: Int) -> Bool {
    e.state == .ready && !gistTried.contains(e.id) && !ignoredRecordings.contains(e.id) && Gist.due(e, reader: by, untitled: Store.isGeneric(e.text))
  }

  /// The owner chose this service and now lets it read recordings too.
  func allowReading() {
    var p = provider
    guard p.kind.leavesDevice, !(p.kind == .computer && Guards.routedOff(p.model)) else { return }
    p.shareContext = true
    p.processRecordings = true
    UserDefaults.standard.set(try? JSONEncoder().encode(p), forKey: "profile." + p.kind.rawValue)
    ProviderConfig.current = p
    provider = p
    readAgain()
  }

  /// After the model or what it may read changes, recordings it hasn't seen get another look.
  func readAgain() {
    gistTried = []
    Task { await refreshFinds() }
  }
}
