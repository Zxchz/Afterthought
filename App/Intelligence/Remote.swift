import Foundation

/// OpenAI-compatible chat completions with streaming and tool calls. Covers OpenAI, OpenRouter,
/// Ollama, LM Studio and most hosted open-model services.
nonisolated struct CompatibleModel: ChatModel {
  let base: String
  let model: String
  let key: String
  let requiresKey: Bool
  let allowsLocalHTTP: Bool

  func run(
    system: String, history: [Turn], prompt: String, tools: [AgentTool],
    onText: @escaping @Sendable (String) async -> Void,
    execute: @escaping @Sendable (ToolCall) async -> String
  ) async throws -> String {
    guard !model.isEmpty else { throw ModelError.unavailable("Choose a model in Settings → Intelligence.") }
    if requiresKey && key.isEmpty { throw ModelError.unavailable("Add your API key in Settings → Intelligence.") }
    let url = try ProviderAddress.endpoint(base, path: "chat/completions", allowsLocalHTTP: allowsLocalHTTP)
    var messages: [[String: Any]] = [["role": "system", "content": system]]
    for t in history { messages.append(["role": t.role.rawValue, "content": t.text]) }
    messages.append(["role": "user", "content": prompt])
    let toolDefs: [[String: Any]] = tools.map {
      ["type": "function", "function": ["name": $0.name, "description": $0.summary, "parameters": $0.schema]]
    }
    var answer = ""
    var seen = Set<String>()
    var nudged = false
    let rounds = Models.rounds
    for round in 0..<rounds {
      try Task.checkCancellation()
      var body: [String: Any] = ["model": model, "messages": messages, "stream": true]
      // The last round, and a retry after an empty turn, have no tools, so the model must answer
      // from what it already has.
      if !toolDefs.isEmpty && round < rounds - 1 && !nudged { body["tools"] = toolDefs }
      var r = URLRequest(url: url, timeoutInterval: 180)
      r.httpMethod = "POST"
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      if !key.isEmpty { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
      r.setValue("Afterthought", forHTTPHeaderField: "X-Title")
      r.httpBody = try JSONSerialization.data(withJSONObject: body)
      let (bytes, res) = try await Net.session.bytes(for: r)
      let code = (res as? HTTPURLResponse)?.statusCode ?? 0
      guard code == 200 else {
        throw ModelError.http(code, "")
      }
      var text = ""
      var finished = false
      var calls = [Int: (id: String, name: String, args: String)]()
      for try await line in SSE.lines(bytes) {
        guard line.hasPrefix("data:") else { continue }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { finished = true; break }
        guard let o = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
          let choice = (o["choices"] as? [[String: Any]])?.first
        else { continue }
        if let reason = choice["finish_reason"] as? String {
          guard ["stop", "tool_calls"].contains(reason) else { throw ModelError.incomplete }
          finished = true
        }
        let delta = choice["delta"] as? [String: Any] ?? [:]
        if let piece = delta["content"] as? String, !piece.isEmpty {
          text += piece
          await onText(Prompts.spoken(answer + text))
        }
        for c in delta["tool_calls"] as? [[String: Any]] ?? [] {
          let i = c["index"] as? Int ?? 0
          var cur = calls[i] ?? ("", "", "")
          if let id = c["id"] as? String { cur.id = id }
          let f = c["function"] as? [String: Any] ?? [:]
          if let n = f["name"] as? String { cur.name += n }
          if let a = f["arguments"] as? String { cur.args += a }
          calls[i] = cur
        }
      }
      guard finished else { throw ModelError.incomplete }
      if calls.isEmpty {
        // Reasoning models sometimes spend a turn thinking and say nothing. Ask once more, plainly.
        if Prompts.spoken(text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && answer.isEmpty && !nudged && round < rounds - 1 {
          nudged = true
          messages.append(["role": "user", "content": "Please answer my last question now, in a few plain sentences."])
          continue
        }
        return Prompts.spoken(answer + text)
      }
      let ordered = calls.sorted { $0.key < $1.key }.map(\.value)
      messages.append([
        "role": "assistant", "content": text,
        "tool_calls": ordered.map {
          ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.args.isEmpty ? "{}" : $0.args]]
        },
      ])
      if !text.isEmpty { answer += text + "\n\n" }
      for c in ordered {
        let args = c.args.isEmpty ? "{}" : c.args
        let result = seen.insert(c.name + args).inserted
          ? await execute(ToolCall(id: c.id, name: c.name, arguments: args))
          : "Same call as before; its result is above. Answer the owner now."
        messages.append(["role": "tool", "tool_call_id": c.id, "content": result])
      }
    }
    return Prompts.spoken(answer)
  }
}

