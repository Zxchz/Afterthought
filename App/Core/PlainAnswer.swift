import Foundation

/// Answers with the words themselves: the moments that were heard, as they were heard, and plainly
/// when they may not be the answer. This is the whole answer without a model, and what a small model
/// shows for anything that turns on one fact: it can't be trusted to retell who said what.
nonisolated enum PlainAnswer {
  static let heard = "Here’s the closest I heard. It may not be the answer."
  static let some = "Here’s what I heard. There may be more."
  static func closest(_ count: Int) -> String { count == 1 ? "This is the closest moment." : "These are the closest moments." }
  static let nothing = "I couldn’t find that in your recordings."

  static func make(_ question: String, found: Evidence.Found) -> (text: String, used: [Context]) {
    let moments = found.moments.isEmpty ? found.contexts.filter { $0.kind != "chat" } : found.moments
    if found.silent { return ("I don’t have any recordings from then.", []) }
    guard !moments.isEmpty else { return (nothing, []) }
    let unheard = found.unheard.prefix(2).map { "“\($0)”" }.joined(separator: " or ")
    if found.far { return ("I couldn’t find that. The transcripts don’t have \(unheard).", []) }
    if !unheard.isEmpty, !found.solid { return ("I couldn’t find that. The transcripts don’t have \(unheard). \(closest(min(2, moments.count)))", Array(moments.prefix(2))) }
    let used = Array(moments.prefix(found.list ? 8 : Evidence.asksAboutCommitments(question) ? 5 : 3))
    return (found.list ? some : found.solid ? heard : "I couldn’t find that. " + closest(used.count), used)
  }

  /// Questions a small model may answer in its own words: only advice, which has no words to show.
  /// Asked to retell a lecture or a day it mixes up who said what, and scores no better.
  static func retells(_ question: String) -> Bool { Evidence.reflective(question) }

  /// "Add the dentist to my calendar": a request to change something, not a question.
  static func asksForChange(_ prompt: String) -> Bool {
    Finds.matches(prompt.lowercased(), #"^(?:please |can you |could you |hey |ok(?:ay)? |go ahead and |i want you to |i need you to )*(?:add|create|schedule|put|book|set|make|move|cancel|delete|remove|update|change|forget|send|remind|save)\b"#)
  }
}
