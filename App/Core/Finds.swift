import Foundation

/// One thing heard in a recording that is worth a few seconds later: a date still ahead, something
/// clearly asked of the owner, something they said they'd do, or a reminder they spoke to
/// themselves. A find is always the words as heard plus what is known about them. It never acts.
nonisolated struct Find: Identifiable, Hashable, Sendable {
  enum Kind: String, Sendable { case asked, promised, date, reminder, idea }
  var kind: Kind
  var recording: String
  /// The transcript line it came from, and where it is.
  var line: String
  var offset: Double
  /// The words as heard, without filler at the edges.
  var text: String
  /// A nearby line that says what "it" or "them" was, when the words need one.
  var context: String?
  /// What to do about it, when a language model suggested it. The words above are still the recording’s.
  var suggestion: String?
  /// The day it is about. Nil when none was said, or when the day of the recording isn't known.
  var day: Date?
  /// The spoken day, such as "Friday".
  var when: String?
  var speaker: String?
  /// False when the weekday could mean tomorrow or a week later: people say "tomorrow" for
  /// tomorrow, so "we play Monday" said on a Sunday is shown as said, without a date.
  var dayClear = true
  /// When it was recorded. Nil when the recorder didn't say.
  var heard: Date?
  /// False when nobody in the recording is known to be the owner, so it may not be about them.
  var sure = true
  /// Kept coarse on purpose: a dismissed find stays gone after the recording is transcribed again.
  var id: String { recording + "@" + String(Int(offset)) }
}

nonisolated extension Find {
  /// The words as a reminder: "I can email those over by Wednesday no problem" after "recent pay
  /// stubs" becomes "Email those over by Wednesday (recent pay stubs)". The owner can edit it.
  func reminder(from name: String? = nil) -> String {
    if let suggestion { return suggestion.trimmingCharacters(in: CharacterSet(charactersIn: " .")) }
    var words = text.replacingOccurrences(of: "’", with: "'")
    if kind != .date {
      let lead = #"^(?:um|uh|okay|ok|yeah|yes|yep|sure|so|and|oh|fine|well|actually|please|remind me to|note to self|i'll|i will|i can|i'm gonna|i'm going to|i am going to|i need to|i have to|i gotta|i've got to|i should|let me|can you|could you|would you|will you|i need you to|you need to|do me a favou?r and)\b[ ,]*"#
      while let r = words.range(of: lead, options: [.regularExpression, .caseInsensitive]), r.upperBound < words.endIndex { words.removeSubrange(r) }
      if let r = words.range(of: #"[ ,]+(?:no problem|okay|ok|for sure|please|thanks|no matter what|i promise)[.!]?$"#, options: [.regularExpression, .caseInsensitive]) { words.removeSubrange(r) }
    }
    words = words.trimmingCharacters(in: CharacterSet(charactersIn: " .,?"))
    if kind == .asked, let name { words = name + " asked: " + words } else { words = words.capitalizedFirst }
    if let context, Finds.vague(text.lowercased()) { words += " (" + context.trimmingCharacters(in: CharacterSet(charactersIn: " .,?")) + ")" }
    return String(words.prefix(160))
  }

  /// The day in words, never surer than what was said: both days a weekday could mean, and where the
  /// day came from when the words shown don't include it.
  var dayText: String? {
    guard let when else { return nil }
    let said = "“" + when.split(separator: " ").map { Brief.weekdays.contains($0.lowercased()) ? $0.capitalized : String($0) }.joined(separator: " ").capitalizedFirst + "”"
    guard let day else { return said + ", exact day unclear" }
    let style = Date.FormatStyle.dateTime.month(.wide).day()
    if !dayClear {
      guard let later = Calendar.current.date(byAdding: .day, value: 7, to: day) else { return said + ", exact day unclear" }
      return said + ", so " + day.formatted(style) + " or " + later.formatted(style)
    }
    let last = when.lowercased().split(separator: " ").last.map(String.init) ?? ""
    let shown = Finds.words((text + " " + (context ?? "")).lowercased()).contains(last)
    let simple = Brief.weekdays.contains(when.lowercased()) || when.lowercased() == "tomorrow"
    return day.formatted(style.weekday(.wide)) + (shown ? "" : simple ? ", from \(said) said nearby" : ", from what was said nearby")
  }

  /// Nine in the morning of the day it is about, or an hour from now when that is today.
  func due(now: Date = .now, calendar: Calendar = .current) -> Date? {
    guard dayClear, let day, let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) else { return nil }
    if nine > now { return nine }
    return calendar.isDate(day, inSameDayAs: now) ? now.addingTimeInterval(3_600) : nil
  }
}

