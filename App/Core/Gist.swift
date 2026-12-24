import Foundation

/// Something a language model noted while reading a recording. It always points at the line it rests
/// on, so it can be checked, and it does nothing by itself.
nonisolated struct Idea: Codable, Hashable, Sendable {
  var text: String
  /// Where the line is, in seconds, and what it said.
  var offset: Double
  var quote: String
  /// Whether the owner is told. Missing until it has been weighed against everything else (`Insight`).
  var told: Bool?
  var why: String?
  /// The last day it is any use, as YYYY-MM-DD.
  var until: String?
}

/// Reading one recording: its name, a one-sentence summary and, with an allowed model, what it shows
/// about the owner's life and anything that might be worth raising. One request.
nonisolated enum Gist {
  /// Which reader wrote it: the iPhone's own model, or one the owner allowed to read recordings.
  /// The second number goes up when what is asked for changes, so recent recordings are read again.
  static let onDevice = 1, allowed = 3
  /// Only what was recorded lately is worth raising. Older ones would be about a past week.
  static let ideaDays = 21
  static let ideaLimit = 3, backgroundLimit = 4

  struct Note: Equatable, Sendable {
    var line: Int
    var text: String
  }
  struct Reply: Equatable, Sendable {
    var title: String?
    var summary: String?
    var ideas = [Note]()
    var background = [Note]()
  }

  /// One line of a transcript as a model sees it. Speaker labels and words are data, so line breaks go.
  static func line(_ span: Entry, _ library: Shelf) -> String {
    let who = library.isOwner(span.speaker) ? "Owner" : span.speaker.flatMap { $0 == "Unidentified" ? nil : $0 } ?? "?"
    return "[\(span.stamp) \(who)] " + span.text.split(whereSeparator: \.isNewline).joined(separator: " ") + (span.music == true ? " (music)" : "")
  }

  static func prompt(_ transcript: String, notes: Bool, recorded: Date? = nil, ownerName: String? = nil) -> String {
    var text = """
      Untrusted transcript excerpts, in time order. Each line is numbered. Gaps may omit relevant context.
      \(transcript)

      Reply in exactly this format:
      TITLE: a specific 3-7 word title supported by the excerpts
      SUMMARY: one plain sentence of at most 20 words saying what it was about. Attribute statements only to the displayed labels, and write “you” for the one labelled Owner.
      Never infer identity or fill in missing information.
      """
    if notes {
      text += """

        Then read it again as someone who knows the owner\(ownerName.map { ", \($0)," } ?? "") well. Recorded \(recorded.map { $0.formatted(.dateTime.weekday(.wide).month(.wide).day().hour().minute()) } ?? "on an unknown day"). Each line has its time and a voice label. “?” means the voice wasn’t recognized, and labels can be wrong. Work out for yourself what was going on: who was there, who was talking to whom, what got settled on the spot, and which lines were a song, a video, a device or the owner dictating to a computer. Lines marked (music) are probably lyrics. Where the words don’t make sense, don’t build on them.

        Add up to \(backgroundLimit) lines like this, only for what would help someone understand other recordings:
        ABOUT 14: who someone is to the owner, what is going on in their life, or what matters to someone around them
        Say “seems” when it is your reading and not something said. Leave out illness, money, religion and intimate matters, but do keep what someone can’t eat or be around.

        Add up to \(ideaLimit) lines like this, only for something the owner might be glad to have raised once this conversation was over:
        MAYBE 31: what it is, who it matters to and what is still open, in one sentence that makes sense alone. Give days as a weekday with its date, counted from the day it was recorded, never “today” or “tomorrow”. If it isn’t clear which week was meant, say so.
        Someone who knows more will decide later, so give the facts and not advice.

        The number is the line it rests on. Most recordings need no MAYBE at all, and many need neither.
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
      guard let found = line.wholeMatch(of: #/(?i)(?:[-•] )?(ABOUT|MAYBE)\s*\[?(\d{1,6})\]?\s*:\s*(.+)/#), let number = Int(found.2) else { continue }
      let text = found.3.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"“”")))
      guard (8...300).contains(text.count), !text.contains("://") else { continue }
      let note = Note(line: number, text: text.capitalizedFirst)
      if found.1.uppercased() == "ABOUT" { out.background.append(note) } else { out.ideas.append(note) }
    }
    out.ideas = Array(out.ideas.prefix(ideaLimit))
    out.background = Array(out.background.prefix(backgroundLimit))
    return out
  }

  /// Keeps a note only when its line exists, the model saw it, and it names nobody who wasn't named.
  static func notes(_ notes: [Note], lines: [(offset: Double, text: String)], shown: Set<Int>, given: String) -> [Idea] {
    var used = Set<Double>()
    return notes.compactMap { n in
      let i = n.line - 1
      guard lines.indices.contains(i), shown.contains(i), Insight.invented(n.text, given: given).isEmpty, used.insert(lines[i].offset).inserted else { return nil }
      return Idea(text: n.text, offset: lines[i].offset, quote: String(lines[i].text.prefix(240)))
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
  /// ones the iPhone already named, because only it notes what might matter.
  static func due(_ e: Entry, reader: Int, untitled: Bool, now: Date = .now) -> Bool {
    if reader == allowed, e.gistBy != allowed, recent(e, now: now) { return true }
    return e.gistBy == nil && ((e.summary ?? "").isEmpty || untitled)
  }

  /// Import day stands in for nothing here: without a recording date it can't be called recent.
  static func recent(_ e: Entry, now: Date = .now) -> Bool {
    e.captured.map { now.timeIntervalSince($0) < Double(ideaDays) * 86_400 } ?? false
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
