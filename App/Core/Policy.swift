import Foundation

/// A request parsed from deliberate input or a transcript. Parsing never grants authority.
nonisolated struct Intent: Equatable, Sendable {
  var title: String
  var target: Rule.Target
  var quote: String
}

nonisolated enum Parse {
  /// "Memo, add buy milk to reminders" or "Hey Memo, remind me to call Sam".
  /// Returns nil for anything negated, quoted, conditional, multi-part or dated.
  static func intent(_ input: String, phrase: String) -> Intent? {
    let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.contains("?"), !raw.contains("\n"), !raw.contains("\r"),
      !raw.contains(where: { "\"“”‘’".contains($0) }), !raw.hasPrefix("'"), !raw.hasSuffix("'") else { return nil }
    let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
    let lower = cleaned.lowercased().replacingOccurrences(of: ",", with: "")
    let alias = phrase.lowercased().replacingOccurrences(of: ",", with: "").trimmingCharacters(
      in: .whitespaces)
    guard alias.count >= 3, lower.hasPrefix(alias + " "), cleaned.count <= 140,
      !cleaned.contains("\""), !cleaned.contains("“")
    else { return nil }
    let rest = String(lower.dropFirst(alias.count + 1))
    var title = ""
    var target = Rule.Target.reminders
    if rest.hasPrefix("remind me to ") {
      title = String(rest.dropFirst("remind me to ".count))
    } else if rest.hasPrefix("add ") {
      let body = rest.dropFirst(4)
      var matched = false
      for t in Rule.Target.allCases {
        for suffix in [" to " + t.word, " to my " + t.word, " to tick tick", " to my to-do list"]
        where body.hasSuffix(suffix) {
          if suffix.contains("tick tick") && t != .ticktick { continue }
          if suffix.contains("to-do") && t != .reminders { continue }
          title = String(body.dropLast(suffix.count))
          target = t
          matched = true
          break
        }
        if matched { break }
      }
      guard matched else { return nil }
    } else {
      return nil
    }
    // Keep the owner's capitalisation ("call Sam", not "call sam").
    let plain = cleaned.replacingOccurrences(of: ",", with: "")
    if let r = plain.range(of: title, options: [.caseInsensitive, .backwards]) { title = String(plain[r]) }
    let words = Set(title.lowercased().split(separator: " ").map(String.init))
    guard title.count >= 3, title.count <= 90,
      title.allSatisfy({ $0.isLetter || $0 == " " || $0 == "'" }),
      words.isDisjoint(with: DirectRule.blocked)
    else { return nil }
    return Intent(
      title: title.prefix(1).uppercased() + title.dropFirst(), target: target, quote: cleaned)
  }
}

/// The context known about one candidate at evaluation time.
nonisolated struct Candidate: Sendable {
  var intent: Intent
  var source: RuleSource
  var spokenAt: Date?
  var ownerVoice: Bool
  var otherSpeakers: Bool
  var transcriptComplete: Bool
}

nonisolated enum Decision: Equatable, Sendable {
  case automatic
  case preview(String)
  case review(String)
}

nonisolated enum RulePolicy {
  /// Deterministic gate for hands-free execution. Anything uncertain becomes a review.
  static func evaluate(
    _ c: Candidate, rule: Rule, todayRuns: Int, now: Date = Date(), destinationReady: Bool
  ) -> Decision {
    guard rule.enabled else { return .review("Rule paused") }
    guard rule.target == c.intent.target else { return .review("Different destination") }
    guard rule.sources.contains(c.source) else { return .review("Not enabled for this source") }
    if c.source == .imported {
      // A Files export cannot prove which device recorded it or when.
      return rule.mode == .review ? .review("Imported recording") : .preview("Imported recording")
    }
    var reasons = [String]()
    if c.source == .recordedHere {
      if rule.ownerVoiceOnly && !c.ownerVoice { reasons.append("Your voice wasn’t confirmed") }
      if c.otherSpeakers { reasons.append("Another speaker overlapped") }
      if !c.transcriptComplete { reasons.append("Transcript incomplete") }
      if let t = c.spokenAt {
        let age = now.timeIntervalSince(t)
        if age < -60 {
          reasons.append("Recording time is in the future")
        } else if age > Double(max(0, rule.maxAgeMinutes)) * 60 {
          reasons.append("Older than \(rule.maxAgeMinutes) minutes")
        }
      } else {
        reasons.append("Unknown recording time")
      }
    }
    if todayRuns >= min(5, rule.dailyCap) { reasons.append("Daily limit reached") }
    if !destinationReady { reasons.append("\(rule.target.label) isn’t connected") }
    if let r = reasons.first { return rule.mode == .preview ? .preview(r) : .review(r) }
    // Recorder provenance, replay resistance and the handoff's shadow-mode release
    // gate are not implemented. Voice matching alone must never open this path.
    if c.source == .recordedHere && rule.mode == .automatic {
      return .preview("Recorded automation is not yet validated")
    }
    switch rule.mode {
    case .automatic: return .automatic
    case .preview: return .preview("Preview mode")
    case .review: return .review("Rule asks first")
    }
  }
}

