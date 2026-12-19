import Foundation

nonisolated enum ModelLabel {
  /// A readable name for a model id: "gpt-6-luna" → "GPT-6 Luna", "claude-opus-5-5" →
  /// "Claude Opus 5.5". Ids with a tag or path ("llama3.2:3b", "openai/gpt-4o") keep their last part.
  static func name(_ id: String) -> String {
    let last = id.split(separator: "/").last.map(String.init) ?? id
    guard !last.contains(":"), !last.contains("_") else { return last }
    var words = [String]()
    for part in last.split(separator: "-").map(String.init) {
      let version = part.count <= 3 && part.allSatisfy(\.isNumber)
      if let prev = words.last {
        if prev == "GPT" { words[words.count - 1] = "GPT-" + part; continue }
        let tail = prev.hasPrefix("GPT-") ? String(prev.dropFirst(4)) : prev
        if version, !tail.isEmpty, tail.allSatisfy(\.isNumber) {
          words[words.count - 1] = prev + "." + part; continue
        }
      }
      words.append(part.lowercased() == "gpt" ? "GPT" : part.prefix(1).uppercased() + part.dropFirst())
    }
    return words.joined(separator: " ")
  }
}
