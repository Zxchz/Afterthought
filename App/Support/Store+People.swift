import Foundation

/// Someone the owner identified in recordings. People are a view over existing data: transcript
/// speaker names, optional voice profiles, conversations and memories with them as the subject.
/// There is no separate contact record to keep in sync or to leak.
struct Person: Identifiable, Hashable {
  var name: String
  var id: String { name }
  var voice: Voice?
  var lastHeard: Date?
  var conversations: Int
  var memories: Int
}

extension Store {
  /// Transcript label for the owner. Older transcripts may carry the owner's voice profile name.
  static let ownerLabel = "You"
  func isOwner(_ speaker: String?) -> Bool {
    guard let speaker else { return false }
    return speaker == Store.ownerLabel || speaker == ownerName
  }

  /// Rare words that help the recognizer: names the owner confirmed.
  var vocabulary: [String] {
    people.prefix(60).map(\.name)
  }

  // MARK: People

  /// Cached until transcripts, voices, memories or conversations change. Each speech checkpoint
  /// asks for vocabulary, which must not rescan every line.
  var people: [Person] {
    _ = rows
    _ = voices
    _ = memories
    _ = topics
    if let cached = derived.people { return cached }
    let list = computePeople()
    derived.people = list
    return list
  }

  private func computePeople() -> [Person] {
    var heard = [String: Date]()
    for s in rows where s.kind == .span {
      guard let name = s.speaker, !Segmenter.isAnonymous(name), !isOwner(name) else { continue }
      let date = entry(s.source).map { $0.captured ?? $0.created } ?? s.created
      if heard[name].map({ date > $0 }) ?? true { heard[name] = date }
    }
    var names = Set(heard.keys)
    for v in voices where !v.isOwner { names.insert(v.name) }
    for m in memories where m.status == .confirmed { if let s = m.subject, !s.isEmpty, !isOwner(s) { names.insert(s) } }
    return names.map { name in
      Person(
        name: name, voice: voices.first { !$0.isOwner && $0.name == name }, lastHeard: heard[name],
        conversations: Set(conversations(with: name).map(\.recording)).count,
        memories: memories.filter { $0.status == .confirmed && $0.subject == name }.count)
    }.sorted { ($0.lastHeard ?? .distantPast, $0.name) > ($1.lastHeard ?? .distantPast, $1.name) }
  }

  /// Conversations tagged with the person or in which they speak, so the page agrees with "Last heard".
  func conversations(with name: String) -> [Topic] {
    let spoken = rows.filter { $0.kind == .span && $0.speaker == name }
    let bySource = Dictionary(grouping: spoken, by: { $0.source ?? "" })
    return topics.filter { t in
      t.people.contains(name) || (bySource[t.recording]?.contains { t.contains($0.offset) } ?? false)
    }.sorted { date(of: $0) > date(of: $1) }
  }

  func date(of t: Topic) -> Date {
    guard let r = entry(t.recording) else { return t.created }
    return (r.captured ?? r.created).addingTimeInterval(r.captured == nil ? 0 : t.start)
  }

