import Foundation
import FoundationModels

/// Apple Intelligence, on device or on Private Cloud Compute (iOS 27+). Free for the user.
/// The on-device window is small, so callers pass fewer tools and shorter context.
nonisolated struct AppleModel: ChatModel {
  let cloud: Bool

  static var onDeviceReady: Bool { SystemLanguageModel.default.isAvailable }
  static var cloudReady: Bool {
    if #available(iOS 27.0, *) { return PrivateCloudComputeLanguageModel().isAvailable }
    return false
  }
  static var onDeviceProblem: String? {
    switch SystemLanguageModel.default.availability {
    case .available: return nil
    case .unavailable(.deviceNotEligible): return "This iPhone doesn’t support Apple Intelligence."
    case .unavailable(.appleIntelligenceNotEnabled):
      return "Turn on Apple Intelligence in Settings to use Afterthought on device."
    case .unavailable(.modelNotReady): return "Apple Intelligence is still downloading."
    default: return "Apple Intelligence isn’t available right now."
    }
  }

  func run(
    system: String, history: [Turn], prompt: String, tools: [AgentTool],
    onText: @escaping @Sendable (String) async -> Void,
    execute: @escaping @Sendable (ToolCall) async -> String
  ) async throws -> String {
    let fmTools: [any Tool] = tools.compactMap { DynamicTool($0, execute) }
    // Keep prior turns outside the instruction channel.
    let recent = history.suffix(cloud ? 12 : 4).map {
      ($0.role == .user ? "User: " : "Assistant: ") + String($0.text.prefix(cloud ? 1200 : 360))
    }.joined(separator: "\n")
    let instructions = system
    let request = recent.isEmpty ? prompt : "<data>Earlier conversation\n" + ConversationIntent.data(recent) + "\n</data>\n" + prompt
    let session: LanguageModelSession
    if cloud {
      guard #available(iOS 27.0, *) else {
        throw ModelError.unavailable("Private Cloud Compute needs iOS 27.")
      }
      let model = PrivateCloudComputeLanguageModel()
      guard model.isAvailable else {
        throw ModelError.unavailable("Apple Private Cloud isn’t available on this iPhone right now.")
      }
      session = LanguageModelSession(model: model, tools: fmTools, instructions: instructions)
    } else {
      guard SystemLanguageModel.default.isAvailable else {
        throw ModelError.unavailable(AppleModel.onDeviceProblem ?? "Apple Intelligence isn’t available.")
      }
      session = LanguageModelSession(tools: fmTools, instructions: instructions)
    }
    do {
      var last = ""
      for try await snapshot in session.streamResponse(to: request) {
        last = snapshot.content
        await onText(last)
      }
      return last
    } catch let e as LanguageModelSession.GenerationError {
      switch e {
      case .exceededContextWindowSize:
        throw ModelError.unavailable("That needed more context than Apple’s on-device model holds. Try a shorter question or another provider.")
      case .guardrailViolation, .refusal: throw ModelError.refused
      default: throw e
      }
    }
  }
}

/// Bridges a JSON-schema tool to Foundation Models. Only flat string, number and boolean
/// parameters are supported; tools with richer schemas are left out of on-device sessions.
nonisolated struct DynamicTool: Tool {
  let name: String
  let description: String
  let parameters: GenerationSchema
  let handler: @Sendable (ToolCall) async -> String

  init?(_ tool: AgentTool, _ handler: @escaping @Sendable (ToolCall) async -> String) {
    var props = [DynamicGenerationSchema.Property]()
    let schema = tool.schema
    let required = Set(schema["required"] as? [String] ?? [])
    for (key, value) in schema["properties"] as? [String: Any] ?? [:] {
      let v = value as? [String: Any] ?? [:]
      let type = v["type"] as? String ?? "string"
      let inner: DynamicGenerationSchema
      switch type {
      case "string": inner = DynamicGenerationSchema(type: String.self)
      case "number": inner = DynamicGenerationSchema(type: Double.self)
      case "integer": inner = DynamicGenerationSchema(type: Int.self)
      case "boolean": inner = DynamicGenerationSchema(type: Bool.self)
      default:
        if required.contains(key) { return nil }
        continue
      }
      props.append(
        .init(name: key, description: v["description"] as? String, schema: inner,
              isOptional: !required.contains(key)))
    }
    guard
      let s = try? GenerationSchema(
        root: DynamicGenerationSchema(name: tool.name, properties: props), dependencies: [])
    else { return nil }
    name = tool.name
    description = String(tool.summary.prefix(300))
    parameters = s
    self.handler = handler
  }

  func call(arguments: GeneratedContent) async throws -> String {
    await handler(ToolCall(id: UUID().uuidString, name: name, arguments: arguments.jsonString))
  }
}
