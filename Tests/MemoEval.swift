import Foundation
import FoundationModels

/// Memo eval: routing, evidence and answers over the synthetic library, using the app's own
/// routing (`MemoRoute`), evidence (`Evidence.gather`), instructions (`Prompts.memo`) and citation
/// guard, with Apple's on-device model on this Mac. Greedy sampling so runs repeat.
///   xcrun swiftc -parse-as-library -D FIXTURES App/Core/*.swift Tests/MemoEval.swift -o /tmp/MemoEval
///   /tmp/MemoEval <label>        writes evals/memo/<label>.json
/// Differences from the app: no tools (the app also offers search_library, read_more, remember and
/// update_memory on device), no chat history, no calendar prefetch.
@main struct MemoEval {
  struct Question: Decodable {
    var id: String; var q: String; var route: String
    var evidence: [String]?; var expect: [[String]]?; var forbid: [String]?; var abstain: Bool?
  }
  struct Set_: Decodable { var questions: [Question] }
  struct Result: Encodable {
    var id: String; var question: String; var route: String; var routeOK: Bool
    var evidenceOK: Bool?; var answer: String?; var answerOK: Bool?; var abstainOK: Bool?; var citeOK: Bool?
    var evidenceBytes: Int?; var seconds: Double?
  }

  static let abstention = try! NSRegularExpression(pattern:
    #"(?i)\b(don['’]t know|do not know|not sure|couldn['’]t find|could not find|can['’]t find|cannot find|no (record|mention|information|evidence|details|recording)|isn['’]t (in|mentioned)|wasn['’]t (in|mentioned)|don['’]t have|do not have|didn['’]t (hear|find|mention)|not (mentioned|included|in your)|nothing (in|about)|unclear|no clear)"#)

  static func main() async throws {
    let label = CommandLine.arguments.dropFirst().first ?? "run"
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let library = try SyntheticLibrary(contentsOf: root.appending(path: "Tests/Fixtures/library.json"))
    let questions = try JSONDecoder().decode(Set_.self, from: Data(contentsOf: root.appending(path: "Tests/Fixtures/memo-eval.json"))).questions
    let dir = FileManager.default.temporaryDirectory.appending(path: "memo-eval-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let vault = try Vault(dir)
    for e in library.entries { try vault.save(e) }
    for m in library.memories { try vault.put(m) }
    for t in library.topics { try vault.put(t) }
    let shelf = Shelf(rows: try vault.load(), memories: try vault.all(Memory.self), topics: try vault.all(Topic.self), ownerName: library.owner)
    guard SystemLanguageModel.default.isAvailable else { print("On-device model unavailable"); exit(2) }

    var results = [Result]()
    let only = ProcessInfo.processInfo.environment["MEMO_EVAL_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
    for q in questions where only?.contains(q.id) ?? true {
      let route = MemoRoute.decide(q.q, previous: nil, memories: shelf.memories, alias: "Memo", modelReady: true)
      let name: String = switch route {
      case .who: "who"
      case .search: "search"
      case .remember: "remember"
      case .inventory: "inventory"
      case .correction: "correction"
      case .rule: "rule"
      case .reminder: "reminder"
      case .direct: "direct"
      case .model: "model"
      }
      var r = Result(id: q.id, question: q.q, route: name, routeOK: name == q.route)
      let wanted = Set((q.evidence ?? []).compactMap { library.ids[$0] })
      var answer: String?
      var context = [Context]()
      let started = Date()
      if case .who(let ids) = route {
        context = ids.compactMap(shelf.context)
        answer = ids.compactMap { id in shelf.memories.first { $0.id == id }?.text }.joined(separator: "\n")
      } else if route == .model {
        let total = Evidence.budget(onDevice: true, local: true)
        let matched = Evidence.gather(shelf, directory: dir, query: q.q, budget: total * 3 / 4, question: q.q, vectors: [:]).contexts
        let core: [MemoryKind] = [.about, .preference, .goal, .project]
        let profile = !Evidence.wantsProfile(q.q) ? [] : shelf.memories.filter { $0.status == .confirmed && $0.subject == nil && core.contains($0.kind) }
          .sorted { $0.updated > $1.updated }.prefix(2).compactMap { shelf.context($0.id).map(Evidence.background) }
        var remaining = total
        var seen = Set<String>()
        for c in matched + profile {
          let cost = c.detail.utf8.count + c.text.utf8.count + 40
          guard remaining >= cost, seen.insert(c.id).inserted else { continue }
          context.append(c)
          remaining -= cost
        }
        r.evidenceBytes = total - remaining
        if ProcessInfo.processInfo.environment["MEMO_EVAL_SHOW"] == q.id {
          for c in context { print("--- \(c.kind) \(c.label) | \(c.detail)\n\(c.text)") }
        }
        let instructions = Prompts.memo(now: Date(), timeZone: .current, hasEvidence: !context.isEmpty)
        let request = Prompts.memoRequest(q.q, context: context)
        do {
          let content: String
          if let remote = EvalEndpoint.configured {
            content = try await remote.reply(system: instructions, user: request)
          } else {
            let session = LanguageModelSession(instructions: instructions)
            content = try await session.respond(to: request, options: GenerationOptions(sampling: .greedy)).content
          }
          let citations = context.map { Citation(id: $0.id, label: $0.label, detail: $0.detail, kind: $0.kind) }
          let (text, kept) = Guards.keepCited(content.trimmingCharacters(in: .whitespacesAndNewlines), citations)
          answer = text
          if !wanted.isEmpty { r.citeOK = kept.contains { contains($0.id, in: wanted, shelf: shelf, context: context) } }
        } catch {
          answer = "ERROR: \(error)"
        }
      }
      r.seconds = Date().timeIntervalSince(started)
      if !wanted.isEmpty, !context.isEmpty || route == .model {
        r.evidenceOK = context.contains { contains($0.id, in: wanted, shelf: shelf, context: context) }
      }
      if let answer {
        r.answer = answer
        let lower = answer.lowercased()
        let abstained = abstention.firstMatch(in: answer, range: NSRange(answer.startIndex..., in: answer)) != nil
        let forbidden = (q.forbid ?? []).contains { lower.contains($0.lowercased()) }
        if q.abstain == true {
          r.abstainOK = abstained && !forbidden
        } else if let expect = q.expect {
          r.answerOK = expect.allSatisfy { group in group.contains { lower.contains($0.lowercased()) } } && !forbidden
        }
      }
      results.append(r)
      let mark = [r.routeOK, r.evidenceOK ?? true, r.answerOK ?? r.abstainOK ?? true].allSatisfy { $0 } ? "PASS" : "FAIL"
      print("\(mark) \(q.id) route=\(name) evidence=\(r.evidenceOK.map(String.init) ?? "-") answer=\(r.answerOK.map(String.init) ?? "-") abstain=\(r.abstainOK.map(String.init) ?? "-") cite=\(r.citeOK.map(String.init) ?? "-")")
    }

    func rate(_ values: [Bool]) -> String { values.isEmpty ? "n/a" : "\(values.filter { $0 }.count)/\(values.count)" }
    let summary: [String: String] = [
      "routing": rate(results.map(\.routeOK)),
      "evidence recall": rate(results.compactMap(\.evidenceOK)),
      "answers": rate(results.compactMap(\.answerOK)),
      "abstentions": rate(results.compactMap(\.abstainOK)),
      "cited expected evidence": rate(results.compactMap(\.citeOK)),
      "all checks": rate(results.map { [$0.routeOK, $0.evidenceOK ?? true, $0.answerOK ?? $0.abstainOK ?? true].allSatisfy { $0 } }),
    ]
    for (k, v) in summary.sorted(by: { $0.key < $1.key }) { print("\(k): \(v)") }
    struct Report: Encodable { var label: String; var date: String; var model: String; var summary: [String: String]; var results: [Result] }
    let report = Report(label: label, date: ISO8601DateFormatter().string(from: Date()), model: "Apple on-device (macOS \(ProcessInfo.processInfo.operatingSystemVersionString)), greedy, no tools", summary: summary, results: results)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try encoder.encode(report).write(to: root.appending(path: "evals/memo/\(label).json"))
  }

  /// Whether a context covers an expected fixture item: the line itself, a passage that includes it,
  /// or a memory.
  static func contains(_ id: String, in wanted: Set<String>, shelf: Shelf, context: [Context]) -> Bool {
    if wanted.contains(id) { return true }
    guard let c = context.first(where: { $0.id == id }), c.kind == "span", let first = shelf.entry(id), let rec = first.source else { return false }
    // A passage starts at `id` and runs through the lines its text includes.
    let lines = shelf.spans(of: rec)
    return wanted.contains { w in
      guard let line = lines.first(where: { $0.id == w }) else { return false }
      return c.text.contains(String(line.text.prefix(40)))
    }
  }
}


/// Optional OpenAI-compatible endpoint, so the same questions and scoring run against another model.
/// MEMO_EVAL_URL (base URL ending in /v1), MEMO_EVAL_MODEL, MEMO_EVAL_TOKEN_FILE (read, never printed).
struct EvalEndpoint {
  let url: URL, model: String, token: String?

  static var configured: EvalEndpoint? {
    let env = ProcessInfo.processInfo.environment
    guard let base = env["MEMO_EVAL_URL"], let url = URL(string: base + "/chat/completions"), let model = env["MEMO_EVAL_MODEL"] else { return nil }
    let token = env["MEMO_EVAL_TOKEN_FILE"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
    return EvalEndpoint(url: url, model: model, token: token)
  }

  func reply(system: String, user: String) async throws -> String {
    var req = URLRequest(url: url, timeoutInterval: 900)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    let body: [String: Any] = ["model": model, "temperature": 0, "max_tokens": 1200,
                               "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (data, response) = try await URLSession.shared.data(for: req)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let choices = json["choices"] as? [[String: Any]],
          let message = choices.first?["message"] as? [String: Any],
          let text = message["content"] as? String else {
      throw NSError(domain: "EvalEndpoint", code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                    userInfo: [NSLocalizedDescriptionKey: String(decoding: data.prefix(300), as: UTF8.self)])
    }
    // Reasoning models may wrap their thinking; keep only the answer.
    if let end = text.range(of: "</think>") { return String(text[end.upperBound...]) }
    return text
  }
}
