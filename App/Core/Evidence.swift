import Foundation

/// One retrieved piece of context with its citation.
nonisolated struct Context: Hashable, Sendable {
  var id: String
  var kind: String
  var text: String
  var label: String
  /// What the model reads about the item, including retrieval notes.
  var detail: String
  /// What the owner sees under a source: date and time only. Nil uses `detail`.
  var shown: String? = nil
}

/// A heard item with the recording it came from.
nonisolated struct HeardItem: Identifiable, Hashable, Sendable {
  var item: Brief.Item
  var recording: Entry
  var id: String { recording.id + item.id }
}

/// An immutable copy of the library that evidence gathering reads off the main actor. Arrays are
/// copy-on-write, so taking one costs only the indexes built here.
nonisolated struct Shelf: Sendable {
  let rows: [Entry]
  let memories: [Memory]
  let topics: [Topic]
  let ownerName: String?
  private let index: [String: Int]
  private let spansBy: [String: [Entry]]
  private let topicsBy: [String: [Topic]]

  /// `ignoring` holds recordings the owner told Memo to ignore. Their lines, topics and the
  /// recordings themselves never reach evidence, Home or memory suggestions.
  init(rows: [Entry], memories: [Memory], topics: [Topic], ownerName: String?, ignoring: Set<String> = []) {
    let rows = ignoring.isEmpty ? rows : rows.filter { e in
      switch e.kind {
      case .recording: !ignoring.contains(e.id)
      case .span, .bookmark: !ignoring.contains(e.source ?? "")
      default: true
      }
    }
    let topics = ignoring.isEmpty ? topics : topics.filter { !ignoring.contains($0.recording) }
    self.rows = rows
    self.memories = memories
    self.topics = topics
    self.ownerName = ownerName
    var index = [String: Int](minimumCapacity: rows.count)
    var spans = [String: [Entry]]()
    for (i, e) in rows.enumerated() {
      index[e.id] = i
      if e.kind == .span { spans[e.source ?? "", default: []].append(e) }
    }
    for key in spans.keys { spans[key]?.sort { $0.offset < $1.offset } }
    self.index = index
    spansBy = spans
    topicsBy = Dictionary(grouping: topics, by: \.recording).mapValues { $0.sorted { $0.start < $1.start } }
  }

  static let ownerLabel = "You"

  func isOwner(_ speaker: String?) -> Bool {
    guard let speaker else { return false }
    return speaker == Shelf.ownerLabel || speaker == ownerName
  }

  func entry(_ id: String?) -> Entry? {
    guard let id, let i = index[id] else { return nil }
    return rows[i]
  }

  var recordings: [Entry] { rows.filter { $0.kind == .recording } }
  func spans(of recording: String) -> [Entry] { spansBy[recording] ?? [] }
  func topics(in recording: String) -> [Topic] { topicsBy[recording] ?? [] }

  func date(of t: Topic) -> Date {
    guard let r = entry(t.recording) else { return t.created }
    return (r.captured ?? r.created).addingTimeInterval(r.captured == nil ? 0 : t.start)
  }

  func brief(of recording: Entry) -> Brief.Result? {
    let lines = spans(of: recording.id)
    guard !lines.isEmpty else { return nil }
    return Brief.make(
      lines.map { Brief.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, owner: isOwner($0.speaker), text: $0.text, clear: Clarity.isClear($0)) },
      captured: recording.captured ?? recording.created)
  }

  /// Dates heard in recent recordings that haven't passed, soonest first.
  func comingUp(days: Int = 21, limit: Int = 4, now: Date = .now, brief: (Entry) -> Brief.Result?) -> [HeardItem] {
    let today = Calendar.current.startOfDay(for: now)
    let since = now.addingTimeInterval(-Double(days) * 86_400)
    var items = [HeardItem]()
    var seen = Set<String>()
    for rec in recordings where rec.state == .ready && (rec.captured ?? rec.created) >= since {
      for item in brief(rec)?.dates ?? [] {
        guard let date = item.date, date >= today else { continue }
        let key = item.label.lowercased() + String(Int(date.timeIntervalSince1970 / 86_400))
        if seen.insert(key).inserted { items.append(HeardItem(item: item, recording: rec)) }
      }
    }
    return Array(items.sorted { ($0.item.date ?? .distantFuture) < ($1.item.date ?? .distantFuture) }.prefix(limit))
  }

  func context(_ id: String) -> Context? {
    Evidence.context(id, memory: { id in memories.first { $0.id == id } }, topic: { id in topics.first { $0.id == id } },
                     entry: entry, spans: spans(of:), topicDate: date(of:))
  }
}

