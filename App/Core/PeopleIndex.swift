import Foundation
import NaturalLanguage

nonisolated struct PersonQuestion: Identifiable, Sendable, Hashable {
  var name: String
  var role: String?
  var evidence: [Entry]
  var id: String { InboxFile.fingerprint(PeopleIndex.key(name)) }
}

nonisolated enum PeopleIndex {
  static func key(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
  }

  static func mentions(_ name: String, in text: String) -> Bool {
    (" " + key(text) + " ").contains(" " + key(name) + " ")
  }

  /// Words a recognizer capitalizes at the start of a sentence that are never names.
  static let notNames: Set<String> = [
    "sorry", "what", "okay", "ok", "oh", "yeah", "yes", "no", "nope", "hey", "hi", "hello", "thanks", "thank",
    "please", "wait", "well", "so", "um", "uh", "wow", "god", "gosh", "lord", "dude", "bro", "man", "guys", "sure",
    "right", "cool", "nice", "great", "awesome", "really", "actually", "anyway", "alright", "bye", "morning",
    "night", "whatever", "why", "how", "when", "where", "who", "which", "maybe", "honestly", "literally",
    "seriously", "sweet", "damn", "omg", "lol", "today", "tomorrow", "yesterday", "tonight", "and", "but",
    "then", "also", "listen", "look", "see", "true", "exactly", "totally", "definitely", "perfect", "fine",
    "hmm", "huh", "ugh", "yay", "congrats", "congratulations", "cheers", "welcome", "excuse", "pardon",
  ]
  /// Assistants, devices and services people talk to or about. Never asked about as people.
  static let products: Set<String> = [
    "claude", "chatgpt", "chat gpt", "gpt", "openai", "anthropic", "alexa", "siri", "gemini", "bard", "copilot",
    "cortana", "bixby", "google", "hey google", "ok google", "memo", "afterthought", "plaud", "notepin", "tiktok",
    "instagram", "youtube", "netflix", "spotify", "snapchat", "facebook", "iphone", "ipad", "apple", "amazon",
    "uber", "lyft", "venmo", "zoom", "slack", "discord", "reddit", "twitter", "chrome", "safari", "canvas",
    "perplexity", "grok", "llama", "deepseek", "mistral", "midjourney", "tick tick", "ticktick",
  ]

  /// Whether a tagged name is plausibly a person: not filler, not a product, not the owner or wake word.
  /// Capitalised words after the first that could be names, such as "Marcus" in
  /// "What did Marcus tell me?". Weekdays, months and filler are skipped.
  static func namesIn(_ question: String) -> [String] {
    let calendarWords: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
      "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december", "i", "i'm", "i've", "i'll"]
    let words = question.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).map(String.init)
    var out = [String]()
    for w in words.dropFirst() {
      guard let first = w.first, first.isUppercase, w.count >= 2, !calendarWords.contains(w.lowercased()),
            plausibleName(w), !out.contains(w) else { continue }
      out.append(w)
    }
    return out
  }

  static func plausibleName(_ name: String, excluding: Set<String> = []) -> Bool {
    let k = key(name)
    let words = k.split(separator: " ").map(String.init)
    guard !words.isEmpty, !products.contains(k), !excluding.contains(where: { key($0) == k }) else { return false }
    if words.contains(where: { notNames.contains($0) || products.contains($0) }) { return false }
    return true
  }

  static func questions(_ spans: [Entry], excluding: Set<String> = []) -> [PersonQuestion] {
    guard let titled = try? NSRegularExpression(pattern: #"\b(?i:Mr|Mrs|Ms|Miss|Dr|Professor|Coach)\.?\s+[\p{Lu}][\p{L}’'-]{1,40}\b"#) else { return [] }
    var groups = [String: PersonQuestion]()
    let tagger = NLTagger(tagSchemes: [.nameType])
    for line in spans where line.kind == .span && line.source != nil && Clarity.isClear(line) {
      if Task.isCancelled { return [] }
      let text = line.text
      var names = Set<String>()
      for match in titled.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let range = Range(match.range, in: text) else { continue }
        names.insert(String(text[range]))
      }
      tagger.string = text
      tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                           options: [.joinNames, .omitWhitespace, .omitPunctuation]) { tag, range in
        let candidate = String(text[range])
        if tag == .personalName, candidate.count >= 3, candidate.count <= 60,
           !names.contains(where: { mentions(candidate, in: $0) || mentions($0, in: candidate) }) {
          names.insert(candidate)
        }
        return true
      }
      let normalized = key(text)
      for name in names.sorted() {
        let k = key(name)
        guard k.count >= 3, !Segmenter.isAnonymous(name), plausibleName(name, excluding: excluding),
              groups[k]?.evidence.last?.id != line.id else { continue }
        var q = groups[k] ?? PersonQuestion(name: name, evidence: [])
        if q.evidence.count < 8 { q.evidence.append(line) }
        let roles = ["government", "history", "math", "english", "science", "physics", "chemistry", "biology", "spanish", "computer science"]
        if let subject = roles.first(where: { subject in
          ["\(k) teaches \(subject)", "\(k) is my \(subject) teacher", "my \(subject) teacher \(k)", "\(k) s \(subject) class", "\(k) is our \(subject) teacher"].contains { normalized.contains($0) }
        }) {
          q.role = subject + " teacher"
          if q.evidence.first?.id != line.id {
            q.evidence.removeAll { $0.id == line.id }
            q.evidence.insert(line, at: 0)
          }
        }
        groups[k] = q
      }
    }
    return groups.values.filter { $0.evidence.count >= 2 }.sorted {
      if ($0.role != nil) != ($1.role != nil) { return $0.role != nil }
      if $0.evidence.count != $1.evidence.count { return $0.evidence.count > $1.evidence.count }
      return $0.name < $1.name
    }
  }

  static func terms(_ text: String) -> Set<String> {
    let ignore: Set<String> = ["who","what","when","where","is","s","a","an","the","my","our","does","did","do","me","i","we","you","about","of","for","to","that","with","was","are","in","at","on","find","show","tell","person","people","know","and","from","has","had","which","can","someone","talked","spoke","talk","discussed","have"]
    let aliases = ["teaches":"teacher","teaching":"teacher","teach":"teacher","instructor":"teacher","taught":"teacher","gov":"government","govt":"government","maths":"math","mathematics":"math","class":"teacher","classes":"teacher"]
    return Set(key(text).split(separator: " ").map(String.init).filter { !ignore.contains($0) }.map { aliases[$0] ?? $0 })
  }

  /// In-memory index. Token boundaries keep Ann separate from Joanne.
  static func documents(names: [String], facts: [Memory], topics: [Topic], rows: [Entry]) -> [String: [String]] {
    var docs = Dictionary(uniqueKeysWithValues: names.map { ($0, [String]()) })
    for fact in facts where fact.status == .confirmed {
      if let name = fact.subject { docs[name]?.append(fact.text) }
    }
    for topic in topics {
      for name in topic.people { docs[name]?.append(topic.title + " " + (topic.summary ?? "")) }
    }
    let patterns = Dictionary(grouping: names, by: { key($0).split(separator: " ").first.map(String.init) ?? "" })
    let keys = names.map { ($0, " " + key($0) + " ") }
    let phrases = Dictionary(uniqueKeysWithValues: keys)
    for row in rows where row.kind == .span {
      if Task.isCancelled { return [:] }
      var linked = Set<String>()
      if let speaker = row.speaker, docs[speaker] != nil { linked.insert(speaker) }
      let line = " " + key(row.text) + " "
      for word in Set(line.split(separator: " ")) {
        for name in patterns[String(word)] ?? [] where line.contains(phrases[name]!) { linked.insert(name) }
      }
      for name in linked { docs[name]?.append(row.text) }
    }
    return docs
  }

  static func rank(_ query: String, documents: [String: [String]], semantic: Bool = true) -> [String] {
    let wanted = terms(query)
    let model = semantic && wanted.count > 1 ? NLEmbedding.sentenceEmbedding(for: .english) : nil
    let vector = model?.vector(for: query)
    var scores = [String: Double]()
    for (name, documents) in documents {
      if Task.isCancelled { return [] }
      if key(name).contains(key(query)) { scores[name] = 4; continue }
      guard !wanted.isEmpty else { continue }
      for (index, doc) in ([name] + documents).enumerated() {
        if Task.isCancelled { return [] }
        let text = name + " " + doc
        let overlap = wanted.intersection(terms(text)).count
        let score = Double(overlap) / Double(wanted.count)
        if score >= 0.6 { scores[name] = max(scores[name] ?? 0, 1 + score) }
        if score == 1 { break }
        if index < 48, let vector, let other = model?.vector(for: String(text.prefix(400))) {
          let dot = zip(vector, other).reduce(0.0) { $0 + $1.0 * $1.1 }
          let scale = (vector.reduce(0) { $0 + $1 * $1 } * other.reduce(0) { $0 + $1 * $1 }).squareRoot()
          if scale > 0, dot / scale >= 0.55 { scores[name] = max(scores[name] ?? 0, dot / scale) }
        }
      }
    }
    return scores.keys.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0]! > scores[$1]! }
  }
}