  /// Names a speaker in one recording, or everywhere when `recording` is nil (merging duplicates).
  /// Suggestions that relied on the old attribution are withdrawn, never silently reassigned.
  func identify(_ speaker: String, as name: String, in recording: String?) {
    let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !new.isEmpty, new != speaker, let vault else { return }
    let target = new.caseInsensitiveCompare(Store.ownerLabel) == .orderedSame || new.caseInsensitiveCompare("me") == .orderedSame
      ? Store.ownerLabel : new
    let changed = rows.filter { $0.kind == .span && $0.speaker == speaker && (recording == nil || $0.source == recording) }
    let spanIDs = Set(changed.map(\.id))
    do {
      try vault.transaction {
        for var s in changed {
          s.speaker = target
          try vault.save(s)
        }
        for m in memories where m.status == .suggested && m.sources.contains(where: { spanIDs.contains($0.entry ?? "") }) {
          try vault.remove(Memory.self, id: m.id)
        }
        if recording == nil {
          for var c in conversations where c.person == speaker {
            c.person = target == Store.ownerLabel ? nil : target
            try vault.put(c)
          }
          for var m in memories where m.subject == speaker {
            m.subject = target == Store.ownerLabel ? nil : target
            m.updated = Date()
            try vault.put(m)
          }
          if let old = voices.first(where: { !$0.isOwner && $0.name == speaker }) {
            if var into = voices.first(where: { !$0.isOwner && $0.name == target }), into.embedding.count == old.embedding.count {
              into.embedding = VoiceEngine.mean([into.embedding.map { $0 * Float(into.samples) }, old.embedding.map { $0 * Float(old.samples) }])
              into.samples += old.samples
              try vault.put(into)
              try vault.remove(Voice.self, id: old.id)
            } else if target != Store.ownerLabel {
              var renamed = old
              renamed.name = target
              try vault.put(renamed)
            }
          }
        }
        // Summaries written before naming cite the old label; keep them consistent with the transcript.
        let owner = self.name.trimmingCharacters(in: .whitespaces)
        let written = target == Store.ownerLabel ? (owner.isEmpty ? Store.ownerLabel : owner) : target
        for var t in topics where recording == nil || t.recording == recording {
          let relabeled = t.summary.map { Segmenter.relabel($0, from: speaker, to: written) }
          guard t.people.contains(speaker) || relabeled != t.summary else { continue }
          t.summary = relabeled
          if t.people.contains(speaker) {
            t.people = Array(Set(t.people.map { $0 == speaker ? target : $0 })).sorted()
            t.unidentified = Segmenter.isAnonymous(speaker) ? max(0, t.unidentified - 1) : t.unidentified
          }
          try vault.put(t)
        }
      }
      try reload()
      // Anonymous speakers aren't listed on topics, so recount after naming them.
      for id in Set(changed.compactMap(\.source)) { refreshPeople(in: id) }
      Task { await refreshFinds() }
    } catch { self.error = error.localizedDescription }
  }

  /// Corrects one transcript line, for when the diarizer gave two people the same label.
  func assign(_ span: Entry, to name: String) {
    guard var s = entry(span.id), s.speaker != name else { return }
    s.speaker = name
    let stale = memories.filter { $0.status == .suggested && $0.sources.contains { $0.entry == span.id } }
    do {
      try vault?.transaction {
        try vault?.save(s)
        for m in stale { try vault?.remove(Memory.self, id: m.id) }
      }
      try reload()
      if isOwner(name) { queueVoiceChecks() }
      if let src = s.source {
        refreshPeople(in: src)
      }
      Task { await refreshFinds() }
    } catch { self.error = error.localizedDescription }
  }

  /// Removes a person: their voice profile, memories about them and their name in transcripts.
  /// Lines stay, marked unidentified, so the transcript remains complete.
  func forget(person name: String) {
    guard let vault else { return }
    cancelReply()
    vectors = [:]
    do {
      var removed = Set<String>()
      try vault.transaction {
        for var s in rows where s.kind == .span && s.speaker == name {
          s.speaker = "Unidentified"
          try vault.save(s)
        }
        for m in memories where m.subject == name {
          removed.insert(m.id)
          try vault.remove(Memory.self, id: m.id)
        }
        for v in voices where !v.isOwner && v.name == name { try vault.remove(Voice.self, id: v.id) }
        for var t in topics where t.people.contains(name) {
          t.people.removeAll { $0 == name }
          t.unidentified += 1
          try vault.put(t)
        }
        for var c in conversations where c.person == name {
          c.person = nil
          try vault.put(c)
        }
        // Replies that quoted the forgotten memories go with them.
        try redactReplies(citing: removed)
      }
      try reload()
    } catch { self.error = error.localizedDescription }
  }

  /// Learns a consenting person's voice from their lines in one recording, so later recordings can
  /// suggest their name. A match only labels a transcript; it never authorizes anything.
  /// Uses the audio while it is here, and otherwise the voice kept for the speaker they were.
  func rememberVoice(of name: String, in recording: Entry, ranges: [(Double, Double)], speaker: String) async -> Bool {
    let kept = voiceprints[recording.id]?[speaker]
    let url = file(recording)
    guard url != nil || kept != nil else {
      notice = "\(name == Store.ownerLabel ? "Your" : name + "’s") lines are named, but this recording is too old to learn the voice from. Naming them in a newer one will."
      return false
    }
    let before = voices
    let lines = spans(of: recording)
    do {
      stage = "Learning \(name)’s voice"
      defer { stage = "" }
      let e: [Float]
      if let kept { e = kept } else if let url { e = try await VoiceEngine.shared.embedding(url, ranges: ranges) } else { return false }
      let owner = name == Store.ownerLabel
      var v = voices.first { owner ? $0.isOwner : (!$0.isOwner && $0.name == name) } ?? Voice(name: name)
      v.learn(e, fromRecording: true)
      v.isOwner = owner
      v.enrolled = Date()
      v.consent = v.consent ?? Date()
      guard canProcess, !restoring, voices == before, UserDefaults.standard.bool(forKey: "voices.enabled"),
            entry(recording.id) != nil, spans(of: recording) == lines, put(v) else { return false }
      UserDefaults.standard.set(true, forKey: "voices.enabled")
      return true
    } catch {
      self.error = "Couldn’t learn this voice. It needs at least a few seconds of clear speech from one person."
      return false
    }
  }

