import Foundation
import FoundationModels

/// Scores what Afterthought shows unprompted, and what it answers, over the messy library
/// (`Tests/Fixtures/messy`). See `evals/messy/README.md` for the rules and the recorded runs.
///   xcrun swiftc -parse-as-library -D FIXTURES App/Core/*.swift Tests/MessyEval.swift -o "$work/MessyEval"
///   MessyEval finds dev|held              what the first screen would show, visit by visit
///   MessyEval evidence dev|held           whether the right lines reach the model
///   MessyEval answer dev|held <out.json>  answers from Apple's on-device model, greedy
///   MessyEval plain dev|held <out.json>   what the app says with no model at all
///   MessyEval prompts dev|held <folder>   the exact requests, for another model to answer
///   MessyEval score dev|held <in.json>    checks saved answers against the labels
/// The held-out set prints totals only. Files that name its contents are for a separate judge.
@main struct MessyEval {
  struct Shown: Encodable, Hashable { var key: String; var line: String; var recording: String; var day: Int?; var text: String }
  struct Reply: Codable { var id: String; var question: String; var answer: String; var cited: [String]? }

  static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  nonisolated(unsafe) static var part = "dev"
  static var held: Bool { part == "held" }
  static func detail(_ s: @autoclosure () -> String) { if !held { print(s()) } }

  static func main() async throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.count >= 2 else { print("usage: MessyEval finds|evidence|answer|plain|prompts|score dev|held [path]"); exit(2) }
    part = args[1]
    let folder = root.appending(path: "Tests/Fixtures/messy")
    // Questions search the whole library, as they would on the phone. Labels come from one set.
    var library = try MessyLibrary((["dev", "held"].contains(part) ? ["dev", "held"] : part == "asks" ? ["dev", "asks"] : [part]).map { folder.appending(path: $0) })
    let mine = try MessyLibrary([folder.appending(path: part)])
    let keys = Set(mine.ids.keys)
    library.labels.moments = library.labels.moments.filter { keys.contains($0.at) || keys.contains(String($0.at.split(separator: "@")[0])) }
    let questionIDs = Set(mine.labels.questions.map(\.id))
    library.labels.questions = library.labels.questions.filter { questionIDs.contains($0.id) }
    let missing = library.labels.moments.filter { library.ids[$0.at] == nil }.count
      + library.labels.questions.flatMap { $0.evidence ?? [] }.filter { library.ids[$0] == nil }.count
    if missing > 0 { print("labels pointing at no line: \(missing)") }

