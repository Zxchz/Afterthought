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
    case .onDevice: Evidence.budget(onDevice: true, local: true)
    case .computer, .custom, .privateCloud: Evidence.budget(onDevice: false, local: true)
    default: Evidence.budget(onDevice: false, local: false)
    }
  }

  /// A read-only copy of the library for work off the main actor.
  var shelf: Shelf {
    Shelf(rows: rows, memories: memories, topics: topics, ownerName: ownerName, ignoring: ignoredRecordings)
  }

  /// Evidence for a question (`Evidence.gather`), gathered off the main actor on a read-only
  /// connection so asking never stalls the interface. `question` scopes dates ("today's class").
  func retrieve(_ query: String, budget: Int, question: String? = nil) async -> [Context] {
    guard let dir = vault?.dir else { return [] }
    let library = shelf, cache = vectors
    let work = Task<(contexts: [Context], computed: Evidence.Vectors), Never>.detached(priority: .userInitiated) {
      Evidence.gather(library, directory: dir, query: query, budget: budget, question: question, vectors: cache)
    }
    let (out, computed) = await work.value
    for (id, vector) in computed { vectors[id] = vector }
    if vectors.count > 2_400 {
      let keep = Set(memories.map(\.id) + topics.map(\.id) + rows.filter { $0.kind == .note || $0.kind == .recording }.map(\.id))
      vectors = vectors.filter { keep.contains($0.key) }
    }
    return out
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

  /// Speaker corrections use the same local extraction as the initial pass.
  func extractMemories(_ recording: Entry, spans: [Entry]) {
    for m in MemoryScan.candidates(recording, spans: spans, alias: alias, ownerName: ownerName) {
      if let source = m.sources.first {
        remember(m.text, kind: m.kind, source: source, confirmed: false, basis: m.effectiveBasis, subject: m.subject)
      }
    }
  }

  /// Title, summary and memory suggestions. Runs on device by default; a cloud provider is used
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
      MEMORY: kind | standalone durable fact about the owner | line number | exact supporting quote
      Return zero to three MEMORY lines. Cite one complete Owner line that directly supports the whole claim.
      Kinds: preference, goal, project, decision, person, about.
      Omit passing reactions, ongoing banter, incomplete thoughts, quotes, questions, hypothetical plans,
      and claims contradicted or qualified in nearby lines. Preserve important qualifiers and negations.
      Never infer identity or fill in missing information. Return no memory if evidence is ambiguous.
      """
    do {
      let out = try await model.run(
        system: Prompts.topicSystem + " Only lines marked Owner may support a personal memory.",
        history: [], prompt: prompt, tools: [], onText: { _ in }, execute: { _ in "" })
      guard canProcess, p == provider,
        (p.kind.leavesDevice && p.processRecordings) || !UserDefaults.standard.bool(forKey: "summaries.off"),
        var rec = entry(recording.id), self.spans(of: rec) == spans else { return }
      var proposed = 0
      for line in out.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if line.hasPrefix("TITLE:"), Store.isGeneric(rec.text), topics.filter({ $0.recording == rec.id }).count < 2 {
          let t = line.dropFirst(6).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
          if t.count > 2 && t.count < 70 && Segmenter.grounded(t, in: transcript) { rec.text = t }
        } else if line.hasPrefix("SUMMARY:") {
          rec.summaryPartial = partial
          rec.summary = String(line.dropFirst(8).trimmingCharacters(in: .whitespaces).prefix(600))
        } else if line.hasPrefix("MEMORY:") {
          let parts = line.dropFirst(7).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
          guard proposed < 3, parts.count == 4, let kind = MemoryKind(rawValue: parts[0].lowercased()),
                parts[1].count <= 180, let number = Int(parts[2]), number > 0,
                included.contains(number - 1) else { continue }
          let span = spans[number - 1]
          let quote = parts[3].trimmingCharacters(in: CharacterSet(charactersIn: "“”\""))
          guard quote.count > 12, span.text.localizedCaseInsensitiveContains(quote),
                isOwner(span.speaker), Clarity.isClear(span),
                !Extract.uncertain(span.text, spoken: true),
                span.text.trimmingCharacters(in: .whitespacesAndNewlines).last.map({ ".!".contains($0) }) == true
          else { continue }
          proposed += 1
          remember(
            parts[1], kind: kind,
            source: SourceRef(entry: span.id, offset: span.offset, quote: span.text, label: rec.text, date: rec.captured ?? rec.created),
            confirmed: false, basis: .summarized)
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

extension Store {
  /// Read stored transcript lines only. Never re-run speech, task rules or enrichment.
  func backfillMemories() async {
    guard canProcess, !restoring, memoryScanProgress == nil, let vault else { return }
    let ids = recordings.filter { MemoryScan.pending($0) && !ignoredRecordings.contains($0.id) }.map(\.id)
    guard !ids.isEmpty else { return }
    defer { memoryScanProgress = nil }
    for (index, id) in ids.enumerated() {
      guard canProcess, !restoring, self.vault === vault, !Task.isCancelled else { return }
      guard let item = entry(id), MemoryScan.pending(item), scanning != id else { continue }
      let lines = spans(of: item)
      guard !lines.isEmpty else { continue }
      memoryScanProgress = "Checking saved transcripts · \(index + 1) of \(ids.count)"
      let speaker = ownerName
      let wakeName = alias
      let candidates = await Task.detached(priority: .utility) {
        MemoryScan.candidates(item, spans: lines, alias: wakeName, ownerName: speaker)
      }.value
      guard canProcess, !restoring, self.vault === vault, !Task.isCancelled else { return }
      guard entry(id) == item, scanning != id, spans(of: item) == lines,
            speaker == ownerName, wakeName == alias else { continue }
      guard saveMemoryScan(item, candidates: candidates) else { return }
      await Task.yield()
    }
  }

  @discardableResult
  func saveMemoryScan(_ item: Entry, candidates: [Memory]) -> Bool {
    guard let vault, canProcess, !restoring, MemoryScan.pending(item) else { return false }
    let updates = MemoryScan.changes(candidates, existing: memories, dismissed: skippedQuestions)
    do {
      try MemoryScan.persist(updates, recording: item, in: vault)
      if let index = rows.firstIndex(where: { $0.id == item.id }) {
        rows[index].revision += 1
        rows[index].memoryScanVersion = MemoryScan.version
      }
      if !updates.isEmpty {
        let ids = Set(updates.map(\.id))
        memories.removeAll { ids.contains($0.id) }
        memories.append(contentsOf: updates)
      }
      scheduleBackup()
      return true
    } catch {
      notice = "Memory review paused. Afterthought will try again when you reopen it."
      try? reload()
      return false
    }
  }
}
