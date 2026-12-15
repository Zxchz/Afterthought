import Foundation
import os

/// Signposts and counters for Instruments (Points of Interest and os_signpost). They carry
/// counts and timings only: never titles, transcript text, names or identifiers.
enum Perf {
  static let signposter = OSSignposter(subsystem: "org.afterthought.memo", category: .pointsOfInterest)
  private static let log = Logger(subsystem: "org.afterthought.memo", category: "Performance")
  /// Whole-library reads since launch. An unchanged return must not add one.
  private(set) static var reloads = 0
  private(set) static var skipped = 0

  static func begin(_ name: StaticString) -> (StaticString, OSSignpostIntervalState) {
    (name, signposter.beginInterval(name, id: signposter.makeSignpostID()))
  }

  static func end(_ interval: (StaticString, OSSignpostIntervalState)) {
    signposter.endInterval(interval.0, interval.1)
  }

  static func reloaded(_ count: Int) {
    reloads += 1
    signposter.emitEvent("Library read")
    log.debug("Library read \(reloads, privacy: .public) · \(count, privacy: .public) rows")
  }

  static func skippedReload() {
    skipped += 1
    signposter.emitEvent("Library unchanged")
  }

  static func event(_ name: StaticString) { signposter.emitEvent(name) }
}