  // MARK: Conversations in recordings

  /// Splits a finished transcript into conversations. Owner edits are never overwritten.
  func organize(_ recording: Entry, force: Bool = false) async {
    guard let vault, canProcess else { return }
    let spans = spans(of: recording)
    guard !spans.isEmpty else { return }
    let all = topics.filter { $0.recording == recording.id }
    guard force || !all.contains(where: \.edited) else { return }
    // Conversations the owner renamed, merged or split stay exactly as they are.
    let kept = all.filter(\.edited)
    let existing = all.filter { !$0.edited }
    let lines = Segmenter.lines(spans)
    let ranges = Segmenter.split(lines)
    let texts = ranges.map { lines[$0.first...$0.last].map(\.text).joined(separator: " ") }
    var made = [Topic]()
    for (i, r) in ranges.enumerated() {
      let start = i == 0 ? 0 : lines[r.first].start
      let end = i + 1 < ranges.count ? lines[ranges[i + 1].first].start : max(recording.duration ?? 0, lines[r.last].end)
      var others = texts
      others.remove(at: i)
      let fallback = ranges.count == 1 && !Store.isGeneric(recording.text) ? recording.text : nil
      var t = Topic(
        recording: recording.id, start: start, end: max(end, start + 1),
        title: fallback ?? Segmenter.keywordTitle(texts[i], corpus: others) ?? "Conversation at " + Entry.stamp(start))
      t.people = participants(lines[r.first...r.last].map(\.speaker)).named
      t.unidentified = participants(lines[r.first...r.last].map(\.speaker)).unknown
      made.append(t)
    }
    made = TopicReorganize.fit(made, around: kept)
    guard !existing.isEmpty || !made.isEmpty else { return }
    do {
      try vault.transaction {
        for t in existing { try vault.remove(Topic.self, id: t.id) }
        for t in made { try vault.put(t, inserting: true) }
      }
      try reload()
      if force { organizeUndo = OrganizeUndo(recording: recording.id, before: existing, preserved: Set(kept.map(\.id))) }
    } catch { self.error = error.localizedDescription; return }
    // One conversation that a model already named and summed up needs nothing more.
    if made.count == 1, recording.summary != nil, !Store.isGeneric(recording.text) { return }
    await label(made, lines: lines)
  }

  /// Earlier versions cut recordings into many small conversations. Does each once with today's rules,
  /// leaving alone every recording where the owner renamed, merged or split something.
  func resplit() async {
    let key = "split.version"
    guard UserDefaults.standard.integer(forKey: key) < 2 else { return }
    for r in recordings where r.state == .ready {
      let parts = topics.filter { $0.recording == r.id }
      guard parts.count > 1, !parts.contains(where: \.edited) else { continue }
      guard canProcess, !Task.isCancelled, !restoring else { return }
      let lines = spans(of: r)
      let now = await Task.detached(priority: .utility) { Segmenter.split(Segmenter.lines(lines)).count }.value
      if now < parts.count { await organize(r) }
    }
    UserDefaults.standard.set(2, forKey: key)
  }

  /// Puts back the conversations a reorganize replaced, in one transaction.
  func undoOrganize() {
    guard let vault, let undo = organizeUndo else { return }
    organizeUndo = nil
    let current = topics.filter { $0.recording == undo.recording && !undo.preserved.contains($0.id) }
    do {
      try vault.transaction {
        for t in current { try vault.remove(Topic.self, id: t.id) }
        for t in undo.before { try vault.put(t, inserting: true) }
      }
      try reload()
    } catch { self.error = error.localizedDescription }
  }

  private func participants(_ speakers: [String?]) -> (named: [String], unknown: Int) {
    let set = Set(speakers.compactMap { $0 })
    return (set.filter { !Segmenter.isAnonymous($0) }.sorted(), set.filter { Segmenter.isAnonymous($0) }.count)
  }

