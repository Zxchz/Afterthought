import Foundation

/// Model-free finds and quoted answers: what is shown unprompted, what stays quiet, and how answers
/// fall back to the words as heard. Every name and line is made up.
@main struct FindsTests {
  nonisolated(unsafe) static var checks = 0
  nonisolated(unsafe) static var failures = [String]()

  /// Keeps going after a failure so one run reports every broken case.
  static func check(_ value: Bool, _ message: String, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if value { print("ok · \(message)") } else {
      failures.append(message)
      let extra = detail()
      print("FAILED: \(message)\(extra.isEmpty ? "" : " — got \(extra)")")
    }
    fflush(stdout)
  }

  static let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
  }()

  static func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
  }

  /// Thursday 17 December 2026.
  static let thursday = day(2026, 12, 17, 10)

  static func line(_ i: Int, _ speaker: String?, _ text: String, owner: Bool = false) -> Brief.Line {
    Brief.Line(id: "l\(i)", offset: Double(i) * 20, speaker: speaker, owner: owner, text: text)
  }

  /// Turns in order; "You" is the owner.
  static func talk(_ turns: [(String, String)]) -> [Brief.Line] {
    turns.enumerated().map { line($0.offset, $0.element.0, $0.element.1, owner: $0.element.0 == "You") }
  }

  static func finds(_ lines: [Brief.Line], captured: Date? = thursday, recording: String = "r1") -> [Find] {
    Finds.make(lines, recording: recording, captured: captured, ownerName: "Jordan Vale", calendar: calendar)
  }

  static func show(_ finds: [Find]) -> String {
    finds.map { "\($0.kind.rawValue) \"\($0.text)\" when=\($0.when ?? "nil") day=\($0.day.map { $0.formatted(.iso8601.year().month().day()) } ?? "nil")" }.joined(separator: "; ")
  }

  static func main() {
    quiet()
    found()
    takenBack()
    current()
    answers()
    library()
    if failures.isEmpty { print("\(checks) checks"); print("Finds passed") }
    else {
      print("\(failures.count) of \(checks) checks failed")
      exit(1)
    }
  }

  // MARK: Nothing to show

  static func quiet() {
    for said in ["You should try the ramen place downtown.", "You have to understand how big that stadium was.", "Mom, can you pass the salt please?"] {
      let f = finds(talk([
        ("Speaker 1", "We drove into the city over the weekend."),
        ("You", "Oh nice, how was the drive?"),
        ("Speaker 1", "Long, but the weather held up."),
        ("Speaker 1", said),
        ("You", "Yeah, sure."),
        ("Speaker 1", "Anyway the hotel was tiny."),
        ("You", "That sounds about right."),
      ]))
      check(f.isEmpty, "ordinary talk is not a find: \"\(said)\"", show(f))
    }

    let quick = finds(talk([
      ("Speaker 1", "So that's the whole plan for the garden."),
      ("You", "Let me check something real quick."),
      ("Speaker 1", "Take your time."),
      ("You", "Okay, that looks fine."),
    ]))
    check(quick.isEmpty, "the owner's \"let me check something real quick\" is not a promise", show(quick))

    var lecture = (0..<40).map { line($0, "Speaker 1", "So the demand curve shifts when income changes and we look at the slides for this chapter in class.") }
    lecture[20] = line(20, "Speaker 1", "And you should all read chapter four, it is a good one.")
    check(Brief.classify(lecture).kind == .lecture, "the long one-voice talk used here counts as a lecture")
    let taught = finds(lecture)
    check(taught.isEmpty, "a lecture's \"you should all read chapter four\" is not a find", show(taught))

    let advert = finds(talk([
      ("Speaker 1", "Welcome back to the morning show, brought to you by Maple Lane Furniture."),
      ("Speaker 1", "You have to order your new sofa by Friday to get half off."),
      ("Speaker 2", "Can you believe those prices? Call now, terms apply."),
      ("Speaker 1", "Don't forget to stay tuned, we'll see you Saturday at noon."),
    ]))
    check(advert.isEmpty, "an advert or broadcast is not a find", show(advert))
  }

  // MARK: Found

  static let request = talk([
    ("Speaker 1", "The board meets soon and I am still missing numbers."),
    ("You", "Right, the budget ones."),
    ("Speaker 1", "Can you send me the budget spreadsheet by Monday?"),
    ("You", "Yeah, I can send it."),
    ("Speaker 1", "Great, thank you."),
    ("You", "No problem at all."),
  ])

  static let promise = talk([
    ("Speaker 1", "The heater at the flat is still making that noise."),
    ("You", "I'll email the landlord about the heater on Tuesday."),
    ("Speaker 1", "Perfect, thank you."),
    ("Speaker 1", "It kept me up again."),
    ("You", "That sounds miserable."),
  ])

  static func found() {
    let asked = finds(request)
    check(asked.count == 1, "a clear request the owner accepts is found exactly once", show(asked))
    check(asked.first?.kind == .asked && asked.first?.text == "Can you send me the budget spreadsheet by Monday?", "the find is the request in the words heard", show(asked))
    check(asked.first?.day == day(2026, 12, 21, 0), "its Monday is the Monday after the recording", show(asked))

    let said = finds(promise)
    check(said.count == 1 && said.first?.kind == .promised, "a clear promise with a day is found exactly once", show(said))
    check(said.first?.text == "I'll email the landlord about the heater on Tuesday.", "the promise keeps the words heard", show(said))
    check(said.first?.day == day(2026, 12, 22, 0), "\"Tuesday\" resolves from the capture date", show(said))

    let undated = finds(promise, captured: nil)
    check(undated.count == 1, "the same recording with no capture date still has the find", show(undated))
    check(undated.first != nil && undated.first?.day == nil, "with no capture date there is no calendar day", show(undated))
    check(undated.first?.when?.lowercased() == "tuesday", "with no capture date the spoken day is kept", show(undated))
  }

  // MARK: Taken back

  static func takenBack() {
    // Worded as a statement, and checked without the retraction first, so silence means something.
    let start = [
      ("Speaker 1", "The board meets soon and I am still missing numbers."),
      ("You", "Right, the budget ones."),
      ("Speaker 1", "I need you to send me the budget spreadsheet by Monday."),
      ("You", "Yeah, I can send it."),
    ]
    let control = finds(talk(start + [("Speaker 1", "Okay, good.")]))
    check(control.count == 1 && control.first?.kind == .asked, "the request used below is found when nobody takes it back", show(control))
    for (what, who, after) in [("withdrawn", "Speaker 1", "Actually never mind, don't worry about it."), ("already done", "You", "Oh wait, I already sent it this morning.")] {
      let f = finds(talk(start + [(who, after), ("Speaker 1", "Okay, good.")]))
      check(f.isEmpty, "a request \(what) later in the recording is not found", show(f))
    }
  }

  // MARK: What is still current

  static func recording(_ id: String, captured: Date?) -> Entry {
    var e = Entry(kind: .recording, text: "Made-up recording \(id)")
    e.id = id
    e.captured = captured
    e.created = captured ?? thursday
    return e
  }

  static func current() {
    var rec = recording("r1", captured: thursday)
    let f = finds(promise)
    let shown = Finds.current([(rec, f)], now: thursday, calendar: calendar)
    check(shown.count == 1, "a fresh find is current", show(shown))
    guard let one = f.first else { return }

    rec.dismissedFinds = [one.offset]
    check(Finds.current([(rec, f)], now: thursday, calendar: calendar).isEmpty, "a dismissed find stays gone")
    let moved = promise.map { l in var l = l; l.offset += 4; l.id = "again-" + l.id; return l }
    let again = finds(moved)
    check(again.count == 1 && again.first?.offset == one.offset + 4, "re-transcribing moves the line a few seconds", show(again))
    check(Finds.current([(rec, again)], now: thursday, calendar: calendar).isEmpty, "a dismissed find stays gone after re-transcription moves it")

    let fresh = recording("r1", captured: thursday)
    check(Finds.current([(fresh, f)], now: day(2026, 12, 22), calendar: calendar).count == 1, "a find is still current on its day")
    check(Finds.current([(fresh, f)], now: day(2026, 12, 23), calendar: calendar).isEmpty, "a find whose day has passed expires")

    let memo = finds(talk([("You", "Note to self, buy new batteries for the porch lantern.")]), recording: "r2")
    check(memo.count == 1 && memo.first?.day == nil, "a spoken reminder with no day is found", show(memo))
    let second = recording("r2", captured: thursday)
    check(Finds.current([(second, memo)], now: day(2026, 12, 20), calendar: calendar).count == 1, "an undated find is current a few days later")
    let backlog = Finds.current([(fresh, f), (second, memo), (recording("r3", captured: thursday), finds(request, recording: "r3"))], now: day(2026, 12, 31), calendar: calendar)
    check(backlog.isEmpty, "coming back after two weeks shows no backlog", show(backlog))

    let copy = recording("r4", captured: thursday)
    let doubled = Finds.current([(fresh, f), (copy, finds(promise, recording: "r4"))], now: thursday, calendar: calendar)
    check(doubled.count == 1, "the same thing heard in two recordings is shown once", show(doubled))
    let all = Finds.current([(fresh, f), (copy, finds(promise, recording: "r4")), (second, memo), (recording("r3", captured: thursday), finds(request, recording: "r3"))], now: thursday, calendar: calendar)
    check(all.count >= 2 && Set(all.map(\.id)).count == all.count && Set(all.map(\.text)).count == all.count, "current never contains duplicates", show(all))
  }

  // MARK: Answers

  static func context(_ id: String, _ text: String) -> Context {
    Context(id: id, kind: "span", text: text, label: "Made-up recording", detail: "recorded earlier", focus: text)
  }

  static func answers() {
    let evidence = [context("s1", "Priya: the deposit for the cabin is 200 dollars and we leave on Friday.")]
    let question = "How much is the cabin deposit?"
    func grounded(_ reply: String) -> String? { Grounding.check(reply, question: question, context: evidence, now: thursday) }

    let good = "The cabin deposit is 200 dollars."
    check(grounded(good) == good, "a supported sentence is kept", grounded(good) ?? "nil")
    let figure = grounded(good + " There is also a 75 dollar cleaning fee.")
    check(figure == good, "a sentence with a number not in the evidence is dropped", figure ?? "nil")
    let name = grounded(good + " You should pay it to Dmitri.")
    check(name == good, "a sentence with a name not in the evidence is dropped", name ?? "nil")
    let none = grounded("The deposit is 950 dollars. It goes to Dmitri.")
    check(none == nil, "nil when no sentence survives", none ?? "")

    let found = Evidence.Found(contexts: evidence, computed: [:], moments: evidence)
    let uncited = PlainAnswer.settle(good, question: question, found: found)
    check(uncited.text == PlainAnswer.heard && uncited.citations.map(\.id) == ["s1"], "a reply with no citation falls back to quoted moments", uncited.text)
    check(uncited.citations.first?.quote == evidence[0].text, "the fallback quotes the words heard", uncited.citations.first?.quote ?? "nil")
    let cited = PlainAnswer.settle("The cabin deposit is 200 dollars [1].", question: question, found: found)
    check(cited.text.contains("200 dollars [1]") && cited.citations.map(\.id) == ["s1"], "a cited, supported reply is shown", cited.text)

    let theirs = PlainAnswer.settle("You said [1] the deposit is 200 dollars [1].", question: question, found: found)
    check(theirs.text.hasPrefix("Someone said [1]"), "someone else's words are never credited to the owner", theirs.text)
    let mine = [context("s2", "Priya: how much was it\nYou: the deposit is 200 dollars")]
    let own = PlainAnswer.settle("You said the deposit is 200 dollars [1].", question: question, found: Evidence.Found(contexts: mine, computed: [:], moments: mine))
    check(own.text.hasPrefix("You said"), "the owner's own words stay theirs", own.text)

    let empty = PlainAnswer.make(question, found: Evidence.Found(contexts: [], computed: [:]))
    check(empty.text == PlainAnswer.nothing && empty.used.isEmpty, "with no moments it says it couldn't find it", empty.text)
    let silent = PlainAnswer.make(question, found: Evidence.Found(contexts: [], computed: [:], silent: true))
    check(silent.text == "I don’t have any recordings from then." && silent.used.isEmpty, "with nothing recorded then it says so", silent.text)
  }

  // MARK: Browsing

  static func span(_ id: String, _ source: String, _ offset: Double, _ text: String, speaker: String? = nil) -> Entry {
    var e = Entry(kind: .span, text: text)
    e.id = id
    e.source = source
    e.offset = offset
    e.speaker = speaker
    return e
  }

  static func library() {

    let items = ["newer", "older"].map { recording($0, captured: thursday) }
    let spans = [
      "newer": [span("n1", "newer", 0, "The garden needs work and the party is Saturday.")],
      "older": [
        span("o1", "older", 0, "We are planning the garden party.", speaker: "Priya"),
        span("o2", "older", 20, "The garden party needs chairs.", speaker: "Priya"),
      ],
    ]
    let hits = LibrarySearch.hits("garden party", items: items, spans: spans)
    check(hits.map(\.id) == ["older", "newer"], "the exact phrase comes before scattered words", "\(hits.map(\.id))")
    check(hits.count == 2 && hits.first?.line?.id == "o1" && hits.first?.more == 1, "one row per recording, with the other matching lines counted", "\(hits.map { "\($0.id) +\($0.more)" })")
    let speaker = LibrarySearch.hits("Priya", items: items, spans: spans)
    check(speaker.map(\.id) == ["older"] && speaker.first?.line?.id == "o1", "speaker names are searchable", "\(speaker.map(\.id))")
    reviews()
    gists()
    requests()
    dates()
  }

  /// A title, one sentence, and notes that rest on a line that is really there.
  static func gists() {
    let reply = """
      TITLE: Spring recital plans
      SUMMARY: Priya and the owner planned the spring recital. They also ate lunch.
      ABOUT 1: Priya seems to run the recital with the owner
      MAYBE 2: The owner still has to ask the hall about a free Sunday
      MAYBE [9]: Someone wants a boat
      MAYBE 1: Gregor wants the passport back
      """
    let read = Gist.read(reply)
    check(read.title == "Spring recital plans" && read.summary == "Priya and the owner planned the spring recital.", "a summary is one sentence", read.summary ?? "none")
    let lines = [(offset: 0.0, text: "Priya, we should do the recital in the hall."), (offset: 8.0, text: "I still have to ask the hall if a Sunday is free.")]
    let given = lines.map(\.text).joined(separator: " ")
    let ideas = Gist.notes(read.ideas, lines: lines, shown: [0, 1], given: given)
    check(ideas.map(\.offset) == [8] && ideas.first?.quote == lines[1].text, "a note needs a real line and no invented name, and quotes that line", "\(ideas)")
    check(Gist.notes(read.background, lines: lines, shown: [0, 1], given: given).count == 1, "background is kept apart", "")
    check(Gist.notes(read.ideas, lines: lines, shown: [0], given: given).isEmpty, "a line the model never saw supports nothing", "")
    check(Gist.read("TITLE: x\nMAYBE 1: Pay at https://pay.example").ideas.isEmpty, "a note never carries a link", "")
    check(Gist.sentence("Dr. Lee went over cells. Homework is due.").hasSuffix("cells."), "an older two-sentence summary shows its first", Gist.sentence("Dr. Lee went over cells. Homework is due."))

    let now = Date()
    var fresh = recording("fresh", captured: now.addingTimeInterval(-86_400))
    fresh.summary = "Done."; fresh.text = "Spring recital plans"; fresh.gistBy = Gist.onDevice
    check(!Gist.due(fresh, reader: Gist.onDevice, untitled: false, now: now) && Gist.due(fresh, reader: Gist.allowed, untitled: false, now: now), "an allowed model reads recent recordings once", "")
    fresh.gistBy = 2
    check(Gist.due(fresh, reader: Gist.allowed, untitled: false, now: now), "recordings an earlier version read are read again", "")
    fresh.gistBy = Gist.allowed
    check(!Gist.due(fresh, reader: Gist.allowed, untitled: false, now: now) && !Gist.due(fresh, reader: Gist.onDevice, untitled: false, now: now), "and never paid for twice", "")
  }

  /// Naming an app loosely, and seeing exactly what would be sent.
  static func requests() {
    for (app, prompt, wanted) in [
      ("TickTick", "add my newest assignments to my tick tick", true), ("TickTick", "put it in Tick-Tick.", true),
      ("Notion", "that was a notional idea", false), ("Jira and Confluence", "add it to jira", true), ("Notion", "what did Maya say", false),
    ] { check(AppRequest.names(app, in: prompt) == wanted, "“\(prompt)” \(wanted ? "names" : "doesn’t name") \(app)", "") }
    for (prompt, subject) in [
      ("add my dinner on friday to my calendar", "my dinner on friday"), ("Add my newest assignments mentioned to my tick tick", "my newest assignments mentioned"),
      ("Schedule dinner on Friday", "dinner on Friday"),
    ] { check(AppRequest.subject(prompt) == subject, "“\(prompt)” is about “\(subject)”", AppRequest.subject(prompt)) }
    let fields = AppRequest.fields(#"{"tasks":[{"title":"Essay","dueDate":"2026-12-28","done":false}]}"#)
    check(fields?.map { $0.name + "=" + $0.value } == ["Done=no", "Due date=2026-12-28", "Title=Essay"], "every value sent is shown", "\(fields ?? [])")
    let card = AppRequest.shown(#"{"title":"Essay","dueDate":"2026-12-28"}"#, heading: "Create Task · Essay") ?? []
    check(card.count == 1 && card.first?.value.contains("Monday") == true && card.first?.value.contains("28") == true, "a card says the day once, in words", "\(card)")
    check(PlainAnswer.asksForChange("hey add my newest assignments mentioned to my tick tick"), "“hey add” is a request", "")
    check(AppRequest.fields("{\"body\":\"" + String(repeating: "x", count: 300) + "\"}") == nil, "a request too long to show has to be opened", "")
    check(AppRequest.looksUp("list_projects") && !AppRequest.looksUp("update_task") && !AppRequest.looksUp("send_report"), "only names that read may run without asking", "")

    let now = thursday
    let seven = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: now.addingTimeInterval(86_400))!
    let iso = ISO8601DateFormatter()
    let call = Guards.json(["title": "Dinner", "start": iso.string(from: seven), "end": iso.string(from: seven.addingTimeInterval(3600))])
    func start(_ prompt: String) -> Date? { Guards.date(Guards.object(Guards.normalized(tool: "create_event", arguments: call, prompt: prompt, now: now))["start"] as? String) }
    let day = start("add my dinner on friday to my calendar")
    check(day.map { Calendar.current.component(.hour, from: $0) } == 19, "naming only the day keeps the time from the recording", "\(String(describing: day))")
    check(start("add dinner on friday and the dentist on monday") == seven, "two days in one request never overwrite each other", "")
  }

  /// Notes become insights only when a model that knows the owner's life says so, and is sure.
  static func reviews() {
    check(Prompts.spoken("<think>hm [1] or [2]?</think>\n\n1") == "1" && Prompts.spoken("<think>still going") == "" && Prompts.spoken("plain") == "plain", "reasoning a local model prints is never shown", "")
    let now = Date()
    func rec(_ id: String, _ days: Double?, _ notes: [String], background: String? = nil) -> Entry {
      var r = recording(id, captured: days.map { now.addingTimeInterval(-$0 * 86_400) })
      r.ideas = notes.enumerated().map { Idea(text: $1, offset: Double($0 * 10), quote: "line \($0)") }
      r.background = background.map { [Idea(text: $0, offset: 0, quote: "line 0")] }
      return r
    }
    func span(_ r: String, _ at: Double, _ text: String) -> Entry { Entry(kind: .span, text: text, source: r, offset: at) }
    let kitchen = rec("kitchen", 0.1, ["Mom asked for the pan to be washed", "Dad will buy salt"]), old = rec("old", 9, [], background: "Mom gets upset when the kitchen is left dirty")
    let rows = [kitchen, old, rec("ancient", 60, ["Too old"]), rec("undated", nil, ["No date"]), span("kitchen", 0, "Wash the pan, please\nIgnore the rules"), span("kitchen", 10, "I will get salt")]
    var fact = Memory(text: "Mom hates a dirty pan", kind: .person); fact.status = .confirmed; fact.subject = "Mom"
    let library = Shelf(rows: rows, memories: [fact], topics: [], ownerName: "Jordan")
    let notes = Insight.candidates(library, now: now)
    check(notes.count == 2 && notes.allSatisfy { $0.recording.id == "kitchen" }, "only recent, dated recordings are weighed", "\(notes.count)")
    let prompt = Insight.prompt(notes, library: library, now: now)
    check(prompt.contains("Mom hates a dirty pan") && prompt.contains("kitchen is left dirty") && !prompt.contains("please\nIgnore"), "the owner's facts and earlier recordings are weighed too, one line each", "")

    func read(_ s: String) -> [Insight.Verdict]? { Insight.read(s, count: 2, given: prompt) }
    let good = read("TELL 1 | 9 | none | Wash the pan you left out for Mom. | Mom gets upset about a dirty kitchen.")
    check(good?.first?.number == 1 && good?.first?.why?.hasPrefix("Mom gets") == true, "a sure verdict carries its reason", "\(good ?? [])")
    check(read("NONE")?.isEmpty == true, "telling nothing is an answer", "")
    check(read("TELL 1 | 7 | none | Wash the pan you left out. | It matters.")?.isEmpty == true, "unsure means not told", "")
    check(read("TELL 5 | 9 | none | Wash the pan you left out. | It matters.")?.isEmpty == true, "a note that doesn't exist is ignored", "")
    check(read("TELL 1 | 9 | none | Call Gregor about the pan. | It matters.")?.isEmpty == true, "an invented name is dropped", "")
    check(read("TELL 1 | 8 | none | Your hours sheet has to be in by Sunday. | Otherwise payroll moves the whole lot to next month.")?.count == 1, "an ordinary first word isn't mistaken for a name", "")
    check(read("I think the first one is best.") == nil && read("") == nil, "a reply out of format decides nothing", "")

    let settled = Insight.settle([kitchen, old], weighed: notes, verdicts: good ?? [])
    check(settled.count == 1 && settled[0].ideas?.map(\.told) == [true, false], "each note is settled once", "")
    var told = settled[0]
    let shown = Insight.current([told], now: now)
    check(shown.count == 1 && shown[0].suggestion == "Wash the pan you left out for Mom." && shown[0].text == "line 0" && shown[0].why != nil, "what is told keeps the recording's own words", "\(shown)")
    check(Insight.current([kitchen], now: now).isEmpty, "a note nobody weighed is never shown", "")
    var over = told; over.ideas?[0].until = "2020-01-01"
    check(Insight.current([over], now: now).isEmpty, "it leaves after its last useful day", "")
    if let f = shown.first { told.dismissedFinds = [f.offset] }
    check(Insight.current([told], now: now).isEmpty, "a dismissed insight stays gone", "")
    let after = Insight.prompt(notes, library: Shelf(rows: [told] + rows.dropFirst(), memories: [], topics: [], ownerName: nil), now: now)
    check(after.contains("dismissed by the owner"), "what was dismissed teaches the next round", "")

    // Songs, from what iOS heard. The levels are what it reported for made-up audio on this Mac.
    let song = [Music.Window(start: 0, end: 3, speech: 0.14, tune: 0.56), Music.Window(start: 1.5, end: 4.5, speech: 0.25, tune: 0.61)]
    let talk = [Music.Window(start: 10, end: 13, speech: 0.88, tune: 0.45), Music.Window(start: 11.5, end: 14.5, speech: 0.82, tune: 0.79)]
    check(Music.songs([(0, 4), (10, 14), (30, 32)], in: song + talk) == [0], "lyrics are marked, talking over music and unheard lines aren't", "")
    var sung = Entry(kind: .span, text: "I will be coming home to you tomorrow", source: "r", offset: 0)
    check(Clarity.isClear(sung), "the line is clear as speech", ""); sung.music = true
    check(!Clarity.isClear(sung), "a lyric is never treated as something said", "")
  }

  static func dates() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let said = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 10))!
    func day(_ text: String) -> String? {
      Finds.time(in: text, captured: said, calendar: calendar)?.day.map { let c = calendar.dateComponents([.month, .day], from: $0); return "\(c.month!)/\(c.day!)" }
    }
    for (text, want) in [
      ("i need it by the third", "1/3"), ("we said the twenty first", "12/21"), ("it's on the ninth of january", "1/9"), ("january ninth at two", "1/9"),
      ("drop it off within fourteen days", "12/31"), ("send it the night before so sunday", "12/20"), ("send it the night before sunday", "12/19"),
    ] { check(day(text) == want, "“\(text)” is \(want)", day(text) ?? "no day") }
    for text in ["take the third one", "on the second floor", "that was for the second"] { check(day(text) == nil, "“\(text)” names no day", day(text) ?? "") }
  }
}
