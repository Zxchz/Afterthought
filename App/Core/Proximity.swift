import Foundation

/// How close a voice was to the recorder. A NotePin is worn on the body, so the wearer's speech
/// reaches it far louder than anyone else's. Loudness alone never names anyone: it supports a
/// voice match, vetoes an implausible one and picks which speaker to ask the owner about.
nonisolated enum Proximity {
  /// Typical speech level of 16 kHz mono samples, in dBFS: the 80th percentile of 30 ms frame
  /// levels, so pauses inside a segment don't pull it down. −120 for silence.
  static func level(_ samples: ArraySlice<Float>) -> Float {
    let frame = 480
    guard samples.count >= frame else { return rms(samples) }
    var levels = [Float]()
    levels.reserveCapacity(samples.count / frame)
    var start = samples.startIndex
    while start + frame <= samples.endIndex {
      levels.append(rms(samples[start..<(start + frame)]))
      start += frame
    }
    levels.sort()
    return levels[min(levels.count - 1, Int(Float(levels.count) * 0.8))]
  }

  static func rms(_ samples: ArraySlice<Float>) -> Float {
    guard !samples.isEmpty else { return -120 }
    var sum: Float = 0
    for s in samples { sum += s * s }
    let value = (sum / Float(samples.count)).squareRoot()
    return value > 0.000_001 ? max(-120, 20 * log10(value)) : -120
  }

  /// One diarized speaker's speech in a recording.
  struct Cluster: Sendable, Hashable {
    var label: String
    var seconds: Double
    /// Median of segment levels, weighted by segment length.
    var level: Float
  }

  /// Length-weighted median of segment levels.
  static func median(_ segments: [(level: Float, seconds: Double)]) -> Float {
    let sorted = segments.filter { $0.seconds > 0 }.sorted { $0.level < $1.level }
    let total = sorted.reduce(0) { $0 + $1.seconds }
    guard total > 0 else { return -120 }
    var running = 0.0
    for s in sorted {
      running += s.seconds
      if running >= total / 2 { return s.level }
    }
    return sorted.last?.level ?? -120
  }

  /// Initial values, to be calibrated against consented NotePin recordings.
  static let wearerMargin: Float = 6
  static let minimumSpeech = 4.0
  /// A voice this much quieter than the loudest speaker is not the wearer, whatever it sounds like.
  static let vetoMargin: Float = 10

  /// The speaker most likely wearing the recorder: at least `minimumSpeech` seconds of speech and
  /// `margin` dB louder than every other speaker with enough speech. Nil when no one clearly leads,
  /// as in a lecture the wearer only listened to.
  static func wearer(_ clusters: [Cluster], margin: Float = wearerMargin, minimum: Double = minimumSpeech) -> String? {
    let heard = clusters.filter { $0.seconds >= minimum }.sorted { $0.level > $1.level }
    guard let first = heard.first else { return nil }
    if heard.count == 1 {
      // Only one person spoke enough. Quiet speech nearby can still mark someone else.
      let others = clusters.filter { $0.label != first.label }
      return others.allSatisfy({ first.level - $0.level >= margin }) ? first.label : nil
    }
    return first.level - heard[1].level >= margin ? first.label : nil
  }

  /// Whether a speaker is the owner, from their best voice similarity to the owner's profile
  /// (`lead` is its margin over the next profile, nil with only one profile) and how close they
  /// sounded. A clear match stays a match unless the voice was far quieter than the loudest
  /// speaker. A closer, weaker match counts only when this speaker is the wearer.
  static func isOwner(similarity: Float, lead: Float?, level: Float, loudest: Float, wearer: Bool) -> Bool {
    if loudest - level >= vetoMargin { return false }
    if similarity >= 0.72 && (lead ?? 1) >= 0.08 { return true }
    return wearer && similarity >= 0.6 && (lead ?? 1) >= 0.04
  }
}
