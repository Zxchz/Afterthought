import Foundation
import NaturalLanguage

/// Splits one long recording into conversations using signals that are cheap and explainable:
/// long silences, backed by a change in who is speaking and what about. No model is needed and
/// the result is deterministic, so a four-hour NotePin file organizes in milliseconds and the same
/// transcript always produces the same ranges. A model may later improve titles, never ranges.
nonisolated enum Segmenter {
  struct Line: Sendable {
    var start: Double
    var end: Double
    var text: String
    var speaker: String?
  }

  struct Range: Sendable, Equatable {
    var first: Int
    var last: Int
  }

  /// Nobody spoke for this long: whatever came next was a new conversation.
  static let hardGap = 600.0
  /// A shorter silence counts only when the people or the subject changed with it.
  static let softGap = 60.0
  /// Either side of a softer cut has to be a conversation in its own right.
  static let minimumDuration = 300.0
  /// How different the two sides must be, from 0 for the same people and words to 1.
  static let change = 0.75

  /// Lines from transcript spans. Ends come from the recognizer when it reported them,
  /// otherwise from speaking rate (about 2.6 words a second), capped by the next line.
  static func lines(_ spans: [Entry]) -> [Line] {
    let ordered = spans.sorted { $0.offset < $1.offset }
    return ordered.enumerated().map { i, s in
      let words = Double(s.text.split(separator: " ").count)
      var end = s.until ?? (s.offset + max(1, words / 2.6))
      if i + 1 < ordered.count { end = min(end, ordered[i + 1].offset) }
      return Line(start: s.offset, end: max(end, s.offset), text: s.text, speaker: s.speaker)
    }
  }

  /// When in doubt, it stays one conversation: an evening with people coming and going is one evening.
  static func split(_ lines: [Line]) -> [Range] {
    guard lines.count >= 4 else { return lines.isEmpty ? [] : [Range(first: 0, last: lines.count - 1)] }
    let gaps = lines.indices.map { $0 == 0 ? 0 : max(0, lines[$0].start - lines[$0 - 1].end) }
    var cuts = Set(lines.indices.filter { gaps[$0] >= hardGap })
    let quiet = lines.indices.filter { gaps[$0] >= softGap && !cuts.contains($0) }
    if !quiet.isEmpty {
      let bags = lines.map { bag($0.text) }, window = 40
      let scored = quiet.map { i -> (index: Int, score: Double) in
        let before = max(0, i - window)..<i, after = i..<min(lines.count, i + window)
        let words = 1 - cosine(merged(bags[before]), merged(bags[after]))
        let left = Set(lines[before].compactMap(\.speaker)), right = Set(lines[after].compactMap(\.speaker))
        let people = left.isEmpty || right.isEmpty ? 0.5 : 1 - Double(left.intersection(right).count) / Double(left.union(right).count)
        return (i, 0.5 * words + 0.5 * people)
      }
      // The clearest change first, so a weaker one can't take its place.
      for s in scored.sorted(by: { $0.score > $1.score }) where s.score >= change {
        let sorted = cuts.sorted()
        let from = sorted.last { $0 < s.index } ?? 0, to = (sorted.first { $0 > s.index } ?? lines.count) - 1
        guard lines[s.index - 1].end - lines[from].start >= minimumDuration, lines[to].end - lines[s.index].start >= minimumDuration else { continue }
        cuts.insert(s.index)
      }
    }
    let starts = [0] + cuts.sorted()
    return starts.indices.map { Range(first: starts[$0], last: ($0 + 1 < starts.count ? starts[$0 + 1] : lines.count) - 1) }
  }

  // MARK: Titles without a model

  /// A short, literal title from the most distinctive noun phrase in a range. Used when no model
  /// is available and as the safe fallback when a model's title isn't grounded in the transcript.
  static func keywordTitle(_ text: String, corpus: [String]) -> String? {
    let phrases = nounPhrases(text)
    guard !phrases.isEmpty else { return nil }
    var counts = [String: Int]()
    for p in phrases { counts[p.lowercased(), default: 0] += 1 }
    let others = corpus.map { $0.lowercased() }
    var scored = [(phrase: String, score: Double)]()
    for (phrase, n) in counts {
      let spread = Double(others.filter { $0.contains(phrase) }.count)
      let words = Double(phrase.split(separator: " ").count)
      let weight: Double = 1 + 0.4 * (words - 1)
      scored.append((phrase, Double(n) * weight / (1 + spread)))
    }
    scored.sort { $0.score == $1.score ? $0.phrase < $1.phrase : $0.score > $1.score }
    let picked: [String] = scored.prefix(2).map { $0.phrase }
    guard let first = picked.first else { return nil }
    let original = phrases.first { $0.lowercased() == first } ?? first
    var title = original.prefix(1).uppercased() + original.dropFirst()
    if picked.count > 1, let second = phrases.first(where: { $0.lowercased() == picked[1] }),
      !first.contains(picked[1]), !picked[1].contains(first), title.count + second.count < 40
    {
      title += " and " + (second.first?.isUppercase == true && second.split(separator: " ").count > 1 ? second : second.lowercased())
    }
    return title
  }

  static func nounPhrases(_ text: String) -> [String] {
    let tagger = NLTagger(tagSchemes: [.lexicalClass])
    tagger.string = text
    var out = [String]()
    var current = [(word: String, noun: Bool)]()
    func flush() {
      // A phrase ends on a noun and doesn't open with a quantifier ("only", "next").
      while let last = current.last, !last.noun { current.removeLast() }
      while let first = current.first, weak.contains(first.word.lowercased()) { current.removeFirst() }
      var words = [String]()
      for w in current.map(\.word) where words.last?.lowercased() != w.lowercased() { words.append(w) }
      if !words.isEmpty, words.joined().count > 3 { out.append(words.joined(separator: " ")) }
      current = []
    }
    tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, r in
      let word = String(text[r])
      let lower = word.lowercased()
      if (tag == .noun || tag == .adjective) && !Vault.stopwords.contains(lower) && !filler.contains(lower)
        && word.count > 1 && word.first?.isNumber == false
      {
        current.append((word, tag == .noun))
        if current.count > 3 { flush() }
      } else {
        flush()
      }
      return true
    }
    flush()
    return out
  }

  static let weak: Set<String> = [
    "only", "first", "next", "last", "other", "same", "new", "few", "many", "several", "whole",
    "own", "big", "little", "second", "third", "real", "main", "early", "late",
  ]

  /// Conversational words that are nouns or adjectives but say nothing about the topic.
  static let filler: Set<String> = [
    "thing", "things", "stuff", "yeah", "okay", "ok", "lot", "time", "way", "kind", "sort", "bit",
    "something", "anything", "everything", "nothing", "one", "guy", "guys", "people", "today",
    "tomorrow", "yesterday", "morning", "night", "right", "good", "great", "nice", "sure", "fine",
    "memo", "hey", "ha", "fair", "same", "quick", "note", "um", "uh", "like", "really", "much",
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "works", "idea",
    "mention", "lot", "ones", "everyone", "anyone", "somebody", "worth",
  ]

  // MARK: Vocabulary

  static func bag(_ text: String) -> [String: Double] {
    var out = [String: Double]()
    for w in text.lowercased().split(whereSeparator: { !$0.isLetter }) where w.count > 2 {
      let s = String(w)
      guard !Vault.stopwords.contains(s), !filler.contains(s) else { continue }
      out[stem(s), default: 0] += 1
    }
    return out
  }
  private static func stem(_ w: String) -> String {
    for suffix in ["ing", "ed", "es", "s"] where w.count > suffix.count + 3 && w.hasSuffix(suffix) {
      return String(w.dropLast(suffix.count))
    }
    return w
  }
  private static func merged(_ bags: ArraySlice<[String: Double]>) -> [String: Double] {
    bags.reduce(into: [:]) { acc, b in for (k, v) in b { acc[k, default: 0] += v } }
  }
  static func cosine(_ a: [String: Double], _ b: [String: Double]) -> Double {
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    var dot = 0.0
    for (k, v) in a { dot += v * (b[k] ?? 0) }
    let na = a.values.reduce(0) { $0 + $1 * $1 }.squareRoot()
    let nb = b.values.reduce(0) { $0 + $1 * $1 }.squareRoot()
    return dot / (na * nb)
  }

  /// A model's title is kept only if a meaningful share of its content words appear in the range.
  /// This rejects invented subjects while allowing ordinary rephrasing ("college" for "Common App").
  static func grounded(_ title: String, in text: String) -> Bool {
    let source = Set(bag(text).keys)
    let words = Array(bag(title).keys)
    guard !words.isEmpty, title.count <= 60 else { return false }
    let found = words.filter { source.contains($0) }.count
    return found >= 1 && Double(found) / Double(words.count) >= 0.33
  }

  /// Speaker labels the recognizer invented, such as "Speaker 2". They are never shown as people.
  static func isAnonymous(_ name: String?) -> Bool {
    guard let name else { return true }
    return name.range(of: #"^(Speaker|Unidentified)( \d+)?$"#, options: .regularExpression) != nil
  }

  /// Replaces a whole speaker label in Memo-written text ("Speaker 1" but not "Speaker 12").
  static func relabel(_ text: String, from old: String, to new: String) -> String {
    let pattern = "(?<![\\w])" + NSRegularExpression.escapedPattern(for: old) + "(?![\\w])"
    guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
    return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                       withTemplate: NSRegularExpression.escapedTemplate(for: new))
  }

}
