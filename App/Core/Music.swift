import Foundation

/// Tells lyrics from talk, from what iOS's own sound recognition heard in each stretch of audio.
/// Someone talking over a song still sounds mostly like speech, so their lines stay. Only lines
/// where the song clearly had the room are marked, and marking never removes a word.
nonisolated enum Music {
  struct Window: Sendable {
    var start: Double
    var end: Double
    var speech: Double
    /// The strongest of singing, rapping and music.
    var tune: Double
  }

  static func isSong(speech: Double, tune: Double) -> Bool { speech < 0.65 && tune >= 0.4 && tune > speech }

  /// Which lines were sung or played, by position. Lines nothing was heard for are left alone.
  static func songs(_ lines: [(start: Double, end: Double)], in windows: [Window]) -> Set<Int> {
    let windows = windows.sorted { $0.start < $1.start }
    let longest = windows.map { $0.end - $0.start }.max() ?? 0
    var out = Set<Int>(), first = 0
    for i in lines.indices.sorted(by: { lines[$0].start < lines[$1].start }) {
      let (start, end) = (lines[i].start, max(lines[i].end, lines[i].start + 0.5))
      while first < windows.count, windows[first].start + longest <= start { first += 1 }
      var weight = 0.0, speech = 0.0, tune = 0.0, j = first
      while j < windows.count, windows[j].start < end {
        let shared = min(end, windows[j].end) - max(start, windows[j].start)
        if shared > 0 { weight += shared; speech += shared * windows[j].speech; tune += shared * windows[j].tune }
        j += 1
      }
      if weight > 0, isSong(speech: speech / weight, tune: tune / weight) { out.insert(i) }
    }
    return out
  }
}
