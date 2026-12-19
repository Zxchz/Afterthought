import Foundation

/// Synthetic recall checks. Reproduces "What's going to be on my midterm?" missing a lecture
/// where the teacher said "exam", then checks the question planner, passages and time windows.
@main struct RecallTests {
  static func check(_ value: Bool, _ message: String) {
    guard value else { fatalError("FAILED: \(message)") }
    print("ok · \(message)")
    fflush(stdout)
  }

  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "Afterthought-Recall-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let vault = try Vault(dir)

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    // Thursday 17 December 2026, 3 pm.
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 15))!

    // A 50-minute lecture recorded this morning. One line every 20 seconds. Speaker 1 teaches.
    var lecture = Entry(kind: .recording, text: "Economics lecture", state: .ready)
    lecture.captured = calendar.date(byAdding: .hour, value: -5, to: now)
    let filler = [
      "So we're going to look at this graph now.",
      "Okay, going back to what we said about prices.",
      "I'm going to draw the curve here.",
      "You know, this is going to matter later.",
      "Right, so going forward, keep that in mind.",
      "Let's think about why firms do this.",
    ]
    var lectureLines = [Entry]()
    for i in 0..<150 {
      var text = filler[i % filler.count]
      var speaker = "Speaker 1"
      switch i {
      case 75: text = "Okay, about the exam next Thursday. It covers chapters four through seven."
      case 76: text = "Make sure you can draw the supply and demand graphs from memory."
      case 77: text = "There will be one essay question on elasticity, worth twenty points."
      case 78: text = "Do we get a formula sheet?"; speaker = "Speaker 2"
      case 79: text = "No formula sheet, so memorize the elasticity formula."
      default: break
      }
      var s = Entry(kind: .span, text: text, source: lecture.id, offset: Double(i * 20))
      s.speaker = speaker
      lectureLines.append(s)
    }
    // A chat with a friend yesterday that also says "going" a lot.
    var hangout = Entry(kind: .recording, text: "Lunch", state: .ready)
    hangout.captured = calendar.date(byAdding: .day, value: -1, to: now)
    var hangoutLines = [Entry]()
    for (i, text) in ["I'm going to the gym after this.", "Are you going to the party Friday?", "I think I'm going, yeah.", "The test drive went fine, I'm buying the car."].enumerated() {
      var s = Entry(kind: .span, text: text, source: hangout.id, offset: Double(i * 15))
      s.speaker = i % 2 == 0 ? "You" : "Sam"
      hangoutLines.append(s)
    }
    try vault.transaction {
      try vault.save(lecture)
      try vault.save(hangout)
      for s in lectureLines + hangoutLines { try vault.save(s) }
    }
    let examIDs = Set(lectureLines[75...79].map(\.id))
    let question = "What's going to be on my midterm?"

    // MARK: The failure as it was
    let before = vault.lexical(question, limit: 40).prefix(8).map(\.id)
    check(Set(before).isDisjoint(with: examIDs), "reproduced: the old query's top 8 lines miss every exam line")
    check(Vault.terms(question).contains("going"), "reproduced: the old query searches for “going”")

    // MARK: Question terms
    let terms = Recall.terms(question)
    check(!terms.contains("going") && !terms.contains("what"), "filler and question words are dropped: \(terms)")
    check(terms.first == "midterm", "the owner's own word stays first")
    check(terms.contains("exam") && terms.contains("test") && terms.contains("quiz"), "midterm also searches exam, test and quiz")
    check(Recall.terms("When is the homework due?").contains("assignment"), "homework also searches assignment")
    check(Recall.terms("um what").isEmpty == false, "a question of only filler still searches something")

    let hits = vault.lexical(terms: terms, limit: 150).map(\.id)
    check(hits.prefix(3).contains { examIDs.contains($0) }, "an exam line ranks in the top 3")
    check(vault.lexical(terms: ["\"exam\" OR x"], limit: 5).count <= 5, "quotes and operators in terms are stripped")

    // MARK: Passages
    func source(_ rec: Entry, _ lines: [Entry], topics: [ClosedRange<Double>] = []) -> Recall.Source {
      Recall.Source(id: rec.id, date: rec.captured!, lines: lines.map {
        Recall.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, text: $0.text)
      }, topics: topics)
    }
    let sources = [source(lecture, lectureLines), source(hangout, hangoutLines)]
    let picked = Recall.gather(hits: hits, sources: sources, window: nil, budget: 4_500)
    check(picked.contains { $0.recording == lecture.id }, "the lecture is read")
    let lectureBytes = picked.filter { $0.recording == lecture.id }.reduce(0) { $0 + Recall.cost(sources[0].lines, $1.range) }
    check(lectureBytes >= 1_800, "the lecture gets five minutes either side of the match (\(lectureBytes) bytes)")
    let read = Set(picked.filter { $0.recording == lecture.id }.flatMap { Array($0.range) }.map { lectureLines[$0].id })
    check(examIDs.isSubset(of: read), "every exam line, including the formula sheet exchange, is read")
    let bytes = picked.reduce(0) { total, p in
      let lines = p.recording == lecture.id ? sources[0].lines : sources[1].lines
      return total + Recall.cost(lines, p.range)
    }
    check(bytes <= 4_500, "passages stay inside the budget (\(bytes) bytes)")
    let text = picked.first { $0.recording == lecture.id }!.range.map { Recall.render(sources[0].lines[$0]) }.joined(separator: "\n")
    check(text.contains("[25:00] Speaker 1: Okay, about the exam next Thursday. It covers chapters four through seven."), "passages carry timestamps and speakers")

    // A conversation that holds the matches is read whole when it fits.
    let topical = source(lecture, lectureLines, topics: [0...1_419, 1_420...1_700, 1_701...3_000])
    let whole = Recall.gather(hits: hits, sources: [topical], window: nil, budget: 8_000)
    check(whole.count == 1 && whole[0].whole, "the exam conversation is read whole")
    check(whole[0].range == 71...85, "whole conversation covers exactly its range (\(whole[0].range))")
    let tight = Recall.gather(hits: hits, sources: [topical], window: nil, budget: 700)
    check(!tight.isEmpty && !tight[0].whole && Recall.cost(topical.lines, tight[0].range) <= 700, "a tight budget falls back to the densest stretch")
    check(tight.flatMap { Array($0.range) }.contains(75), "the densest stretch keeps the exam line")

    // MARK: Time windows
    let today = Recall.window("What did we cover in class today?", now: now, calendar: calendar)!
    check(today.contains(lecture.captured!) && !today.contains(hangout.captured!), "today covers this morning only")
    let yesterday = Recall.window("what did Sam say yesterday", now: now, calendar: calendar)!
    check(yesterday.contains(hangout.captured!), "yesterday covers lunch")
    let tuesday = Recall.window("What was Tuesday's lecture about?", now: now, calendar: calendar)!
    check(calendar.component(.weekday, from: tuesday.start) == 3 && calendar.component(.day, from: tuesday.start) == 15, "Tuesday means this week's Tuesday")
    let lastThursday = Recall.window("what happened last thursday", now: now, calendar: calendar)!
    check(calendar.component(.day, from: lastThursday.start) == 10, "last Thursday on a Thursday means a week ago")
    check(Recall.window("What's on my midterm?", now: now, calendar: calendar) == nil, "no period, no window")
    check(Recall.window("this morning", now: now, calendar: calendar)!.contains(lecture.captured!), "this morning covers 10 am")

    // With a period, that period's recordings come first even when the words don't match.
    let broad = Recall.gather(hits: [], sources: sources, window: today, budget: 3_000)
    check(!broad.isEmpty && broad.allSatisfy { $0.recording == lecture.id }, "today's class is read without a word match")
    let offPeriod = Recall.gather(hits: hits.filter { !examIDs.contains($0) }, sources: sources, window: yesterday, budget: 3_000)
    check(offPeriod.allSatisfy { $0.recording == hangout.id }, "matches outside the period are ignored")

    // MARK: Who was talking
    let main = Recall.dominant(sources[0].lines)
    check(main?.speaker == "Speaker 1" && (main?.share ?? 0) > 0.9, "the lecturer is the dominant speaker")
    check(Recall.dominant(sources[1].lines) == nil, "a short back-and-forth has no dominant speaker")
    check(Recall.stamp(3_725) == "1:02:05" && Recall.stamp(59.9) == "0:59", "timestamps format")

    // MARK: Advice and feedback
    // Owner report: "in my social life, what are some things that I can improve on?" matched no
    // words, had no period, and Memo said it couldn't find specific suggestions.
    let advice = "in my social life, what are some things that I can improve on?"
    check(Evidence.reflective(advice), "an improvement question asks for judgement")
    check(Evidence.reflective("How do I come across in meetings?") && Evidence.reflective("Any feedback on how I talk to Sam?"), "feedback questions ask for judgement")
    check(!Evidence.reflective("What's due soon?") && !Evidence.reflective("What did Sam say about the trip?")
          && !Evidence.reflective("What should I study to improve for the midterm?"), "factual and date questions don't")
    check(Recall.gather(hits: [], sources: sources, window: nil, budget: 3_000).isEmpty, "before: no match and no period read nothing")
    let wide = Recall.gather(hits: [], sources: sources, window: nil, budget: 3_000, broad: true)
    check(Set(wide.map(\.recording)) == Set(sources.map(\.id)), "broad reads recent recordings without a match")
    check(wide.first?.recording == sources.max { $0.date < $1.date }?.id, "broad reads the newest first")
    let mixed = Recall.gather(hits: hits.filter { !examIDs.contains($0) }, sources: sources, window: nil, budget: 3_000, maxRecordings: 2, broad: true)
    check(mixed.first?.recording == hangout.id && Set(mixed.map(\.recording)).count == 2, "matches still come first")
    let judge = Prompts.memo(now: now, timeZone: calendar.timeZone, hasEvidence: true, reflective: true)
    check(judge.contains("asks for your judgement") && judge.contains("two or three specific"), "judgement questions get the reasoning instruction")
    check(!Prompts.memo(now: now, timeZone: calendar.timeZone, hasEvidence: true).contains("asks for your judgement"), "factual questions don't")

    // MARK: Model labels
    check(ModelLabel.name("gpt-6-luna") == "GPT-6 Luna", "gpt-6-luna reads GPT-6 Luna")
    check(ModelLabel.name("gpt-5.1-codex-mini") == "GPT-5.1 Codex Mini", "dotted versions stay")
    check(ModelLabel.name("claude-opus-5-5") == "Claude Opus 5.5", "split versions join")
    check(ModelLabel.name("openai/gpt-4o") == "GPT-4o" && ModelLabel.name("llama3.2:3b") == "llama3.2:3b", "paths and tags")

    print("Recall passed")
  }
}
