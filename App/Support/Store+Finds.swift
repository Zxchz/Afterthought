import Foundation

/// The one thing the app may show unprompted (see `Finds`). Reading recordings happens off the main
/// actor and is cached per transcript. A find leaves when it is dismissed, when its day passes, or
/// after it was shown on a few different days without being touched.
extension Store {
  static let shownKey = "finds.shown"
  /// How many different days an untouched find may appear on.
  static let shownDays = 3

  /// The find to show now, or nil. Usually nil.
  var find: Find? { currentFinds.first }

  private func readingKey(_ recording: Entry) -> Int {
    var hasher = Hasher()
    hasher.combine(ownerName)
    hasher.combine(recording.captured)
    hasher.combine(recording.findReview)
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
    if !stale.isEmpty { await refreshMentions() }
    reviewFinds(now: now)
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

  /// Asks the model the owner allowed to read recordings which moments are worth showing. It can
  /// only pick among them. Without it, or when it fails, the rules' own choice stands.
  func reviewFinds(now: Date = .now) {
    let p = provider
    guard reviewJob == nil, p.kind.leavesDevice, p.processRecordings, modelReady else { return }
    let library = shelf
    let waiting = recordings.filter { r in
      r.state == .ready && !ignoredRecordings.contains(r.id) && !reviewTried.contains(r.id) && now.timeIntervalSince(r.created) < 14 * 86_400
    }
    guard !waiting.isEmpty else { return }
    reviewJob = Task {
      defer { reviewJob = nil }
      for recording in waiting {
        guard canProcess, !Task.isCancelled, provider == p else { return }
        reviewTried.insert(recording.id)
        let (options, prompt, size) = await Task.detached(priority: .utility) { () -> ([Find], String, Int) in
          let lines = library.findLines(recording)
          let size = FindReview.size(lines)
          guard recording.findReview?.size != size else { return ([], "", size) }
          let options = Finds.candidates(lines, recording: recording.id, captured: recording.captured, ownerName: library.ownerName)
          guard !Finds.current([(recording, options)], now: now).isEmpty else { return ([], "", size) }
          return (options, Finds.reviewPrompt(options, lines: lines, captured: recording.captured, ownerName: library.ownerName), size)
        }.value
        guard !options.isEmpty else { continue }
        // Busy, offline or signed out: leave the rest for the next time the app opens.
        guard let reply = try? await Models.make(p).run(system: Finds.reviewSystem, history: [], prompt: prompt, tools: [], onText: { _ in }, execute: { _ in "" }) else { return }
        guard canProcess, provider == p, var rec = entry(recording.id), FindReview.size(shelf.findLines(rec)) == size,
              let kept = Finds.chosen(reply, from: options) else { continue }
        rec.findReview = FindReview(kept: kept.map(\.offset), size: size)
        commit([rec])
      }
    }
  }

  func settleFinds(now: Date = .now) {
    let shown = UserDefaults.standard.dictionary(forKey: Store.shownKey) as? [String: [String]] ?? [:]
    let today = Store.dayStamp(now)
    let next = Finds.current(recordings.filter { found[$0.id] != nil }.map { ($0, found[$0.id]?.finds ?? []) }, now: now)
      .filter { f in
        // Once it is a reminder, showing it again would be asking twice.
        if rows.contains(where: { $0.origin == Entry.asked && $0.source == f.recording && $0.offset == f.offset && ![.review, .declined].contains($0.state) }) { return false }
        let days = shown[f.id] ?? []
        return days.count < Store.shownDays || days.contains(today)
      }
    // One a day. Dealing with it never brings up the next, so there is no queue to work through.
    let paced = Finds.paced(next, today: Set(shown.filter { $0.value.contains(today) }.keys))
    if paced != currentFinds { currentFinds = paced }
  }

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

  /// Something to recognise a recording by when it has no real name.
  func hint(for e: Entry) -> String? {
    if let words = mentions[e.id] { return "Often said: " + words.joined(separator: ", ") }
    let opening = spans(of: e.id).prefix(4).map(\.text).joined(separator: " ").split(separator: " ").prefix(12).joined(separator: " ")
    return opening.isEmpty ? nil : "Starts “\(opening)…”"
  }

  func refreshMentions() async {
    let untitled = Set(recordings.filter { Store.isGeneric($0.text) }.map(\.id))
    guard !untitled.isEmpty else { return }
    let texts = spansByRecording.mapValues { $0.map(\.text).joined(separator: " ") }
    let fresh = await Task.detached(priority: .utility) { Mentions.find(texts, wanted: untitled) }.value
    if canProcess, fresh != mentions { mentions = fresh }
  }
}

extension Entry {
  /// Marks a draft the owner made from a moment in a recording.
  static let asked = "asked"
  /// Drafted from a recording by an earlier version, without the owner asking.
  var unasked: Bool { source != nil && state == .review && origin != Entry.asked && kind != .span }
}
