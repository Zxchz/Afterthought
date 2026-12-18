import Foundation

/// Which local path, if any, handles a chat message before a model runs. Pure, so the app and the
/// Memo eval decide the same way. Side effects (saving, drafting) stay with the caller.
nonisolated enum MemoRoute: Equatable, Sendable {
  /// "Who is Sam?" answered from confirmed memories about a person.
  case who([String])
  case search(ConversationIntent.Scope, String)
  case remember(String)
  case inventory
  /// A correction of the single memory the previous reply used, or several to choose from.
  case correction(String, [String])
  case rule
  case reminder
  case direct
  /// The model answers.
  case model

  /// - Parameter modelReady: a model can answer. Then "Who is Sam?" goes to the model with Sam's
  ///   memories and what Sam said; the memory-only answer is the fallback without a model.
  static func decide(_ prompt: String, previous: Message?, memories: [Memory], alias: String, modelReady: Bool = false) -> MemoRoute {
    if !modelReady, PeopleIndex.key(prompt).hasPrefix("who "), !asksAboutEvents(prompt) {
      let wanted = PeopleIndex.terms(prompt)
      let matches = memories.filter {
        $0.status == .confirmed && $0.subject != nil && !wanted.isEmpty
          && wanted.isSubset(of: PeopleIndex.terms($0.searchable ?? $0.text))
      }.prefix(5)
      if !matches.isEmpty { return .who(matches.map(\.id)) }
    }
    if let (scope, query) = ConversationIntent.search(prompt) { return .search(scope, query) }
    if let fact = Guards.explicitFact(prompt),
       !fact.lowercased().hasPrefix("to "), !fact.lowercased().hasPrefix("when ") {
      return .remember(fact)
    }
    if ConversationIntent.inventory(prompt) { return .inventory }
    if let correction = ConversationIntent.correction(prompt), let previous, previous.role == .assistant {
      let ids = Set(previous.used + previous.citations.filter { $0.kind == "memory" }.map(\.id))
      let candidates = memories.filter { ids.contains($0.id) }.map(\.id)
      if !candidates.isEmpty { return .correction(correction, candidates) }
    }
    if ConversationIntent.rule(prompt, alias: alias) != nil { return .rule }
    if ConversationIntent.reminder(prompt) != nil { return .reminder }
    if ConversationIntent.direct(prompt, alias: alias) != nil { return .direct }
    return .model
  }

  static func asksAboutEvents(_ prompt: String) -> Bool {
    let lower = prompt.lowercased()
    return ["said", "say", "told", "tell", "asked", "talked", "mentioned", "was at", "were at", "was in",
            "called", "texted", "today", "yesterday", "tonight", "last ", "class", "lecture", "meeting",
            "recording", "conversation", "ago"].contains { lower.contains($0) }
  }
}
