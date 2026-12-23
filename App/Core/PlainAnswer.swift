import Foundation

/// What Afterthought says when no language model answers: the closest moments, word for word, and
/// plainly when they may not be the answer.
nonisolated enum PlainAnswer {
  static func make(_ question: String, found: Evidence.Found) -> (text: String, used: [Context]) {
    let top = Array(found.contexts.filter { $0.kind != "chat" }.prefix(Evidence.asksAboutCommitments(question) ? 5 : 3))
    guard !top.isEmpty else { return ("I couldn’t find that in your recordings.", []) }
    let lead = found.solid ? "Here’s the closest I heard." : "I couldn’t find that. These are the closest moments."
    return (lead + "\n\n" + top.enumerated().map { "• " + String(($0.element.focus ?? $0.element.text).prefix(320)) + " [\($0.offset + 1)]" }.joined(separator: "\n\n"), top)
  }
}
