import Foundation

/// Synthetic checks for wearer detection. The first two reproduce the failures of the old rule
/// (voice similarity alone): the wearer missed because their profile came from another
/// microphone, and a similar-sounding classmate labelled "You".
@main struct ProximityTests {
  static func check(_ value: Bool, _ message: String) {
    guard value else { fatalError("FAILED: \(message)") }
    print("ok · \(message)")
    fflush(stdout)
  }

  /// The old owner rule, as `VoiceEngine.identify` applied it before proximity.
  static func oldRule(similarity: Float, lead: Float?) -> Bool { similarity >= 0.72 && (lead ?? 1) >= 0.08 }

  static func tone(_ amplitude: Float, seconds: Double, silenceFirst: Double = 0) -> [Float] {
    let quiet = [Float](repeating: 0, count: Int(silenceFirst * 16_000))
    let sound = (0..<Int(seconds * 16_000)).map { amplitude * sin(Float($0) * 2 * .pi * 220 / 16_000) }
    return quiet + sound
  }

  static func main() {
    // MARK: Levels
    let loud = Proximity.level(tone(0.1, seconds: 1)[...])
    check(abs(loud - -23) < 0.5, "a 0.1 sine reads about −23 dBFS (\(loud))")
    let paused = Proximity.level(tone(0.1, seconds: 1, silenceFirst: 0.6)[...])
    check(abs(paused - loud) < 0.5, "pauses inside a segment don't lower its level (\(paused))")
    let far = Proximity.level(tone(0.01, seconds: 1)[...])
    check(abs((loud - far) - 20) < 0.5, "a tenth of the amplitude is 20 dB quieter")
    check(Proximity.level([Float](repeating: 0, count: 1_000)[...]) == -120, "silence is −120")
    check(Proximity.level([][...]) == -120, "no samples is −120")
    check(Proximity.median([(-20, 1), (-30, 10), (-25, 1)]) == -30, "the median is weighted by length")

    // MARK: Who is wearing the recorder
    let wearer = Proximity.Cluster(label: "Speaker 1", seconds: 40, level: -22)
    let friend = Proximity.Cluster(label: "Speaker 2", seconds: 35, level: -34)
    check(Proximity.wearer([wearer, friend]) == "Speaker 1", "the much louder voice is the wearer")
    check(Proximity.wearer([Proximity.Cluster(label: "A", seconds: 40, level: -25), Proximity.Cluster(label: "B", seconds: 30, level: -28)]) == nil,
          "two voices at similar levels: no wearer")
    check(Proximity.wearer([Proximity.Cluster(label: "A", seconds: 2, level: -15), friend]) == nil,
          "a two-second interjection is too little speech")
    check(Proximity.wearer([wearer]) == "Speaker 1", "a solo memo's only voice is the wearer")
    check(Proximity.wearer([Proximity.Cluster(label: "A", seconds: 60, level: -30), Proximity.Cluster(label: "B", seconds: 2, level: -26)]) == nil,
          "a louder short voice nearby blocks a solo wearer")

    // MARK: Owner decisions
    // 1. Profile recorded on the iPhone microphone, recording from the NotePin: weaker similarity.
    check(!oldRule(similarity: 0.66, lead: nil), "reproduced: the old rule misses the wearer at 0.66")
    check(Proximity.isOwner(similarity: 0.66, lead: nil, level: -22, loudest: -22, wearer: true), "the wearer at 0.66 is now the owner")
    // 2. A classmate whose voice resembles the owner's, much farther from the pin.
    check(oldRule(similarity: 0.74, lead: nil), "reproduced: the old rule labels a similar classmate as the owner")
    check(!Proximity.isOwner(similarity: 0.74, lead: nil, level: -36, loudest: -22, wearer: false), "a similar voice 14 dB quieter is not the owner")
    // 3. A lecture the owner only listened to: the closest voice is a classmate, not the owner.
    let lecturer = Proximity.Cluster(label: "Speaker 1", seconds: 900, level: -38)
    let classmate = Proximity.Cluster(label: "Speaker 2", seconds: 12, level: -30)
    check(Proximity.wearer([lecturer, classmate]) == "Speaker 2", "the closest voice in a lecture is the classmate")
    check(!Proximity.isOwner(similarity: 0.45, lead: nil, level: -30, loudest: -30, wearer: true), "a different voice is never the owner just for being close")
    check(!Proximity.isOwner(similarity: 0.58, lead: nil, level: -30, loudest: -30, wearer: true), "closeness lowers the bar to 0.6, no further")
    // 4. Unchanged cases.
    check(Proximity.isOwner(similarity: 0.8, lead: nil, level: -26, loudest: -22, wearer: false), "a clear match a little quieter still counts")
    check(!Proximity.isOwner(similarity: 0.8, lead: 0.05, level: -22, loudest: -22, wearer: false), "a clear match too close to another profile does not")
    check(!Proximity.isOwner(similarity: 0.65, lead: 0.02, level: -22, loudest: -22, wearer: true), "a close weak match must still lead other profiles")
    profiles()
    print("Proximity passed")
  }
}

extension ProximityTests {
  /// Voice profiles learn from the NotePin, not the phone, once they can.
  static func profiles() {
    var v = Voice(name: "You", isOwner: true)
    v.learn([1, 0], fromRecording: false)
    check(v.embedding == [1, 0] && v.samples == 1 && v.recordingSamples == nil, "a phone sample starts a profile")
    v.learn([0.6, 0.8], fromRecording: false)
    check(v.samples == 2 && abs(v.embedding[0] - 0.894) < 0.005, "phone samples average while there is nothing better")
    v.learn([0, 1], fromRecording: true)
    check(v.embedding == [0, 1] && v.samples == 1 && v.recordingSamples == 1, "the first NotePin sample replaces a phone-only profile")
    v.learn([1, 0], fromRecording: false)
    check(v.embedding == [0, 1] && v.samples == 1, "a later phone sample leaves a NotePin profile alone")
    v.learn([1, 0], fromRecording: true)
    check(v.samples == 2 && v.recordingSamples == 2 && abs(v.embedding[0] - 0.707) < 0.01, "NotePin samples then average")
    var fresh = Voice(name: "Sam")
    fresh.learn([0, 1], fromRecording: true)
    check(fresh.embedding == [0, 1] && fresh.samples == 1 && fresh.recordingSamples == 1, "a new person starts from a recording")
  }
}
