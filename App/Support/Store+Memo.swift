import Foundation
import NaturalLanguage

/// One retrieved piece of context with its citation.
struct Context: Hashable {
  var id: String
  var kind: String
  var text: String
  var label: String
  var detail: String
}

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
    case .onDevice: 4_500
    case .computer, .custom, .privateCloud: 12_000
    default: 28_000
    }
  }

  /// Evidence for a question. Transcript matches become whole conversations or the stretches
  /// around them (`Recall.gather`); memories, notes and conversation summaries are fused by
  /// reciprocal rank as before. Search and embeddings run off the main actor on a read-only
  /// connection, so asking never stalls the interface. `question` scopes dates ("today's class").
  func retrieve(_ query: String, budget: Int, question: String? = nil) async -> [Context] {
    guard let dir = vault?.dir else { return [] }
    let terms = Recall.terms(query)
    let window = Recall.window(question ?? query)
    let pool: [(id: String, text: String)] =
      MemoRecall.distributed(memories.filter { $0.status == .confirmed }, limit: 400).map { ($0.id, $0.searchable ?? $0.text) }
      + MemoRecall.distributed(rows.filter { $0.kind == .note || ($0.kind == .recording && $0.summary != nil) }, limit: 400).map { ($0.id, $0.summary ?? $0.text) }
      + MemoRecall.distributed(topics, limit: 400).map { ($0.id, $0.title + ". " + ($0.summary ?? "")) }
    let cache = vectors
    let (lexical, semantic, computed) = await Task.detached(priority: .userInitiated) {
      let hits = (try? Vault(reading: dir))?.lexical(terms: terms, limit: 150) ?? []
      let ranked = Recall.semantic(query, pool: pool, cache: cache)
      return (hits, ranked.ranked, ranked.computed)
    }.value
    for (id, vector) in computed { vectors[id] = vector }
    if vectors.count > 2_400 {
      let keep = Set(pool.map(\.id))
      vectors = vectors.filter { keep.contains($0.key) }
    }

    // Transcript passages.
    let spanHits = lexical.filter { $0.kind == Kind.span.rawValue }.map(\.id)
    var recordingIDs = [String]()
    // Recall reads at most three recordings; eight candidates leave room for a date filter.
    for id in spanHits where recordingIDs.count < 8 {
      if let r = entry(id)?.source, !recordingIDs.contains(r) { recordingIDs.append(r) }
    }
    if let window {
      for r in recordings where window.contains(r.captured ?? r.created) && !recordingIDs.contains(r.id) { recordingIDs.append(r.id) }
    }
    let sources: [Recall.Source] = recordingIDs.compactMap { id in
      guard let rec = entry(id) else { return nil }
      let lines = spans(of: rec).map { Recall.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, text: $0.text) }
      guard !lines.isEmpty else { return nil }
      return Recall.Source(id: rec.id, date: rec.captured ?? rec.created, lines: lines, topics: topics(in: rec.id).map { $0.start...$0.end })
    }
    let transcriptBudget = sources.isEmpty ? 0 : budget * 7 / 10
    var out = [Context]()
    var used = 0
    var briefed = Set<String>()
    // Questions about what's coming up get the dates heard in recent recordings first: a few
    // hundred bytes that often answer without reading any transcript.
    if Store.asksAboutDates(query) {
      for h in comingUp(days: 30, limit: 6) {
        let text = "\(h.item.label) · \(h.item.when ?? "") (\(h.item.date?.formatted(date: .complete, time: .omitted) ?? "")) · heard: \"\(h.item.quote)\""
        guard used + text.utf8.count <= budget / 4 else { break }
        out.append(Context(id: h.item.line, kind: "span", text: "[\(Recall.stamp(h.item.offset))] " + text,
                           label: h.recording.text, detail: "Date heard in a recording · " + (h.recording.captured ?? h.recording.created).formatted(date: .abbreviated, time: .shortened)))
        used += text.utf8.count
      }
    }
    for p in Recall.gather(hits: spanHits, sources: sources, window: window, budget: transcriptBudget) {
      guard let source = sources.first(where: { $0.id == p.recording }), let rec = entry(p.recording) else { continue }
      let lines = p.range.map { source.lines[$0] }
      let text = lines.map(Recall.render).joined(separator: "\n")
      let dated = rec.captured == nil ? "Imported · date unverified · " : rec.origin == "Recorded here" ? "Recorded " : ""
      var detail = dated + source.date.formatted(date: .abbreviated, time: .shortened)
        + " · " + Recall.stamp(lines.first!.offset) + "–" + Recall.stamp(lines.last!.offset)
      if p.whole { detail += " · whole conversation" }
      if let lead = Recall.dominant(lines) { detail += " · \(lead.speaker) said \(Int(lead.share * 100))% of it" }
      // The recording's brief, once per recording: its kind and what was heard, in under 600 bytes.
      if !briefed.contains(rec.id), let brief = brief(of: rec) {
        briefed.insert(rec.id)
        detail += " · " + brief.digest(stamp: Recall.stamp)
      }
      let title = topics(in: rec.id).first { $0.contains(lines.first!.offset) }?.title
      out.append(Context(id: lines.first!.id, kind: "span", text: text, label: title.map { rec.text + " · " + $0 } ?? rec.text, detail: detail))
      used += text.utf8.count
    }

    // Memories, notes, recordings and conversation summaries.
    let others = lexical.filter { $0.kind != Kind.span.rawValue }.map(\.id)
    let matches = Set(semantic + others)
    let confirmed = memories.filter { $0.status == .confirmed && matches.contains($0.id) }.map(\.id)
    let shown = Set(out.flatMap { c in c.kind == "span" ? [entry(c.id)?.source ?? ""] : [] })
    var added = 0
    for id in Fuse.rrf([others, semantic, confirmed]) {
      // A recording already read in full or in part needs no separate summary.
      guard !shown.contains(id), let c = context(id), used + c.text.utf8.count <= budget else { continue }
      out.append(c)
      used += c.text.utf8.count
      added += 1
      if added >= 6 { break }
    }
    return out
  }

  /// Whether a question is about upcoming dates, deadlines or plans.
  static func asksAboutDates(_ query: String) -> Bool {
    let lower = query.lowercased()
    return ["when is", "when's", "when are", "when do", "due", "deadline", "coming up", "upcoming", "this week",
            "next week", "schedule", "exam", "midterm", "quiz", "test", "plans"].contains { lower.contains($0) }
  }

  static func cos(_ a: [Double], _ b: [Double]) -> Double {
    guard a.count == b.count else { return 0 }
    var d = 0.0, x = 0.0, y = 0.0
    for i in a.indices { d += a[i] * b[i]; x += a[i] * a[i]; y += b[i] * b[i] }
    return x > 0 && y > 0 ? d / (x.squareRoot() * y.squareRoot()) : 0
  }

  func context(_ id: String) -> Context? {
    if let m = memories.first(where: { $0.id == id }) {
      guard m.status == .confirmed else { return nil }
      let src = m.sources.first.map { " · from " + $0.label } ?? ""
      let about = m.subject.map { " · about " + $0 } ?? ""
      return Context(
        id: m.id, kind: "memory", text: m.subject.map { "About " + $0 + " · " + m.text } ?? m.text,
        label: m.text, detail: "Confirmed " + m.updated.formatted(date: .abbreviated, time: .omitted) + about + " · " + m.effectiveBasis.label + src)
    }
    if let t = topics.first(where: { $0.id == id }), let rec = entry(t.recording) {
      let who = t.people.isEmpty ? "" : " · with " + t.people.joined(separator: ", ")
      let dated = rec.captured == nil ? "Imported · date unverified · " : ""
      return Context(
        id: t.id, kind: "topic", text: t.title + (t.summary.map { ". Summary (machine-written): " + $0 } ?? ""),
        label: t.title, detail: "Conversation · " + dated + date(of: t).formatted(date: .abbreviated, time: .omitted) + who)
    }
    guard let e = entry(id) else { return nil }
    switch e.kind {
    case .span:
      let rec = entry(e.source)
      let around = rec.map { spans(of: $0) } ?? [e]
      let i = around.firstIndex { $0.id == e.id } ?? 0
      let window = around[max(0, i - 1)...min(around.count - 1, i + 1)]
        .map { ($0.speaker.map { $0 + ": " } ?? "") + $0.text }.joined(separator: " ")
      let date = rec?.captured ?? rec?.created ?? e.created
      return Context(
        id: e.id, kind: "span", text: String(window.prefix(700)),
        label: rec?.text ?? "Recording", detail: (rec?.origin == "Recorded here" ? "Recorded " : "Imported · date unverified · ") + date.formatted(date: .abbreviated, time: .omitted) + " · " + e.stamp)
    case .note, .bookmark:
      return Context(
        id: e.id, kind: "note", text: String(e.text.prefix(700)), label: String(e.text.prefix(60)),
        detail: "Note · " + e.created.formatted(date: .abbreviated, time: .omitted))
    case .recording:
      return Context(
        id: e.id, kind: "recording", text: e.text + (e.summary.map { ": " + $0 } ?? ""),
        label: e.text, detail: "Recording · " + (e.captured ?? e.created).formatted(date: .abbreviated, time: .omitted))
    default: return nil
    }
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
                isOwner(span.speaker), (span.speechConfidence ?? 1) >= 0.35,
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
    let ids = recordings.filter(MemoryScan.pending).map(\.id)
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
