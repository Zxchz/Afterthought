import Foundation

/// How much a transcript line can be trusted as something actually said to or by the owner.
/// Faint speech from a video in the background, or audio the recognizer barely understood, comes
/// out as low-confidence or incoherent text. Such lines stay in the transcript, marked unclear,
/// but never become memories, people, dates, asks, promises, task suggestions or Memo's evidence.
nonisolated enum Clarity {
  /// Below this word confidence the recognizer was guessing.
  static let minimumConfidence = 0.4

  /// Common words that carry no content on their own.
  static let function: Set<String> = [
    "the", "a", "an", "and", "or", "but", "so", "then", "to", "of", "in", "on", "at", "for", "with", "is", "was",
    "be", "it", "that", "this", "he", "she", "they", "we", "you", "i", "me", "my", "his", "her", "their", "our",
    "your", "uh", "um", "uhm", "er", "ah", "oh", "yeah", "yes", "no", "like", "just", "goes", "go", "what", "okay",
    "ok", "right", "well", "hmm", "mm", "huh", "bro", "dude", "the", "are", "do", "did", "not", "if", "as", "by",
  ]
  static let dangling: Set<String> = ["the", "a", "an", "and", "or", "of", "to", "in", "on", "with", "is", "for", "but", "so"]

  /// Words in a line, lowercased.
  static func words(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
  }

  /// 0 for word salad, 1 for an ordinary sentence. Short lines are not judged.
  static func coherence(_ text: String) -> Double {
    let w = words(text)
    guard w.count >= 5 else { return 1 }
    var score = 1.0
    let content = w.filter { !function.contains($0) && $0.count > 1 }
    let contentShare = Double(content.count) / Double(w.count)
    if contentShare < 0.2 { score -= 0.5 } else if contentShare < 0.3 { score -= 0.25 }
    let distinct = Double(Set(w).count) / Double(w.count)
    if distinct < 0.6 { score -= 0.35 }
    // Repeated neighbours ("the and the and", "yeah yeah") are typical of noise.
    let stutters = zip(w, w.dropFirst()).filter { $0 == $1 }.count + zip(w, w.dropFirst(2)).filter { $0 == $1 && function.contains($0) }.count
    if Double(stutters) / Double(w.count) > 0.15 { score -= 0.3 }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let last = w.last, dangling.contains(last), !(trimmed.last.map { ".?!".contains($0) } ?? false) { score -= 0.25 }
    return max(0, score)
  }

  static func isClear(text: String, confidence: Double?) -> Bool {
    if let confidence, confidence < minimumConfidence { return false }
    return coherence(text) >= 0.5
  }

  static func isClear(_ line: Entry) -> Bool { line.music != true && isClear(text: line.text, confidence: line.speechConfidence) }

  /// The share of a recording's lines, by length, that are unclear.
  static func unclearShare(_ lines: [Entry]) -> Double {
    let total = lines.reduce(0) { $0 + $1.text.count }
    guard total > 0 else { return 0 }
    return Double(lines.filter { !isClear($0) }.reduce(0) { $0 + $1.text.count }) / Double(total)
  }

  /// Most of what was heard is unclear: probably background audio or a pocketed recorder.
  static func mostlyUnclear(_ lines: [Entry]) -> Bool { lines.count >= 3 && unclearShare(lines) >= 0.6 }
}
