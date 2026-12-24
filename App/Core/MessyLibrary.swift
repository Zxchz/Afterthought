#if DEBUG || FIXTURES
import Foundation

/// The messy synthetic library in `Tests/Fixtures/messy` (format in its README). Used by Debug
/// Simulator builds and by `Tests/MessyEval.swift`. Never compiled into Release.
nonisolated struct MessyLibrary {
  struct Moment: Decodable {
    var at: String; var also: [String]?; var value: String; var kind: String; var day: Int?; var who: String?; var what: String
  }
  struct Question: Decodable {
    var id: String; var q: String; var type: String; var evidence: [String]?; var expect: [[String]]?
    var forbid: [String]?; var absent: Bool?; var answer: String?
  }
  struct Labels: Decodable { var moments: [Moment]; var questions: [Question] }

  var entries = [Entry]()
  var topics = [Topic]()
  /// Recording keys and `key@m:ss` line references to stored ids.
  var ids = [String: String]()
  var labels = Labels(moments: [], questions: [])
  /// What each recording really is, for reports only.
  var kinds = [String: String]()
  /// When each recording really started, whether or not the recorder said so.
  var starts = [String: Date]()
  let owner = "Jordan"
  private var days = [String: Date]()

  /// Reads one or more sets, such as `dev` and `held`. Undated recordings share one import minute.
  init(_ sets: [URL], now: Date = Date(), calendar: Calendar = .current) throws {
    let today = calendar.startOfDay(for: now)
    let imported = calendar.date(byAdding: .hour, value: -3, to: now) ?? now
    for set in sets {
      let files = try FileManager.default.contentsOfDirectory(at: set, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
      for file in files { try read(String(contentsOf: file, encoding: .utf8), today: today, imported: imported, calendar: calendar) }
      let labels = set.appending(path: "labels.json")
      if FileManager.default.fileExists(atPath: labels.path) {
        var more = try JSONDecoder().decode(Labels.self, from: Data(contentsOf: labels))
        for i in more.questions.indices {
          more.questions[i].q = weekdays(more.questions[i].q, from: nil, calendar)
          more.questions[i].expect = more.questions[i].expect?.map { $0.map { weekdays($0, from: nil, calendar) } }
          more.questions[i].forbid = more.questions[i].forbid?.map { weekdays($0, from: nil, calendar) }
          more.questions[i].answer = more.questions[i].answer.map { weekdays($0, from: nil, calendar) }
        }
        for i in more.moments.indices { more.moments[i].what = weekdays(more.moments[i].what, from: nil, calendar) }
        self.labels.moments += more.moments
        self.labels.questions += more.questions
      }
    }
  }

  static func seconds(_ stamp: some StringProtocol) -> Double? {
    let parts = stamp.split(separator: ":").map { Double($0) }
    guard parts.count >= 2, !parts.contains(nil) else { return nil }
    return parts.reduce(0) { $0 * 60 + $1! }
  }

  /// "{+3}" is the weekday three days after the recording; "{lot+3}" after recording `lot`.
  private func weekdays(_ text: String, from day: Date?, _ calendar: Calendar) -> String {
    guard text.contains("{"), let r = try? NSRegularExpression(pattern: #"\{([A-Za-z0-9_]*)([+-]\d+)\}"#) else { return text }
    var out = text
    for m in r.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
      guard let whole = Range(m.range, in: out), let k = Range(m.range(at: 1), in: out), let n = Range(m.range(at: 2), in: out),
            let offset = Int(out[n].replacingOccurrences(of: "+", with: "")),
            let base = out[k].isEmpty ? day : days[String(out[k])],
            let date = calendar.date(byAdding: .day, value: offset, to: base) else { continue }
      out.replaceSubrange(whole, with: calendar.weekdaySymbols[calendar.component(.weekday, from: date) - 1])
    }
    return out
  }

  private mutating func read(_ text: String, today: Date, imported: Date, calendar: Calendar) throws {
    var recording: Entry?
    var key = ""
    var lines = [Entry]()
    var pending = [Topic]()
    var start = today
    func finish(_ me: inout MessyLibrary) {
      guard var rec = recording else { return }
      rec.duration = (lines.last?.offset ?? 0) + 15
      me.entries.append(rec)
      for i in lines.indices { lines[i].until = i + 1 < lines.count ? min(lines[i].offset + 12, lines[i + 1].offset) : lines[i].offset + 8 }
      me.entries += lines
      me.topics += pending
    }
    for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("#") {
        finish(&self)
        var fields = [String: String]()
        for part in line.dropFirst().split(separator: "|") {
          let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
          if pair.count == 2 { fields[pair[0]] = pair[1] }
        }
        guard let k = fields["key"], let day = fields["day"].flatMap(Int.init), let time = fields["time"].flatMap(Self.seconds) else { recording = nil; continue }
        key = k
        let date = calendar.date(byAdding: .day, value: day, to: today) ?? today
        start = date.addingTimeInterval(time * 60)
        let dated = fields["dated"] != "no"
        var rec = Entry(kind: .recording, text: fields["title"] ?? "Recording", created: dated ? start : imported, state: .ready)
        rec.captured = dated ? start : nil
        rec.origin = "Plaud"
        rec.finished = rec.created
        rec.speechEngine = "fixture"
        rec.audioReleased = rec.created
        ids[key] = rec.id
        starts[rec.id] = start
        days[key] = date
        kinds[rec.id] = fields["kind"] ?? ""
        recording = rec
        lines = []
        pending = []
      } else if line.hasPrefix("@topic"), let rec = recording {
        let body = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
        let range = body.split(separator: " ").first.map(String.init) ?? ""
        let ends = range.split(whereSeparator: { "-–".contains($0) }).compactMap(Self.seconds)
        let words = body.dropFirst(range.count).split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if ends.count == 2, let title = words.first {
          pending.append(Topic(recording: rec.id, start: ends[0], end: ends[1], title: title, summary: words.count > 1 ? words[1] : nil))
        }
      } else if line.hasPrefix("["), let close = line.firstIndex(of: "]"), let rec = recording {
        var stamp = String(line[line.index(after: line.startIndex)..<close])
        let unsure = stamp.hasSuffix("~")
        if unsure { stamp.removeLast() }
        let rest = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
        guard let at = Self.seconds(stamp), let colon = rest.firstIndex(of: ":") else { continue }
        let who = rest[..<colon].trimmingCharacters(in: .whitespaces)
        let words = weekdays(rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces), from: days[key], calendar)
        var span = Entry(kind: .span, text: words, source: rec.id, offset: at, created: rec.created.addingTimeInterval(at), state: .ready)
        span.speaker = who == "?" ? nil : who
        span.speechConfidence = unsure ? 0.25 : 0.6 + Double((lines.count * 37) % 35) / 100
        span.speechEngine = "fixture"
        ids[key + "@" + stamp] = span.id
        lines.append(span)
      }
    }
    finish(&self)
  }
}
#endif
