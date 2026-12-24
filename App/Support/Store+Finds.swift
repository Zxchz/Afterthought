import Foundation

/// What the Insights list shows. With a language model allowed to read recordings, only what it
/// weighed and chose to tell (see `Insight`). Without one, the few plain requests and plans the rules
/// are sure of (see `Finds`). An insight leaves when it is dismissed, when its day passes, or after it was shown
/// on a few different days without being touched, so ignoring the list never builds a backlog.
extension Store {
  static let shownKey = "finds.shown"
  /// How many different days an untouched find may appear on.
  static let shownDays = 3

  /// The most the list ever holds.
  static let insightLimit = 3

  private func readingKey(_ recording: Entry) -> Int {
    var hasher = Hasher()
    hasher.combine(ownerName)
    hasher.combine(recording.captured)
    for line in spans(of: recording) {
      hasher.combine(line.id)
      hasher.combine(line.revision)
    }
    return hasher.finalize()
  }

  /// Reads what changed since last time, then settles which finds are current. Safe to call often.
  func refreshFinds(now: Date = .now) async {
    guard canProcess else { return }
    let ready = recordings.filter { $0.state == .ready && !ignoredRecordings.contains($0.id) }
    let keys = Dictionary(ready.map { ($0.id, readingKey($0)) }, uniquingKeysWith: { a, _ in a })
    let stale = ready.filter { found[$0.id]?.key != keys[$0.id] }
    if !stale.isEmpty {
      let library = shelf
      // While the app is opening, the first screen waits briefly for this (`findsFirst`).
      let fresh = await Task.detached(priority: launched ? .utility : .userInitiated) {
        await withTaskGroup(of: (String, [Find]).self) { group in
          for recording in stale { group.addTask { (recording.id, library.finds(in: recording)) } }
          return await group.reduce(into: [(String, [Find])]()) { $0.append($1) }
        }
      }.value
      guard canProcess else { return }
      for (id, finds) in fresh { if let key = keys[id] { found[id] = (key, finds) } }
    }
    let live = Set(ready.map(\.id))
    found = found.filter { live.contains($0.key) }
    settleFinds(now: now)
    catchUp()
  }

