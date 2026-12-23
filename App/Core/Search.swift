import Foundation
import NaturalLanguage

/// Finds which recordings a question is about and which lines in them matter. It scores whole
/// recordings by how rare the matching words are, what the recording is called and who speaks in
/// it, so a recording about the topic beats one that happens to say a common word often.
nonisolated struct Search: Sendable {
  struct Term: Sendable { var word: String; var weight: Double; var typed: Bool
    /// Near in meaning only, by the system's word list: "teeth" for "ear".
    var guess = false
  }

  var terms = [Term]()
  /// Words the owner typed that no recording contains, in any form. Worth saying out loud: it is
  /// the difference between "nothing was said" and "I read the wrong thing".
  var missing = [String]()
  /// Speakers the question names.
  var people = [String]()
  /// Score per recording, and per line within it.
  var recordings = [String: Double]()
  var lines = [String: Double]()
  /// How much of what was asked the best stretch covers, 0 to 1.
  var coverage = 0.0
  /// The same, counting other ways to say it.
  var reach = 0.0
  /// The same, without words that are only near in meaning.
  var related = 0.0

  enum Ask: Sendable { case money, time, code, place, open }

  static func kind(_ question: String) -> Ask {
    let q = question.lowercased()
    // "What's the rent" wants a figure; "price ceiling" on its own is a topic.
    if Finds.matches(q, #"\bhow much\b|\b(?:what|whats|what's|how)\b.*\b(?:price|cost|costs|rent|pay|owe|charge|quote)\b"#) { return .money }
    if Finds.matches(q, #"\b(?:code|passcode|password|pin|combo|combination|number|how many)\b"#) { return .code }
    if Finds.matches(q, #"\bwhen\b|\btime (?:for|of|does|do|is|did|was)\b|\b(?:time|when)\??$|\bwhat (?:time|day)\b|\bhow long\b|\bdue\b|\bdeadline\b"#) { return .time }
    if Finds.matches(q, #"\bwhere\b"#) { return .place }
    return .open
  }

  private static let number = "(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|(?:thir|four|fif|six|seven|eigh|nine)teen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|grand|zero|oh|\\d+)"
  private static func answers(_ lower: String, _ kind: Ask) -> Bool {
    switch kind {
    case .money: Finds.matches(lower, "\\$|\\b(?:dollars|bucks|a month|an hour|total)\\b|\\b\(number)[ -]\(number)\\b|\\b\\d{2,}\\b")
    case .code: Finds.matches(lower, "\\b\\d{3,}\\b|\\b\(number)(?:[ -]\(number)){1,}\\b")
    case .time: Finds.matches(lower, "\\b(?:\(Brief.weekdays.joined(separator: "|"))|tomorrow|tonight|january|february|april|june|july|august|september|october|november|december)\\b") || Finds.matches(lower, Finds.clock)
    case .place: Finds.matches(lower, #"\b(?:at|in|on|by|behind|under|next to) (?:the|my|your|our)\b|\b(?:street|avenue|building|room|floor)\b"#)
    case .open: false
    }
  }

  init(_ query: String, question: String, library: Shelf, vault: Vault?, extra: [String] = [], allowed: (Entry) -> Bool) {
    let known = Search.speakers(library)
    let words = Set(Finds.words(question.lowercased()).map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : $0 })
    people = known.filter { name in name.lowercased().split(separator: " ").contains { $0.count > 2 && words.contains(String($0)) } }
    let typed = Recall.terms(query, limit: 12)
    let added = Recall.expansions(query)
    let kind = Search.kind(question)

    // Which lines hold each word. The index stems, so "leased" finds "lease".
    var hits = [(term: Term, lines: [Entry])]()
    func look(_ word: String, exact: Bool) -> [Entry] {
      (vault?.lexical(terms: [word], exact: exact ? [word] : [], limit: 2_000) ?? []).compactMap { hit in
        guard hit.kind == Kind.span.rawValue, let e = library.entry(hit.id), Clarity.isClear(e) else { return nil }
        return e
      }
    }
    let total = Double(max(1, library.recordings.count))
    func rarity(_ found: [Entry]) -> Double {
      let n = Double(Set(found.compactMap(\.source)).count)
      return log(1 + (total - n + 0.5) / (n + 0.5))
    }
    let neighbours = NLEmbedding.wordEmbedding(for: .english)
    var seen = Set(typed)
    for word in typed {
      let own = !added.contains(word)
      let found = look(word, exact: !own || word.count < 4)
      if !found.isEmpty { hits.append((Term(word: word, weight: rarity(found) * (own ? 1 : 0.5), typed: own), found)) }
      guard own else { continue }
      if found.isEmpty, !words.isDisjoint(with: [word]), !known.contains(where: { $0.lowercased().contains(word) }), !Search.titled(word, library) { missing.append(word) }
      // Words near in meaning count a little: "car" also finds the tires and the bumper.
      for (near, distance) in neighbours?.neighbors(for: word, maximumCount: 24) ?? [] where distance < 0.95 && near.count > 2 && !near.contains(" ") && seen.insert(near).inserted {
        guard !Recall.filler.contains(near), !Vault.stopwords.contains(near) else { continue }
        let also = look(near, exact: true)
        guard !also.isEmpty else { continue }
        hits.append((Term(word: near, weight: rarity(also) * (found.isEmpty ? 0.45 : 0.25), typed: false, guess: true), also))
      }
    }
    // Other ways to say it, offered by a language model when the owner's words found little.
    for word in extra where seen.insert(word).inserted {
      let also = look(word, exact: word.count < 4)
      if !also.isEmpty { hits.append((Term(word: word, weight: rarity(also) * 0.7, typed: false), also)) }
    }
    terms = hits.map(\.term)

    // Recordings: each word counts by rarity, more mentions help less and less.
    var said = [String: [Int: [Int]]]()  // recording: line index: terms
    var place = [String: [String: Int]]()
    for (t, hit) in hits.enumerated() {
      var counts = [String: Int]()
      for line in hit.lines {
        guard let r = line.source, let rec = library.entry(r), allowed(rec) else { continue }
        if place[r] == nil { place[r] = Dictionary(uniqueKeysWithValues: library.spans(of: r).enumerated().map { ($1.id, $0) }) }
        guard let i = place[r]?[line.id] else { continue }
        counts[r, default: 0] += 1
        said[r, default: [:]][i, default: []].append(t)
      }
      for (r, n) in counts { recordings[r, default: 0] += hit.term.weight * Double(n) * 1.8 / (Double(n) + 0.8) }
    }
    for rec in library.recordings where allowed(rec) {
      let name = Set(Finds.words((rec.text + " " + (rec.summary ?? "") + " " + library.topics(in: rec.id).map { $0.title + " " + ($0.summary ?? "") }.joined(separator: " ")).lowercased()).map(Search.stem))
      for t in hits.map(\.term) where name.contains(Search.stem(t.word)) { recordings[rec.id, default: 0] += t.weight * 1.5 }
      if !people.isEmpty {
        let theirs = library.spans(of: rec.id).filter { $0.speaker.map(people.contains) ?? false }
        if !theirs.isEmpty {
          recordings[rec.id, default: 0] += log(1 + total) * (theirs.count > 3 ? 1.5 : 0.8)
        } else if let score = recordings[rec.id], !library.spans(of: rec.id).contains(where: { line in people.contains { Finds.words(line.text.lowercased()).contains($0.lowercased()) } }) {
          // A question about Dev is not answered where Dev neither speaks nor comes up.
          recordings[rec.id] = score * 0.3
        }
      }
    }

    // Lines: a stretch that holds several of the words close together is where the answer is.
    let asked = hits.map(\.term).filter(\.typed).reduce(0) { $0 + $1.weight } + Double(missing.count) * log(1 + total)
    for (r, at) in said {
      let spans = library.spans(of: r)
      var best = 0.0
      var close = [Int: Double]()  // lines that look like the answer, near the words asked about
      // In order, and `close` applied last, so the same question always finds the same moments.
      for (i, here) in at.sorted(by: { $0.key < $1.key }) {
        var found = Set<Int>()
        for j in max(0, i - 5)...min(spans.count - 1, i + 5) { found.formUnion(at[j] ?? []) }
        let near = found.sorted()
        let own = Set(here)
        let covered = near.filter { hits[$0].term.typed }.reduce(0) { $0 + hits[$1].term.weight }
        best = max(best, covered)
        if asked > 0 {
          coverage = max(coverage, covered / asked)
          reach = max(reach, near.reduce(0) { $0 + hits[$1].term.weight } / asked)
          related = max(related, near.filter { !hits[$0].term.guess }.reduce(0) { $0 + hits[$1].term.weight } / asked)
        }
        var score = own.sorted().reduce(0) { $0 + hits[$1].term.weight } + near.filter { !own.contains($0) }.reduce(0) { $0 + hits[$1].term.weight * 0.6 }
        if spans[i].text.split(separator: " ").count < 3 { score *= 0.4 }
        lines[spans[i].id, default: 0] += score
        guard kind != .open else { continue }
        for j in max(0, i - 8)...min(spans.count - 1, i + 8) where Search.answers(spans[j].text.lowercased(), kind) && Clarity.isClear(spans[j]) {
          close[j] = max(close[j] ?? 0, score * 1.4 - Double(abs(j - i)) * 0.05 * score)
        }
      }
      for (j, score) in close { lines[spans[j].id] = max(lines[spans[j].id] ?? 0, score) }
      recordings[r, default: 0] += best * 1.2
    }
    // Lines a named person said, near the topic when there is one.
    if !people.isEmpty {
      for (r, _) in recordings {
        for s in library.spans(of: r) where s.speaker.map(people.contains) ?? false && Clarity.isClear(s) {
          if let known = lines[s.id] { lines[s.id] = known * 1.5 } else if terms.filter(\.typed).count <= people.count { 
            // Nothing but the name to go on: their own news, not their small talk.
            let lower = s.text.lowercased()
            let weight = Double(min(6, Finds.content(lower).count)) + (Finds.matches(lower, #"\b(?:i|i'm|i've|my|we|we're)\b"#) ? 1.5 : 0)
            lines[s.id] = weight * (Finds.question(lower) ? 0.05 : 0.1)
          }
        }
      }
    }
  }

  /// Recordings worth reading, best first: those close to the best score, at most `limit`. Newer wins a tie.
  func best(_ limit: Int, in library: Shelf) -> [String] {
    func age(_ id: String) -> Date { library.entry(id).map { $0.captured ?? $0.created } ?? .distantPast }
    let top = recordings.values.max() ?? 0
    return Array(recordings.filter { $0.value >= top * 0.35 }.sorted { $0.value == $1.value ? (age($0.key), $0.key) > (age($1.key), $1.key) : $0.value > $1.value }.prefix(limit).map(\.key))
  }

  static func stem(_ word: String) -> String {
    for end in ["ing", "ed", "es", "s", "e"] where word.count > end.count + 2 && word.hasSuffix(end) { return String(word.dropLast(end.count)) }
    return word
  }

  /// Named voices in the library. "Speaker 2" is nobody's name.
  static func speakers(_ library: Shelf) -> [String] {
    var out = Set<String>()
    for e in library.rows where e.kind == .span {
      if let s = e.speaker, !library.isOwner(s), s.range(of: #"^(?:Speaker|Unknown)\b"#, options: .regularExpression) == nil { out.insert(s) }
    }
    return out.sorted()
  }

  private static func titled(_ word: String, _ library: Shelf) -> Bool {
    let s = stem(word)
    return library.recordings.contains { Finds.words($0.text.lowercased()).map(stem).contains(s) }
      || library.memories.contains { Finds.words($0.text.lowercased()).map(stem).contains(s) }
      || library.rows.contains { $0.kind == .note && Finds.words($0.text.lowercased()).map(stem).contains(s) }
  }

  // MARK: What a recording is about

  /// Lines that carry the most of a recording's own vocabulary: words it repeats and that aren't
  /// everyday filler. Spread across the recording, so a lecture isn't summed up by its opening.
  static func salient(_ lines: [Recall.Line], count: Int) -> [Int] {
    guard !lines.isEmpty, count > 0 else { return [] }
    let words = lines.map { Set(Finds.content($0.text.lowercased()).map(stem)) }
    var often = [String: Int]()
    for w in words { for x in w { often[x, default: 0] += 1 } }
    let score = words.enumerated().map { i, w in
      w.reduce(0.0) { $0 + (often[$1]! > 1 ? log(Double(often[$1]!) + 1) : 0) } / (4 + Double(lines[i].text.split(separator: " ").count)).squareRoot()
    }
    let parts = min(count, lines.count)
    return (0..<parts).compactMap { p in
      (p * lines.count / parts..<(p + 1) * lines.count / parts).max { score[$0] < score[$1] }
    }
  }
}