  func refreshPeople(in recording: String) {
    guard let r = entry(recording) else { return }
    let lines = Segmenter.lines(spans(of: r))
    for var t in topics where t.recording == recording {
      let p = participants(lines.filter { t.contains($0.start) }.map(\.speaker))
      guard p.named != t.people || p.unknown != t.unidentified else { continue }
      t.people = p.named
      t.unidentified = p.unknown
      put(t)
    }
  }

  /// Better titles and short summaries, on device. A title the transcript can't support
  /// is discarded in favour of the literal keyword title.
  private func label(_ made: [Topic], lines: [Segmenter.Line]) async {
    guard !UserDefaults.standard.bool(forKey: "summaries.off"), OnDeviceLabels.ready else { return }
    for topic in made {
      guard canProcess, let current = topics.first(where: { $0.id == topic.id }), !current.edited else { continue }
      let inRange = lines.filter { topic.contains($0.start) }
      let text = Store.excerpt(inRange, limit: 2_400)
      guard text.count > 40 else { continue }
      do {
        let result = try await OnDeviceLabels.topic(text)
        guard canProcess, !UserDefaults.standard.bool(forKey: "summaries.off"),
              var fresh = topics.first(where: { $0.id == topic.id }), !fresh.edited else { continue }
        if Segmenter.grounded(result.title, in: text) {
          fresh.title = result.title
          fresh.generated = true
        }
        fresh.summary = String(result.summary.prefix(400))
        fresh.updated = Date()
        put(fresh)
      } catch { continue }
    }
  }

  /// Beginning, middle and end of a long range, so a small model sees the whole arc.
  static func excerpt(_ lines: [Segmenter.Line], limit: Int) -> String {
    let all = lines.map { ($0.speaker.map { $0 + ": " } ?? "") + $0.text }
    let full = all.joined(separator: "\n")
    guard full.count > limit else { return full }
    let third = limit / 3
    var head = "", mid = "", tail = ""
    for l in all { if head.count + l.count > third { break }; head += l + "\n" }
    let middle = all.count / 2
    for l in all[middle...] { if mid.count + l.count > third { break }; mid += l + "\n" }
    for l in all.reversed() { if tail.count + l.count > third { break }; tail = l + "\n" + tail }
    return head + "…\n" + mid + "…\n" + tail
  }

  func rename(topic: Topic, to title: String) {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, var c = topics.first(where: { $0.id == topic.id }) else { return }
    c.title = String(t.prefix(80))
    c.edited = true
    c.generated = false
    c.updated = Date()
    put(c)
  }

  /// Joins a conversation with the one after it in the same recording.
  func mergeWithNext(_ topic: Topic) {
    let siblings = topics.filter { $0.recording == topic.recording }.sorted { $0.start < $1.start }
    guard let vault, let i = siblings.firstIndex(where: { $0.id == topic.id }), i + 1 < siblings.count else { return }
    var first = siblings[i]
    let second = siblings[i + 1]
    first.end = second.end
    first.people = Array(Set(first.people + second.people)).sorted()
    first.unidentified = max(first.unidentified, second.unidentified)
    if let a = first.summary, let b = second.summary { first.summary = a + " " + b }
    first.edited = true
    first.updated = Date()
    do {
      try vault.transaction {
        try vault.remove(Topic.self, id: second.id)
        try vault.put(first)
      }
      try reload()
      refreshPeople(in: topic.recording)
    } catch { self.error = error.localizedDescription }
  }

  /// Starts a new conversation at a transcript line.
  func split(_ recording: Entry, at offset: Double) {
    guard let vault, let t = topics.first(where: { $0.recording == recording.id && $0.contains(offset) }), offset > t.start else {
      if !topics.contains(where: { $0.recording == recording.id }) {
        // A recording that was never organized gets two explicit parts.
        let whole = Topic(recording: recording.id, start: 0, end: max(recording.duration ?? offset + 1, offset + 1), title: recording.text, edited: true)
        put(whole)
        split(recording, at: offset)
      }
      return
    }
    var first = t
    first.end = offset
    first.edited = true
    var second = Topic(recording: recording.id, start: offset, end: t.end, title: "Untitled conversation", edited: true)
    let lines = Segmenter.lines(spans(of: recording)).filter { second.contains($0.start) }
    let text = lines.map(\.text).joined(separator: " ")
    if let k = Segmenter.keywordTitle(text, corpus: []) { second.title = k }
    do {
      try vault.transaction {
        try vault.put(first)
        try vault.put(second, inserting: true)
      }
      try reload()
      refreshPeople(in: recording.id)
    } catch { self.error = error.localizedDescription }
  }
}

