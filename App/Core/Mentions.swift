import Foundation
import NaturalLanguage

/// Words to recognise an untitled recording by: said several times in it and rarely elsewhere in the
/// library. They are what was heard, not a claim about what the conversation was about.
nonisolated enum Mentions {
  /// - Parameter texts: the whole transcript of each recording, by id.
  /// - Returns: up to three words for each recording in `wanted`, most telling first. None when
  ///   nothing stands out, which is common for a short or muddled recording.
  static func find(_ texts: [String: String], wanted: Set<String>) -> [String: [String]] {
    let counts = texts.mapValues(count)
    var spread = [String: Int]()
    for c in counts.values { for w in c.keys { spread[w, default: 0] += 1 } }
    let total = Double(max(texts.count, 1))
    var out = [String: [String]]()
    for id in wanted {
      guard let c = counts[id], let text = texts[id] else { continue }
      let limit = max(2, total / 6)
      var scored = [(word: String, score: Double)]()
      for (word, n) in c where n >= 3 {
        let share = Double(spread[word] ?? 1)
        if share <= limit { scored.append((word, Double(n).squareRoot() * log(1 + total / share))) }
      }
      scored.sort { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }
      let ranked = scored.prefix(14).map(\.word)
      let named = nouns(Set(ranked), in: text)
      var picked = [String]()
      for w in ranked {
        guard let shown = named[w], !picked.contains(where: { stem($0) == stem(w) }) else { continue }
        picked.append(shown)
        if picked.count == 3 { break }
      }
      if picked.count >= 2 { out[id] = picked }
    }
    return out
  }

  private static func stem(_ w: String) -> String { String(w.lowercased().prefix(5)) }

  private static func count(_ text: String) -> [String: Int] {
    var c = [String: Int]()
    for w in text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }) where w.count >= 4 && !w.contains("'") && !w.contains("’") {
      c[String(w), default: 0] += 1
    }
    return c.filter { !Vault.stopwords.contains($0.key) && !Clarity.function.contains($0.key) && !Recall.filler.contains($0.key) }
  }

  /// The ones used mostly as things or names, written the way the transcript writes them.
  private static func nouns(_ words: Set<String>, in text: String) -> [String: String] {
    guard !words.isEmpty else { return [:] }
    let tagger = NLTagger(tagSchemes: [.nameTypeOrLexicalClass])
    tagger.string = text
    var noun = [String: Int](), other = [String: Int](), upper = [String: Int](), seen = [String: Int]()
    for w in words {
      var from = text.startIndex
      while (seen[w] ?? 0) < 8, let r = text.range(of: w, options: .caseInsensitive, range: from..<text.endIndex) {
        from = r.upperBound
        guard r.lowerBound == text.startIndex || !text[text.index(before: r.lowerBound)].isLetter,
              r.upperBound == text.endIndex || !text[r.upperBound].isLetter else { continue }
        seen[w, default: 0] += 1
        if text[r].first?.isUppercase == true { upper[w, default: 0] += 1 }
        let tag = tagger.tag(at: r.lowerBound, unit: .word, scheme: .nameTypeOrLexicalClass).0
        if [.noun, .personalName, .placeName, .organizationName].contains(tag) { noun[w, default: 0] += 1 } else { other[w, default: 0] += 1 }
      }
    }
    var out = [String: String]()
    for w in words where (noun[w] ?? 0) > (other[w] ?? 0) * 2 {
      out[w] = (upper[w] ?? 0) * 2 > (seen[w] ?? 1) ? w.capitalized : w
    }
    return out
  }
}