nonisolated enum Extract {
  /// Cheap, model-free memory candidates from explicit first-person statements.
  /// `spoken` is true for recording transcripts. Speech is full of quotation, sarcasm, hypotheticals
  /// and other people's words, so it gets stricter filters and never the "remember that" command
  /// unless the request phrase introduces it.
  static func memories(_ text: String, spoken: Bool = false, alias: String = "Memo") -> [(String, MemoryKind)] {
    let sentences = text.replacingOccurrences(of: "?", with: "?\n")
      .split(whereSeparator: { $0.isNewline || ".!".contains($0) }).map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    var found = [(String, MemoryKind)]()
    var rules: [(String, MemoryKind)] = [
      (#"(?i)^(i (?:prefer|love|like|hate|don't like|dislike|can't stand) .{3,120})$"#, .preference),
      (#"(?i)^(i(?:'ve| have)? decided (?:to )?.{3,140})$"#, .decision),
      (#"(?i)^(my (?:goal|plan) (?:is|for) .{3,140})$"#, .goal),
      (#"(?i)^(i(?:'m| am) (?:working on|building|training for) .{3,140})$"#, .project),
      (#"(?i)^(my (?:wife|husband|partner|girlfriend|boyfriend|brother|sister|mom|mother|dad|father|son|daughter|friend|best friend|manager|boss|doctor|teacher|counselor|roommate)(?:'s name)? is .{2,80})$"#, .person),
      (#"(?i)^(i (?:live|work) (?:in|at|for) .{2,100})$"#, .about),
      (#"(?i)^(i(?:'m| am) allergic to .{2,80})$"#, .about),
      (#"(?i)^(i (?:switched|moved) (?:from|to) .{3,120})$"#, .about),
    ]
    let command = spoken
      ? #"(?i)^\#(NSRegularExpression.escapedPattern(for: alias)),? (?:please )?remember (?:that )?(.{4,160})$"#
      : #"(?i)^(?:please )?remember (?:that )?(.{4,160})$"#
    rules.insert((command, .fact), at: 0)
    for raw in sentences {
      let s = raw.replacingOccurrences(of: "’", with: "'")
      guard !uncertain(s, spoken: spoken) else { continue }
      for (pattern, kind) in rules {
        guard let re = try? NSRegularExpression(pattern: pattern),
          let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
          let r = Range(m.range(at: 1), in: s)
        else { continue }
        let value = kind == .fact ? String(s[r]) : Extract.secondPerson(String(s[r]))
        found.append((value.prefix(1).uppercased() + value.dropFirst(), kind))
        break
      }
    }
    return found
  }

  /// Statements that are not the speaker sincerely stating a current fact about themselves.
  static func uncertain(_ s: String, spoken: Bool) -> Bool {
    let lower = s.lowercased()
    // Reported speech, quotations and other people's opinions.
    if lower.range(of: #"\b(said|says|told|tells|according to|quote|quoting|asked)\b"#, options: .regularExpression) != nil { return true }
    if s.contains("\"") || s.contains("“") { return true }
    // Hypotheticals, hedges and wishes.
    if lower.range(of: #"\b(if|maybe|might|would|could|wish|perhaps|probably|unless|suppose|imagine|pretend|what if)\b"#, options: .regularExpression) != nil { return true }
    // Jokes and sarcasm. Speech gives no tone, so obvious markers rule a line out entirely.
    if lower.range(of: #"\b(joking|kidding|jk|lol|haha|yeah right|as if|sarcastic|oh great|oh sure|just love|totally love|so much fun)\b"#, options: .regularExpression) != nil { return true }
    // Questions, negated decisions and things that are no longer true.
    if lower.hasSuffix("?") || lower.range(of: #"\b(used to|no longer|anymore|haven't decided|not sure|don't know yet)\b"#, options: .regularExpression) != nil { return true }
    if spoken && lower.range(of: #"\b(?:but|and|or|because|although|unless|i|you|we|they|he|she)\s*[.!?,;:…-]*$"#,
                             options: .regularExpression) != nil { return true }
    // In speech, very short fragments are usually cut off mid-thought.
    if spoken && s.split(separator: " ").count < 4 { return true }
    return false
  }

  /// "I'm allergic to peanuts" said by Alex → "Alex is allergic to peanuts". Used only when the
  /// owner has named that speaker; the result is always a suggestion.
  static func thirdPerson(_ s: String, name: String) -> String {
    var words = s.replacingOccurrences(of: "’", with: "'").split(separator: " ").map(String.init)
    guard !words.isEmpty else { return s }
    let verbs = ["prefer": "prefers", "love": "loves", "like": "likes", "hate": "hates", "dislike": "dislikes",
                 "live": "lives", "work": "works", "switched": "switched", "moved": "moved"]
    var i = 0
    var out = [String]()
    while i < words.count {
      let w = words[i].lowercased()
      let next = i + 1 < words.count ? words[i + 1].lowercased() : ""
      switch w {
      case "i" where next == "am": out.append(contentsOf: [name, "is"]); i += 2; continue
      case "i" where next == "have" || next == "'ve": out.append(contentsOf: [name, "has"]); i += 2; continue
      case "i" where next == "don't": out.append(contentsOf: [name, "doesn't"]); i += 2; continue
      case "i" where next == "can't": out.append(contentsOf: [name, "can't"]); i += 2; continue
      case "i" where verbs[next] != nil: out.append(contentsOf: [name, verbs[next]!]); i += 2; continue
      case "i'm": out.append(contentsOf: [name, "is"])
      case "i've": out.append(contentsOf: [name, "has"])
      case "i": out.append(name)
      case "my": out.append(i == 0 ? name + "'s" : "their")
      case "me": out.append("them")
      default: out.append(words[i])
      }
      i += 1
    }
    words = out
    return words.joined(separator: " ")
  }
  /// "I prefer tea" → "You prefer tea", "my sister is Ana" → "Your sister is Ana".
  static func secondPerson(_ s: String) -> String {
    var words = s.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    let map = [
      "i": "you", "i'm": "you're", "i've": "you've", "i'd": "you'd", "am": "are", "my": "your",
      "me": "you", "myself": "yourself",
    ]
    let original = words.map { $0.lowercased() }
    for i in words.indices {
      let w = original[i]
      if let r = map[w], w != "am" || (i > 0 && original[i - 1] == "i") { words[i] = r }
    }
    let t = words.joined(separator: " ")
    return t.prefix(1).uppercased() + t.dropFirst()
  }
}

nonisolated enum Fuse {
  /// Reciprocal rank fusion, Σ 1/(60 + rank).
  static func rrf(_ lists: [[String]], k: Double = 60) -> [String] {
    var score = [String: Double]()
    for list in lists {
      for (i, id) in list.enumerated() { score[id, default: 0] += 1 / (k + Double(i + 1)) }
    }
    return score.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
  }
  static func cosine(_ a: [Float], _ b: [Float]) -> Float {
    guard a.count == b.count, !a.isEmpty else { return 0 }
    var dot: Float = 0
    var na: Float = 0
    var nb: Float = 0
    for i in a.indices {
      dot += a[i] * b[i]
      na += a[i] * a[i]
      nb += b[i] * b[i]
    }
    return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : 0
  }
}