/// Evidence for a question. Transcript matches become whole conversations or the stretches around
/// them (`Recall.gather`); memories, notes and conversation summaries are fused by reciprocal rank.
/// Pure and nonisolated: the app runs it off the main actor and the Memo eval runs it on the Mac.
nonisolated enum Evidence {
  static func context(_ id: String, memory: (String) -> Memory?, topic: (String) -> Topic?, entry: (String?) -> Entry?,
                      spans: (String) -> [Entry], topicDate: (Topic) -> Date) -> Context? {
    if let m = memory(id) {
      guard m.status == .confirmed else { return nil }
      let src = m.sources.first.map { " · from " + $0.label } ?? ""
      let about = m.subject.map { " · about " + $0 } ?? ""
      return Context(
        id: m.id, kind: "memory", text: m.subject.map { "About " + $0 + " · " + m.text } ?? m.text,
        label: m.text, detail: "Confirmed " + m.updated.formatted(date: .abbreviated, time: .omitted) + about + " · " + m.effectiveBasis.label + src)
    }
    if let t = topic(id), let rec = entry(t.recording) {
      let who = t.people.isEmpty ? "" : " · with " + t.people.joined(separator: ", ")
      let dated = rec.captured == nil ? "Imported · date unverified · " : ""
      return Context(
        id: t.id, kind: "topic", text: t.title + (t.summary.map { ". Summary (machine-written): " + $0 } ?? ""),
        label: t.title, detail: "Conversation · " + dated + topicDate(t).formatted(date: .abbreviated, time: .omitted) + who)
    }
    guard let e = entry(id) else { return nil }
    switch e.kind {
    case .span:
      let rec = entry(e.source)
      let around = rec.map { spans($0.id) } ?? [e]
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

  typealias Vectors = [String: (input: String, value: [Double])]

  /// Standing facts about the owner help questions about the owner ("what should I eat?"), and
  /// only add noise to questions about events or other people, where small models pad with them.
  static func wantsProfile(_ question: String) -> Bool {
    let lower = " " + question.lowercased() + " "
    let aboutMe = [" i ", " my ", " me ", " i'm ", " am i ", " should i "].contains { lower.contains($0) }
    return aboutMe && !MemoRoute.asksAboutEvents(question) && PeopleIndex.namesIn(question).isEmpty
  }

  /// A standing fact included for context rather than because it matched the question.
  static func background(_ c: Context) -> Context {
    var c = c
    c.detail = "Background · " + c.detail
    return c
  }

  /// Questions asking Memo to judge or advise ("what can I improve on?", "how do I come across?").
  /// The recordings rarely state the answer, so Memo reads recent conversations as examples
  /// instead of waiting for the words to match.
  static func reflective(_ question: String) -> Bool {
    let lower = " " + question.lowercased().replacingOccurrences(of: "’", with: "'") + " "
    let cues = ["improve", "get better at", "be better at", "do better", "work on", "advice", "feedback", "tips",
                "suggestions", "how am i doing", "how did i do", "come across", "strengths", "weaknesses",
                "habits", "patterns", "what do you think of me", "what do you notice", "evaluate", "assess",
                "should i change", "could i have done", "mistakes", " critique"]
    return cues.contains { lower.contains($0) } && !asksAboutDates(question)
  }

  /// Bytes of evidence per question, by model size.
  static func budget(onDevice: Bool, local: Bool) -> Int { onDevice ? 4_500 : local ? 12_000 : 28_000 }

  /// Whether a question is about upcoming dates, deadlines or plans.
  static func asksAboutDates(_ query: String) -> Bool {
    let lower = query.lowercased()
    return ["when is", "when's", "when are", "when do", "due", "deadline", "coming up", "upcoming", "this week",
            "next week", "schedule", "exam", "midterm", "quiz", "test", "plans"].contains { lower.contains($0) }
  }

  static func gather(_ library: Shelf, directory: URL, query: String, budget: Int, question: String?,
                     vectors: Vectors, now: Date = .now) -> (contexts: [Context], computed: Vectors) {
    let terms = Recall.terms(query)
    let window = Recall.window(question ?? query, now: now)
    let pool: [(id: String, text: String)] =
      MemoRecall.distributed(library.memories.filter { $0.status == .confirmed }, limit: 400).map { ($0.id, $0.searchable ?? $0.text) }
      + MemoRecall.distributed(library.rows.filter { $0.kind == .note || ($0.kind == .recording && $0.summary != nil) }, limit: 400).map { ($0.id, $0.summary ?? $0.text) }
      + MemoRecall.distributed(library.topics, limit: 400).map { ($0.id, $0.title + ". " + ($0.summary ?? "")) }
    let lexical = (try? Vault(reading: directory))?.lexical(terms: terms, exact: Recall.expansions(query), limit: 150) ?? []
    let ranked = Recall.semantic(query, pool: pool, cache: vectors)
    let semantic = ranked.ranked

    var briefs = [String: Brief.Result?]()
    func brief(_ rec: Entry) -> Brief.Result? {
      if let known = briefs[rec.id] { return known }
      let made = library.brief(of: rec)
      briefs[rec.id] = made
      return made
    }

    // Transcript passages.
    // Unclear speech (background video, a barely audible voice) is never evidence.
    let spanHits = lexical.filter { $0.kind == Kind.span.rawValue }.map(\.id)
      .filter { library.entry($0).map(Clarity.isClear) ?? false }
    var recordingIDs = [String]()
    for id in spanHits where recordingIDs.count < 8 {
      if let r = library.entry(id)?.source, !recordingIDs.contains(r) { recordingIDs.append(r) }
    }
    if let window {
      for r in library.recordings where window.contains(r.captured ?? r.created) && !recordingIDs.contains(r.id) { recordingIDs.append(r.id) }
    }
    // Advice and feedback: recent conversations, ones where the owner speaks first.
    let broad = window == nil && reflective(question ?? query)
    if broad {
      let recent = library.recordings.filter { !recordingIDs.contains($0.id) }
        .sorted { ($0.captured ?? $0.created) > ($1.captured ?? $1.created) }.prefix(24)
        .filter { r in brief(r).map { [.conversation, .meeting].contains($0.kind) } ?? false }
      let speaks = recent.filter { r in library.spans(of: r.id).contains { library.isOwner($0.speaker) && Clarity.isClear($0) } }
      recordingIDs += (speaks + recent.filter { r in !speaks.contains { $0.id == r.id } }).prefix(3).map(\.id)
    }
    let sources: [Recall.Source] = recordingIDs.compactMap { id in
      guard let rec = library.entry(id) else { return nil }
      let lines = library.spans(of: rec.id).filter(Clarity.isClear).map { Recall.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, text: $0.text) }
      guard !lines.isEmpty else { return nil }
      return Recall.Source(id: rec.id, date: rec.captured ?? rec.created, lines: lines, topics: library.topics(in: rec.id).map { $0.start...$0.end })
    }
    // A recording that is mostly unclear is named without its words, so Memo can say what it was
    // instead of answering from another recording.
    var heardIDs = lexical.filter { $0.kind == Kind.span.rawValue }.compactMap { library.entry($0.id)?.source }
    if let window { heardIDs += library.recordings.filter { window.contains($0.captured ?? $0.created) }.map(\.id) }
    if query.lowercased().contains("background") { heardIDs += library.recordings.map(\.id) }
    var noted = Set<String>()
    let backgroundNotes: [Context] = heardIDs.compactMap { id in
      guard noted.count < 2, noted.insert(id).inserted, let rec = library.entry(id),
            Clarity.mostlyUnclear(library.spans(of: id)) else { return nil }
      let date = (rec.captured ?? rec.created).formatted(date: .abbreviated, time: .shortened)
      return Context(id: rec.id, kind: "recording",
                     text: "Mostly unclear background speech, likely a video or voices playing nearby. Its words aren't reliable, so none are included.",
                     label: rec.text, detail: "Recording · " + date + " · background audio", shown: date)
    }
    let transcriptBudget = sources.isEmpty ? 0 : budget * 7 / 10
    var out = [Context]()
    var used = 0
    var briefed = Set<String>()
    // Passages first, so a date heard inside a passage is never listed twice. A date item and a
    // passage starting on the same line used to share an id, and the second was dropped as a
    // duplicate: the lecture that held the answer disappeared whenever its date was listed.
    var passages = [Context]()
    var covered = Set<String>()
    for p in Recall.gather(hits: spanHits, sources: sources, window: window, budget: transcriptBudget,
                                maxRecordings: broad ? 4 : 3, broad: broad) {
      guard let source = sources.first(where: { $0.id == p.recording }), let rec = library.entry(p.recording) else { continue }
      let lines = p.range.map { source.lines[$0] }
      guard let first = lines.first, let last = lines.last else { continue }
      covered.formUnion(lines.map(\.id))
      let text = lines.map(Recall.render).joined(separator: "\n")
      let dated = rec.captured == nil ? "Imported · date unverified · " : rec.origin == "Recorded here" ? "Recorded " : ""
      var detail = dated + source.date.formatted(date: .abbreviated, time: .shortened)
        + " · " + Recall.stamp(first.offset) + "–" + Recall.stamp(last.offset)
      if p.whole { detail += " · whole conversation" }
      if let lead = Recall.dominant(lines) { detail += " · \(lead.speaker) said \(Int(lead.share * 100))% of it" }
      if !briefed.contains(rec.id), let b = brief(rec) {
        briefed.insert(rec.id)
        detail += " · " + b.digest(stamp: Recall.stamp)
      }
      let title = library.topics(in: rec.id).first { $0.contains(first.offset) }?.title
      passages.append(Context(id: first.id, kind: "span", text: text, label: title.map { rec.text + " · " + $0 } ?? rec.text, detail: detail,
                              shown: source.date.formatted(date: .abbreviated, time: .shortened) + " · " + Recall.stamp(first.offset)))
    }
    // Questions about what's coming up get the dates heard in recent recordings: a few hundred
    // bytes that often answer without reading any transcript.
    if asksAboutDates(query) {
      for h in library.comingUp(days: 30, limit: 6, now: now, brief: brief) where !covered.contains(h.item.line) {
        let text = "\(h.item.label) · \(h.item.when ?? "") (\(h.item.date?.formatted(date: .complete, time: .omitted) ?? "")) · heard: \"\(h.item.quote)\""
        guard used + text.utf8.count <= budget / 4 else { break }
        out.append(Context(id: h.item.line, kind: "span", text: "[\(Recall.stamp(h.item.offset))] " + text,
                           label: h.recording.text, detail: "Date heard in a recording · " + (h.recording.captured ?? h.recording.created).formatted(date: .abbreviated, time: .shortened)))
        used += text.utf8.count
      }
    }
    for p in passages {
      out.append(p)
      used += p.text.utf8.count
    }

    // Memories, notes, recordings and conversation summaries.
    let others = lexical.filter { $0.kind != Kind.span.rawValue }.map(\.id)
    let matches = Set(semantic + others)
    let confirmed = library.memories.filter { $0.status == .confirmed && matches.contains($0.id) }.map(\.id)
    let shown = Set(out.flatMap { c in c.kind == "span" ? [library.entry(c.id)?.source ?? ""] : [] })
    var added = 0
    for id in Fuse.rrf([others, semantic, confirmed]) {
      guard !shown.contains(id), let c = library.context(id), used + c.text.utf8.count <= budget else { continue }
      out.append(c)
      used += c.text.utf8.count
      added += 1
      if added >= 6 { break }
    }
    return (backgroundNotes + out, ranked.computed)
  }
}
