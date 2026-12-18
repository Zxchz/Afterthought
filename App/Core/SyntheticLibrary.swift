#if DEBUG || FIXTURES
import Foundation

/// A synthetic library read from `Tests/Fixtures/library.json`. Used by Debug Simulator builds
/// (`AFTERTHOUGHT_FIXTURE_LIBRARY=<path>`) and by the Memo eval. Never compiled into Release.
nonisolated struct SyntheticLibrary {
  struct File: Decodable {
    struct Line: Decodable { var key: String; var t: Double; var speaker: String?; var text: String; var confidence: Double? }
    struct TopicSpec: Decodable { var start: Double; var end: Double; var title: String; var summary: String? }
    struct Recording: Decodable {
      var key: String; var title: String; var day: Int; var hour: Int; var minute: Int; var duration: Double
      var topics: [TopicSpec]?; var lines: [Line]
    }
    struct MemorySpec: Decodable {
      var key: String; var text: String; var kind: String; var status: String; var basis: String
      var subject: String?; var line: String?
    }
    struct NoteSpec: Decodable { var key: String; var day: Int; var text: String }
    struct MessageSpec: Decodable { var role: String; var text: String; var cite: [String]? }
    struct Chat: Decodable { var title: String; var day: Int; var messages: [MessageSpec] }
    struct ReminderSpec: Decodable { var text: String; var line: String? }
    var owner: String
    var recordings: [Recording]
    var memories: [MemorySpec]
    var notes: [NoteSpec]
    var chats: [Chat]
    var reminders: [ReminderSpec]
  }

  var entries = [Entry]()
  var topics = [Topic]()
  var memories = [Memory]()
  var conversations = [Conversation]()
  var messages = [Message]()
  /// Fixture keys to stored ids, so tests can name lines and memories.
  var ids = [String: String]()
  var owner = ""

  init(contentsOf url: URL, now: Date = Date(), calendar: Calendar = .current) throws {
    let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    owner = file.owner
    func day(_ offset: Int, _ hour: Int = 9, _ minute: Int = 0) -> Date {
      let base = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) ?? now
      return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
    }
    for r in file.recordings {
      let start = day(r.day, r.hour, r.minute)
      var rec = Entry(kind: .recording, text: r.title, created: start, state: .ready)
      rec.captured = start
      rec.duration = r.duration
      rec.origin = "Recorded here"
      rec.speechEngine = "fixture"
      rec.memoryScanVersion = MemoryScan.version
      ids[r.key] = rec.id
      entries.append(rec)
      for (i, l) in r.lines.enumerated() {
        var span = Entry(kind: .span, text: l.text, source: rec.id, offset: l.t, created: start.addingTimeInterval(l.t), state: .ready)
        span.speaker = l.speaker
        span.speechConfidence = l.confidence
        span.until = i + 1 < r.lines.count ? min(l.t + 20, r.lines[i + 1].t) : min(l.t + 20, r.duration)
        span.speechEngine = "fixture"
        ids[l.key] = span.id
        entries.append(span)
      }
      for t in r.topics ?? [] {
        topics.append(Topic(recording: rec.id, start: t.start, end: t.end, title: t.title, summary: t.summary, generated: false))
      }
    }
    for n in file.notes {
      var note = Entry(kind: .note, text: n.text, created: day(n.day, 18), state: .ready)
      note.origin = "Memo"
      ids[n.key] = note.id
      entries.append(note)
    }
    for m in file.memories {
      var memory = Memory(text: m.text, kind: MemoryKind(rawValue: m.kind) ?? .fact,
                          status: m.status == "confirmed" ? .confirmed : .suggested, subject: m.subject)
      memory.basis = Basis(rawValue: m.basis)
      if let key = m.line, let line = entries.first(where: { $0.id == ids[key] }) {
        memory.sources = [SourceRef(entry: line.id, offset: line.offset, quote: line.text, label: "Recording", date: line.created)]
      } else {
        memory.sources = [SourceRef(quote: m.text, label: "Chat", date: day(-7))]
      }
      memory.created = day(-7)
      memory.updated = day(-7)
      ids[m.key] = memory.id
      memories.append(memory)
    }
    for chat in file.chats {
      let when = day(chat.day, 11)
      let convo = Conversation(title: chat.title, created: when, updated: when)
      conversations.append(convo)
      for (i, spec) in chat.messages.enumerated() {
        var message = Message(conversation: convo.id, role: spec.role == "user" ? .user : .assistant, text: spec.text,
                              created: when.addingTimeInterval(Double(i)))
        message.citations = (spec.cite ?? []).compactMap { key in
          guard let id = ids[key], let line = entries.first(where: { $0.id == id }) else { return nil }
          let rec = entries.first { $0.id == line.source }
          return Citation(id: id, label: rec?.text ?? "Recording", detail: line.stamp, kind: "span")
        }
        message.provider = spec.role == "user" ? nil : "Fixture"
        messages.append(message)
      }
    }
    for r in file.reminders {
      var action = Entry(kind: .action, text: r.text, created: day(0, 11), state: .review)
      action.connector = "apple"
      action.tool = "create_reminder"
      action.arguments = String(decoding: (try? JSONSerialization.data(withJSONObject: ["title": r.text])) ?? Data(), as: UTF8.self)
      if let key = r.line, let id = ids[key], let line = entries.first(where: { $0.id == id }) {
        action.source = line.source
        action.offset = line.offset
        action.evidence = line.text
      }
      action.reason = "Heard in a recording"
      entries.append(action)
    }
  }
}
#endif
