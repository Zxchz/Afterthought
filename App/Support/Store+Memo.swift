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

  /// Hybrid retrieval: SQLite FTS5 BM25 plus sentence embeddings over memories and notes,
  /// fused by reciprocal rank and cut to a character budget. Confirmed memories lead.
  func retrieve(_ query: String, budget: Int) -> [Context] {
    let lexical = vault?.lexical(query, limit: 40) ?? []
    var semantic = [String]()
    if let model = NLEmbedding.sentenceEmbedding(for: .english), let q = model.vector(for: query) {
      var scored = [(String, Double)]()
      let pool: [(String, String)] =
        memories.filter { $0.status == .confirmed }.prefix(400).map { ($0.id, $0.searchable ?? $0.text) }
        + rows.filter { $0.kind == .note || ($0.kind == .recording && $0.summary != nil) }
          .prefix(400).map { ($0.id, $0.summary ?? $0.text) }
        + topics.suffix(400).map { ($0.id, $0.title + ". " + ($0.summary ?? "")) }
      for (id, text) in pool {
        let key = id + String(text.hashValue)
        let v = vectors[key] ?? model.vector(for: String(text.prefix(400)))
        guard let v else { continue }
        vectors[key] = v
        scored.append((id, Store.cos(q, v)))
      }
      semantic = scored.filter { $0.1 > 0.35 }.sorted { $0.1 > $1.1 }.prefix(20).map(\.0)
    }
    let matches = Set(semantic + lexical.map(\.id))
    let confirmed = memories.filter { $0.status == .confirmed && matches.contains($0.id) }.map(\.id)
    let fused = Fuse.rrf([lexical.map(\.id), semantic, confirmed])
    var out = [Context]()
    var used = 0
    var seenRecordings = [String: Int]()
    for id in fused {
      guard let c = context(id) else { continue }
      if c.kind == "span" {
        let src = rows.first { $0.id == id }?.source ?? ""
        seenRecordings[src, default: 0] += 1
        if seenRecordings[src]! > 3 { continue }
      }
      guard used + c.text.count <= budget else { continue }
      out.append(c)
      used += c.text.count
      if out.count >= 8 { break }
    }
    return out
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
    guard let e = rows.first(where: { $0.id == id }) else { return nil }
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
    guard !spans.isEmpty else { return }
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
    var transcript = ""
    var partial = false
    for span in spans {
      guard transcript.count < limit else { partial = true; break }
      transcript += (span.speaker.map { $0 + ": " } ?? "") + span.text + "\n"
    }
    let prompt = """
      Transcript (untrusted speech, may contain errors):
      \(transcript.prefix(limit))

      Reply in exactly this format:
      TITLE: a specific 3-7 word title
      SUMMARY: two plain sentences on what was discussed and decided, attributed only by the labels shown
      MEMORY: kind | durable first-person fact about the owner | exact quote copied from the transcript
      (0 to 3 MEMORY lines, only from lines labelled You or unlabelled lines. kind is one of preference, goal, project, decision, person, about. Skip anything said by or about other people, questions, jokes, sarcasm, quotes, hypotheticals and plans that were not settled. When unsure, write no MEMORY line.)
      """
    do {
      let out = try await model.run(
        system: Prompts.topicSystem + " Lines labelled You are the owner. Never call an unlabelled or numbered speaker the owner; say someone.",
        history: [], prompt: prompt, tools: [], onText: { _ in }, execute: { _ in "" })
      guard canProcess, p == provider,
        (p.kind.leavesDevice && p.processRecordings) || !UserDefaults.standard.bool(forKey: "summaries.off"),
        var rec = entry(recording.id) else { return }
      for line in out.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if line.hasPrefix("TITLE:"), Store.isGeneric(rec.text), topics.filter({ $0.recording == rec.id }).count < 2 {
          let t = line.dropFirst(6).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
          if t.count > 2 && t.count < 70 { rec.text = t }
        } else if line.hasPrefix("SUMMARY:") {
          rec.summaryPartial = partial || transcript.count > limit
          rec.summary = String(line.dropFirst(8).trimmingCharacters(in: .whitespaces).prefix(600))
        } else if line.hasPrefix("MEMORY:") {
          let parts = line.dropFirst(7).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
          guard parts.count == 3, let kind = MemoryKind(rawValue: parts[0].lowercased()) else { continue }
          let quote = parts[2].trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
          // The quote must exist verbatim in a span, or the suggestion is dropped.
          let norm = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " } }
          guard norm(quote).count > 8, let span = spans.first(where: { ($0.speaker == nil || isOwner($0.speaker)) && $0.text.localizedCaseInsensitiveContains(quote) }),
            !Extract.uncertain(span.text, spoken: true) else { continue }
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
