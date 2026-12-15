import Foundation
import FoundationModels

/// Structured output for Apple's on-device model. Guided generation keeps the small model to a
/// fixed shape instead of parsing free text.
@Generable nonisolated struct TopicLabel {
  @Guide(description: "2 to 6 words in sentence case naming the main subject actually discussed, for example College application deadlines")
  var title: String
  @Guide(description: "One or two short sentences about what was discussed and anything decided. Say someone when the speaker is unclear.")
  var summary: String
}

nonisolated enum OnDeviceLabels {
  static var ready: Bool { SystemLanguageModel.default.isAvailable }

  static func topic(_ transcript: String) async throws -> (title: String, summary: String) {
    let session = LanguageModelSession(instructions: Prompts.topicSystem)
    let label = try await session.respond(
      to: "Transcript of one conversation:\n" + transcript, generating: TopicLabel.self,
      options: GenerationOptions(temperature: 0.2)
    ).content
    return (Prompts.sentenceCase(label.title), Prompts.sentenceCase(label.summary))
  }
}
