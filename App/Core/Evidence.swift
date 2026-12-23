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
  /// The words that matter most in it, for showing on their own.
  var focus: String? = nil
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
  /// recordings themselves never reach evidence or Home.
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

  func context(_ id: String) -> Context? {
    Evidence.context(id, memory: { id in memories.first { $0.id == id } }, topic: { id in topics.first { $0.id == id } },
                     entry: entry, spans: spans(of:), topicDate: date(of:))
  }
}

/// Evidence for a question. Transcript matches become whole conversations or the stretches around
/// them; memories, notes and conversation summaries are fused by reciprocal rank.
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

  /// Questions about what was asked of the owner or what they said they'd do.
  static func asksAboutCommitments(_ question: String) -> Bool {
    Finds.matches(question.lowercased().replacingOccurrences(of: "’", with: "'"),
      #"\b(?:ask|asks|asked|asking|need|needs|needed|want|wants|wanted) (?:\w+ ){0,3}(?:me|from me|of me)\b|\bi (?:still )?owe\b|\bdid i (?:say|promise|agree|tell|offer|commit|volunteer)\b|\bi (?:said|promised|agreed|told|offered) (?:\w+ ){0,3}(?:i'd|i would|i'll|to)\b|\bi say i'd\b|\bi agree to\b|\b(?:i|i'm|am i|was i) supposed to\b|\bfollow up\b|\bfollow-ups?\b|\bto-?dos?\b|\bdo i (?:have|need) to (?:do|bring|send|get|finish)\b|\bon my plate\b|\bam i forgetting\b|\b(?:did|do|have) i forg[eo]t\b|\bi forg[eo]t\b"#)
  }

  /// Questions that want the gist of a whole recording rather than one fact in it.
  static func wantsGist(_ question: String) -> Bool {
    Finds.matches(question.lowercased(), #"\b(?:gist|summar\w+|recap|overview|main points?|takeaways?|key points?|what (?:was|were|is|happened|went on|did we (?:cover|go over|talk|learn|do)|did i (?:miss|do))|been up to|catch me up)\b"#)
  }

  struct Found: Sendable {
    var contexts: [Context]
    var computed: Vectors
    /// What the search itself knows and the answer should admit: words and people that never
    /// appear, or a period with nothing recorded in it.
    var notes: [String] = []
    /// Whether the closest stretch covers what was asked. When it doesn't, results are offered as
    /// the closest moments, not as an answer.
    var solid = true
    /// The single best stretches, a few lines each, strongest first. What the app shows when it
    /// answers with the words themselves.
    var moments: [Context] = []
    /// Words from the question that were never heard, and whether the period it names is empty.
    var unheard = [String]()
    var silent = false
    /// Nothing said was more than loosely related, so there is nothing worth showing.
    var far = false
    /// A list of what was noticed, which can never promise to be all of it.
    var list = false
  }

  static func when(_ rec: Entry, now: Date) -> String {
    guard let date = rec.captured else { return "recording date unknown" }
    let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date), to: Calendar.current.startOfDay(for: now)).day ?? 0
    let ago = days == 0 ? "today" : days == 1 ? "yesterday" : "\(days) days ago"
    return "recorded " + date.formatted(.dateTime.weekday(.wide).month(.wide).day().hour().minute()) + " (" + ago + ")"
  }

  /// With no recording date, a spoken "Tuesday" could be any Tuesday, and the answer says so.
  static func shown(_ rec: Entry, at offset: Double, saying text: String = "") -> String {
    if let date = rec.captured { return date.formatted(date: .abbreviated, time: .shortened) + " · " + Recall.stamp(offset) }
    let spoken = Finds.time(in: text.lowercased(), captured: nil, calendar: .current)?.phrase
    return "Date unknown" + (spoken.map { ", so “\($0.capitalizedFirst)” could be any week" } ?? "") + " · " + Recall.stamp(offset)
  }

  /// What "tomorrow" or "Friday" meant on the day it was said, so an old deadline isn't read as a
  /// coming one.
  static func dayNotes(_ lines: [Recall.Line], rec: Entry, now: Date) -> String {
    let today = Calendar.current.startOfDay(for: now)
    var seen = Set<String>()
    var out = [String]()
    for line in lines where out.count < 4 {
      guard let t = Finds.time(in: line.text.lowercased(), captured: rec.captured, calendar: .current), seen.insert(t.phrase.lowercased()).inserted else { continue }
      guard let day = t.day, t.clear else { continue }
      out.append("“\(t.phrase)” said here means \(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))" + (day < today ? ", already past" : ""))
    }
    if rec.captured == nil, !seen.isEmpty { return "days said here can’t be placed because the recording date is unknown" }
    return out.joined(separator: "; ")
  }

  /// Everything a question should be answered from. `finds` supplies what was already noticed in a
  /// recording, so the app can pass its cached copy.
  static func gather(_ library: Shelf, directory: URL, query: String, budget: Int, question: String?,
                     vectors: Vectors, now: Date = .now, extra: [String] = [], finds: (@Sendable (Entry) -> [Find])? = nil) -> Found {
    let asked = question ?? query
    let window = Recall.window(asked, now: now)
    let vault = try? Vault(reading: directory)
    // A file with no recording date can't be from "yesterday", whenever it was imported.
    let inPeriod: (Entry) -> Bool = { rec in window.map { w in rec.captured.map(w.contains) ?? false } ?? true }
    let search = Search(query, question: asked, library: library, vault: vault, extra: extra, allowed: inPeriod)
    let small = budget < 6_000
    var notes = [String]()
    var out = [Context]()
    var used = 0
    var covered = Set<String>()
    var noticedIDs = Set<String>()
    // Set for "what's coming up", which names no subject to search for.
    var open = false
    var cachedLines = [String: [Recall.Line]]()
    let noticed = finds ?? { library.finds(in: $0) }
    func lines(_ rec: Entry) -> [Recall.Line] {
      library.spans(of: rec.id).filter(Clarity.isClear).map { Recall.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, text: $0.text) }
    }

    // A recording that is mostly unclear is named without its words, so the answer can say what it
    // was instead of coming from another recording.
    if window != nil || asked.lowercased().contains("background") {
      for rec in library.recordings.filter(inPeriod).filter({ Clarity.mostlyUnclear(library.spans(of: $0.id)) }).prefix(2) {
        out.append(Context(id: rec.id, kind: "recording",
                           text: "Mostly unclear background speech, likely a video or voices playing nearby. Its words aren't reliable, so none are included.",
                           label: rec.text, detail: "Recording · " + when(rec, now: now) + " · background audio", shown: shown(rec, at: 0)))
      }
    }
    if let window, !library.recordings.contains(where: inPeriod) {
      notes.append("Nothing in the library is known to be recorded in that period (\(window.start.formatted(date: .abbreviated, time: .omitted))).")
    }
    if !search.missing.isEmpty { notes.append("These words from the question never appear in any recording: " + search.missing.joined(separator: ", ") + ". The same thing may have been said in other words, so don’t say it never came up.") }

    // What was asked of the owner, what they said they'd do, and dates still ahead.
    let commitments = asksAboutCommitments(asked)
    let ahead = asksAboutDates(asked)
    if commitments || ahead {
      let recent = library.recordings.filter { rec in
        rec.state == .ready && (window != nil ? inPeriod(rec) || (ahead && !commitments) : now.timeIntervalSince(rec.captured ?? rec.created) < 30 * 86_400)
      }
      let today = Calendar.current.startOfDay(for: now)
      let topic = search.terms.filter { t in t.typed && !["ask", "asked", "need", "want", "owe", "week", "say", "agree", "promise", "do", "make", "give", "send", "bring", "get", "lately", "anyone", "still", "guy", "person", "people", "lady", "man", "woman", "stuff", "thing", "due", "deadline", "date", "day", "time", "coming", "next"].contains(t.word) && !search.people.contains { $0.lowercased().contains(t.word) } }
      open = !commitments && topic.isEmpty && search.missing.isEmpty && search.people.isEmpty
      var ranked = [(find: Find, rec: Entry, score: Double)]()
      var onTopic = Set<String>()
      let mine = Finds.matches(asked.lowercased(), #"\b(?:owe|i (?:say|said|promised?|agreed?|told|offer(?:ed)?|commit(?:ted)?))\b"#)
      var words = [String: Set<String>]()
      func stems(_ text: String) -> Set<String> { Set(Finds.words(text.lowercased()).map(Search.stem)) }
      func heard(_ rec: Entry) -> Set<String> {
        if let w = words[rec.id] { return w }
        let w = stems(library.spans(of: rec.id).map(\.text).joined(separator: " "))
        words[rec.id] = w
        return w
      }
      // "Robotics" is about the recording called "Robot stuff".
      func about(_ word: String, in set: Set<String>) -> Bool {
        let stem = Search.stem(word)
        return set.contains(stem) || stem.count > 5 && set.contains { $0.count >= 5 && $0.prefix(5) == stem.prefix(5) }
      }
      for rec in recent {
        let speakers = Set(library.spans(of: rec.id).compactMap(\.speaker))
        for f in noticed(rec) {
          if !commitments, let day = f.day, day < today { continue }
          if !commitments, f.day == nil, open || !topic.isEmpty { continue }
          var score = 1.0
          if commitments {
            // "What do I owe" is first what they said they'd do; "what did she need" is what was asked.
            score = switch f.kind {
            case .date: 0
            case .asked: mine ? 1 : 1.5
            case .promised, .reminder: mine ? 1.5 : 1
            }
            if let day = f.day, day < today { score -= 0.75 }
          }
          if !search.people.isEmpty {
            guard !speakers.isDisjoint(with: search.people) else { continue }
            score += f.speaker.map(search.people.contains) ?? false ? 1 : 0
          }
          // Whom or what the question is about counts most in the words themselves, then close by,
          // then anywhere in that recording: "I'll email those over" never names the person.
          let itself = stems(f.text + " " + (f.context ?? "") + " " + rec.text)
          let near = topic.isEmpty ? [] : stems(library.spans(of: rec.id).filter { abs($0.offset - f.offset) < 90 }.map(\.text).joined(separator: " "))
          let all = topic.isEmpty ? [] : heard(rec)
          var matched = 0.0
          var close = 0.0
          for t in topic {
            let place = about(t.word, in: itself) ? 3.0 : about(t.word, in: near) ? 2 : about(t.word, in: all) ? 1 : 0
            matched += place
            if place >= 2 { close += t.weight }
          }
          score += matched + (search.recordings[rec.id] ?? 0) / max(1, search.recordings.values.max() ?? 1)
          // "When is my food handler card due" is not any date from a recording that says "card".
          // "What's coming up": soonest first, whatever words it shares.
          if open, let day = f.day { score = -day.timeIntervalSince(today) / 86_400 }
          if !commitments, !open, topic.isEmpty, search.people.isEmpty { continue }
          if !commitments, !topic.isEmpty, close < topic.map(\.weight).reduce(0, +) / 2 { continue }
          ranked.append((f, rec, score))
          if matched > 0 { onTopic.insert(f.id) }
        }
      }
      // Asked what's coming up, a day and a time said in their own conversation counts, even when it
      // is too thin to bring up unasked: "and the signing", "Saturday at five thirty at the office".
      if open {
        for rec in recent where rec.captured != nil && library.kind(of: rec) != .lecture {
          let all = lines(rec)
          guard all.contains(where: { library.isOwner($0.speaker) }) else { continue }
          for (i, l) in all.enumerated() {
            let lower = l.text.lowercased()
            guard Finds.matches(lower, Finds.clock), !Finds.question(lower), !Finds.aboutOthers(lower),
                  let time = Finds.time(in: lower, captured: rec.captured, calendar: .current), time.clear, let day = time.day, day >= today,
                  !ranked.contains(where: { $0.rec.id == rec.id && $0.find.day == day && abs($0.find.offset - l.offset) < 600 }) else { continue }
            let find = Find(kind: .date, recording: rec.id, line: l.id, offset: l.offset, text: Finds.plain(l.text), context: i > 0 ? all[i - 1].text : nil,
                            day: day, when: time.phrase, speaker: l.speaker, heard: rec.captured)
            ranked.append((find, rec, -day.timeIntervalSince(today) / 86_400))
          }
        }
      }
      // "What did I agree to for robotics": once some are about it, the rest are not the answer.
      if !onTopic.isEmpty { ranked.removeAll { !onTopic.contains($0.find.id) } }
      let limit = commitments || open ? budget * 6 / 10 : budget / 3
      for (f, rec, _) in ranked.sorted(by: { $0.score == $1.score ? ($0.rec.captured ?? $0.rec.created) > ($1.rec.captured ?? $1.rec.created) : $0.score > $1.score }).prefix(small ? (open ? 8 : 4) : 10) {
        let all = lines(rec)
        guard let i = all.firstIndex(where: { $0.id == f.line }), !covered.contains(f.line) else { continue }
        let near = Array(all[max(0, i - (open ? 1 : 3))...min(all.count - 1, i + (open ? 1 : 3))])
        let who = f.speaker == nil ? "someone" : library.isOwner(f.speaker) ? "you" : f.speaker!
        let what = switch f.kind {
        case .asked: "Asked of you by " + who
        case .promised: "You said you’d do this"
        case .reminder: "A reminder you spoke to yourself"
        case .date: "A date mentioned by " + who
        }
        let day = f.dayText.map { " · " + (f.dayClear && f.day != nil ? "for " : "") + $0 + (f.dayClear && f.day.map { $0 < today } ?? false ? " (past)" : "") } ?? ""
        let text = near.map(Recall.render).joined(separator: "\n")
        guard used + text.utf8.count <= limit else { continue }
        out.append(Context(id: f.line, kind: "span", text: text, label: rec.text, detail: what + day + " · " + when(rec, now: now),
                           shown: shown(rec, at: f.offset), focus: [f.context ?? (open && f.text.split(separator: " ").count < 9 && i > 0 ? all[i - 1].text : nil), f.text].compactMap { $0 }.joined(separator: " … ") + " (" + what.lowercasedFirst + day + ")"))
        covered.formUnion(near.map(\.id))
        noticedIDs.insert(f.line)
        used += text.utf8.count
      }
    }

    // "The food handler card", two lines before "uploaded by Tuesday": the line that names what was
    // asked about stays with the answer.
    let asking = Set(search.terms.filter(\.typed).map { Search.stem($0.word) })
    func named(_ all: [Recall.Line], _ i: Int, _ r: ClosedRange<Int>) -> Int? {
      func count(_ n: Int) -> Int { asking.intersection(Finds.words(all[n].text.lowercased()).map(Search.stem)).count }
      guard let best = (max(r.lowerBound, i - 3)..<max(i, max(r.lowerBound, i - 3))).max(by: { count($0) <= count($1) }), count(best) > count(i) else { return nil }
      return best
    }

    // Transcript passages from the recordings the question is about.
    let broad = window == nil && reflective(asked)
    var ids = search.best(small ? 3 : 6, in: library)
    let gist = wantsGist(asked)
    if window != nil {
      ids += library.recordings.filter { inPeriod($0) && !ids.contains($0.id) && !Clarity.mostlyUnclear(library.spans(of: $0.id)) }
        .sorted { library.spans(of: $0.id).count > library.spans(of: $1.id).count }.map(\.id)
    }
    if broad {
      // Advice and feedback: recent conversations, ones where the owner speaks first.
      let recent = library.recordings.filter { !ids.contains($0.id) }
        .sorted { ($0.captured ?? $0.created) > ($1.captured ?? $1.created) }.prefix(24)
        .filter { r in [.conversation, .meeting].contains(library.kind(of: r)) }
      let speaks = recent.filter { r in library.spans(of: r.id).contains { library.isOwner($0.speaker) && Clarity.isClear($0) } }
      ids += (speaks + recent.filter { r in !speaks.contains { $0.id == r.id } }).prefix(3).map(\.id)
    }
    ids = Array(ids.prefix(small ? 3 : 6))
    let top = ids.compactMap { search.recordings[$0] }.max() ?? 1
    var remaining = min(budget - used, budget * 8 / 10)
    for (n, id) in ids.enumerated() where remaining > 200 {
      guard let rec = library.entry(id) else { continue }
      let all = lines(rec)
      guard !all.isEmpty else { continue }
      cachedLines[id] = all
      let score = search.recordings[id] ?? 0
      let share = n == ids.count - 1 ? remaining : min(remaining, max(remaining / 5, Int(Double(remaining) * (score > 0 ? 0.55 * score / top : 0.4))))
      var hits = [Int: Double]()
      for (i, l) in all.enumerated() { if let s = search.lines[l.id], !covered.contains(l.id) { hits[i] = s } }
      // Keep the lines that matter: a common word said forty times shouldn't crowd out the answer.
      let strongest = hits.values.max() ?? 0
      hits = hits.filter { $0.value >= strongest * 0.45 }
      let leading = n == 0 || score >= top * 0.8
      if hits.isEmpty || (gist && leading) {
        for i in Search.salient(all, count: max(4, share / 450)) where hits[i] == nil { hits[i] = strongest > 0 ? strongest * 0.5 : 0.5 }
      }
      let whole = Recall.cost(all, 0...(all.count - 1)) <= share
      let ranges = whole ? [0...(all.count - 1)] : Recall.passages(all, hits: hits, budget: share, radius: gist ? 12 : 30, reach: gist ? 40 : 150)
      for r in ranges.sorted(by: { a, b in (a.compactMap { hits[$0] }.max() ?? 0) > (b.compactMap { hits[$0] }.max() ?? 0) }) {
        let part = Array(all[r])
        guard let first = part.first, let last = part.last else { continue }
        let key = r.max { (hits[$0] ?? 0) < (hits[$1] ?? 0) } ?? r.lowerBound
        guard !covered.contains(all[key].id) else { continue }
        covered.formUnion(part.map(\.id))
        let text = part.map(Recall.render).joined(separator: "\n")
        var detail = when(rec, now: now) + " · " + Recall.stamp(first.offset) + "–" + Recall.stamp(last.offset)
        let kind = library.kind(of: rec)
        if kind == .lecture { detail += " · a class or talk" }
        let days = dayNotes(part, rec: rec, now: now)
        if !days.isEmpty { detail += " · " + days }
        let title = library.topics(in: rec.id).first { $0.contains(all[key].offset) }?.title
        out.append(Context(id: all[key].id, kind: "span", text: text, label: title.map { rec.text + " · " + $0 } ?? rec.text, detail: detail,
                           shown: shown(rec, at: all[key].offset), focus: focus(all, at: key, in: r, from: named(all, key, r))))
        used += text.utf8.count
        remaining -= text.utf8.count
      }
    }

    // The strongest few lines anywhere in those recordings, each with just enough around it.
    var moments = out.filter { $0.focus != nil && noticedIDs.contains($0.id) }
    var candidates = [(id: String, line: Int, score: Double)]()
    for id in ids {
      let weight = 0.6 + 0.4 * (search.recordings[id] ?? 0) / max(top, 0.001)
      for (i, l) in (cachedLines[id] ?? []).enumerated() { if let s = search.lines[l.id] { candidates.append((id, i, s * weight)) } }
    }
    // When a word was never heard, only moments as close as the best one: the rest share a passing word.
    if !search.missing.isEmpty, let best = candidates.map(\.score).max() { candidates.removeAll { $0.score < best * 0.5 } }
    let order = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
    var taken = [String: [Int]]()
    for m in moments {
      guard let id = library.entry(m.id)?.source, let i = cachedLines[id]?.firstIndex(where: { $0.id == m.id }) else { continue }
      taken[id, default: []].append(i)
    }
    for c in candidates.sorted(by: { $0.score == $1.score ? (order[$0.id] ?? 0, $0.line) < (order[$1.id] ?? 0, $1.line) : $0.score > $1.score }) where moments.count < 12 {
      // What was noticed answers these; one more passage is a safety net, and the rest is padding.
      if !noticedIDs.isEmpty, open || moments.count > noticedIDs.count { break }
      guard let rec = library.entry(c.id), let all = cachedLines[c.id], taken[c.id]?.contains(where: { abs($0 - c.line) < 8 }) != true else { continue }
      taken[c.id, default: []].append(c.line)
      let r = max(0, c.line - 3)...min(all.count - 1, c.line + 8)
      if moments.contains(where: { $0.id == all[c.line].id }) { continue }
      let days = dayNotes([all[c.line]], rec: rec, now: now)
      moments.append(Context(id: all[c.line].id, kind: "span", text: all[r].map(Recall.render).joined(separator: "\n"), label: rec.text,
                             detail: when(rec, now: now) + (days.isEmpty ? "" : " · " + days), shown: shown(rec, at: all[c.line].offset, saying: all[c.line].text),
                             focus: focus(all, at: c.line, in: r, from: named(all, c.line, r))))
    }

    // Memories, notes, recordings and conversation summaries.
    let pool: [(id: String, text: String)] =
      MemoRecall.distributed(library.memories.filter { $0.status == .confirmed }, limit: 400).map { ($0.id, $0.searchable ?? $0.text) }
      + MemoRecall.distributed(library.rows.filter { $0.kind == .note || ($0.kind == .recording && $0.summary != nil) }, limit: 400).map { ($0.id, $0.summary ?? $0.text) }
      + MemoRecall.distributed(library.topics, limit: 400).map { ($0.id, $0.title + ". " + ($0.summary ?? "")) }
    let ranked = Recall.semantic(query, pool: pool, cache: vectors)
    let others = (vault?.lexical(terms: Recall.terms(query), exact: Recall.expansions(query), limit: 150) ?? []).filter { $0.kind != Kind.span.rawValue }.map(\.id)
    let matches = Set(ranked.ranked + others)
    let confirmed = library.memories.filter { $0.status == .confirmed && matches.contains($0.id) }.map(\.id)
    let read = Set(out.flatMap { c in c.kind == "span" ? [library.entry(c.id)?.source ?? ""] : [c.id] })
    var added = 0
    for id in Fuse.rrf([others, ranked.ranked, confirmed]) {
      guard !read.contains(id), let c = library.context(id), used + c.text.utf8.count <= budget else { continue }
      if let topic = library.topics.first(where: { $0.id == id }), read.contains(topic.recording) || !(library.entry(topic.recording).map(inPeriod) ?? true) { continue }
      out.append(c)
      used += c.text.utf8.count
      added += 1
      if added >= 6 { break }
    }
    let named = !search.people.isEmpty && search.terms.filter(\.typed).count <= search.people.count
    let solid = !out.isEmpty && (search.coverage >= 0.5 || !extra.isEmpty && search.reach >= 0.5 || named || ((commitments || open) && out.contains { $0.focus != nil }) || (window != nil && !ids.isEmpty && search.missing.isEmpty))
    return Found(contexts: out, computed: ranked.computed, notes: notes, solid: solid, moments: moments, unheard: search.missing,
                 silent: window != nil && !library.recordings.contains(where: inPeriod),
                 far: !solid && !search.missing.isEmpty && search.related < 0.2,
                 list: (commitments || open) && !noticedIDs.isEmpty)
  }

  /// The best line with just enough around it to make sense on its own.
  static func focus(_ lines: [Recall.Line], at i: Int, in r: ClosedRange<Int>, from start: Int? = nil) -> String {
    var low = min(start ?? i, i), high = i
    func text() -> String { lines[low...high].map { ($0.speaker.map { $0 + ": " } ?? "") + $0.text }.joined(separator: "\n") }
    // What follows usually answers what was asked, so look ahead further than back.
    while text().count < 240, high - low < 6 {
      if high < r.upperBound, high - i <= 2 * (i - low) + 2 || low == r.lowerBound { high += 1 } else if low > r.lowerBound { low -= 1 } else { break }
    }
    return text()
  }
}

nonisolated extension Shelf {
  func kind(of rec: Entry) -> Brief.Kind {
    Brief.classify(spans(of: rec.id).map { Brief.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, owner: isOwner($0.speaker), text: $0.text, clear: Clarity.isClear($0)) }).kind
  }
}

private nonisolated extension String {
  var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
