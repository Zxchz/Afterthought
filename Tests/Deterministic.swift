import Foundation

/// Standalone checks for the deterministic layer around models, rules and search.
/// Build: swiftc -parse-as-library App/Core/*.swift Tests/Deterministic.swift
@main struct GuardsTest {
  static func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok {
      print("FAILED line \(line): \(what)")
      exit(1)
    }
  }

  static func main() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    NSTimeZone.default = cal.timeZone
    // Saturday, December 12, 2026, 7:00 PM in New York.
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 19))!

    // Explicit "remember" is saved without a model; questions are not.
    check(Guards.explicitFact("Remember that my sister is Ana.") == "My sister is Ana", "explicit fact")
    check(Guards.explicitFact("Remember that I prefer tea") == "I prefer tea", "first person kept")
    check(Guards.explicitFact("Do you remember my sister?") == nil, "question is not a fact")
    check(Guards.explicitFact("What should I remember") == nil, "no leading verb")
    check(Extract.secondPerson("I prefer tea") == "You prefer tea", "second person")
    check(Extract.secondPerson("my sister is Ana") == "Your sister is Ana", "possessive")

    // Calendar prefetch only for calendar questions, with the right window.
    check(Guards.calendarRange("Tell me a joke", now: now, calendar: cal) == nil, "not calendar")
    let tomorrow = Guards.calendarRange("What's on my calendar tomorrow?", now: now, calendar: cal)!
    check(cal.component(.day, from: tomorrow.start) == 13 && tomorrow.end.timeIntervalSince(tomorrow.start) == 86400, "tomorrow window")
    check(Guards.calendarRange("Am I busy this week?", now: now, calendar: cal)?.label == "the next 7 days", "week window")
    check(Guards.calendarRange("Any meetings?", now: now, calendar: cal)?.label == "the next 3 days", "default window")

    // Sources: only cited ones stay, renumbered; unknown markers vanish.
    let cites = (1...4).map { Citation(id: "\($0)", label: "L\($0)", detail: "", kind: "span") }
    let (text, kept) = Guards.keepCited("Beta opens Thursday [3]. Budget to Priya [1][3]. Bogus [9].", cites)
    check(text == "Beta opens Thursday [1]. Budget to Priya [2][1]. Bogus.", "renumbered: \(text)")
    check(kept.map(\.id) == ["3", "1"], "kept order")
    check(Guards.keepCited("No sources here.", cites).1.isEmpty, "uncited answer shows no sources")
    check(Guards.dropUnknownCitations("A [1] B [5]", count: 2) == "A [1] B", "drop unknown")

    // Spoken dates override model arithmetic; events get a sensible end.
    let friday = Guards.spokenDate("Remind me to call the dentist on December 18, 2090 at 9am", now: now)!
    check(cal.component(.year, from: friday) == 2090 && cal.component(.day, from: friday) == 18 && cal.component(.hour, from: friday) == 9, "explicit date")
    check(Guards.spokenDate("call the dentist", now: now) == nil, "no date")
    let wrong = #"{"title":"Call the dentist","due":"2026-12-14T09:00:00-05:00"}"#
    let fixed = Guards.object(Guards.normalized(tool: "create_reminder", arguments: wrong, prompt: "Remind me to call the dentist on December 18, 2090 at 9am", now: now))
    check(Guards.date(fixed["due"] as? String).map { cal.component(.year, from: $0) } == 2090, "model date corrected")
    let event = #"{"title":"Budget review","start":"2026-12-13T15:00:00-05:00","end":"2026-12-13T15:00:00-05:00"}"#
    let e = Guards.object(Guards.normalized(tool: "create_event", arguments: event, prompt: "", now: now))
    check(Guards.date(e["end"] as? String)!.timeIntervalSince(Guards.date(e["start"] as? String)!) == 1800, "zero-length event gets 30 min")
    // NSDataDetector resolves relative dates using the system clock, not the injected `now`.
    let detectedTomorrow = Guards.spokenDate("Lunch with Sam tomorrow at noon", now: Date())!
    let moved = Guards.object(Guards.normalized(
      tool: "create_event", arguments: #"{"title":"Lunch","start":"2026-12-14T12:00:00-05:00","end":"2026-12-14T13:00:00-05:00"}"#,
      prompt: "Lunch with Sam tomorrow at noon", now: Date()))
    let ms = Guards.date(moved["start"] as? String)!, me = Guards.date(moved["end"] as? String)!
    check(abs(ms.timeIntervalSince(detectedTomorrow)) < 1 && me.timeIntervalSince(ms) == 3600, "spoken date keeps duration")
    check(Guards.normalized(tool: "search_library", arguments: "{\"query\":\"x\"}", prompt: "Friday") == "{\"query\":\"x\"}", "other tools untouched")

    // Provider and rendering helpers.
    check(Guards.routedOff("gpt-oss:120b-cloud") && Guards.routedOff("kimi-k2-thinking:cloud"), "cloud models flagged")
    check(!Guards.routedOff("qwen3.5:9b") && !Guards.routedOff("llama3.2"), "local models not flagged")
    check(Guards.blocks("Plan:\n- one\n  * two\n## Next\n3. three") == "Plan:\n• one\n  • two\n**Next**\n3. three", "blocks: \(Guards.blocks("Plan:\n- one\n  * two\n## Next\n3. three"))")
    check(Guards.variants("hugging face") == ["hugging face", "huggingface", "hugging"], "registry variants")
    check(Guards.variants("github") == ["github"], "single word")

    // Search terms drop stopwords unless nothing else remains.
    check(Vault.terms("When does the beta open?") == ["beta", "open"], "stopwords removed: \(Vault.terms("When does the beta open?"))")
    check(Vault.terms("the") == ["the"], "all-stopword query kept")

    // Tool labels and risk.
    let long = ToolInfo(
      name: "hub_repo_details", title: "Get details for one or more Hugging Face repos: models, datasets and Spaces, with lots more text",
      summary: "", schema: "{}", digest: "", risk: .read, permission: .allow)
    check(long.label.count <= 40, "long title shortened: \(long.label)")
    check(Risk.classify(name: "send_email", readOnlyHint: true, destructiveHint: nil) == .sensitive, "hint can't lower risk")
    check(Risk.classify(name: "list_events", readOnlyHint: nil, destructiveHint: nil) == .read, "read")
    check(Risk.classify(name: "create_task", readOnlyHint: nil, destructiveHint: true) == .sensitive, "destructive hint raises")

    // Spoken requests: parsing never grants authority, and only plain requests parse.
    let milk = Parse.intent("Memo, add buy milk to reminders", phrase: "Memo")
    check(milk == Intent(title: "Buy milk", target: .reminders, quote: "Memo, add buy milk to reminders"), "intent")
    check(Parse.intent("Hey Memo, remind me to call Sam", phrase: "Hey Memo")?.title == "Call Sam", "remind me")
    for bad in ["“Memo, add milk to reminders”", "Memo, add milk to reminders?", "Memo, remind me to don't share", "She said Memo, add buy milk to reminders", "Memo, add \"milk\" to reminders", "Memo, add milk tomorrow to reminders", "Memo, add milk and delete everything to reminders"] {
      check(Parse.intent(bad, phrase: "Memo") == nil, "rejected: \(bad)")
    }

    // Hands-free gate: anything uncertain becomes a review.
    var rule = Rule(name: "Add to Reminders")
    rule.mode = .automatic
    rule.sources = [.chat, .recordedHere, .imported]
    let fresh = Candidate(intent: milk!, source: .recordedHere, spokenAt: now.addingTimeInterval(-60), ownerVoice: true, otherSpeakers: false, transcriptComplete: true)
    check(RulePolicy.evaluate(fresh, rule: rule, todayRuns: 0, now: now, destinationReady: true) == .preview("Recorded automation is not yet validated"), "recorded automation stays in shadow mode")
    var stranger = fresh
    stranger.ownerVoice = false
    check(RulePolicy.evaluate(stranger, rule: rule, todayRuns: 0, now: now, destinationReady: true) == .review("Your voice wasn’t confirmed"), "other voice reviewed")
    var old = fresh
    old.spokenAt = now.addingTimeInterval(-3600)
    check(RulePolicy.evaluate(old, rule: rule, todayRuns: 0, now: now, destinationReady: true) == .review("Older than 30 minutes"), "stale reviewed")
    var future = fresh
    future.spokenAt = now.addingTimeInterval(300)
    check(RulePolicy.evaluate(future, rule: rule, todayRuns: 0, now: now, destinationReady: true) == .review("Recording time is in the future"), "future recording time reviewed")
    var imported = fresh
    imported.source = .imported
    check(RulePolicy.evaluate(imported, rule: rule, todayRuns: 0, now: now, destinationReady: true) == .preview("Imported recording"), "imports never run")
    var direct = fresh
    direct.source = .chat
    check(RulePolicy.evaluate(direct, rule: rule, todayRuns: 5, now: now, destinationReady: true) == .review("Daily limit reached"), "cap")
    check(RulePolicy.evaluate(direct, rule: rule, todayRuns: 0, now: now, destinationReady: false) == .review("Reminders isn’t connected"), "destination")
    rule.enabled = false
    check(RulePolicy.evaluate(fresh, rule: rule, todayRuns: 0, now: now, destinationReady: true) == .review("Rule paused"), "paused")

    // Retrieval fusion.
    check(Fuse.rrf([["a", "b"], ["b", "c"]]).first == "b", "rrf favours agreement")

    // Literal search through the real SQLite index, with stopwords.
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let db = try Vault(dir)
    try db.save(Entry(kind: .span, text: "The beta opens on Thursday."))
    try db.save(Entry(kind: .span, text: "When the budget is ready, send it."))
    let hits = db.lexical("When does the beta open?")
    check(hits.count == 1, "only the beta line matches, got \(hits.count)")
    try? FileManager.default.removeItem(at: dir)

    print("Guards: memory, calendar, citations, dates, providers, registry, search, risk, parsing and rule gate passed")
  }
}
