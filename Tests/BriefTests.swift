import Foundation

/// Model-free recording kind and spoken day parsing, on synthetic transcripts.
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
    let lecture = (0..<60).map { i in
      line(i, "Speaker 1", "So the demand curve shifts when income changes and we look at the slides for chapter four today.")
    }
    let kind = Brief.classify(lecture)
    check(kind.kind == .lecture, "a long talk by someone else with classroom words is a class (\(kind.kind))")
    check(kind.dominant == "Speaker 1" && (kind.share ?? 0) > 0.9, "the main speaker and their share are kept")

    func when(_ text: String, _ captured: Date = thursday) -> Date? {
      Brief.when(text.lowercased(), captured: captured, calendar: calendar)?.date
    }
    let next = Brief.when("the midterm is next thursday", captured: thursday, calendar: calendar)
    check(next?.date == day(2026, 12, 24, 0), "\"next Thursday\" said on a Thursday is a week later")
    check(next?.phrase == "Next thursday", "the date keeps its phrase")
    check(when("a quiz on Tuesday") == day(2026, 12, 22, 0), "\"Tuesday\" said on a Thursday is the coming Tuesday")
    // The same words on a Friday: next Thursday is six days later, not thirteen.
    let friday = when("The midterm is next Thursday", day(2026, 12, 18, 1))
    check(friday == day(2026, 12, 24, 0), "\"next Thursday\" said on a Friday is the coming Thursday (\(String(describing: friday)))")
    check(when("The midterm is next Wednesday", day(2026, 12, 14, 9)) == day(2026, 12, 23, 0), "\"next Wednesday\" said on a Monday is in the following week")
    check(when("Dinner on Saturday at six") == day(2026, 12, 19, 0), "Saturday is two days after Thursday")
    check(when("the interview prep in two weeks") == day(2026, 12, 31, 0), "\"in two weeks\" counts from the recording")
    check(when("My birthday is October 30th") == day(2027, 10, 30, 0), "a month and day already past means next year")
    check(when("Rent is due 1/5") == day(2027, 1, 5, 0), "1/5 in December is next January")
    check(when("Last Monday's game was great") == nil, "\"last Monday\" is past")
    check(when("call the dentist tomorrow") == day(2026, 12, 18, 0), "tomorrow is the next day")
    let ordinal = when("The competition is on Saturday the tenth", day(2026, 12, 15, 16))
    check(ordinal == day(2027, 1, 10, 0), "\"Saturday the tenth\" uses the day number (\(String(describing: ordinal)))")

    // Conversation without diarization, a note to self and a meeting.
    let chat = [line(0, nil, "Can you believe how cold it is?"), line(1, nil, "I had a meeting today that ran way over.")]
    check(Brief.classify(chat).kind == .recording, "unlabelled small talk stays a plain recording")
    let note = [line(0, "You", "Remember to buy batteries and call the dentist tomorrow about the appointment.", owner: true)]
    check(Brief.classify(note).kind == .note, "only the owner talking is a note to self")
    let meeting = (0..<30).map { i in
      line(i, "Speaker \(i % 3 + 1)", "On the agenda the launch timeline and budget for the client, plus action items for the sprint.")
    }
    check(Brief.classify(meeting).kind == .meeting, "three speakers with meeting words is a meeting")
    print("Brief passed")
  }
}