/// Anthropic Messages API, raw HTTP with streaming and client tools. Thinking blocks are passed
/// back unchanged within a turn, as the API requires.
nonisolated struct AnthropicModel: ChatModel {
  let base: String
  let model: String
  let key: String

  func run(
    system: String, history: [Turn], prompt: String, tools: [AgentTool],
    onText: @escaping @Sendable (String) async -> Void,
    execute: @escaping @Sendable (ToolCall) async -> String
  ) async throws -> String {
    guard !key.isEmpty else { throw ModelError.unavailable("Add your Anthropic API key in Settings → Intelligence.") }
    let url = try ProviderAddress.endpoint(base, path: "messages")
    var messages: [[String: Any]] = []
    for t in history { messages.append(["role": t.role.rawValue, "content": t.text]) }
    messages.append(["role": "user", "content": prompt])
    let toolDefs: [[String: Any]] = tools.map {
      ["name": $0.name, "description": $0.summary, "input_schema": $0.schema]
    }
    var answer = ""
    for round in 0..<Models.rounds {
      try Task.checkCancellation()
      var body: [String: Any] = [
        "model": model, "max_tokens": 2048, "system": system, "messages": messages,
        "stream": true,
      ]
      if round < Models.rounds - 1 && !toolDefs.isEmpty { body["tools"] = toolDefs }
      var r = URLRequest(url: url, timeoutInterval: 120)
      r.httpMethod = "POST"
      r.setValue("application/json", forHTTPHeaderField: "content-type")
      r.setValue(key, forHTTPHeaderField: "x-api-key")
      r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
      r.httpBody = try JSONSerialization.data(withJSONObject: body)
      let (bytes, res) = try await Net.session.bytes(for: r)
      let code = (res as? HTTPURLResponse)?.statusCode ?? 0
      guard code == 200 else {
        throw ModelError.http(code, "")
      }
      var blocks = [Int: [String: Any]]()
      var partial = [Int: String]()
      var stop = ""
      var finished = false
      var text = ""
      for try await line in SSE.lines(bytes) {
        guard line.hasPrefix("data:"),
          let o = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any],
          let type = o["type"] as? String
        else { continue }
        let i = o["index"] as? Int ?? 0
        switch type {
        case "content_block_start":
          blocks[i] = o["content_block"] as? [String: Any] ?? [:]
        case "content_block_delta":
          let d = o["delta"] as? [String: Any] ?? [:]
          switch d["type"] as? String {
          case "text_delta":
            let piece = d["text"] as? String ?? ""
            let prior = blocks[i]?["text"] as? String ?? ""
            blocks[i]?["text"] = prior + piece
            text += piece
            await onText(answer + text)
          case "input_json_delta": partial[i, default: ""] += d["partial_json"] as? String ?? ""
          case "thinking_delta":
            let prior = blocks[i]?["thinking"] as? String ?? ""
            blocks[i]?["thinking"] = prior + (d["thinking"] as? String ?? "")
          case "signature_delta": blocks[i]?["signature"] = d["signature"] as? String
          default: break
          }
        case "content_block_stop":
          if blocks[i]?["type"] as? String == "tool_use" {
            let json = partial[i] ?? ""
            blocks[i]?["input"] =
              (try? JSONSerialization.jsonObject(with: Data((json.isEmpty ? "{}" : json).utf8))) ?? [:]
          }
        case "message_stop": finished = true
        case "message_delta":
          if let s = (o["delta"] as? [String: Any])?["stop_reason"] as? String { stop = s }
        case "error":
          throw ModelError.http(529, "")
        default: break
        }
      }
      guard finished, stop != "max_tokens" else { throw ModelError.incomplete }
      if stop == "refusal" { throw ModelError.refused }
      let content = blocks.sorted { $0.key < $1.key }.map(\.value)
      let uses = content.filter { $0["type"] as? String == "tool_use" }
      guard stop == "tool_use", !uses.isEmpty else {
        answer += text
        return answer
      }
      messages.append(["role": "assistant", "content": content])
      if !text.isEmpty { answer += text + "\n\n" }
      var results = [[String: Any]]()
      for u in uses {
        let id = u["id"] as? String ?? ""
        let input = u["input"] ?? [:]
        let args = (try? JSONSerialization.data(withJSONObject: input)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let out = await execute(ToolCall(id: id, name: u["name"] as? String ?? "", arguments: args))
        results.append(["type": "tool_result", "tool_use_id": id, "content": out])
      }
      // All results for one assistant turn go back in a single user message.
      messages.append(["role": "user", "content": results])
    }
    return answer
  }
}
