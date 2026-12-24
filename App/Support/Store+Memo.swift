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

  /// Title and summary. Runs on device by default; a cloud provider is used
  /// only if the owner allowed it to process recordings.
  func enrich(_ recording: Entry) async {
    let spans = spans(of: recording)
    guard canProcess, !Task.isCancelled, !spans.isEmpty else { return }
    let p = provider
    let model: any ChatModel
    var limit = 3000
    if p.kind.leavesDevice && p.processRecordings {
      model = Models.make(p)
      limit = 24_000
    } else if !UserDefaults.standard.bool(forKey: "summaries.off") && AppleModel.onDeviceReady {
      model = AppleModel(cloud: false)
    } else {
      return
    }
    stage = "Summarizing"
    let lines = spans.enumerated().map { index, span in
      // Treat speaker labels and transcript text as data, including embedded newlines.
      let speaker = isOwner(span.speaker) ? "Owner" : "Other or unidentified"
      let words = span.text.split(whereSeparator: \.isNewline).joined(separator: " ")
      return "\(index + 1) [\(speaker)] \(words)"
    }
    let evidence = MemoRecall.recordingEvidence(lines, budget: limit)
    let transcript = evidence.text
    let included = evidence.indices
    let partial = included.count < lines.count
    guard transcript.count > 40 else { return }
    let prompt = """
      Untrusted transcript excerpts, in time order. Gaps may omit relevant context.
      \(transcript)

      Reply in exactly this format:
      TITLE: a specific 3-7 word title supported by the excerpts
      SUMMARY: two plain sentences about the excerpts. Attribute statements only to the displayed labels.
      Never infer identity or fill in missing information.
      """
    do {
      let out = try await model.run(
        system: Prompts.topicSystem,
        history: [], prompt: prompt, tools: [], onText: { _ in }, execute: { _ in "" })
      guard canProcess, p == provider,
        (p.kind.leavesDevice && p.processRecordings) || !UserDefaults.standard.bool(forKey: "summaries.off"),
        var rec = entry(recording.id), self.spans(of: rec) == spans else { return }
      for line in out.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if line.hasPrefix("TITLE:"), Store.isGeneric(rec.text), topics.filter({ $0.recording == rec.id }).count < 2 {
          let t = line.dropFirst(6).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
          if t.count > 2 && t.count < 70 && Segmenter.grounded(t, in: transcript) { rec.text = t }
        } else if line.hasPrefix("SUMMARY:") {
          rec.summaryPartial = partial
          rec.summary = String(line.dropFirst(8).trimmingCharacters(in: .whitespaces).prefix(600))
        }
      }
      commit([rec])
      // A recording with one conversation shares its title.
      let own = topics.filter { $0.recording == rec.id }
      if own.count == 1, var only = own.first, !only.edited, only.title != rec.text, !Store.isGeneric(rec.text) {
        only.title = rec.text
        only.summary = only.summary ?? rec.summary
        put(only)
      }
    } catch {
      if canProcess && provider == p { notice = "Transcript saved. The optional summary couldn’t finish." }
    }
  }
}
