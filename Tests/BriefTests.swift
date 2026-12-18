import Foundation

/// Model-free recording briefs: kind, dates heard, asks and promises, on synthetic transcripts.
@main struct BriefTests {
  static func check(_ value: Bool, _ message: String) {
    guard value else { fatalError("FAILED: \(message)") }
    print("ok · \(message)")
    fflush(stdout)
  }

  static var calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
  }()

  static func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
  }

  static func line(_ i: Int, _ speaker: String?, _ text: String, owner: Bool = false) -> Brief.Line {
    Brief.Line(id: "l\(i)", offset: Double(i) * 20, speaker: speaker, owner: owner, text: text)
  }

  static func main() {
    // Thursday 17 December 2026, a class.
    let thursday = day(2026, 12, 17, 10)
    var lecture = (0..<60).map { i in
      line(i, "Speaker 1", "So the demand curve shifts when income changes and we look at the slides for chapter four today.")
    }
    lecture[30] = line(30, "Speaker 1", "The midterm is next Thursday and it covers chapters four through seven.")
    lecture[31] = line(31, "Speaker 1", "Make sure you read chapter six before Tuesday, there will be a quiz on Tuesday.")
    lecture[40] = line(40, "Speaker 2", "Can you post the slides tonight?")
    lecture[41] = line(41, "You", "I'll email the professor about the extension.", owner: true)
    let brief = Brief.make(lecture, captured: thursday, calendar: calendar)!
    check(brief.kind == .lecture, "a long talk by someone else with classroom words is a class (\(brief.kind))")
    check(brief.dominant == "Speaker 1" && (brief.dominantShare ?? 0) > 0.9, "the main speaker and their share are kept")
    let midterm = brief.dates.first { $0.label == "Midterm" }
    check(midterm?.date == day(2026, 12, 24, 0), "\"next Thursday\" said on a Thursday is a week later")
    check(midterm?.offset == 600 && midterm?.when == "Next thursday", "the date keeps its time and phrase")
    let quiz = brief.dates.first { $0.label == "Quiz" }
    check(quiz?.date == day(2026, 12, 22, 0), "\"Tuesday\" said on a Thursday is the coming Tuesday")
    check(brief.asks.contains { $0.label.hasPrefix("Read chapter six") }, "\"make sure you read…\" is an ask (\(brief.asks.map(\.label)))")
    check(brief.asks.contains { $0.label.hasPrefix("Post the slides") }, "\"can you post…\" is an ask")
    check(brief.promises.map(\.label) == ["Email the professor about the extension"], "the owner's \"I'll email…\" is a promise")
    check(!brief.asks.contains { $0.line == "l41" }, "the owner's own lines are never asks")
    let digest = brief.digest { String(format: "%d:%02d", Int($0) / 60, Int($0) % 60) }
    check(digest.contains("Kind: class") && digest.contains("Midterm Next thursday [10:00]"), "the digest names the kind and dated items (\(digest))")
    check(digest.utf8.count <= 600, "the digest stays small")

    // The same words on a Friday: next Thursday is six days later, not thirteen.
    let friday = Brief.make([line(0, nil, "The midterm is next Thursday.")], captured: day(2026, 12, 18, 1), calendar: calendar)!
    check(friday.dates.first?.date == day(2026, 12, 24, 0), "\"next Thursday\" said on a Friday is the coming Thursday (\(String(describing: friday.dates.first?.date)))")
    let monday = Brief.make([line(0, nil, "The midterm is next Wednesday.")], captured: day(2026, 12, 14, 9), calendar: calendar)!
    check(monday.dates.first?.date == day(2026, 12, 23, 0), "\"next Wednesday\" said on a Monday is in the following week")

    // Conversation without diarization.
    let chat = [
      line(0, nil, "Can you believe how cold it is?"),
      line(1, nil, "I had a meeting today that ran way over."),
      line(2, nil, "Dinner on Saturday at six, does that work?"),
      line(3, nil, "Let's do the interview prep in two weeks."),
      line(4, nil, "My birthday is October 30th by the way."),
      line(5, nil, "Rent is due 1/5."),
      line(6, nil, "Last Monday's game was great."),
    ]
    let b = Brief.make(chat, captured: thursday, calendar: calendar)!
    check(b.kind == .recording, "unlabelled small talk stays a plain recording")
    check(!b.asks.contains { $0.line == "l0" }, "\"can you believe\" is not an ask")
    check(!b.dates.contains { $0.line == "l1" }, "a meeting that already happened is not coming up")
    check(b.dates.first { $0.label == "Dinner" }?.date == day(2026, 12, 19, 0), "Saturday is two days after Thursday")
    check(b.dates.first { $0.label == "Interview" }?.date == day(2026, 12, 31, 0), "\"in two weeks\" counts from the recording")
    check(b.dates.first { $0.label == "Birthday" }?.date == day(2027, 10, 30, 0), "a month and day already past means next year")
    check(b.dates.first { $0.label == "Rent" }?.date == day(2027, 1, 5, 0), "1/5 in December is next January")
    check(!b.dates.contains { $0.line == "l6" }, "\"last Monday\" is past")

    // A note to self and a meeting.
    let note = [line(0, "You", "Remember to buy batteries and call the dentist tomorrow about the appointment.", owner: true)]
    let n = Brief.make(note, captured: thursday, calendar: calendar)!
    check(n.kind == .note, "only the owner talking is a note to self")
    check(n.dates.first?.label == "Appointment" && n.dates.first?.date == day(2026, 12, 18, 0), "tomorrow's appointment is dated")
    check(n.asks.isEmpty, "a note to self has no asks from others")
    let meeting = (0..<30).map { i in
      line(i, "Speaker \(i % 3 + 1)", "On the agenda the launch timeline and budget for the client, plus action items for the sprint.")
    }
    check(Brief.make(meeting, captured: thursday, calendar: calendar)?.kind == .meeting, "three speakers with meeting words is a meeting")
    check(Brief.make([], captured: thursday, calendar: calendar) == nil, "no transcript, no brief")

    // Past dates are dropped.
    let old = [line(0, nil, "The exam is on December 3rd.")]
    check(Brief.make(old, captured: thursday, calendar: calendar)?.dates.isEmpty == true, "a date before the recording isn't coming up")

    // Home showed these on the synthetic library (Friday 18 December 2026), 18 December audit.
    let fridayClass = day(2026, 12, 18, 10)
    let econ = [
      line(0, "Speaker 1", "Okay everyone, let's get started. Today we're finishing elasticity and then I'll talk about the midterm."),
      line(1, "Speaker 1", "Now the exam. The midterm is next Thursday in this room, the usual time."),
      line(2, "Speaker 1", "Problem set five is due Tuesday before class. Make sure you read chapter seven before then."),
      line(3, "Speaker 1", "Yes, very similar. Do the practice exam on the course page, the answers go up Monday."),
      line(4, "You", "I'll email Professor Lee about getting an extension on problem set five.", owner: true),
      line(5, "Priya", "We need the drivetrain finished by next Wednesday so we have time to test."),
    ]
    let e = Brief.make(econ, captured: fridayClass, calendar: calendar)!
    let midterms = e.dates.filter { $0.label == "Midterm" }
    check(midterms.count == 1 && midterms[0].date == day(2026, 12, 24, 0), "a passing \"today… the midterm\" dates nothing; next Thursday does (\(midterms.map { $0.when ?? "" }))")
    check(!e.dates.contains { $0.label == "Exam" }, "a practice exam whose answers go up Monday is not an exam date")
    check(!e.dates.contains { $0.label == "Test" }, "\"time to test\" is not a test")
    check(e.dates.contains { $0.label == "Problem set" && $0.date == day(2026, 12, 22, 0) }, "the problem set is due Tuesday")
    check(e.asks.contains { $0.label == "Read chapter seven before Tuesday" }, "\"before then\" names the day said in the line (\(e.asks.map { $0.label }))")
    check(e.promises.contains { $0.label.hasPrefix("Email Professor Lee about getting an extension") && !$0.label.hasSuffix(" on") },
          "a long promise isn't cut mid-phrase (\(e.promises.map { $0.label }))")
    let ordinal = Brief.make([line(0, "Priya", "The regional competition is on Saturday the tenth at the convention center. The game starts at noon on Saturday the tenth.")],
                             captured: day(2026, 12, 15, 16), calendar: calendar)!
    check(ordinal.dates.first?.date == day(2027, 1, 10, 0), "\"Saturday the tenth\" uses the day number (\(String(describing: ordinal.dates.first?.date)))")
    print("Brief passed")
  }
}
