import Foundation

@main struct RecordingSync {
  /// Reprocessing brings audio back from Plaud only to the recording it belongs to, and saved
  /// progress survives an interruption.
  static func audioReturn() {
    func recording(_ key: String?, digest: String, duration: Double = 60, origin: String? = "Plaud") -> Entry {
      var e = Entry(kind: .recording, text: "Synthetic", digest: digest)
      e.importKey = key.map(InboxFile.fingerprint)
      e.duration = duration
      e.origin = origin
      return e
    }
    let known = recording("a", digest: "A"), old = recording(nil, digest: "B"), here = recording("c", digest: "C")
    let deleted = recording("z", digest: "Z")
    let items = ["a", "b", "c", "d"].map { PlaudItem(id: $0) }
    let plan = AudioReturn.plan([known, old, deleted], library: [known, old, here, deleted], items: items)
    precondition(plan.known.mapValues(\.id) == [known.id: "a"], "found by its saved reference")
    precondition(plan.unclaimed.map(\.id) == ["b", "d"], "never downloads what another recording owns")
    precondition(AudioReturn.matches(old, digest: "B", duration: nil, sameReference: false))
    precondition(!AudioReturn.matches(old, digest: "X", duration: 60, sameReference: false), "the same length isn't proof")
    precondition(AudioReturn.matches(known, digest: "X", duration: 60.4, sameReference: true))
    precondition(!AudioReturn.matches(known, digest: "X", duration: 80, sameReference: true))
    var blank = known; blank.digest = nil; blank.duration = nil
    precondition(!AudioReturn.matches(blank, digest: nil, duration: nil, sameReference: true))
    precondition(AudioReturn.isFromPlaud(old) && !AudioReturn.isFromPlaud(recording(nil, digest: "", origin: "Imported")))

    let defaults = UserDefaults(suiteName: "Afterthought-Return-\(UUID().uuidString)")!
    precondition(AudioKeeping.days(defaults) == AudioKeeping.always, "kept unless changed")
    defaults.set(0, forKey: AudioKeeping.key)
    precondition(AudioKeeping.days(defaults) == 0)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var aged = known
    aged.created = now
    aged.captured = now.addingTimeInterval(-8 * 86_400)
    precondition(AudioKeeping.expired(aged, days: 7, now: now), "history imported today is still old")
    precondition(!AudioKeeping.expired(aged, days: 30, now: now) && !AudioKeeping.expired(aged, days: AudioKeeping.always, now: now))
    aged.captured = now.addingTimeInterval(-6 * 86_400)
    precondition(!AudioKeeping.expired(aged, days: 7, now: now) && AudioKeeping.expired(aged, days: 0, now: now))

    var run = ReprocessRun(["1", "2", "3"])
    run.finish("2", .redone)
    run.finish("2", .redone)
    ReprocessRun.store(run, in: defaults)
    precondition(ReprocessRun.load(defaults) == run && run.pending == ["1", "3"] && run.done == 1 && run.redone == 1)
    ReprocessRun.store(nil, in: defaults)
    precondition(ReprocessRun.load(defaults) == nil)
    var download = ReprocessRun(["1", "2"], audioOnly: true)
    download.finish("1", .redone)
    download.finish("2", .gone)
    precondition(download.summary == "Downloaded audio for 1 recording. 1 couldn’t be found in Plaud. Their transcripts are unchanged.")

    // Smaller copies: only of finished audio that has another copy somewhere.
    var done = known
    done.state = .ready
    done.finished = now
    done.evidence = "abc.caf"
    let line = Entry(kind: .span, text: "Hello.", source: done.id)
    precondition(SmallAudio.eligible(done, rows: [done, line]))
    precondition(!SmallAudio.eligible(done, rows: [done]), "not transcribed yet")
    var mine = done
    mine.origin = "Recorded here"
    precondition(!SmallAudio.eligible(mine, rows: [mine, line]), "the only copy is never rewritten")
    done.evidence = SmallAudio.name(for: "abc.caf")
    precondition(done.evidence == "abc.small.caf" && !SmallAudio.eligible(done, rows: [done, line]), "once is enough")
    let small: Set<String> = ["abc.small.caf"]
    precondition(SmallAudio.isReplaced("abc.caf", by: small) && !SmallAudio.isReplaced("abc.small.caf", by: small))
    precondition(!SmallAudio.isReplaced("other.caf", by: small) && !SmallAudio.isReplaced("abc.slice.caf", by: small))
  }

  static func main() {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let keys = Set((0..<20).map(String.init))
    defaults.set(Array(keys), forKey: "plaud.seen")
    var state = PlaudHistory(defaults)
    state.finish("0")
    state.finish("1")
    state.includeHistory(keys)
    precondition(state.pending.count == 18)
    state.finish("2")
    state.save(defaults)
    var resumed = PlaudHistory(defaults)
    precondition(resumed.pending.count == 17 && !resumed.pending.contains("2"))
    for key in resumed.pending { resumed.finish(key) }
    resumed.includeHistory(keys)
    precondition(resumed.pending.isEmpty && resumed.completed == keys && !resumed.seen.contains("new"))
    precondition(PlaudHistory.mode(start: false, latest: false, history: true, saved: "automatic") == "history")
    precondition(PlaudHistory.mode(start: false, latest: true, history: false, saved: "history") == "latest")
    precondition(PlaudHistory.mode(start: false, latest: false, history: false, saved: "history") == "history")
    precondition(PlaudHistory.newest([
      PlaudItem(id: "older", recorded: Date(timeIntervalSince1970: 1_767_225_600)),
      PlaudItem(id: "newer", recorded: Date(timeIntervalSince1970: 1_780_000_000)),
      PlaudItem(id: "blank")
    ]) == "newer")
    precondition(SpeakerOverlap.dominant(["You": 2.1, "Speaker 2": 1.9], duration: 4) == nil)
    precondition(SpeakerOverlap.dominant(["You": 1, "Speaker 2": 1], duration: 2) == nil)
    precondition(SpeakerOverlap.dominant(["You": 3.6, "Speaker 2": 0.4], duration: 4) == "You")
    precondition(SpeakerOverlap.dominant(["You": 0.4], duration: 4) == nil)
    var library = [Entry]()
    var expected = [String]()
    for label: String? in ["Speaker 1", "You", "Unidentified", "Robin", nil] {
      let recording = Entry(kind: .recording, text: "Example", evidence: "fixture.caf")
      library.append(recording)
      library.append(Entry(kind: .span, text: "Example", source: recording.id, speaker: label))
      if label == nil || label == "Speaker 1" { expected.append(recording.id) }
    }
    precondition(SpeakerOverlap.recheckIDs(library) == expected)
    print("Voice queue includes anonymous and unlabelled recordings and preserves explicit labels")
    audioReturn()
    print("History migration, retry, repeat, new item and overlap checks passed")
  }
}
