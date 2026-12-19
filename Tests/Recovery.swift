import Foundation

@main struct Recovery {
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let db = try Vault(dir)
    var job = Entry(kind: .task, text: "Essay", project: "school")
    job.state = .queued
    try db.save(job)
    job = try db.load()[0]
    let attempt = try db.claim(job)
    let server = [Remote(id: "123", projectId: "school", title: "Essay", content: attempt.marker)]
    // Remote committed, reply lost before persistence.
    let restart = try Vault(dir)
    let recovered = try restart.load()[0]
    precondition(recovered.state == .checking)
    precondition((try? restart.claim(job)) == nil)
    precondition(recovered.match(server)?.id == "123")
    precondition(recovered.match(server + server) == nil)
    precondition(recovered.match([]) == nil)
    var n = 0
    for cut in 0..<5 {
      for reply in 0..<3 {
        for lag in [0, 2, 10] {
          var row = Entry(kind: .task, text: "Trial", project: "test", state: .queued)
          try db.save(row)
          row.revision = 1
          var remote = [Remote]()
          if cut > 0 { row = try db.claim(row) }
          if cut > 1 {
            remote.append(
              Remote(id: "test", projectId: "test", title: "Trial", content: row.marker))
          }
          if cut > 2 && reply == 0 {
            row.remote = "test"
            try db.save(row)
          }
          if cut > 3 && reply == 0 && lag == 0 {
            row.state = .verified
            row.revision += 1
            try db.save(row)
          }
          let reopened = try Vault(dir)
          var recovered = try reopened.load()[0]
          if recovered.state == .queued {
            recovered = try reopened.claim(recovered)
            remote.append(
              Remote(id: "test", projectId: "test", title: "Trial", content: recovered.marker))
          }
          for i in 0..<3 where recovered.state != .verified {
            if let record = recovered.match(i >= lag ? remote : []) {
              recovered.remote = record.id
              recovered.state = .verified
              try reopened.save(recovered)
            }
          }
          precondition(remote.count == (cut == 1 ? 0 : 1))
          precondition((recovered.state == .verified) == (lag <= 2 && cut != 1))
          n += 1
        }
      }
    }
    var note = Entry(kind: .note, text: "Friday")
    try db.save(note)
    note.revision = 1
    note.text = "Thursday"
    try db.save(note)
    let edited = try db.load()[0]
    precondition(edited.text == "Thursday")
    try db.save(edited, delete: true)
    let all = try db.load()
    precondition(!all.contains { $0.id == note.id })
    precondition(Entry.cue("added to Tick Tick."))
    let positive = "Hey Memo, add buy milk to TickTick"
    let t = DirectRule.proposal(positive, alias: "Hey Memo", project: "list", history: [])
    precondition(t?.text == "buy milk" && t?.automatic == true)
    for phrase in [
      "She said " + positive, "Hey Memo, add no milk to TickTick",
      "Hey Memo, add milk tomorrow to TickTick", "Hey Memo, add milk and tea to TickTick",
      "Hey Memo, add https://example.org to TickTick",
    ] {
      precondition(
        DirectRule.proposal(phrase, alias: "Hey Memo", project: "list", history: []) == nil)
    }
    precondition(
      DirectRule.proposal(positive, alias: "Hey Memo", project: "list", history: [t!]) == nil)
    var dated = job
    dated.due = Date(timeIntervalSince1970: 1_800_000_000)
    var fetched = server[0]
    precondition(dated.match([fetched]) == nil)
    fetched.dueDate = dated.dateFormat.string(from: dated.due!)
    fetched.timeZone = dated.zone
    precondition(dated.match([fetched]) != nil)
    fetched.projectId = "elsewhere"
    precondition(dated.match([fetched]) == nil)
    print("Direct rule, duplicate and deadline tests passed")
    let parts = ["Memo, I", " have an essay due tonight, added to", " Tick Tick."].map {
      Entry(kind: .span, text: $0)
    }
    let hits = Review.suggestions(parts, prior: [], source: "test")
    precondition(hits.count == 1 && hits.first?.text == "Essay" && hits.first?.state == .review)
    precondition(Review.title("Memo, add buy milk to Tick Tick tomorrow.") == "Buy milk")
    precondition(Review.title("She said add milk to TickTick").isEmpty)
    // A cue without a request never leaves a blank task in review.
    let chatter = ["They make a big to-do about their homemade sauce.", "She said add milk to TickTick."].map {
      Entry(kind: .span, text: $0)
    }
    precondition(Review.suggestions(chatter, prior: [], source: "test").isEmpty)
    // Audio goes after transcription only when another copy exists and processing is done.
    var plaud = Entry(kind: .recording, text: "Synthetic", state: .ready, evidence: "a.caf", digest: "d", finished: Date())
    plaud.origin = "Plaud history"
    let line = Entry(kind: .span, text: "Hello.", source: plaud.id)
    precondition(plaud.mayReleaseAfterTranscript(rows: [plaud, line]))
    precondition(!plaud.mayReleaseAfterTranscript(rows: [plaud]), "no transcript yet")
    var mine = plaud
    mine.origin = "Recorded here"
    precondition(!mine.mayReleaseAfterTranscript(rows: [mine, line]), "the only copy stays")
    var scanning = plaud
    scanning.state = .processing
    precondition(!scanning.mayReleaseAfterTranscript(rows: [scanning, line]))
    var sending = Entry(kind: .task, text: "Buy milk", source: plaud.id, state: .queued)
    sending.anchor = line.id
    precondition(!plaud.mayReleaseAfterTranscript(rows: [plaud, line, sending]), "wait for deliveries")
    var released = plaud
    released.evidence = nil
    precondition(!released.mayReleaseAfterTranscript(rows: [released, line]))
    print("Split transcript review tests passed")
    print(n, "reopen cases, note revision/delete and ASR cue passed")
    print("Lost reply, stale claim, ambiguous lookup passed")
  }
}
