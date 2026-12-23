import Foundation

/// Answers with the words themselves: the moments that were heard, as they were heard, and plainly
/// when they may not be the answer. This is the whole answer without a model, and what a small model
/// shows for anything that turns on one fact: it can't be trusted to retell who said what.
nonisolated enum PlainAnswer {
  static let heard = "Here’s the closest I heard."
  static let closest = "I couldn’t find that. These are the closest moments."
  static let nothing = "I couldn’t find that in your recordings."

  static func make(_ question: String, found: Evidence.Found) -> (text: String, used: [Context]) {
    let moments = found.moments.isEmpty ? found.contexts.filter { $0.kind != "chat" } : found.moments
    if found.silent { return ("I don’t have any recordings from then.", []) }
    guard !moments.isEmpty else { return (nothing, []) }
    let unheard = found.unheard.prefix(2).map { "“\($0)”" }.joined(separator: " or ")
    if found.far { return ("I couldn’t find that. I never heard \(unheard).", []) }
    if !unheard.isEmpty, !found.solid { return ("I couldn’t find that. I never heard \(unheard). These are the closest moments.", Array(moments.prefix(2))) }
    return (found.solid ? heard : closest, Array(moments.prefix(Evidence.asksAboutCommitments(question) ? 5 : 3)))
  }

  /// Questions a small model may answer in its own words: what a whole recording or day was about,
  /// and advice. Anything looking for one fact gets the words themselves.
  static func retells(_ question: String) -> Bool {
    Evidence.wantsGist(question) || Evidence.reflective(question) || Recall.window(question, now: .now) != nil && !Evidence.asksAboutCommitments(question)
  }

  /// "Add the dentist to my calendar": a request to change something, not a question.
  static func asksForChange(_ prompt: String) -> Bool {
    Finds.matches(prompt.lowercased(), #"^(?:please |can you |could you |hey |ok(?:ay)? )*(?:add|create|schedule|put|book|set|make|move|cancel|delete|remove|update|change|forget|send|remind|save)\b"#)
  }
}
