#if DEBUG
import UIKit

/// Owner-authorized answer check on the real library (Debug builds only).
/// When launched with AFTERTHOUGHT_QUESTIONS=1, reads Documents/questions.txt (one question per
/// line; a line starting with "> " continues the previous question's chat), asks each through the
/// normal chat path with the selected model, and writes Documents/answer-report.json with each
/// reply, its sources and the evidence the model read. Each test chat is deleted afterwards, and
/// any change a reply prepared is removed unapproved, so the library is left as it was.
@MainActor enum AnswerRun { static var started = false }

extension Store {
  func answerReportIfRequested() async {
    // Startup work reruns each time the app returns to the front; the report runs once per launch.
    guard ProcessInfo.processInfo.environment["AFTERTHOUGHT_QUESTIONS"] == "1", canProcess, !AnswerRun.started else { return }
    AnswerRun.started = true
    let input = URL.documentsDirectory.appending(path: "questions.txt")
    let out = URL.documentsDirectory.appending(path: "answer-report.json")
    guard let raw = try? String(contentsOf: input, encoding: .utf8) else { return }
    let lines = raw.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    // Give launch work (sync, backfill) a moment so it doesn't compete with the first question.
    try? await Task.sleep(for: .seconds(4))
    // Optional one-run model override, never saved: AFTERTHOUGHT_PROVIDER=onDevice, or computer
    // with AFTERTHOUGHT_BASE and AFTERTHOUGHT_MODEL.
    let saved = provider
    let env = ProcessInfo.processInfo.environment
    if env["AFTERTHOUGHT_PROVIDER"] == "onDevice" { provider = ProviderConfig() }
    if env["AFTERTHOUGHT_PROVIDER"] == "computer", let base = env["AFTERTHOUGHT_BASE"], let model = env["AFTERTHOUGHT_MODEL"] {
      provider = ProviderConfig(kind: .computer, base: base, model: model)
    }
    defer { provider = saved }
    // Keep the screen awake for the run so the owner doesn't have to.
    UIApplication.shared.isIdleTimerDisabled = true
    defer { UIApplication.shared.isIdleTimerDisabled = false }
    var results = [[String: Any]]()
    var convo: String?
    var made = Set<String>()
    let iso = ISO8601DateFormatter()
    stage = "Answer report"
    defer { stage = "" }
    for (n, line) in lines.enumerated() {
      guard canProcess else { break }
      let followUp = line.hasPrefix("> ")
      let question = followUp ? String(line.dropFirst(2)) : line
      if !followUp {
        // The previous test chat is finished: remove it now, so an interrupted run leaves less behind.
        if let done = convo { deleteConversation(done); made.remove(done) }
        convo = nil
      }
      let started = Date()
      let id = send(question, in: convo)
      convo = id
      made.insert(id)
      while thinking != nil, Date().timeIntervalSince(started) < 240 {
        try? await Task.sleep(for: .milliseconds(400))
      }
      let timedOut = thinking != nil
      if timedOut { cancelReply() }
      let thread = thread(id)
      let user = thread.last { $0.role == .user }
      let reply = thread.last { $0.role == .assistant }
      let context = reply.flatMap { debugContext[$0.id] } ?? []
      // Remove anything a reply prepared so nothing waits in review after the test.
      for action in reply?.actions ?? [] { if let e = entry(action), e.state == .review { delete(e) } }
      results.append([
        "n": n + 1, "question": question, "followUp": followUp,
        "seconds": round(Date().timeIntervalSince(started) * 10) / 10, "timedOut": timedOut,
        "modelLabel": user?.provider ?? "", "answer": reply?.text ?? "", "failed": reply?.failed ?? true,
        "preparedChanges": reply?.actions.count ?? 0, "toolsUsed": reply?.used ?? [],
        "sources": (reply?.citations ?? []).map { ["n": 0, "label": $0.label, "detail": $0.detail, "kind": $0.kind, "id": $0.id] },
        "evidence": context.map { ["id": $0.id, "kind": $0.kind, "label": $0.label, "detail": $0.detail, "bytes": $0.text.utf8.count, "text": $0.text] },
      ])
      let report: [String: Any] = ["created": iso.string(from: Date()), "provider": provider.chatLabel,
                                   "recordings": recordings.count, "answers": results]
      if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
        try? data.write(to: out, options: [.atomic, .completeFileProtection])
      }
    }
    for id in made { deleteConversation(id) }
    debugContext = [:]
    notice = "Answer report saved: \(results.count) questions."
  }
}
#endif
