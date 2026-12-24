import Foundation

/// Cuts audio where nobody is speaking, so a recognizer that hears one short window at a time never
/// gets half a word. Works on 16 kHz mono samples.
nonisolated enum SpeechPieces {
  static let rate = 16_000

  /// The end of a piece that starts at `start` and is at most `limit` samples: the quietest tenth of
  /// a second within `search` samples of that limit, or the end of the audio if it all fits.
  static func cut(_ samples: [Float], from start: Int, limit: Int, search: Int) -> Int {
    let hard = start + max(limit, 1)
    guard hard < samples.count else { return samples.count }
    let window = rate / 10
    var at = max(start + 1, hard - max(search, 0))
    var best = (end: hard, energy: Float.infinity)
    while at + window <= hard {
      var energy: Float = 0
      for i in at..<(at + window) { energy += samples[i] * samples[i] }
      // Later wins a tie, so silence doesn't shorten the piece more than it has to.
      if energy <= best.energy { best = (at + window / 2, energy) }
      at += window / 2
    }
    return best.end
  }

  /// Every sample exactly once, in order.
  static func split(_ samples: [Float], limit: Int) -> [Range<Int>] {
    var out = [Range<Int>]()
    var start = 0
    while start < samples.count {
      let end = cut(samples, from: start, limit: limit, search: limit / 4)
      out.append(start..<end)
      start = end
    }
    return out
  }

  struct Word: Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double
  }

  /// Times for every word of `text`. The recognizer can leave a word untimed; spreading them evenly
  /// over the piece is less exact than its own times, but no word goes missing.
  static func timed(_ text: String, timings: [Word], duration: Double) -> [Word] {
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    func spoken(_ w: String) -> Bool { w.contains { $0.isLetter || $0.isNumber } }
    let usable = timings.allSatisfy { $0.start.isFinite && $0.end.isFinite }
    if usable, !timings.isEmpty, timings.count(where: { spoken($0.text) }) >= words.count(where: spoken) {
      return timings.map {
        let start = min(max($0.start, 0), duration)
        return Word(text: $0.text, start: start, end: min(max($0.end, start), duration))
      }
    }
    let step = duration / Double(max(words.count, 1))
    return words.enumerated().map { Word(text: $1, start: Double($0) * step, end: Double($0 + 1) * step) }
  }
}
