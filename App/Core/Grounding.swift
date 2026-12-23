import Foundation

/// Checks a model's reply against what it was given. A number, name or day that appears neither in
/// the evidence nor in the question was invented or garbled, so the sentence holding it is dropped.
nonisolated enum Grounding {
  /// The reply without unsupported sentences, or nil when nothing worth keeping is left.
  static func check(_ reply: String, question: String, context: [Context], now: Date = .now) -> String? {
    let source = (context.map { $0.label + " " + $0.detail + " " + $0.text } + [question, now.formatted(.dateTime.weekday(.wide).month(.wide).day().year())]).joined(separator: "\n")
    let known = Set(Finds.words(source.lowercased()).map(Search.stem))
    let figures = numbers(in: source)
    var kept = [String]()
    var dropped = false
    for line in reply.components(separatedBy: "\n") {
      let sentences = split(line)
      let good = sentences.filter { supported($0, known: known, figures: figures) }
      if good.count < sentences.count { dropped = true }
      let text = good.joined().trimmingCharacters(in: .whitespaces)
      if !text.isEmpty || line.trimmingCharacters(in: .whitespaces).isEmpty { kept.append(text) }
    }
    guard dropped else { return reply }
    let text = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return Finds.words(text.lowercased()).count >= 3 ? text : nil
  }

  /// Small models say "you said" about anything they read. When none of the moments a sentence cites
  /// has the owner speaking, those words belong to someone else.
  static func credited(_ reply: String, sources: [Citation], context: [Context], owner: String = "") -> String {
    let claim = #"\b([Yy])ou( also| then)? (?:told me|(said|mentioned|explained|noted|described|asked|added|suggested))(?= |,|:)"#
    let labels = ["You"] + (owner.isEmpty ? [] : [owner])
    func owners(_ sentence: String) -> Bool {
      let cited = digits(sentence.matches(of: #/\[([\d, ]+)\]/#).map { String($0.1) }.joined(separator: " "))
        .compactMap { n in sources.indices.contains(n - 1) ? context.first { $0.id == sources[n - 1].id } : nil }
      return (cited.isEmpty ? context : cited).contains { c in
        c.kind != "span" || c.detail.contains("by you") || labels.contains { l in c.text.hasPrefix(l + ": ") || c.text.contains("\n" + l + ": ") || c.text.contains(" " + l + ": ") || c.text.contains("] " + l + ": ") }
      }
    }
    return reply.components(separatedBy: "\n").map { line in
      split(line).map { sentence in
        guard sentence.range(of: claim, options: .regularExpression) != nil, !owners(sentence) else { return sentence }
        var out = sentence.replacingOccurrences(of: #"\bYou( also| then)? told me\b"#, with: "Someone$1 said", options: .regularExpression)
        out = out.replacingOccurrences(of: #"\byou( also| then)? told me\b"#, with: "someone$1 said", options: .regularExpression)
        out = out.replacingOccurrences(of: #"\bYou( also| then)? (said|mentioned|explained|noted|described|asked|added|suggested)\b"#, with: "Someone$1 $2", options: .regularExpression)
        return out.replacingOccurrences(of: #"\byou( also| then)? (said|mentioned|explained|noted|described|asked|added|suggested)\b"#, with: "someone$1 $2", options: .regularExpression)
      }.joined()
    }.joined(separator: "\n")
  }

  private static func supported(_ sentence: String, known: Set<String>, figures: Set<Int>) -> Bool {
    let plain = sentence.replacingOccurrences(of: #"\[\d+\]"#, with: "", options: .regularExpression)
    guard digits(plain).allSatisfy(figures.contains) else { return false }
    // Names and days are capitalized inside a sentence. The first word always is, so it can't tell.
    let words = plain.split(whereSeparator: { $0 == " " || $0 == "—" || $0 == "/" })
    for (i, raw) in words.enumerated() where i > 0 {
      let word = raw.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
      guard let first = word.first, first.isUppercase, word.count > 2, word != word.uppercased() else { continue }
      let before = words[i - 1]
      if before.hasSuffix(":") || before.hasSuffix("•") || before == "-" || before.hasSuffix("“") { continue }
      let parts = Finds.words(word.lowercased().replacingOccurrences(of: "’s", with: "").replacingOccurrences(of: "'s", with: ""))
      guard parts.contains(where: { known.contains(Search.stem($0)) }) || ordinary.contains(word.lowercased()) else { return false }
    }
    return true
  }

  private static let ordinary: Set<String> = ["you", "your", "the", "and", "but", "they", "speaker", "background", "afterthought", "i’m", "i'm"]

  private static func split(_ line: String) -> [String] {
    var out = [String]()
    var current = ""
    let all = Array(line)
    for (i, c) in all.enumerated() {
      current.append(c)
      guard ".!?".contains(c) else { continue }
      // A decimal point or a citation right after the period belongs to this sentence.
      let rest = all[(i + 1)...]
      if rest.first?.isNumber == true { continue }
      if String(rest.prefix(4)).range(of: #"^\s?\[\d"#, options: .regularExpression) != nil { continue }
      out.append(current)
      current = ""
    }
    // Citations trailing a sentence stay with it.
    if !current.isEmpty { out.append(current) }
    return out
  }

  static func digits(_ text: String) -> [Int] {
    text.replacingOccurrences(of: #"(?<=\d),(?=\d{3}\b)"#, with: "", options: .regularExpression)
      .split(whereSeparator: { !$0.isASCII || !$0.isNumber }).compactMap { Int($0) }
  }

  private static let units = ["zero": 0, "oh": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10, "twelfth": 12,
    "fifteenth": 15, "twentieth": 20, "thirtieth": 30, "half": 30, "quarter": 15, "noon": 12, "midnight": 12, "couple": 2, "both": 2, "twice": 2, "dozen": 12]

  /// Every number the text could mean: as digits, as words, and as words read together, so
  /// "four twenty" supports 420 and "seven thirty" supports 7:30.
  static func numbers(in text: String) -> Set<Int> {
    var out = Set(digits(text))
    var run = [Int]()
    func flush() {
      for i in run.indices {
        var joined = "", sum = 0
        for j in i..<min(run.count, i + 6) {
          let n = run[j]
          joined += String(n)
          sum = n == 100 || n == 1_000 ? max(sum, 1) * n : sum + n
          out.insert(n)
          out.insert(sum)
          if let whole = Int(joined), joined.count < 10 { out.insert(whole) }
        }
      }
      run = []
    }
    for word in text.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init) {
      if let n = units[word] { run.append(n) }
      else if word == "hundred" { run.append(100) } else if word == "thousand" || word == "grand" { run.append(1_000) }
      else if let n = Int(word), n < 1_000_000 { run.append(n) }
      else if word == "and" || word == "a", !run.isEmpty { continue }
      else { flush() }
    }
    flush()
    return out
  }
}

nonisolated extension PlainAnswer {
  /// Settles what to show for a model's reply: the supported part of it with its sources, or the
  /// closest moments when the model failed or nothing it said holds up.
  static func settle(_ reply: String?, question: String, found: Evidence.Found, citations: [Citation]? = nil, owner: String = "") -> (text: String, citations: [Citation]) {
    let sources = citations ?? found.contexts.map(\.citation)
    if let reply, let checked = Grounding.check(reply.trimmingCharacters(in: .whitespacesAndNewlines), question: question, context: found.contexts).map({ Grounding.credited($0, sources: sources, context: found.contexts, owner: owner) }) {
      let (text, cited) = Guards.keepCited(checked, sources)
      // A claim about the owner's life with no source is a guess. Admitting it wasn't found is fine.
      if !cited.isEmpty || found.contexts.isEmpty || admitsAbsence(text) { return (text, cited) }
    }
    let plain = make(question, found: found)
    return (plain.text, plain.used.map(\.citation))
  }

  static func admitsAbsence(_ text: String) -> Bool {
    text.range(of: #"(?i)\b(?:could ?n[o’']t|can[’']?(?:no)?t|did ?n[o’']t) find\b"#, options: .regularExpression) != nil
  }
}

nonisolated extension Context {
  var citation: Citation {
    var c = Citation(id: id, label: label, detail: shown ?? detail.replacingOccurrences(of: "Background · ", with: ""), kind: kind)
    if kind == "span" { c.quote = String((focus ?? text).prefix(400)) }
    return c
  }
}