  /// Reads for finds before the first screen shows, so it arrives whole instead of a find pushing
  /// the recordings down a moment later. A long read doesn't hold the screen up.
  func findsFirst() async {
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      var waiting: CheckedContinuation<Void, Never>? = done
      func go() { waiting?.resume(); waiting = nil }
      Task { await refreshFinds(); go() }
      Task { try? await Task.sleep(for: .milliseconds(300)); go() }
    }
  }

  /// Weighs new notes against what the app knows, in one request. Notes are weighed once, and again
  /// only alongside new ones. Whatever fails is left for the next time something changes.
  func weigh(now: Date = .now) async {
    guard readsRecordings, canProcess, !Task.isCancelled else { return }
    let p = provider
    // What the owner told the app goes along only if they let this service see it.
    let shared = Shelf(rows: rows, memories: p.shareContext ? memories : [], topics: topics, ownerName: ownerName, ignoring: ignoredRecordings)
    let waiting = Set(recordings.filter(unweighed).map(\.id))
    let (prompt, weighed) = await Task.detached(priority: .utility) { () -> (String, [Insight.Candidate]) in
      let all = Insight.candidates(shared, now: now)
      let fresh = Array(all.filter { $0.idea.told == nil && waiting.contains($0.recording.id) }.prefix(12))
      guard !fresh.isEmpty else { return ("", []) }
      let earlier = Array(all.filter { $0.idea.told == false }.prefix(6))
      return (Insight.prompt(fresh, earlier: earlier, library: shared, now: now), fresh + earlier)
    }.value
    guard !weighed.isEmpty, let reply = try? await Models.make(p).run(
      system: Insight.system, history: [], prompt: prompt, tools: [], onText: { _ in }, execute: { _ in "" }) else { return }
    guard canProcess, provider == p else { return }
    guard let verdicts = Insight.read(reply, count: weighed.count, given: prompt) else {
      // An answer out of format isn't asked for again until the app next opens.
      gistTried.formUnion(weighed.map { "weigh " + $0.recording.id })
      return
    }
    // Dismissed, deleted or read again meanwhile: only notes that are still the same are settled.
    let ids = Set(weighed.map(\.recording.id))
    let changed = Insight.settle(recordings.filter { ids.contains($0.id) }, weighed: weighed, verdicts: verdicts)
    if !changed.isEmpty { commit(changed) }
  }

  func settleFinds(now: Date = .now) {
    let shown = UserDefaults.standard.dictionary(forKey: Store.shownKey) as? [String: [String]] ?? [:]
    let today = Store.dayStamp(now)
    let ready = recordings.filter { found[$0.id] != nil }
    // Rules can't tell a song from a promise, so they have no say once a model reads recordings.
    let finds = readsRecordings ? Insight.current(ready, now: now)
      : Finds.current(ready.map { r in (r, (found[r.id]?.finds ?? []).filter(Finds.suggestible)) }, now: now)
    let next = finds.filter { f in
      // Once it is a reminder, showing it again would be asking twice.
      if rows.contains(where: { $0.origin == Entry.asked && $0.source == f.recording && $0.offset == f.offset && ![.review, .declined].contains($0.state) }) { return false }
      let days = shown[f.id] ?? []
      return days.count < Store.shownDays || days.contains(today)
    }
    let kept = Array(next.prefix(Store.insightLimit))
    if kept != currentFinds { currentFinds = kept }
  }

  /// Something recordings seemed to show about the owner's life.
  struct Noticed: Identifiable, Equatable {
    var recording: String
    var heard: Date?
    var idea: Idea
    var id: String { recording + "@\(idea.offset)" + idea.text }
  }

  /// Newest first, for as long as they take part in judging insights.
  var noticed: [Noticed] {
    recordings.filter { r in !ignoredRecordings.contains(r.id) && r.captured.map { Date.now.timeIntervalSince($0) < Double(Insight.backgroundDays) * 86_400 } ?? false }
      .sorted { ($0.captured ?? .distantPast) > ($1.captured ?? .distantPast) }
      .flatMap { r in (r.background ?? []).map { Noticed(recording: r.id, heard: r.captured, idea: $0) } }
  }

  /// A guess the owner says is wrong. The recording isn't read again, so it stays gone.
  func forget(_ n: Noticed) {
    guard var r = entry(n.recording) else { return }
    r.background?.removeAll { $0 == n.idea }
    commit([r])
  }

  /// Whether a language model the owner chose may read recordings.
  var readsRecordings: Bool { provider.kind.leavesDevice && provider.processRecordings }

  /// Called when a find is on screen. Seeing it is all the owner ever has to do.
  func markShown(_ f: Find, now: Date = .now) {
    var shown = UserDefaults.standard.dictionary(forKey: Store.shownKey) as? [String: [String]] ?? [:]
    let today = Store.dayStamp(now)
    guard shown[f.id]?.contains(today) != true else { return }
    shown[f.id, default: []].append(today)
    // Forget finds from recordings that are gone, so the list can't grow without end.
    let live = Set(recordings.map(\.id))
    shown = shown.filter { live.contains(String($0.key.split(separator: "@").first ?? "")) }
    UserDefaults.standard.set(shown, forKey: Store.shownKey)
    settleFinds(now: now)
  }

  /// One tap, for good. Kept with the recording, so it survives a new transcript and a backup.
  func dismiss(_ f: Find) {
    guard var rec = entry(f.recording) else { return }
    rec.dismissedFinds = (rec.dismissedFinds ?? []) + [f.offset]
    if commit([rec]) { settleFinds() }
  }

  /// Takes back the last dismissal of this find.
  func restore(_ f: Find) {
    guard var rec = entry(f.recording) else { return }
    rec.dismissedFinds?.removeAll { abs($0 - f.offset) < 1 }
    if rec.dismissedFinds?.isEmpty == true { rec.dismissedFinds = nil }
    if commit([rec]) { settleFinds() }
  }

  /// A reminder for the owner to check and approve. Nothing leaves the app here.
  func reminder(from f: Find) -> Entry? {
    let name = f.speaker.flatMap { Segmenter.isAnonymous($0) || isOwner($0) ? nil : $0 }
    return reminder(f.reminder(from: name), line: f.line, recording: f.recording, offset: f.offset, speaker: f.speaker, quote: f.text, due: f.due())
  }

  /// A draft the owner opened and left is not something to come back to.
  func dropDrafts() {
    let drafts = rows.filter { $0.origin == Entry.asked && $0.state == .review && $0.kind == .action }
    for d in drafts { delete(d) }
  }

  func reminder(_ title: String, line: String, recording: String, offset: Double, speaker: String?, quote: String, due: Date? = nil) -> Entry? {
    // Asking twice about one moment opens the same draft.
    if let open = rows.first(where: { $0.source == recording && $0.offset == offset && $0.tool == "create_reminder" && $0.state == .review && $0.evidence == quote }) { return open }
    var a = Entry(kind: .action, text: title.trimmingCharacters(in: CharacterSet(charactersIn: " .,")), source: recording, offset: offset, state: .review)
    a.evidence = quote
    a.anchor = line
    a.connector = "apple"
    a.tool = "create_reminder"
    a.speaker = speaker
    a.origin = Entry.asked
    var args: [String: Any] = ["title": a.text]
    if let due, due > .now { args["due"] = ISO8601DateFormatter().string(from: due) }
    a.arguments = Store.json(args)
    return commit([a]) ? entry(a.id) : nil
  }

  static func dayStamp(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
  }

  // MARK: Titles

  /// The owner's or a model's name for a recording, or when it was made. Never a guess.
  func title(of e: Entry) -> String {
    guard e.kind == .recording, Store.isGeneric(e.text) else { return e.text }
    if let longest = topics(in: e.id).filter({ $0.name != nil }).max(by: { $0.end - $0.start < $1.end - $1.start }) { return longest.title }
    guard let date = e.captured else { return "Recording" }
    return Store.title(for: "", captured: date)
  }

  /// One sentence about a recording, or its first words until there is one.
  func gist(of e: Entry) -> String? {
    if let s = e.summary, !s.isEmpty { return Gist.sentence(s) }
    if let longest = topics(in: e.id).filter({ $0.summary != nil }).max(by: { $0.end - $0.start < $1.end - $1.start }) { return longest.summary.map(Gist.sentence) }
    return hint(for: e)
  }

  func hint(for e: Entry) -> String? {
    let opening = spans(of: e.id).prefix(4).map(\.text).joined(separator: " ").split(separator: " ").prefix(12).joined(separator: " ")
    return opening.isEmpty ? nil : "Starts “\(opening)…”"
  }
}

extension Entry {
  /// Marks a draft the owner made from a moment in a recording.
  static let asked = "asked"
  /// Drafted from a recording by an earlier version, without the owner asking.
  var unasked: Bool { source != nil && state == .review && origin != Entry.asked && kind != .span }
}