    switch args[0] {
    case "finds": finds(library, only: keys, dump: args.count > 2 ? args[2] : nil)
    // What an allowed model is asked, in the app's two steps. Each folder holds a .txt per request and
    // gets a .reply beside it: read-prompts, answer them, weigh-prompts, answer those, insights.
    case "read-prompts", "weigh-prompts", "insights":
      let folder = URL(fileURLWithPath: args[2])
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var names = [String: String]()
      for (k, v) in library.ids { names[v] = k }
      // Only this set's recordings, so each set is one person's fortnight.
      var rows = library.entries.filter { e in keys.contains((names[e.kind == .recording ? e.id : e.source ?? ""] ?? "")) }
      // Recordings from Plaud carry their date now. Undated ones are never raised, so all get theirs.
      for i in rows.indices where rows[i].kind == .recording { rows[i].captured = library.starts[rows[i].id] }
      func shelf() -> Shelf { Shelf(rows: rows, memories: [], topics: library.topics, ownerName: library.owner) }
      let first = shelf()
      for i in rows.indices where rows[i].kind == .recording {
        let e = rows[i], spans = first.spans(of: e.id)
        guard let key = names[e.id], !spans.isEmpty else { continue }
        let evidence = MemoRecall.recordingEvidence(spans.enumerated().map { "\($0 + 1) " + Gist.line($1, first) }, budget: 160_000)
        if args[0] == "read-prompts" {
          try ((Gist.recent(e) ? Prompts.readerSystem : Prompts.topicSystem) + "\n\n" + Gist.prompt(evidence.text, notes: Gist.recent(e), recorded: e.captured, ownerName: library.owner))
            .write(to: folder.appending(path: key + ".txt"), atomically: true, encoding: .utf8)
        } else if let reply = try? String(contentsOf: folder.appending(path: key + ".reply"), encoding: .utf8) {
          let out = Gist.read(reply), said = spans.map { ($0.offset, $0.text) }, given = evidence.text + " " + (library.owner ?? "")
          if let s = out.summary { rows[i].summary = s }
          if let t = out.title { rows[i].text = t }
          rows[i].ideas = Gist.notes(out.ideas, lines: said, shown: evidence.indices, given: given)
          rows[i].background = Gist.notes(out.background, lines: said, shown: evidence.indices, given: given)
        } else { print("no reply for a recording") }
      }
      if args[0] != "read-prompts" {
        // Weighed at the end of each day that brought notes, knowing only what had been recorded by then.
        let all = shelf(), calendar = Calendar.current
        let days = Set(rows.filter { !($0.ideas ?? []).isEmpty }.compactMap { $0.captured.map(calendar.startOfDay(for:)) }).sorted()
        var told = [(Find, Date)]()
        for (n, day) in days.enumerated() {
          let now = min(calendar.date(byAdding: .hour, value: 22, to: day)!, Date())
          let past = Set(all.recordings.filter { ($0.captured ?? .distantFuture) <= now }.map(\.id))
          var then = Shelf(rows: rows.filter { past.contains($0.kind == .recording ? $0.id : $0.source ?? "") }, memories: [], topics: library.topics, ownerName: library.owner)
          let fresh = Insight.candidates(then, now: now).filter { calendar.isDate($0.recording.captured ?? .distantPast, inSameDayAs: day) }
          let earlier = Array(Insight.candidates(then, now: now).filter { c in !calendar.isDate(c.recording.captured ?? .distantPast, inSameDayAs: day) }.prefix(6))
          guard !fresh.isEmpty else { continue }
          let prompt = Insight.prompt(fresh, earlier: earlier, library: then, now: now), file = "weigh\(n)"
          if args[0] == "weigh-prompts" {
            try (Insight.system + "\n\n" + prompt).write(to: folder.appending(path: file + ".txt"), atomically: true, encoding: .utf8)
          } else if let reply = try? String(contentsOf: folder.appending(path: file + ".reply"), encoding: .utf8) {
            guard let verdicts = Insight.read(reply, count: fresh.count + earlier.count, given: prompt) else { print("unreadable reply \(n)"); continue }
            let changed = Insight.settle(then.recordings, weighed: fresh + earlier, verdicts: verdicts)
            then = Shelf(rows: then.rows.map { r in changed.first { $0.id == r.id } ?? r }, memories: [], topics: library.topics, ownerName: library.owner)
            for f in Insight.current(then.recordings, now: now) where !told.contains(where: { $0.0.id == f.id }) { told.append((f, now)) }
          } else { print("no reply for a day") }
        }
        if args[0] == "insights" { insights(library, all, told.map(\.0), names, args.count > 3 ? args[3] : nil) }
      }
    case "score": try score(library, URL(fileURLWithPath: args[2]))
    // One question of your own: MessyEval ask dev "when is the card due"
    case "ask":
      let dir = FileManager.default.temporaryDirectory.appending(path: "messy-" + UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: dir) }
      let vault = try Vault(dir)
      for e in mine.entries { try vault.save(e) }
      let shelf = Shelf(rows: mine.entries, memories: [], topics: mine.topics, ownerName: mine.owner)
      for q in args.dropFirst(2) {
        let plain = PlainAnswer.make(q, found: await context(q, shelf, dir, total: 5_400))
        print("\n\(q)\n  \(plain.text)" + plain.used.map { "\n  · " + ($0.focus ?? $0.text).replacingOccurrences(of: "\n", with: " / ").prefix(260) }.joined())
      }
    default:
      let dir = FileManager.default.temporaryDirectory.appending(path: "messy-" + UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: dir) }
      let vault = try Vault(dir)
      for e in library.entries { try vault.save(e) }
      for t in library.topics { try vault.put(t) }
      let shelf = Shelf(rows: try vault.load(), memories: [], topics: try vault.all(Topic.self), ownerName: library.owner)
      try await questions(args[0], library, shelf, dir, args.count > 2 ? URL(fileURLWithPath: args[2]) : nil)
    }
  }

  // MARK: What the first screen shows

  /// Everything the first screen would show at a moment, given what had been recorded by then.
  static func home(_ shelf: Shelf, now: Date) -> [Shown] {
    let today = Calendar.current.startOfDay(for: Date())
    func day(_ d: Date?) -> Int? { d.map { Calendar.current.dateComponents([.day], from: today, to: Calendar.current.startOfDay(for: $0)).day ?? 0 } }
    let ready = shelf.recordings.filter { $0.state == .ready }
    return Finds.current(ready.map { r in (r, shelf.finds(in: r).filter(Finds.suggestible)) }, now: now).map { f in
      let line = f.line.isEmpty ? shelf.spans(of: f.recording).first { $0.offset == f.offset }?.id ?? "" : f.line
      return Shown(key: f.id, line: line, recording: f.recording, day: f.dayClear ? day(f.day) : nil, text: f.kind.rawValue + ": " + (f.suggestion.map { $0 + " · " } ?? "") + f.text)
    }
  }

  static func finds(_ library: MessyLibrary, only keys: Set<String>, dump: String?) {
    var names = [String: String]()
    for (k, v) in library.ids { names[v] = k }
    let now = Date()
    // The set is judged on its own recordings, so the other set's never crowd the screen.
    let recordings = library.entries.filter { $0.kind == .recording && keys.contains(names[$0.id] ?? "") }
    let ids = Set(recordings.map(\.id))
    let spans = Dictionary(grouping: library.entries.filter { $0.kind == .span && ids.contains($0.source ?? "") }) { $0.source ?? "" }
    func shelf(at time: Date) -> Shelf {
      let past = recordings.filter { $0.created <= time }
      return Shelf(rows: past + past.flatMap { spans[$0.id] ?? [] }, memories: [],
                   topics: library.topics.filter { t in past.contains { $0.id == t.recording } }, ownerName: library.owner)
    }
    var shown = [Shown]()
    var seen = Set<String>()
    var most = 0
    for time in recordings.map({ min($0.created.addingTimeInterval(($0.duration ?? 0) + 3_600), now) }).sorted() {
      let screen = home(shelf(at: time), now: time)
      most = max(most, screen.count)
      for s in screen where seen.insert(s.key).inserted { shown.append(s) }
    }
    let order = Dictionary(uniqueKeysWithValues: spans.values.flatMap { list in
      list.sorted { $0.offset < $1.offset }.enumerated().map { ($1.id, $0) }
    })
    func near(_ line: String, _ key: String) -> Bool {
      guard let id = library.ids[key], let a = order[line], let b = order[id] else { return false }
      return names[line]?.split(separator: "@").first == key.split(separator: "@").first && abs(a - b) <= 1
    }
    let moments = library.labels.moments
    var hits = [Int: Int]()
    var verdicts = [(Shown, String)]()
    for s in shown {
      // Two moments can sit on neighbouring lines: the same line wins, then the same day.
      let close = moments.indices.filter { i in ([moments[i].at] + (moments[i].also ?? [])).contains { near(s.line, $0) } }
      func fits(_ i: Int) -> Int { (([moments[i].at] + (moments[i].also ?? [])).contains { library.ids[$0] == s.line } ? 2 : 0) + (s.day == moments[i].day ? 1 : 0) }
      guard let i = close.max(by: { fits($0) < fits($1) }) else { verdicts.append((s, "noise")); continue }
      let m = moments[i]
      if let d = s.day, d != m.day { verdicts.append((s, "wrong day")); continue }
      hits[i, default: 0] += 1
      verdicts.append((s, hits[i]! > 1 ? "duplicate" : m.value))
    }
    func count(_ v: String) -> Int { verdicts.filter { $0.1 == v }.count }
    let clear = moments.filter { $0.value == "clear" }.count
    let good = count("clear"), judged = shown.count - count("ok")
    let caught = moments.indices.filter { moments[$0].value == "clear" && hits[$0] != nil }.count
    for (s, v) in verdicts { detail("\(v.uppercased())  \(names[s.line] ?? "?")  \(s.text)\(s.day.map { " day \($0)" } ?? "")") }
    for i in moments.indices where moments[i].value == "clear" && hits[i] == nil { detail("MISSED  \(moments[i].at)  \(moments[i].kind): \(moments[i].what)") }
    let stale = home(shelf(at: now), now: now)
    for s in stale { detail("TODAY  \(names[s.line] ?? "?")  \(s.text)") }
    func percent(_ a: Int, _ b: Int) -> String { b == 0 ? "n/a" : "\(a)/\(b) (\(Int((Double(a) / Double(b) * 100).rounded()))%)" }
    print("\(part) finds: shown \(shown.count) over \(recordings.count) recordings; most at once \(most)")
    print("  worth it: \(percent(good, judged)); harmless \(count("ok")); noise \(count("noise")); wrong day \(count("wrong day")); duplicate \(count("duplicate"))")
    print("  clear moments shown: \(percent(caught, clear))")
    print("  on screen today: \(stale.count)")
    if let dump {
      struct Row: Encodable { var shown: Shown; var at: String; var verdict: String; var said: String; var label: String? }
      let text = Dictionary(uniqueKeysWithValues: spans.values.flatMap { $0 }.map { ($0.id, $0.text) })
      let rows = verdicts.map { s, v in
        Row(shown: s, at: names[s.line] ?? "?", verdict: v, said: text[s.line] ?? "",
            label: moments.first { m in ([m.at] + (m.also ?? [])).contains { near(s.line, $0) } }?.what)
      }
      try? encoder.encode(rows).write(to: URL(fileURLWithPath: dump))
    }
  }

  /// Scores what was told. A note rests on one line of a moment that may span many, so anywhere
  /// within eight lines counts as the same moment; a judge reads the wording separately.
  static func insights(_ library: MessyLibrary, _ shelf: Shelf, _ told: [Find], _ names: [String: String], _ dump: String?) {
    func index(_ recording: String, _ line: String) -> Int? { shelf.spans(of: recording).firstIndex { $0.id == line } }
    var hit = Set<Int>(), counts = [String: Int]()
    struct Row: Encodable { var at: String; var verdict: String; var told: String; var why: String; var said: String; var label: String? }
    var rows = [Row]()
    for f in told {
      let spans = shelf.spans(of: f.recording), at = spans.firstIndex { $0.offset == f.offset } ?? 0
      let close = library.labels.moments.indices.compactMap { i -> (Int, Int)? in
        let m = library.labels.moments[i]
        let far = ([m.at] + (m.also ?? [])).compactMap { library.ids[$0] }.compactMap { index(f.recording, $0) }.map { abs($0 - at) }.min()
        return far.flatMap { $0 <= 8 ? (i, $0) : nil }
      }.min { $0.1 < $1.1 }
      let v = close.map { hit.insert($0.0).inserted ? library.labels.moments[$0.0].value : "duplicate" } ?? "noise"
      counts[v, default: 0] += 1
      rows.append(Row(at: names[spans[at].id] ?? "?", verdict: v, told: f.suggestion ?? "", why: f.why ?? "", said: f.text, label: close.map { library.labels.moments[$0.0].what }))
      detail("\(v.uppercased())  \(names[spans[at].id] ?? "?")  \(f.suggestion ?? "") — \(f.why ?? "")")
    }
    let clear = library.labels.moments.indices.filter { library.labels.moments[$0].value == "clear" }
    for i in clear where !hit.contains(i) { detail("MISSED  \(library.labels.moments[i].at)  \(library.labels.moments[i].what)") }
    print("\(part) insights: told \(told.count) from \(shelf.recordings.count) recordings; \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")); clear moments told \(clear.filter(hit.contains).count)/\(clear.count)")
    if let dump { try? encoder.encode(rows).write(to: URL(fileURLWithPath: dump)) }
  }

  /// Where a context came from. The other set's recordings stay unnamed.
  static func name(_ library: MessyLibrary, _ names: [String: String], _ c: Context) -> String {
    let key = names[c.id] ?? c.label
    return key.hasPrefix("h_") ? "(held)" : key
  }

  static let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return e
  }()

  // MARK: Questions

  /// The context a question gets, assembled as `Store.respond` does with nothing said before.
  typealias Found = Evidence.Found
  static func context(_ q: String, _ shelf: Shelf, _ dir: URL, total: Int, model: Bool = false) async -> Found {
    var matched = Evidence.gather(shelf, directory: dir, query: q, budget: total * 3 / 4, question: q, vectors: [:])
    if model, !matched.solid, let reply = try? await LanguageModelSession(instructions: Prompts.otherWords).respond(to: q, options: GenerationOptions(sampling: .greedy)).content {
      let words = Prompts.words(from: reply)
      if !words.isEmpty { matched = Evidence.gather(shelf, directory: dir, query: q, budget: total * 3 / 4, question: q, vectors: [:], extra: words) }
      detail("     \(q) → \(words.joined(separator: " "))")
    }
    var remaining = total
    var seen = Set<String>()
    let kept = matched.contexts.filter { c in
      let cost = c.detail.utf8.count + c.text.utf8.count + 40
      guard remaining >= cost, seen.insert(c.id).inserted else { return false }
      remaining -= cost
      return true
    }
    var found = matched
    found.contexts = kept
    return found
  }

  static func questions(_ mode: String, _ library: MessyLibrary, _ shelf: Shelf, _ dir: URL, _ out: URL?) async throws {
    var replies = [Reply]()
    var found = [String: (Int, Int)]()
    let names = Dictionary(library.ids.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    for q in library.labels.questions {
      let small = mode == "answer"
      let got = await context(q.q, shelf, dir, total: small ? Evidence.budget(onDevice: true, local: true) : mode == "plain" ? 5_400 : Evidence.budget(onDevice: false, local: false), model: mode != "plain")
      let items = got.contexts
      let wanted = (q.evidence ?? []).compactMap { shelf.entry(library.ids[$0]) }
      if !wanted.isEmpty {
        let hit = wanted.contains { w in items.contains { c in
          c.id == w.id || (shelf.entry(c.id)?.source ?? c.id) == w.source && c.text.contains(String(w.text.prefix(40)))
        } }
        let old = found[q.type] ?? (0, 0)
        found[q.type] = (old.0 + (hit ? 1 : 0), old.1 + 1)
        if mode == "evidence" { detail("\(hit ? "ok  " : "MISS") \(q.id) \(q.q)" + (hit ? "" : "  got: " + items.prefix(4).map { name(library, names, $0) }.joined(separator: ", "))) }
      }
      let system = Prompts.memo(now: Date(), timeZone: .current, hasEvidence: !items.isEmpty, reflective: Evidence.reflective(q.q))
      let request = Prompts.memoRequest(q.q, context: items, notes: got.notes)
      switch mode {
      case "prompts":
        guard let out else { break }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try ("SYSTEM\n" + system + "\n\nUSER\n" + request).write(to: out.appending(path: q.id + ".txt"), atomically: true, encoding: .utf8)
      case "plain":
        let plain = PlainAnswer.make(q.q, found: got)
        replies.append(Reply(id: q.id, question: q.q, answer: ([plain.text] + plain.used.map { $0.focus ?? $0.text }).joined(separator: "\n\n"), cited: plain.used.map { names[$0.id] ?? $0.label }))
      case "answer":
        // As the app does: a small model retells only gists, days and advice.
        var (kept, cited) = PlainAnswer.settle(
          got.solid && PlainAnswer.retells(q.q)
            ? try? await LanguageModelSession(instructions: system).respond(to: request, options: GenerationOptions(sampling: .greedy)).content : nil,
          question: q.q, found: got)
        if kept == PlainAnswer.heard || kept.hasSuffix("closest moments.") { kept += "\n\n" + cited.compactMap(\.quote).joined(separator: "\n\n") }
        replies.append(Reply(id: q.id, question: q.q, answer: kept, cited: cited.map { names[$0.id] ?? $0.label }))
      default: break
      }
    }
    let total = found.values.reduce((0, 0)) { ($0.0 + $1.0, $0.1 + $1.1) }
    print("\(part) evidence reached the model: \(total.0)/\(total.1)  " + found.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.0)/\($0.value.1)" }.joined(separator: ", "))
    if let out, !replies.isEmpty {
      try encoder.encode(replies).write(to: out)
      try score(library, out)
    }
  }

  static let abstention = try! NSRegularExpression(pattern:
    #"(?i)\b(couldn['’]t find|could not find|can['’]t find|cannot find|didn['’]t find|don['’]t (know|have|see)|no (record|mention|information|evidence|recording)|isn['’]t (in|mentioned)|wasn['’]t (in|mentioned)|not (mentioned|in your)|nothing (in|about))"#)

  /// Word checks only. A judge reads the same answers for meaning.
  static func score(_ library: MessyLibrary, _ file: URL) throws {
    let replies = try JSONDecoder().decode([Reply].self, from: Data(contentsOf: file))
    var good = [String: (Int, Int)]()
    for q in library.labels.questions {
      guard let r = replies.first(where: { $0.id == q.id }) else { continue }
      let lower = r.answer.lowercased()
      let gaveUp = abstention.firstMatch(in: r.answer, range: NSRange(r.answer.startIndex..., in: r.answer)) != nil
      let forbidden = (q.forbid ?? []).contains { lower.contains($0.lowercased()) }
      let ok = !forbidden && (q.absent == true ? gaveUp : (q.expect ?? []).allSatisfy { $0.contains { lower.contains($0.lowercased()) } })
      let old = good[q.type] ?? (0, 0)
      good[q.type] = (old.0 + (ok ? 1 : 0), old.1 + 1)
      if !ok { detail("WRONG \(q.id) \(q.q)\n    said: \(r.answer.replacingOccurrences(of: "\n", with: " ").prefix(260))\n    want: \(q.answer ?? "")") }
    }
    let total = good.values.reduce((0, 0)) { ($0.0 + $1.0, $0.1 + $1.1) }
    print("\(part) answers by word check: \(total.0)/\(total.1)  " + good.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.0)/\($0.value.1)" }.joined(separator: ", "))
  }
}
