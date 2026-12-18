import Foundation

@main struct MemoryScanTests {
  static func main() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = Entry(kind: .recording, text: "Old recording")
    let second = Entry(kind: .recording, text: "Another recording")
    let quotes = ["I prefer early mornings.", "I prefer hot tea.", "I prefer long walks.", "I prefer making pottery.", "I prefer making pottery."]
    let lines = quotes.enumerated().map { i, text in
      Entry(kind: .span, text: text, source: first.id, offset: Double(i), speaker: "You")
    }
    let next = Entry(kind: .span, text: "I prefer making pottery.", source: second.id, speaker: "You")
    let named = Entry(kind: .span, text: "I prefer evening walks.", source: second.id, speaker: "Alex")
    let rejected: [(String, String?)] = [
      ("I hate this board game.", nil),
      ("I like all of you guys.", "Speaker 2"),
      ("I prefer traveling by train, but I.", "You"),
      ("I prefer long morning walks?", "You"),
      ("I hate this board game.", "You"),
      ("Memo, remember that the gym opens early.", "Alex")
    ]
    for (quote, speaker) in rejected {
      let line = Entry(kind: .span, text: quote, source: first.id, speaker: speaker)
      precondition(MemoryScan.candidates(first, spans: [line], alias: "Memo", ownerName: nil).isEmpty)
    }
    var unclear = Entry(kind: .span, text: "I prefer early mornings.", source: first.id, speaker: "You")
    unclear.speechConfidence = 0.2
    precondition(MemoryScan.candidates(first, spans: [unclear], alias: "Memo", ownerName: nil).isEmpty)
    var old = Memory(text: "Example")
    old.basis = .heardUnattributed
    precondition(!old.reviewable)
    let candidates = MemoryScan.candidates(first, spans: lines, alias: "Memo", ownerName: nil)
    precondition(candidates.count == 5)
    var corrected = candidates[0]
    corrected.history = [Revision(text: corrected.text, until: Date(), reason: "Edited")]
    corrected.text = "Alex prefers afternoons"
    corrected.subject = "Alex"
    corrected.status = .confirmed
    var confirmed = candidates[1]
    confirmed.status = .confirmed
    let dismissed: Set<String> = [Memory.dismissal(candidates[2].text, subject: nil)]
    do {
      let vault = try Vault(root)
      for row in [first,second,next,named] + lines { try vault.save(row) }
      try vault.put(corrected)
      try vault.put(confirmed)
      let updates = MemoryScan.changes(candidates, existing: try vault.all(Memory.self), dismissed: dismissed)
      precondition(updates.count == 1 && updates[0].sources.count == 2 && updates[0].effectiveBasis == .heardFromYou)
      let saved = try vault.load().first { $0.id == first.id }!
      var stale = saved
      stale.revision += 1
      do { try MemoryScan.persist(updates, recording: stale, in: vault); fatalError("Expected rollback") }
      catch Issue.stale {}
      let afterRollback = try vault.all(Memory.self)
      precondition(afterRollback.count == 2)
      try MemoryScan.persist(updates, recording: saved, in: vault)
    }
    do {
      let vault = try Vault(root)
      let remaining = try vault.load().filter(MemoryScan.pending)
      precondition(remaining.map(\.id) == [second.id])
      let more = MemoryScan.candidates(second, spans: [next,named], alias: "Memo", ownerName: nil)
      let updates = MemoryScan.changes(more, existing: try vault.all(Memory.self), dismissed: dismissed)
      try MemoryScan.persist(updates, recording: remaining[0], in: vault)
    }
    let reopened = try Vault(root)
    let final = try reopened.all(Memory.self)
    let rows = try reopened.load()
    precondition(rows.filter(MemoryScan.pending).isEmpty)
    precondition(final.count == 4 && final.contains(corrected) && final.contains(confirmed))
    precondition(final.contains { $0.status == .suggested && $0.sources.count == 3 })
    precondition(final.contains { $0.subject == "Alex" && $0.effectiveBasis == .heardFromOther })
    precondition(MemoryScan.changes(candidates, existing: final, dismissed: dismissed).isEmpty)
    print("Old transcripts, corrections, dismissals, attribution, deduplication, rollback and restart passed")
  }
}
