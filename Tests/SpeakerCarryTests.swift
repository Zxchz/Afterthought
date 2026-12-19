import Foundation

/// Synthetic transcripts only. Reprocessing must keep the names the owner already gave.
@main struct SpeakerCarryTests {
  static func check(_ ok: Bool, _ what: String) {
    if !ok { print("FAIL: " + what); exit(1) }
  }
  typealias P = SpeakerCarry.Piece
  static func p(_ a: Double, _ b: Double, _ s: String?) -> P { P(offset: a, end: b, speaker: s) }

  static func main() {
    // The old run named Alex and Sam; the new run numbers speakers differently.
    let old = [p(0, 60, "Alex"), p(60, 120, "Sam"), p(120, 130, "Speaker 3")]
    let new = [p(0, 58, "Speaker 2"), p(58, 118, "Speaker 1"), p(120, 130, "Speaker 3")]
    let map = SpeakerCarry.names(old: old, new: new)
    check(map["Speaker 2"] == "Alex", "a label that covers Alex becomes Alex: \(map)")
    check(map["Speaker 1"] == "Sam", "a label that covers Sam becomes Sam")
    check(map["Speaker 3"] == nil, "an anonymous old speaker never becomes a name")
    check(map.count == 2, "only clear labels are mapped")

    // Already a name (voice profile match): never overridden.
    let named = SpeakerCarry.names(old: [p(0, 60, "Alex")], new: [p(0, 60, "Jordan")])
    check(named.isEmpty, "a new label that is already a name is untouched")

    // Under 60%: a mixed label stays anonymous.
    let mixed = SpeakerCarry.names(old: [p(0, 50, "Alex"), p(50, 100, "Sam")], new: [p(0, 100, "Speaker 1")])
    check(mixed.isEmpty, "a 50/50 label stays anonymous")
    let slight = SpeakerCarry.names(old: [p(0, 55, "Alex"), p(55, 100, "Sam")], new: [p(0, 100, "Speaker 1")])
    check(slight.isEmpty, "55% is below the threshold")
    let enough = SpeakerCarry.names(old: [p(0, 62, "Alex"), p(62, 100, "Sam")], new: [p(0, 100, "Speaker 1")])
    check(enough["Speaker 1"] == "Alex", "62% carries")

    // Under five seconds of overlap: not enough evidence.
    let brief = SpeakerCarry.names(old: [p(0, 4, "Alex")], new: [p(0, 4, "Speaker 1")])
    check(brief.isEmpty, "four seconds is not enough")
    let five = SpeakerCarry.names(old: [p(0, 5, "Alex")], new: [p(0, 5, "Speaker 1")])
    check(five["Speaker 1"] == "Alex", "five seconds is enough")

    // Silence in the old transcript does not count against a label, anonymous old speech does.
    let gaps = SpeakerCarry.names(old: [p(0, 10, "Alex")], new: [p(0, 100, "Speaker 1")])
    check(gaps["Speaker 1"] == "Alex", "uncovered time is ignored")
    let diluted = SpeakerCarry.names(old: [p(0, 10, "Alex"), p(10, 40, "Speaker 2")], new: [p(0, 40, "Speaker 1")])
    check(diluted.isEmpty, "mostly anonymous old speech keeps the label anonymous")

    // Two new labels may share a name only when each clears the bar by itself.
    let split = SpeakerCarry.names(
      old: [p(0, 100, "Alex")], new: [p(0, 50, "Speaker 1"), p(50, 100, "Speaker 2")])
    check(split["Speaker 1"] == "Alex" && split["Speaker 2"] == "Alex", "both halves independently clear")
    let shared = SpeakerCarry.names(
      old: [p(0, 30, "Alex"), p(30, 100, "Sam")], new: [p(0, 100, "Speaker 1"), p(100, 110, "Speaker 2")])
    check(shared["Speaker 1"] == "Sam" && shared["Speaker 2"] == nil, "a label without overlap gets nothing")

    // Ties never choose arbitrarily.
    let tie = SpeakerCarry.names(old: [p(0, 30, "Alex"), p(30, 60, "Sam")], new: [p(0, 60, "Speaker 1")])
    check(tie.isEmpty, "a tie maps nothing")

    // Unlabelled old lines, empty inputs.
    check(SpeakerCarry.names(old: [], new: [p(0, 60, "Speaker 1")]).isEmpty, "no old transcript, nothing carried")
    check(SpeakerCarry.names(old: [p(0, 60, nil)], new: [p(0, 60, "Speaker 1")]).isEmpty, "unlabelled old lines carry nothing")
    check(SpeakerCarry.names(old: old, new: []).isEmpty, "no new lines")

    // Inheriting without diarization.
    let inherited = SpeakerCarry.inherit(old: [p(0, 10, "Alex"), p(10, 20, "Sam")], new: [p(1, 9, nil), p(6, 14, nil), p(12, 20, nil)])
    check(inherited == ["Alex", nil, "Sam"], "lines inherit only a clear majority: \(inherited)")
    print("SpeakerCarryTests passed")
  }
}
