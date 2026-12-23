import Foundation

@main struct RecordingSync {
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
    print("History migration, retry, repeat, new item and overlap checks passed")
  }
}