extension Store {
  /// Compares unnamed speakers with every saved voice, using the same clean-speech extractor as
  /// enrollment, and keeps the voices of those still unnamed.
  /// One speaker may have been split into several groups in a single window.
  func checkOwner(in recording: Entry, automatic: Bool = false, library: Bool = false) async {
    guard canProcess, !restoring, let url = file(recording),
          voices.contains(where: { !$0.embedding.isEmpty }),
          UserDefaults.standard.bool(forKey: "voices.enabled") else { return }
    if !automatic && !library {
      guard !busy, !self.recording else { return }
      busy = true
      stage = "Checking your voice"
    }
    defer {
      if !automatic && !library { busy = false; stage = ""; workFinished() }
    }
    let profiles = voices
    let original = spans(of: recording)
    var matches = [String: String]()
    let measured = await measureVoices(in: recording, url: url)
    let compared = measured.count
    // How close each group sounded supports or vetoes a voice match (see Proximity). Lines
    // already marked as the owner's take part, so a quieter look-alike can't pass as them.
    var clusters = measured.map(\.cluster)
    let ownLines = Segmenter.lines(original).filter { isOwner($0.speaker) }.map { ($0.start, $0.end) }
    if !ownLines.isEmpty {
      let level = await VoiceEngine.shared.level(url, ranges: ownLines)
      clusters.append(Proximity.Cluster(label: Store.ownerLabel, seconds: ownLines.reduce(0) { $0 + max(0, $1.1 - $1.0) }, level: level))
    }
    let closest = Proximity.wearer(clusters)
    let loudest = clusters.filter { $0.seconds >= Proximity.minimumSpeech }.map(\.level).max() ?? clusters.map(\.level).max() ?? -120
    for m in measured {
      var unknown = [[Float]]()
      let label = VoiceEngine.identify(m.vector, voices: profiles, unknown: &unknown,
                                       level: m.cluster.level, loudest: loudest, wearer: m.speaker == closest).0
      if !Segmenter.isAnonymous(label) { matches[m.speaker] = label }
    }
    guard canProcess, !Task.isCancelled, voices == profiles, !restoring,
          UserDefaults.standard.bool(forKey: "voices.enabled"),
          entry(recording.id) != nil, spans(of: recording) == original else { return }
    keepVoiceprints(Dictionary(uniqueKeysWithValues: measured.filter { matches[$0.speaker] == nil }.map { ($0.speaker, $0.vector) }), for: recording.id)
    if automatic {
      let updates = original.compactMap { line -> Entry? in
        guard let speaker = line.speaker, let name = matches[speaker] else { return nil }
        var changed = line
        changed.speaker = name
        return changed
      }
      if !updates.isEmpty { commit(updates) }
    } else {
      for (speaker, name) in matches { identify(speaker, as: name, in: recording.id) }
      if library { return }
      if matches.isEmpty {
        notice = compared == 0 ? "Not enough clear speech to compare. Tap a speaker label to correct it."
          : "No confident match. Tap your speaker label and choose Me."
      } else { notice = "Updated your speaker labels in this recording." }
    }
  }
}

extension Store {
  func queueVoiceChecks() {
    guard UserDefaults.standard.bool(forKey: "voices.enabled"), ownerName != nil else { return }
    voiceQueue = SpeakerOverlap.recheckIDs(rows)
    Task { await resumeVoiceChecks() }
  }

  func resumeVoiceChecks() async {
    guard !checkingLibraryVoices, !voiceQueue.isEmpty else { return }
    checkingLibraryVoices = true
    defer { checkingLibraryVoices = false }
    while let id = voiceQueue.first {
      guard canProcess, !busy, !recording, !restoring, !Task.isCancelled else { return }
      guard UserDefaults.standard.bool(forKey: "voices.enabled"), ownerName != nil else { voiceQueue = []; return }
      let profiles = voices
      if let item = entry(id), let url = file(item) {
        if spans(of: item).allSatisfy({ $0.speaker == nil }) {
          await label(item, url: url, library: true)
        } else {
          await checkOwner(in: item, library: true)
        }
      }
      guard canProcess, !restoring, !Task.isCancelled else { return }
      if voiceQueue.first == id && profiles == voices { voiceQueue.removeFirst() }
      await Task.yield()
    }
  }
}
