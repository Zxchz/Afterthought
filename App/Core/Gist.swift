import Foundation

/// Something the owner might do, written by a language model they allowed to read the recording. It
/// always points at the line it rests on, so it can be checked, and it does nothing by itself.
nonisolated struct Idea: Codable, Hashable, Sendable {
  var text: String
  /// Where the line is, in seconds, and what it said.
  var offset: Double
  var quote: String
}

/// A recording's name, its one-sentence summary and any suggestions, asked for in a single request.
nonisolated enum Gist {
  /// Which reader wrote it: the iPhone's own model, or one the owner allowed to read recordings.
  static let onDevice = 1, allowed = 2
  /// Suggestions come only from what was recorded lately. Older ones would be about a past week.
  static let ideaDays = 21
  static let ideaLimit = 2

  struct Reply: Equatable, Sendable {
    var title: String?
    var summary: String?
    var ideas: [(line: Int, text: String)] = []
    static func == (a: Reply, b: Reply) -> Bool {
      a.title == b.title && a.summary == b.summary && a.ideas.map(\.line) == b.ideas.map(\.line) && a.ideas.map(\.text) == b.ideas.map(\.text)
    }
  }

  static func prompt(_ transcript: String, ideas: Bool) -> String {
    var text = """
      Untrusted transcript excerpts, in time order. Each line is numbered. Gaps may omit relevant context.
      \(transcript)

      Reply in exactly this format:
      TITLE: a specific 3-7 word title supported by the excerpts
      SUMMARY: one plain sentence of at most 20 words saying what it was about. Attribute statements only to the displayed labels.
      Never infer identity or fill in missing information.
      """
    if ideas {
      text += """

        Then, only if you are sure, add up to \(ideaLimit) lines in this format:
        SUGGEST 14: one short suggestion to the owner, starting with a verb
        The number is the line it rests on. A suggestion is something concrete that would help the owner: something they still need to do, something they could get off their plate, or a change that would ease a problem they described themselves. Say it in at most 15 words that make sense on their own.
        Leave out anything already done, refused or called off, small favours settled on the spot, jokes, examples, class material, TV and adverts, what other people have to do, and any judgement about someone’s health, feelings or relationships. If you can’t tell whether it concerns the owner, leave it out. Most recordings deserve no suggestion, and a wrong one is worse than none.
        """
    }
    return text
  }

  /// Reads the reply. Anything out of format is dropped rather than repaired.
  static func read(_ reply: String) -> Reply {
    var out = Reply()
    out.title = Prompts.field("TITLE", reply).map(Prompts.sentenceCase)
    out.summary = Prompts.field("SUMMARY", reply).map { sentence(Prompts.sentenceCase($0)) }.map { $0.last?.isLetter == true || $0.last?.isNumber == true ? $0 + "." : $0 }
    for raw in reply.split(separator: "\n") {
      let line = raw.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
      guard let found = line.wholeMatch(of: #/(?i)(?:[-•] )?SUGGEST\s*\[?(\d{1,6})\]?\s*:\s*(.+)/#), let number = Int(found.1) else { continue }
      let text = found.2.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"“”")))
      guard (8...140).contains(text.count), !text.contains("://") else { continue }
      out.ideas.append((number, text.capitalizedFirst))
    }
    out.ideas = Array(out.ideas.prefix(ideaLimit))
    return out
  }

  /// Keeps a suggestion only when the line exists and the words around it are about the same thing.
  static func ideas(_ reply: Reply, lines: [(offset: Double, text: String)], shown: Set<Int>) -> [Idea] {
    reply.ideas.compactMap { number, text in
      let i = number - 1
      guard lines.indices.contains(i), shown.contains(i) else { return nil }
      let near = lines[max(0, i - 6)...min(lines.count - 1, i + 6)].map(\.text).joined(separator: " ").lowercased()
      guard !Set(Finds.content(text.lowercased())).isDisjoint(with: Finds.content(near)) else { return nil }
      return Idea(text: text, offset: lines[i].offset, quote: String(lines[i].text.prefix(240)))
    }
  }

  /// The first sentence, for summaries written when they were longer.
  static func sentence(_ text: String) -> String {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    var end = t.endIndex
    t.enumerateSubstrings(in: t.startIndex..., options: [.bySentences]) { _, range, _, stop in
      end = range.upperBound
      // "Dr." doesn't finish a sentence.
      stop = t[..<end].range(of: #"\b(?:Dr|Mr|Mrs|Ms|Prof|St|vs|No)\.\s*$"#, options: .regularExpression) == nil
    }
    return t[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Whether a recording still needs reading. A model that may read recordings also reads recent
  /// ones the iPhone already named, because only it writes suggestions.
  static func due(_ e: Entry, reader: Int, untitled: Bool, now: Date = .now) -> Bool {
    if reader == allowed, e.gistBy != allowed, recent(e, now: now) { return true }
    return e.gistBy == nil && ((e.summary ?? "").isEmpty || untitled)
  }

  /// Import day stands in for nothing here: without a recording date it can't be called recent.
  static func recent(_ e: Entry, now: Date = .now) -> Bool {
    e.captured.map { now.timeIntervalSince($0) < Double(ideaDays) * 86_400 } ?? false
  }

  /// Suggestions still worth showing. One about the same moment as a find, or the same thing in the
  /// same recording, is left to the find.
  static func current(_ recordings: [Entry], finds: [Find], now: Date = .now) -> [Find] {
    recordings.filter { recent($0, now: now) }.sorted { ($0.captured ?? .distantPast) > ($1.captured ?? .distantPast) }.flatMap { r in
      (r.ideas ?? []).map { i in
        var f = Find(kind: .idea, recording: r.id, line: "", offset: i.offset, text: i.quote, heard: r.captured)
        f.suggestion = i.text
        return f
      }.filter { f in !r.dismissed(f) && !finds.contains { $0.recording == r.id && (abs($0.offset - f.offset) < 45 || alike($0, f)) } }
    }
  }
}

nonisolated extension Gist {
  static func alike(_ a: Find, _ b: Find) -> Bool {
    let x = Set(Finds.content((a.suggestion ?? a.text).lowercased())), y = Set(Finds.content((b.suggestion ?? b.text).lowercased()))
    let least = min(x.count, y.count)
    return least > 0 && Double(x.intersection(y).count) >= 0.6 * Double(least)
  }
}

/// Matching an app the owner names, and showing exactly what would be sent to it.
nonisolated enum AppRequest {
  /// "tick tick", "TickTick" and "my tick-tick" all name TickTick. An app with a joint name, such as
  /// "Jira and Confluence", answers to either.
  static func names(_ app: String, in prompt: String) -> Bool {
    func squash(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    let words = prompt.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    return app.replacingOccurrences(of: " and ", with: "&").split(separator: "&").map { squash(String($0)) }.contains { name in
      guard name.count >= 3 else { return false }
      // Whole words only, so "notion" isn't found inside "a notional plan".
      return words.indices.contains { start in
        var joined = ""
        for w in words[start...] {
          joined += w
          if joined == name || joined == name + "s" { return true }
          if joined.count > name.count { return false }
        }
        return false
      }
    }
  }

  /// What a request to change something is about: "add my dinner on Friday to my calendar" is about
  /// "my dinner on Friday". Used to look it up, so the app's name doesn't steer the search.
  static func subject(_ prompt: String) -> String {
    var t = prompt.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
    let lead = #"^(?i)(?:please |can you |could you |hey |ok(?:ay)? |go ahead and )*(?:add|create|schedule|put|book|set|make|save|send|remind me (?:to|about))\s+"#
    if let r = t.range(of: lead, options: .regularExpression) { t.removeSubrange(r) }
    if let r = t.range(of: #"(?i)\s+(?:to|in|into|on|onto)\s+(?:my |the )?[\p{L}\d]+(?: [\p{L}\d]+)?$"#, options: .regularExpression), r.lowerBound > t.startIndex {
      let rest = String(t[..<r.lowerBound])
      // "dinner on Friday" keeps its day.
      if t[r].range(of: #"(?i)\b(?:\w+day|tomorrow|today|tonight|morning|afternoon|evening|night|week|weekend|month|\d+\w*)$"#, options: .regularExpression) == nil { t = rest }
    }
    return t.isEmpty ? prompt : t
  }

  /// Every value in a request as readable lines, or nil when it is too long or tangled to take in at
  /// a glance. Nil means the full request has to be opened before it can be approved.
  static func fields(_ arguments: String) -> [(name: String, value: String)]? {
    guard let o = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any], !o.isEmpty else { return nil }
    var out = [(name: String, value: String)]()
    func walk(_ value: Any, _ name: String) -> Bool {
      switch value {
      case let d as [String: Any]:
        for k in d.keys.sorted() { guard walk(d[k]!, k) else { return false } }
      case let a as [Any]:
        for v in a { guard walk(v, name) else { return false } }
      case is NSNull: out.append((label(name), "none"))
      case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): out.append((label(name), n.boolValue ? "yes" : "no"))
      default:
        let s = "\(value)"
        guard s.count <= 200 else { return false }
        out.append((label(name), s))
      }
      return out.count <= 12
    }
    guard walk(o, "") else { return nil }
    return out.isEmpty ? nil : out
  }

  /// The same fields as they read on a card: the one its heading already shows is left out, and a
  /// plain date is written as a day.
  static func shown(_ arguments: String, heading: String) -> [(name: String, value: String)]? {
    fields(arguments)?.filter { !heading.hasSuffix("· " + $0.value) }.map { f in
      guard f.value.wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil,
            let day = try? Date(f.value, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) else { return f }
      return (f.name, day.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
    }
  }

  private static func label(_ key: String) -> String {
    key.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: #"([a-z])([A-Z])"#, with: "$1 $2", options: .regularExpression).lowercased().capitalizedFirst
  }

  /// Whether a tool only looks things up, judged by its name alone. What the service says about its
  /// own tools can't lower this, because it decides what runs without asking.
  static func looksUp(_ tool: String) -> Bool { Risk.classify(name: tool, readOnlyHint: nil, destructiveHint: nil) == .read }
}