/// Decides what in a recording is worth showing unprompted, without a language model. A phrase is
/// never enough. Each candidate needs evidence that it concerned the owner, that it still matters
/// once the conversation is over, and that it wasn't taken back. When that is missing, nothing is
/// shown: one wrong find costs more trust than several good ones earn.
nonisolated enum Finds {
  typealias Line = Brief.Line

  /// How far around a line a reply or an explanation can be, in lines.
  static let reach = 8
  /// How long a find with no known day stays useful after it was recorded.
  static let undatedDays = 7

  static func make(_ lines: [Line], recording: String, captured: Date?, ownerName: String?, calendar: Calendar = .current) -> [Find] {
    let room = Room(lines.filter { $0.clear && $0.text.count >= 3 }, captured: captured, ownerName: ownerName, calendar: calendar)
    guard !room.lines.isEmpty, !room.broadcast else { return [] }
    var out = [Find]()
    var seen = [String: Set<String>]()
    for i in room.lines.indices {
      guard let c = room.reminder(i) ?? room.promise(i) ?? room.request(i) ?? room.deadline(i) ?? room.event(i), !room.withdrawn(after: c.at) else { continue }
      let line = room.lines[c.at]
      let day = c.time?.day
      if let captured, let day, day < calendar.startOfDay(for: captured) { continue }
      var find = Find(kind: c.kind, recording: recording, line: line.id, offset: line.offset, text: tidy(line.text),
                      day: day, when: c.time?.phrase, speaker: c.speaker ?? line.speaker, dayClear: c.time?.clear ?? true, heard: captured, sure: c.sure)
      if let said = c.context { find.context = tidy(room.lines[said].text) }
      // An ask and the reply to it, or a date repeated a minute later, are one thing.
      if let same = out.firstIndex(where: { abs($0.offset - find.offset) < 600 && ($0.line == find.line || ($0.when == find.when && $0.day == find.day && $0.when != nil)
        || (c.answers.contains($0.line) || seen[$0.line]?.contains(find.line) == true) && ($0.when == nil || find.when == nil)) }) {
        if out[same].when == nil { out[same].day = find.day; out[same].when = find.when; out[same].dayClear = find.dayClear }
        continue
      }
      // "You're sure? It's due Saturday": a remark on what was just settled isn't a second thing.
      if !line.owner, vague(room.lower[c.at]), let last = out.last, last.kind == .promised, (1...2).contains(c.at - (room.lines.firstIndex { $0.id == last.line } ?? -9)) { continue }
      seen[find.line] = c.answers
      out.append(find)
    }
    return out
  }

  // MARK: Reading a recording

  struct Time: Equatable { var day: Date?; var phrase: String; var clear = true }
  struct Candidate {
    var kind: Find.Kind; var at: Int; var time: Time?; var context: Int? = nil; var speaker: String? = nil; var sure = true
    /// Lines this one replies to, so an ask and its "I'll do it" become one find.
    var answers = Set<String>()
  }

  /// The recording as the rules see it.
  struct Room {
    let lines: [Line]
    let lower: [String]
    let captured: Date?
    let calendar: Calendar
    let times: [Time?]
    let name: String?
    /// The owner was heard, or someone used their name.
    let present: Bool
    let lecture: Bool
    /// A short recording of one voice talking to itself.
    let note: Bool
    let broadcast: Bool

    init(_ lines: [Line], captured: Date?, ownerName: String?, calendar: Calendar) {
      self.lines = lines
      self.captured = captured
      self.calendar = calendar
      let lower = lines.map { Finds.plain($0.text) }
      self.lower = lower
      times = lower.map { Finds.time(in: $0, captured: captured, calendar: calendar) }
      let first = ownerName?.split(separator: " ").first.map { $0.lowercased() }
      name = first.flatMap { $0.count >= 2 ? $0 : nil }
      let heardOwner = lines.contains(where: \.owner)
      let named = name.map { n in lower.contains { Brief.contains($0, word: n) } } ?? false
      present = heardOwner || named
      lecture = !lines.isEmpty && Brief.classify(lines).kind == .lecture
      let length = (lines.last?.offset ?? 0) - (lines.first?.offset ?? 0)
      let othersLabelled = lines.contains { $0.speaker != nil && !$0.owner }
      let second = lower.filter { Finds.matches($0, #"\b(?:you|you're|your|you'll)\b"#) }.count
      note = !othersLabelled && length < 420 && Double(second) <= Double(lines.count) * 0.2
        && (lower.contains { Finds.matches($0, Finds.memoCue) } || lower.contains { Finds.matches($0, Finds.noteCue) } && !lower.contains { Finds.matches($0, Finds.callCue) })
      broadcast = !heardOwner && lower.contains { Finds.matches($0, Finds.broadcastCue) }
    }

    func near(_ i: Int, back: Int = 0, ahead: Int = 0) -> Range<Int> { max(0, i - back)..<min(lines.count, i + ahead + 1) }

    /// The turn a line belongs to: people say the thing in one breath and the day in the next.
    func turn(_ i: Int) -> ClosedRange<Int> {
      func joins(_ a: Int, _ b: Int) -> Bool {
        abs(lines[a].offset - lines[b].offset) <= 120 && lines[a].owner == lines[i].owner
          && (lines[a].speaker == lines[i].speaker || lines[a].speaker == nil || lines[i].speaker == nil)
      }
      var low = i, high = i
      while low > 0, i - low < 2, joins(low - 1, low) { low -= 1 }
      while high < lines.count - 1, high - i < 2, joins(high + 1, high) { high += 1 }
      return low...high
    }

    /// The owner took part around this line.
    func ownerNear(_ i: Int) -> Bool { near(i, back: 12, ahead: 12).contains { lines[$0].owner } }

    /// School or workplace talk around this line: whoever is recording is in the room it is said to.
    func classroom(_ i: Int) -> Bool { lecture || near(i, back: 10, ahead: 10).contains { Finds.matches(lower[$0], Finds.school) } }

    /// Said straight to the owner by name: "Jordan, can you…", not "tell Jordan".
    func named(_ i: Int) -> Bool {
      guard let name else { return false }
      let w = Finds.words(lower[i])
      guard let at = w.firstIndex(of: name) else { return false }
      if at > 0, ["tell", "ask", "told", "asked", "with", "for", "to", "about", "is", "this"].contains(w[at - 1]) { return false }
      if at + 1 < w.count, ["is", "was", "has", "said", "says", "isn't"].contains(w[at + 1]) || w[at].hasSuffix("'s") { return false }
      return true
    }

    /// Said to someone else by name or role: "Mom, can you pass the salt".
    func toSomeoneElse(_ i: Int) -> Bool {
      let w = Finds.words(lower[i])
      // "Marcus, I need that report": the first word is a name, and not the owner's.
      if w.count > 3, let first = w.first, first != name, !Finds.leadIns.contains(first), !Finds.openers.contains(first),
         w[1] == "i" && ["need", "want"].contains(w[2]) { return true }
      guard let ask = w.indices.dropLast().first(where: { ["can", "could", "would", "will"].contains(w[$0]) && w[$0 + 1] == "you" }), ask > 0 else { return false }
      let before = w[ask - 1]
      return before != name && !Finds.leadIns.contains(before) && (ask == 1 || Finds.leadIns.contains(w[ask - 2]))
    }

    /// Whether a line can be the owner answering `asker`: labelled as them, or unlabelled in an
    /// exchange where the only other labelled voice nearby is the one asking.
    func mayBeOwner(_ j: Int, asker i: Int) -> Bool {
      if lines[j].owner { return true }
      guard present, lines[j].speaker == nil, let asker = lines[i].speaker else { return false }
      return near(i, back: 6, ahead: Finds.reach).allSatisfy { lines[$0].owner || lines[$0].speaker == nil || lines[$0].speaker == asker }
    }

    /// Whoever answers is who it was said to: a named or numbered voice that replies before the owner
    /// does. In a class, or when the owner is named or everyone is meant, a reply says nothing.
    func answeredByOther(_ i: Int) -> Bool {
      guard !lines[i].owner, !lecture, !turn(i).contains(where: named),
            !Finds.matches(said(i), #"\b(?:everybody|everyone|you all|y'all|you guys|all of you|both of you|each of you|whoever|we|our)\b"#) else { return false }
      let next = near(i, ahead: 3).dropFirst().first { lines[$0].owner || lines[$0].speaker != lines[i].speaker }
      return next.map { !lines[$0].owner && lines[$0].speaker != nil } ?? false
    }

    /// What the owner promised in reply, when they named a day themselves: "I'll have it in the doc
    /// by Thursday". Their words and their day beat the ones in the question.
    func ownAnswer(to i: Int) -> Candidate? {
      guard let j = near(i, ahead: Finds.reach).dropFirst().first(where: { lines[$0].owner && times[$0] != nil && Finds.matches(lower[$0], Finds.commits) }),
            !(i + 1..<j).contains(where: { !lines[$0].owner && isRequest($0) }), var own = promise(j) else { return nil }
      own.answers.formUnion(turn(i).map { lines[$0].id })
      if own.at == j, Finds.vague(lower[j]) || own.context == nil { own.context = explains(i) ?? i }
      return own
    }

    /// The owner agreeing within a few lines, before the talk moves on.
    func accepted(after i: Int) -> Int? {
      near(i, ahead: Finds.reach).dropFirst().first { mayBeOwner($0, asker: i) && Finds.matches(lower[$0], Finds.agrees) && !Finds.matches(lower[$0], Finds.refuses) }
    }

    /// The owner turning it down.
    func refused(after i: Int) -> Bool {
      near(i, ahead: 4).dropFirst().contains { lines[$0].owner && Finds.matches(lower[$0], Finds.refuses) }
    }

    /// Someone acknowledging a line in a recording where nobody is labelled as the owner.
    func acknowledged(after i: Int) -> Bool {
      near(i, ahead: 5).dropFirst().contains { j in
        Finds.matches(lower[j], Finds.acknowledges) || (times[j] != nil && times[j]?.phrase == times[i]?.phrase)
      }
    }

    /// "Never mind", "it's cancelled": what was just said is off.
    func withdrawn(after i: Int) -> Bool {
      near(i, ahead: 5).contains { Finds.matches(lower[$0], Finds.takesBack) }
    }

    /// The day said in this line, or the one "by then" or "that morning" points back to. When the
    /// same speaker corrects it right after ("no wait, Thursday"), the correction counts.
    func time(_ i: Int) -> Time? {
      if var t = times[i] {
        for j in near(i, ahead: 4).dropFirst() where lines[j].speaker == lines[i].speaker && Finds.matches(lower[j], Finds.corrects) {
          if let better = times[j] { t = better }
        }
        return t
      }
      guard Finds.matches(lower[i], #"\b(?:by|before|until) (?:then|that)\b|\bthat (?:morning|day|night|afternoon|evening)\b"#) else { return nil }
      return near(i, back: 4).reversed().dropFirst().lazy.compactMap { times[$0] }.first
    }

    /// A day the same speaker adds a few lines on: "can you bring the chairs" … "so Friday, early".
    func later(_ i: Int, within n: Int) -> Time? {
      near(i, ahead: n).dropFirst().lazy.filter { lines[$0].speaker == lines[i].speaker && lines[$0].owner == lines[i].owner && !Finds.question(lower[$0]) }.compactMap { times[$0] }.first
    }

    /// The nearby line that says what this one is about, when it doesn't say so itself.
    func explains(_ i: Int) -> Int? {
      guard Finds.vague(lower[i]) else { return nil }
      // "Can you make us one", after "I need a flyer".
      if Finds.matches(lower[i], #"\b(?:one|some)\b"#),
         let need = near(i, back: 8).reversed().dropFirst().first(where: { Finds.matches(lower[$0], #"\b(?:need|want|looking for|out of|have to get)\b.* (?:a|an|some|another|more) \w+"#) && !Finds.content(lower[$0]).isEmpty }) { return need }
      let mine = turn(i)
      let own = mine.filter { $0 != i && Finds.content(lower[$0]).count >= 1 }
      // "Can you make us one": what "one" is was said before it, if the speaker said it at all.
      let before = own.filter { $0 < i }
      if let best = (before.isEmpty ? own : before).max(by: { Finds.content(lower[$0]).count < Finds.content(lower[$1]).count }) { return best }
      return near(i, back: 3).reversed().dropFirst().first { Finds.content(lower[$0]).count >= 2 }
    }

    func said(_ i: Int) -> String { turn(i).map { lower[$0] }.joined(separator: " / ") }

    // MARK: Kinds of find

    /// Something the owner told themselves: a voice memo, or "remind me to…" in their own voice.
    func reminder(_ i: Int) -> Candidate? {
      guard !near(i, back: 6, ahead: 3).contains(where: { Finds.matches(lower[$0], Finds.device) }) else { return nil }
      // "These go back Sunday, Jordan": talking to yourself, by name, in company or alone.
      let toSelf = lines[i].owner && name.map { Brief.contains(lower[i], word: $0) } == true && !Finds.matches(lower[i], Finds.introduces) && (Finds.matches(lower[i], Finds.mustDo) || turn(i).contains { times[$0] != nil })
      let asked = toSelf || Finds.matches(lower[i], #"\b(?:remind me (?:to|about|that)|(?:need|have) to remember|future me|don't let me forget|note to self|remind me (?!what|how|of|when|again|where|why|who|not|later|the|this|it)\w+|reminder to (?:self|me|myself))\b"#)
      guard asked && (lines[i].owner || note) || note && (times[i] != nil || Finds.matches(lower[i], Finds.mustDo) && !Finds.matches(lower[i], #"\byou (?:have|need|got) to\b"#) || Finds.matches(lower[i], #"^(?:okay |um |uh )*note (?:\w+ )?(?:to )?(?:buy|renew|get|call|bring|pay|return|cancel|send|email|text|book|ask|pick up|renew|check|order|move|take|find)\b|^(?:and |so |also )?(?:renew|cancel|book|pay|return|email|call|text|buy|order) (?:the|my|a|some|\w+ (?:about|back|for))\b"#)) else { return nil }
      let about = explains(i)
      guard Finds.content(lower[i]).count + (about.map { Finds.content(lower[$0]).count } ?? 0) >= 2, !Finds.matches(lower[i], Finds.dreaming) else { return nil }
      let day = time(i) ?? turn(i).lazy.compactMap { times[$0] }.first
      // One memo line often names the thing and the next says when. They are one reminder.
      return Candidate(kind: .reminder, at: i, time: day, context: about, answers: Set(turn(i).map { lines[$0].id }))
    }

    /// The owner saying they'll do something that outlasts the conversation.
    func promise(_ i: Int) -> Candidate? {
      guard !note, lines[i].owner, !lower[i].hasSuffix("?"), Finds.matches(lower[i], Finds.commits), !Finds.matches(lower[i], Finds.passing),
            !Finds.matches(lower[i], Finds.refuses), !Finds.matches(lower[i], Finds.dreaming), !Finds.matches(lower[i], #"\b(?:said|told|says)\b"#) else { return nil }
      guard let time = time(i) ?? turn(i).lazy.compactMap({ times[$0] }).first ?? later(i, within: 3) else {
        // Without a day it needs a real errand and someone counting on it.
        let taken = Finds.matches(lower[i], #"\bput me down for\b|\bconsider it done\b|\bcount on me\b|\bleave (?:it|that|them|this|the \w+) (?:to|with) me\b|\b(?:to|for) you\b|\b(?:is|are) mine\b"#)
        guard taken || Finds.matches(lower[i], Finds.errands), Finds.content(lower[i]).count + (explains(i).map { Finds.content(lower[$0]).count } ?? 0) >= 2, !Finds.matches(lower[i], #"\bi can\b"#),
              Finds.matches(lower[i], #"\b(?:to|for) you\b"#) && Finds.matches(lower[i], Finds.errands)
                || near(i, ahead: 4).dropFirst().contains(where: { !lines[$0].owner && Finds.matches(lower[$0], Finds.relies) }) else { return nil }
        return Candidate(kind: .promised, at: i, time: nil, context: explains(i))
      }
      if Finds.vague(lower[i]) {
        // "I'll have it to you by then": what was asked says it better.
        let points = times[i] == nil || Finds.matches(lower[i], #"\bdo (?:it|that)\b"#)
        if points, let ask = near(i, back: 12).reversed().dropFirst().first(where: { !lines[$0].owner && isRequest($0) && !toSomeoneElse($0) }) {
          return Candidate(kind: .asked, at: ask, time: self.time(ask) ?? turn(ask).lazy.compactMap { times[$0] }.first ?? time, context: explains(ask), answers: [lines[i].id])
        }
        if Finds.content(lower[i]).isEmpty && explains(i) == nil { return nil }
      }
      return Candidate(kind: .promised, at: i, time: time, context: explains(i), answers: Set(turn(i).map { lines[$0].id }))
    }

    func isRequest(_ i: Int) -> Bool {
      Finds.matches(lower[i], Finds.asks) && !Finds.matches(lower[i], Finds.smallTalk)
        // "I can have it done Thursday" offers; it doesn't ask.
        && !Finds.matches(lower[i], #"\b(?:i|we|they)(?: can| can't| cannot|'ll| will| could|'d)(?: \w+)? (?:have|get|send|bring|give|drop|email|text)\b"#)
        // "If somebody asks for a refund, you get me": a standing instruction, not an errand.
        && !Finds.matches(lower[i], #"^(?:and |so |but |oh )*if (?!you\b|i\b|it's (?:okay|ok)\b)\w+"#)
    }

    /// Someone asking the owner for something: they were addressed, and it isn't over in a minute.
    func request(_ i: Int) -> Candidate? {
      if let agreed = agreedLoosely(i) { return agreed }
      guard !note, !lines[i].owner, isRequest(i), !turn(i).contains(where: toSomeoneElse), !refused(after: i), !unreal(i), !answeredByOther(i) else { return nil }
      if let own = ownAnswer(to: i) { return own }
      let yes = accepted(after: i)
      let time = time(i) ?? turn(i).lazy.compactMap { times[$0] }.first ?? yes.flatMap { self.time($0) } ?? later(i, within: 5)
      let byName = near(i, back: 6).contains { named($0) && (lines[$0].speaker == lines[i].speaker || lines[$0].speaker == nil) }
      let two = present && Set(near(i, back: 12, ahead: 12).map { lines[$0].owner ? "" : lines[$0].speaker ?? "?" }).count == 2
      guard byName || yes != nil || (two && ownerNear(i)) else { return nil }
      let anyone = byName ? near(i, ahead: 4).dropFirst().first { lines[$0].speaker != lines[i].speaker && Finds.matches(lower[$0], Finds.agrees) } : nil
      let firm = (yes.map { Finds.matches(lower[$0], Finds.agreesFirmly) } == true || anyone != nil) && Set(turn(i).flatMap { Finds.content(lower[$0]) }).count >= 2 && (turn(i) .map { $0 } + (yes.map { [$0] } ?? [])).contains { Finds.matches(lower[$0], Finds.errands) }
      guard time != nil || firm else { return nil }
      // "Can you grab his other shoe": without a day, a favour of the hands is over before it's written down.
      if time == nil, Finds.matches(lower[i], Finds.handy), !Finds.matches(said(i), Finds.lasting) { return nil }
      return Candidate(kind: .asked, at: i, time: time, context: explains(i), answers: Set(turn(i).map { lines[$0].id } + (yes.map { [lines[$0].id] } ?? [])))
    }

    /// The owner saying yes to a day nobody turned into a proper request: "are you free Friday?",
    /// "I need somebody to close", "yeah, I can take it".
    private func agreedLoosely(_ i: Int) -> Candidate? {
      guard !note, lines[i].speaker == nil || lines[i].owner, times[i] == nil, !Finds.matches(lower[i], Finds.passing), !Finds.matches(lower[i], Finds.refuses),
            Finds.matches(lower[i], #"\bi(?:'ll| can| will) (?:do|cover|take|get|help|make) \w+|\bcount me in\b|\bi'm in\b|\bi'm down\b"#) else { return nil }
      let before = near(i, back: 6).reversed().dropFirst()
      guard let said = before.first(where: { !lines[$0].owner && times[$0] != nil && (lines[i].owner || mayBeOwner(i, asker: $0)) }) else { return nil }
      let open = Finds.matches(lower[said], Finds.available) || (said..<i).contains { Finds.matches(lower[$0], #"\bi(?:'d)? need (?:some|any)(?:one|body)\b|\bneeds? (?:cover|someone|somebody)\b"#) }
      guard open else { return nil }
      let need = ((said + 1)..<max(said + 1, i)).filter { !lines[$0].owner }.max { Finds.content(lower[$0]).count < Finds.content(lower[$1]).count }
      return Candidate(kind: .promised, at: i, time: times[said], context: need ?? said, answers: Set((said...i).map { lines[$0].id }))
    }

    /// Talk that only sounds like a plan: examples, quotes, other people's business, the past.
    func unreal(_ i: Int) -> Bool {
      Finds.matches(said(i), Finds.supposing) || near(i, back: 4).contains { Finds.matches(lower[$0], Finds.quoting) }
        || near(i, back: 4, ahead: 1).contains { Finds.matches(lower[$0], Finds.newsreader) }
        || !lines[i].owner && Finds.matches(lower[i], #"\bi(?:'ve got to| have to| need to| gotta|'d(?! need| like| want)| was)\b"#)
        || Finds.question(lower[i]) || Finds.aboutOthers(lower[i]) || someoneElseMust(i)
        || Finds.matches(lower[i], #"^(?:and |so |then |but )?(?:he |she |they )?\w{3,}ed\b"#) && near(i, back: 2).contains { Finds.matches(lower[$0], #"\blast (?:week|month|year|night|time|\w+day)\b|\byesterday\b"#) }
        || Finds.matches(lower[i], #"\b(?:was|were) (?:due|supposed)\b|\b(?:he|she|they) (?:\w+ )?(?:said|told|asked|says)\b|\b(?:i'm|i was|he's|he was|she's|she was|they're|they were) like\b|\bquote\b|\b(?:years?|months?) ago\b"#)
    }

    /// "Sam has to give the keys back by Friday": a person who isn't the owner has to do something.
    /// "The form has to be in" is about a thing, and may well be the owner's.
    func someoneElseMust(_ i: Int) -> Bool {
      let w = Finds.words(lower[i])
      guard w.count > 4, w[0] != name, !["everyone", "everybody", "someone", "somebody", "whoever", "one", "that", "this", "it"].contains(w[0]) else { return false }
      return Finds.matches(lower[i], #"^[\w'-]+ (?:has|needs|'s got) to (?!be\b|go\b|get\b|come\b|arrive\b|reach\b)\w+"#)
    }

    /// Somebody else's obligation, or a bare "three days" that answers no question about when.
    func retold(_ i: Int) -> Bool {
      near(i, back: 5, ahead: 5).contains { Finds.matches(lower[$0], Finds.notMine) }
        || Finds.content(lower[i]).count == 0 && Finds.words(lower[i]).count < 4 && !near(i, back: 4).contains { Finds.matches(lower[$0], #"^when\b|\bwhen(?:'s| is)? (?:it|that)?\b"#) }
    }

    /// A day that binds the owner: a limit or an occasion, said to a room or a person they are.
    func deadline(_ i: Int) -> Candidate? {
      guard !note, let time = time(i), !unreal(i), !retold(i), !Finds.matches(lower[i], Finds.available), !Finds.matches(lower[i], Finds.arrives), !turn(i).contains(where: toSomeoneElse), !refused(after: i), !answeredByOther(i) else { return nil }
      if !lines[i].owner, let own = ownAnswer(to: i) { return own }
      let around = said(i)
      let limit = Finds.matches(lower[i], Finds.limits) || Finds.matches(around, Finds.duty) || Finds.matches(around, Finds.consequence)
      let occasion = Finds.matches(around, Finds.exams) || Finds.matches(lower[i], #"\byour (?:\w+ ){0,3}\w+(?:'s| is| starts| are| opens| closes| ends| begins| expires)\b"#)
      guard limit || occasion, !Finds.matches(around, Finds.optional) else { return nil }
      func find(_ sure: Bool = true, kind: Find.Kind = .date) -> Candidate {
        Candidate(kind: kind, at: i, time: time, context: explains(i), sure: sure, answers: Set(turn(i).map { lines[$0].id }))
      }
      if lines[i].owner {
        return Finds.matches(lower[i], Finds.duty) || Finds.matches(around, Finds.exams) ? find() : nil
      }
      let yes = accepted(after: i)
      if turn(i).contains(where: named) || limit && yes.map({ lines[$0].owner }) == true { return find(kind: limit ? .asked : .date) }
      guard Finds.matches(around, Finds.addressed) else { return nil }
      if classroom(i) || ownerNear(i) || yes != nil || present && acknowledged(after: i) { return find() }
      return acknowledged(after: i) ? find(false) : nil
    }

    /// Something happening on a day with the owner part of it.
    func event(_ i: Int) -> Candidate? {
      guard !note, !lecture, let time = time(i), !unreal(i), !retold(i), !Finds.matches(lower[i], Finds.available), !Finds.matches(said(i), Finds.optional) else { return nil }
      // A booking read back, or "come by Friday", that the owner says yes to.
      if !lines[i].owner, Finds.matches(lower[i], Finds.booked), accepted(after: i) != nil || near(i, ahead: 3).dropFirst().contains(where: { lines[$0].owner && times[$0]?.phrase == time.phrase }) {
        return Candidate(kind: .date, at: i, time: time, context: explains(i), answers: Set(turn(i).map { lines[$0].id }))
      }
      let clock = Finds.matches(lower[i], Finds.clock)
      let named = Finds.matches(said(i), Finds.occasions)
      let affects = Finds.matches(said(i), Finds.affects)
      guard clock || named || affects else { return nil }
      if lines[i].owner {
        // The owner repeating a day and a time, or naming their own appointment.
        guard clock || Finds.matches(lower[i], #"\bmy\b|\bwe\b|\bour\b|\bi\b"#) else { return nil }
      } else {
        guard ownerNear(i), !answeredByOther(i), Finds.matches(said(i), #"\bwe\b|\bwe're\b|\bour\b|\byour\b|\byou\b|\beverybody\b|\beveryone\b|\bmandatory\b|\bin the building\b"#), !refused(after: i),
              clock || affects || near(i, ahead: 4).dropFirst().contains(where: { lines[$0].owner }) else { return nil }
      }
      return Candidate(kind: .date, at: i, time: time, context: explains(i) ?? (lines[i].owner && !named && i > 0 ? i - 1 : nil), answers: Set(turn(i).map { lines[$0].id }))
    }
  }

  // MARK: Words

  static func words(_ lower: String) -> [String] {
    lower.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
  }

  private static let compiled = Patterns()
  static func matches(_ lower: String, _ pattern: String) -> Bool {
    compiled[pattern].firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)) != nil
  }

  /// Said only when talking to a recorder.
  static let memoCue = #"\bnote to (?:self|me|myself)\b|\bvoice memo\b|\bremind me (?:to|about|the)\b|^(?:okay |um |uh )*note\b|\brecording this\b|\btalking to+ (?:myself|my phone)\b|\bbefore i forget\b"#
  static let noteCue = #"\bdon't (?:let me )?forget\b|\bdo not forget\b|\bremember to\b|\bi (?:need|have|got) to\b|\bgotta\b"#
  static let callCue = #"^(?:hi|hello|hey|yeah|yes|bye|sure|thanks|thank you|uh huh|mm ?hm)\b"#
  static let broadcastCue = #"\b(?:stay tuned|subscribe|this episode|our sponsors?|sponsored by|brought to you by|tickets (?:go |are )?on sale|live show|gates open|welcome back to|previously on|after the break|right back after|our listeners|link in the (?:bio|description)|season tickets|call now|terms apply|back to you|operators are|offer ends|don't go anywhere|next time on|to be continued|in this (?:tutorial|video)|hey guys|post ?game)\b"#
  static let leadIns: Set<String> = ["and", "so", "oh", "hey", "okay", "ok", "um", "uh", "also", "but", "yeah", "please", "well", "then", "like", "now", "wait", "sorry", "hi", "actually", "or", "just", "because", "if", "maybe", "anyway", "yo", "dude", "bro", "man", "today", "tomorrow", "tonight", "later", "that", "it", "is", "what", "how", "when", "where", "why", "there", "right", "didn't", "they", "thing", "one"]

  static let asks = #"\b(?:can|could|would|will) (?:you|u|one of you|someone|somebody)\b|\bi(?:'d| still)? need (?:you|your|the|it|that|those|them)\b|\bneed (?:it|that|them) (?:back|in|by)\b|\bif (?:i could get|you could|you can (?:just )?(?:send|bring|get|email|text|do|pick|drop|give)|you'd)\b|\b(?:send|get|bring|give|drop|email|text) (?:me|it to me|them to me|it back)\b|\bdon't forget to\b|\bmake sure (?:you|to)\b|\bbe sure to\b|\byou're on (?:the|for)\b|\bplease \w+|\bi need (?:someone|somebody|anyone) to\b|\bi'd like (?:from )?you\b|\bi want (?:it|them|that|those|you to)\b|\bwithout (?:sending|giving|telling|emailing) me\b|\bhave (?:it|them|that) (?:done|ready|in)\b|\bcome (?:get|grab|pick) \w+|\bstick yours\b"#
  /// Questions about someone's time, and a booking read back to them.
  static let available = #"\b(?:are|is) (?:you|u) (?:\w+ )?(?:busy|free|around|doing anything|working|available)\b|\b(?:you|u) (?:\w+ ){0,4}(?:busy|free|around|available)\b|\bwhat (?:does|do|are|is) your? \w+"#
  /// Something turning up by a day: news, not a limit on anyone.
  static let arrives = #"\b(?:it'll|it will|they'll|it should|should) (?:be here|arrive|come in|get here|show up)\b"#
  /// Something done to the place everyone in the room lives or works in.
  static let affects = #"\b(?:shut(?:ting)? off|no water|no power|power(?:'s| is) out|closed|closing|in the building|mandatory)\b"#
  static let booked = #"\bgot you (?:down|in)\b|\byou're (?:all )?(?:set|booked|scheduled|down|confirmed)\b|\b(?:it'll|it will|they'll|should) be ready\b|\bcome (?:by|in|back|over|get|pick)\b|\bstop by\b|\bswing by\b|\bdrop by\b|\bsee you\b|\bwe'll see you\b|\bscheduled for\b|\bbooked (?:for|you)\b|\byour appointment\b|\bi can have (?:it|them|that) (?:done|ready|back)\b"#
  /// Requests that are over before the sentence is, and questions that only look like requests.
  static let smallTalk = #"\b(?:can|could|would|will) you (?:please |just )?(?:pass|hand|hold|hear|see|believe|imagine|stop|move|scoot|wait|shut|turn|repeat|say|tell|even|not|guess|smell|feel|taste|watch my|hang on|slow|speak|read|visit|name)\b"#
  static let errands = #"\b(?:order|buy|get|grab|send|email|e-mail|text|call|book|sign|submit|print|return|pay|cover|take|bring|finish|write|pick up|drop|drop off|fill|make|design|fix|schedule|reserve|register|apply|update|share|forward|cut|close|open|lend|mail|ask|talk to|go to|file|clean|look up|find|renew|transfer|redo)\b"#
  static let handy = #"\b(?:grab|get|bring|take|hold|open|close|cut|move|clean|drop|find|look up|ask)\b"#
  static let lasting = #"\b(?:order|buy|send|email|e-mail|text|call|book|sign|submit|print|return|pay|cover|finish|write|pick(?: \w+)? up|make|design|fix|schedule|reserve|register|apply|update|share|forward|renew|store|shop|pharmacy|post office|on (?:your|the) way|when you|next time|for me|back to|copy|come (?:get|grab)|to me)\b"#
  static let agrees = #"^(?:um |uh |oh |and |no |oof |ugh |then |well )*(?:yeah|yes|yep|yup|sure|ok|okay|alright|fine|absolutely|of course|no problem|definitely|totally|got it|will do|noon|mm hm)\b|\bi can\b|\bi'll\b|\bi will\b|\bi got it\b|\bgot it\b|\bon it\b|\bwill do\b|\bno problem\b|\bsend it (?:to me|over)\b"#
  static let agreesFirmly = #"^(?:yeah |yes |sure |okay )*i can$|\bi can (?:do|get|take|cover|bring|order|send|go)\b|\bi'll\b|\bi will\b|\bi got it\b|\bgot it\b|\bon it\b|\bwill do\b|\bno problem\b|\byes\b|\bof course\b"#
  static let refuses = #"\b(?:i can't|i cannot|i won't|i'm not (?:going|gonna)|no way|absolutely not|i don't think i can|i'll pass|i would never|count me out|i'll think about it|we'll see|i'll see|not sure i can|no thanks|i'm out|i'm good)\b|^(?:nah|nope)\b"#
  static let acknowledges = #"^(?:um |uh |oh )?(?:ok|okay|yeah|yes|yep|sure|alright|got it|will do|noted|both of us)\b|\bokay$|\bgot it\b"#
  /// Someone counting on a promise.
  static let relies = #"\b(?:thank you|thanks|perfect|you're the best|appreciate|lifesaver|great|awesome|good|you're (?:a|an|the) \w+|love you|owe you)\b|^(?:ok|okay)\b|\b(?:writing|putting) (?:it|that|you) down\b"#
  static let takesBack = #"^(?:oh )?(?:actually no|no actually)\b|\b(?:never ?mind(?! (?:the|your|my|his|her) \w+$)|already (?:sent|did|done|turned|handed|paid|gave|submitted|finished|booked|bought|got)|forget (?:it|that|about (?:it|that)|\w+day)|scratch that|it's (?:off|cancel+ed)|(?:is|was|got|been|they|he|she) cancel+ed|don't worry about it|just kidding|i'm kidding|i'm joking|we're not (?:meeting|going|doing it)|no longer|not happening|called it off|don't bother (?:now|with it))\b"#
  static let corrects = #"^(?:oh |um |uh )?(?:no |wait |actually|sorry|i mean|i meant|scratch that|make (?:it|that)|(?:they|we|it) (?:got )?moved)"#
  static let commits = #"\bi(?:'ll| will|'m gonna|'m going to| gotta| have to| need to| can| am going to| should probably| promise)\b|\blet me (?:send|email|call|text|ask|check with|get back)\b|\bleave (?:it|that|them|this|the \w+) (?:to|with) me\b|\bi(?:'ve)? got it covered\b|\byou'll have (?:it|them)\b|\bput me down for\b|\bconsider it done\b|\bcount on me\b|\b(?:is|are) mine\b"#
  /// Over in a moment, or not a commitment at all.
  static let passing = #"\b(?:in a (?:sec|second|minute|bit|moment)|real quick|right now|right back|be right there|be there in|on my way|get a (?:water|drink|coffee|snack)|i can (?:see|hear|tell|imagine|feel)|i'll (?:see|think|never|always|be honest|admit|say|bet|pass|live|probably|try)|i was gonna|sometime|someday|one of these days|at some point|eventually)\b"#
  static let dreaming = #"\b(?:if i|maybe|might|wish|i was gonna|used to|hypothetically)\b"#
  static let mustDo = #"\b(?:(?:need|needs|have|has|got|gotta|supposed) to|gotta|due|need the|don't forget|do not forget|remember to|make sure|or (?:they|it|i|you're)|return (?:them|it|the)|(?:has|have) to go)\b"#
  static let limits = "\\bwithin (?:the next )?\\w+ (?:days?|weeks?)\\b|\\b(?:by|before|until|till|no later than) the \\w+(?:th|first|second|third)\\b|\\b(?:by|before|until|till|no later than) (?:the )?(?:(?:end of (?:the )?day|end of|close of|midnight|noon|this|next|lab|class|lunch|\\w+) (?:on )?)?(?:\(Brief.weekdays.joined(separator: "|"))|tomorrow|tonight|then|that)\\b"
  static let duty = #"\b(?:due|deadline|submit|hand (?:it |them |this |that |your )?(?:\w+ )?in|turn (?:it |them |this |that |your )?(?:\w+ )?in|sign(?:ing)? ?-?up|application|upload(?:ed)?|register|renew(?:ed|al)?|expires?|closes|shuts|dropbox|no later than|last day|r\.?s\.?v\.?p|payment is|rent is|goes? back|back by|bring (?:it|them|that|the \w+|your \w+) back|pick (?:it|them|that) up|midnight|11:59|eleven fifty ?-?nine|(?:has|have|need|needs) to be|i need|i'd need|get (?:it|them) to me|send (?:it|me|them)|miss it)\b"#
  static let consequence = #"\bor (?:you|i|they|it|she|he|we|else|don't)\b|\botherwise\b|\bif you (?:don't|miss|forget|'re late|are late)\b|\bif you're (?:late|not)\b|\bno excuses\b|\bor you're\b|\bso bring\b"#
  static let exams = #"\b(?:midterms?|finals?|exams?|quiz(?:zes)?|orals?|auditions?|presentations?|clinicals?|try ?outs?|orientation|field trips?|visits?)\b"#
  static let addressed = #"\b(?:you|you're|your|yours|you'll|we|we're|our|us|whoever|everyone|everybody|anyone|anything of yours|none of you|bring|send|email|i'd need|i need|i'll need|has to|have to|must|hand it|turn it|i do not accept)\b"#
  static let school = #"\b(?:homework|midterm|exam|exams|quiz|syllabus|lecture|chapters?|slides?|textbook|assignment|essay|semester|professor|lab|office hours|section|class|students?|project|paper|portal|clinical|studio|auditions?|the board|reports?|worksheet|reading|rehearsal|module|shift|payroll|schedule)\b"#
  /// Teaching examples, stories and conditions, not plans.
  static let supposing = #"\b(?:imagine|let's say|suppose|for example|say (?:the|you|your)|who (?:say|says|want|wants)|back when|when i (?:started|was)|if i ever|hypothetically|would have|worked example|pretend|what would you|if (?:she|he|they) asks?|(?:i|you|he|she|they|we)'d have to|if i (?:had|won|were))\b"#
  /// Words that were read, played or acted, not said to anyone here.
  static let quoting = #"\b(?:it says (?:hey|hi|you|i|we|please)|says hey|said quote|voicemail|read (?:it|this|that) (?:to me|out|aloud)|listen to this|(?:she|he|they) (?:sent|texted|wrote)|forwarded it|from the top|the (?:email|text|sign|letter|script) (?:says|said)|in character|in (?:the|this|our|that) (?:case study|story|book|novel|movie|film|show|episode|example|scenario|script))\b"#
  /// "Hers", "my sister's team": somebody else's obligation, retold.
  static let notMine = #"^(?:obviously |it's |no |that's )?(?:hers|his|theirs)$|\b(?:it's|that's) (?:hers|his|theirs|for (?:her|him|them)|my \w+'s)\b|\bmy (?:sister|brother|mom|dad|roommate|cousin|friend)'s (?:team|class|section|job|group)\b"#
  static let newsreader = #"\b(?:tonight's forecast|forecast|residents|traffic on|in local news|breaking news|passengers|attention (?:shoppers|passengers)|your call is important|in the queue|press (?:one|two|three|\d)|calls (?:may be|are) recorded)\b"#
  static let device = #"\b(?:hey (?:siri|google|alexa|speaker)|alexa|siri|set (?:a|an|the) timer|when it goes off|timer)\b"#
  static let introduces = #"\b(?:this is|i'm|it's|name is|name's)\b"#
  static let openers: Set<String> = ["i", "all", "guys", "everyone", "everybody", "listen", "look", "next", "first", "still", "only", "really", "thanks", "alright", "yes", "no", "perfect", "great"]
  static let optional = #"\b(?:optional|if anyone's (?:curious|interested)|if you're (?:curious|bored|around)|no pressure)\b"#
  static let clock = #"\b(?:at|around|from|by|till|until) (?:about |like )?(?:\d{1,2}(?::\d\d)?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|noon|midnight)\b|\b\d{1,2}(?::\d\d)? ?(?:am|pm|a\.m\.|p\.m\.)|\b(?:o'clock|noon)\b"#
  static let occasions = #"\b(?:appointment|interview|signing|meeting|flight|train|game|show|gig|concert|party|dinner|lunch|brunch|shift|practice|rehearsal|viewing|wedding|birthday|trip|dentist|doctor|check-?up|ceremony|graduation|recital|move in|moving|leaving|leave|pick(?:ing)? (?:me|you|him|her|us|them) up)\b"#

  /// Transcribers differ in how much they punctuate, so the rules read words without commas and full
  /// stops. A question mark at the end stays: it says something the words may not.
  static func plain(_ text: String) -> String {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: #"[“”"…;]|[,.:!](?=\s|$)|\?(?=\s)|\s[—–-](?=\s)"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
  }

  static func question(_ lower: String) -> Bool {
    // "Can you send me the budget?" is a request, however it is punctuated.
    lower.hasSuffix("?") && !matches(lower, #"\b(?:can|could|would|will) you\b|\bdo me\b|\bwould you mind\b"#) || matches(lower, #"^(?:so |and |but |oh |wait |hey )?(?:what (?!i'd)|when (?!i)|where|who|why|how|which|is|are|do you|does|did|was|were|isn't|aren't|don't you|should|have you)\b"#)
  }

  /// "My brother's dog", "she has", "their": someone else's plans.
  static func aboutOthers(_ lower: String) -> Bool {
    matches(lower, #"\b(?:my|the|her|his) other (?:section|class|group|team)\b|\bnot you\b|\byou (?:do not|don't|guys don't)(?: so| relax|$)"#) ||
    matches(lower, #"\b(?:my|his|her|their|your) (?:\w+ )?(?:brother|sister|mom|mother|dad|father|cousin|roommate|friend|partner|uncle|aunt|boss|neighbor|girlfriend|boyfriend|wife|husband|son|daughter|kid)(?:'s| has| is| was| wants| said| told| asked)\b"#)
      || (matches(lower, #"\b(?:he|she|they)(?:'s|'re|'ll| is| has| have| are| was| were| will| wants?| needs?)\b"#) && !matches(lower, #"\b(?:you|your|we|whoever|us|due)\b"#))
  }

  /// Words that carry meaning on their own.
  static func content(_ lower: String) -> [String] {
    words(lower).filter { $0.count > 2 && !Clarity.function.contains($0) && !Recall.filler.contains($0) && !Vault.stopwords.contains($0)
      && !Brief.weekdays.contains($0) && !hollow.contains($0) }
  }
  private static let hollow: Set<String> = ["i'll", "i'm", "it's", "that's", "gonna", "gotta", "morning", "night", "tonight", "tomorrow", "today", "over", "those", "them", "these", "matter", "problem", "before", "after", "can", "could", "would", "will", "you", "sure", "back", "yours", "note", "self", "myself", "forget", "days", "weeks", "week", "day", "end", "noon", "midnight", "have", "need", "don't", "swear", "actually", "itself"]

  /// "I'll send it over by Friday" needs the line before it to mean anything.
  static func vague(_ lower: String) -> Bool {
    matches(lower, #"\b(?:it|it's|that|them|those|these|this|yours|one|do me|both)\b"#) || content(lower).count < 2
  }

  // MARK: Days

  static let numbers: [String: Int] = ["a": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
    "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14]

  /// A day ahead said in a line. Without a recording date the spoken day is kept and not resolved:
  /// guessing from the day a file was imported puts things on the wrong day.
  static func time(in lower: String, captured: Date?, calendar: Calendar) -> Time? {
    // Nearly every line says nothing about a day, so most stop here.
    guard ["day", "tomorrow", "tonight", "week", "afternoon"].contains(where: lower.contains) || lower.contains(where: \.isNumber) || matches(lower, Brief.spokenDay) else { return nil }
    var text = lower.replacingOccurrences(of: #"\bnot tomorrow,? (?:but )?the day after\b"#, with: "the day after tomorrow", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\bnot (?:until )?(?:next week|this week|today|tomorrow|(?:this |next )?\w+day)\b"#, with: " ", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\b(?:last|since|every|on|each) (?:\w+days\b|(?<=last |since |every |each )\w+day\b)"#, with: " ", options: .regularExpression)
    if let fix = text.range(of: #"\b(?:no sorry|no wait|wait no|sorry|i mean|make that)\b"#, options: [.regularExpression, .backwards]) {
      let rest = String(text[fix.upperBound...])
      if time(in: rest, captured: captured, calendar: calendar) != nil { text = rest }
    }
    let base = calendar.startOfDay(for: captured ?? Date(timeIntervalSince1970: 0))
    let days = Brief.weekdays.joined(separator: "|")
    let count = numbers.keys.sorted { $0.count > $1.count }.joined(separator: "|") + "|\\d{1,2}"
    func add(_ n: Int, to date: Date? = nil) -> Date { calendar.date(byAdding: .day, value: n, to: date ?? base) ?? base }
    func made(_ day: Date, _ phrase: String, clear: Bool = true) -> Time { Time(day: captured == nil ? nil : day, phrase: phrase, clear: clear) }

    // "Two weeks from Thursday", "a week from today", "twelve days from today".
    if let m = text.range(of: "\\b(?:\(count)) (?:weeks?|days?) from (?:this |next )?(?:\(days)|today|now|tomorrow)\\b", options: .regularExpression) {
      let part = text[m].split(separator: " ").map(String.init)
      let n = (numbers[part[0]] ?? Int(part[0]) ?? 1) * (part[1].hasPrefix("week") ? 7 : 1)
      let last = part.last ?? "today"
      var start = last == "tomorrow" ? add(1) : base
      if Brief.weekdays.contains(last), let day = Brief.when(last, captured: base, calendar: calendar)?.date { start = day }
      return made(add(n, to: start), String(text[m]).capitalizedFirst)
    }
    let plain = text.replacingOccurrences(of: "day after tomorrow", with: " ")
    if plain != text, Brief.contains(plain, word: "tomorrow") { text = plain }
    if let m = text.range(of: "^(?:um |like |it's |in )*(?:\(count)) days\\b", options: .regularExpression), text.split(separator: " ").count <= 5,
       captured != nil, let n = text[m].split(separator: " ").dropLast().last.flatMap({ numbers[String($0)] ?? Int($0) }), n > 1 {
      return made(add(n), "in \(n) days")
    }
    // "Within fourteen days", "in the next two weeks": the last day it can be.
    if let m = text.range(of: "\\b(?:within|in the next) (?:the next )?(?:\(count)) (?:days?|weeks?)\\b", options: .regularExpression) {
      let part = text[m].split(separator: " ").map(String.init)
      let n = (numbers[part[part.count - 2]] ?? Int(part[part.count - 2]) ?? 1) * (part.last!.hasPrefix("week") ? 7 : 1)
      return made(add(n), String(text[m]))
    }
    if text.contains("day after tomorrow") { return made(add(2), "the day after tomorrow") }
    // With several days in a line, the one set as a limit is the one that matters: "it's due
    // Wednesday, so if I could get your notes by Tuesday". Otherwise a named day outlasts "tonight".
    var scope = text
    if let limit = text.range(of: "\\b(?:by|before|no later than|until) (?:the )?(?:end of (?:the )?day |end of |midnight |noon |this |next |lab on |class on |class )?(?:\(days)|tomorrow|tonight|\\w+ \\d{1,2})", options: [.regularExpression, .backwards]) {
      scope = String(text[limit.lowerBound...].prefix(60))
    } else if text.range(of: "\\b(?:\(days))\\b", options: .regularExpression) != nil {
      scope = text.replacingOccurrences(of: #"\b(?:today|tonight|this afternoon)\b"#, with: " ", options: .regularExpression)
    }
    guard let found = Brief.when(scope, captured: base, calendar: calendar), !["next week", "today"].contains(found.phrase) else { return nil }
    var day = found.date
    let name = found.phrase.lowercased().split(separator: " ").last.map(String.init) ?? ""
    var phrase = found.phrase
    var clear = true
    if Brief.weekdays.contains(name) {
      if text.range(of: "\\b\(name) (?:after (?:that|next|this)|week)\\b", options: .regularExpression) != nil {
        // "Not next week, the Saturday after that one": people disagree on which Saturday that is.
        if text.range(of: "\\b\(name) after that\\b", options: .regularExpression) != nil { clear = false } else { phrase = "the week after, on " + name.capitalized }
        day = add(7, to: day)
      } else if calendar.dateComponents([.day], from: base, to: day).day == 1 {
        clear = false
      }
    }
    if text.range(of: #"\bthe (?:day|night) before\b(?! (?:so|that's|which is|meaning)\b)"#, options: .regularExpression) != nil {
      day = add(-1, to: day)
      phrase = "the day before " + phrase
    }
    return made(day, phrase, clear: clear)
  }

  // MARK: Showing words

  /// The words as heard without fillers at the front, stutters, or a tail that runs on.
  static func tidy(_ text: String) -> String {
    var w = text.split(separator: " ").map(String.init)
    let filler: Set<String> = ["um", "uh", "oh", "yeah", "okay", "ok", "so", "and", "also", "like", "well", "but", "yes", "no", "hey", "alright"]
    func plain(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .punctuationCharacters) }
    while w.count > 4, let f = w.first, filler.contains(plain(f)) { w.removeFirst() }
    var out = [String]()
    for word in w {
      if let last = out.last, plain(last) == plain(word), Clarity.function.contains(plain(word)) { continue }
      if ["um", "uh"].contains(plain(word)) { continue }
      out.append(word)
    }
    var s = out.joined(separator: " ")
    if s.count > 180 {
      s = String(s.prefix(180))
      if let space = s.lastIndex(of: " ") { s = String(s[..<space]) }
      s += "…"
    }
    return s.capitalizedFirst
  }
}

/// Compiled patterns, shared by every recording on whichever thread is reading it.
private nonisolated final class Patterns: @unchecked Sendable {
  private var cache = [String: NSRegularExpression]()
  private let lock = NSLock()
  subscript(_ pattern: String) -> NSRegularExpression {
    lock.withLock {
      if let known = cache[pattern] { return known }
      let made = try! NSRegularExpression(pattern: pattern)
      cache[pattern] = made
      return made
    }
  }
}

nonisolated extension Finds {
  /// What may be suggested. With a model allowed to read recordings, only what it checked. Without
  /// one, only something plainly asked of the owner or said by them: a date someone mentioned is not
  /// something to do.
  static func suggestible(_ f: Find, in recording: Entry, checked: Bool) -> Bool {
    checked ? recording.findReview != nil : f.sure && f.kind != .date
  }
}

nonisolated extension Shelf {
  func findLines(_ recording: Entry) -> [Finds.Line] {
    spans(of: recording.id).map { Brief.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, owner: isOwner($0.speaker), text: $0.text, clear: Clarity.isClear($0)) }
  }

  /// Finds in one recording, before anything is dismissed or out of date.
  func finds(in recording: Entry) -> [Find] {
    let lines = findLines(recording)
    if let review = recording.findReview, review.size == FindReview.size(lines) {
      return Finds.candidates(lines, recording: recording.id, captured: recording.captured, ownerName: ownerName)
        .compactMap { f in
          guard let i = review.kept.firstIndex(where: { abs($0 - f.offset) < 0.5 }) else { return nil }
          var kept = f
          if let words = review.wording, words.indices.contains(i), !words[i].isEmpty { kept.suggestion = words[i] }
          return kept
        }
    }
    return Finds.make(lines, recording: recording.id, captured: recording.captured, ownerName: ownerName)
  }

  /// What is still worth showing, best first.
  func finds(now: Date = .now) -> [Find] {
    Finds.current(recordings.filter { $0.state == .ready }.map { ($0, finds(in: $0)) }, now: now)
  }
}

nonisolated extension Finds {
  /// Drops what was dismissed, has passed or was said too long ago, and anything another recording
  /// already said. Soonest known day first; things without a known day last.
  static func current(_ found: [(recording: Entry, finds: [Find])], now: Date, calendar: Calendar = .current) -> [Find] {
    let today = calendar.startOfDay(for: now)
    var out = [Find]()
    for (recording, finds) in found {
      let since = recording.captured ?? recording.created
      for f in finds where !recording.dismissed(f) {
        if let day = f.day { guard day >= today else { continue } }
        else { guard now.timeIntervalSince(since) < Double(undatedDays) * 86_400 else { continue } }
        out.append(f)
      }
    }
    out.sort { a, b in
      switch (a.day, b.day) {
      case let (x?, y?) where x != y: x < y
      case (_?, nil): true
      case (nil, _?): false
      default: a.sure != b.sure ? a.sure : (a.heard ?? .distantPast, a.offset) > (b.heard ?? .distantPast, b.offset)
      }
    }
    var kept = [Find]()
    for f in out {
      let words = Set(content(f.text.lowercased()))
      let repeated = kept.contains { k in
        let other = Set(content(k.text.lowercased()))
        return k.day == f.day && k.when == f.when && !words.isEmpty && Double(words.intersection(other).count) >= 0.6 * Double(min(words.count, other.count))
      }
      if !repeated { kept.append(f) }
    }
    return kept
  }
}

nonisolated extension Entry {
  /// Dismissals are kept as moments in the recording, so they survive a new transcript.
  func dismissed(_ f: Find) -> Bool { (dismissedFinds ?? []).contains { abs($0 - f.offset) < 45 } }
}
