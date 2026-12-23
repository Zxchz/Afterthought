import Foundation

/// What Afterthought says when no language model answers: the closest moments, word for word.
nonisolated enum PlainAnswer {
  static func make(_ question: String, context: [Context]) -> (text: String, used: [Context]) {
    let top = Array(context.prefix(3))
    guard !top.isEmpty else { return ("I couldn’t find that in your recordings.", []) }
    return ("Closest moments:\n" + top.enumerated().map { "• " + String($0.element.text.prefix(220)) + " [\($0.offset + 1)]" }.joined(separator: "\n"), top)
  }
}
