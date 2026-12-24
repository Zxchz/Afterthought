import Foundation
import SoundAnalysis

/// Runs iOS's built-in sound recognition over a recording. On the phone, nothing downloaded.
nonisolated enum MusicFinder {
  static func windows(_ url: URL) async throws -> [Music.Window] {
    // Only this call uses it, apart from cancelling, which is safe from anywhere.
    nonisolated(unsafe) let analyzer = try SNAudioFileAnalyzer(url: url)
    let listener = Listener()
    try analyzer.add(SNClassifySoundRequest(classifierIdentifier: .version1), withObserver: listener)
    await withTaskCancellationHandler {
      await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in analyzer.analyze { _ in done.resume() } }
    } onCancel: { analyzer.cancelAnalysis() }
    try Task.checkCancellation()
    return listener.windows
  }

  private final class Listener: NSObject, SNResultsObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var heard = [Music.Window]()
    var windows: [Music.Window] { lock.withLock { heard } }

    func request(_ request: SNRequest, didProduce result: SNResult) {
      guard let r = result as? SNClassificationResult else { return }
      func level(_ name: String) -> Double { r.classification(forIdentifier: name)?.confidence ?? 0 }
      let range = r.timeRange
      let w = Music.Window(start: range.start.seconds, end: range.end.seconds, speech: level("speech"),
                           tune: ["singing", "choir_singing", "rapping", "music"].map(level).max() ?? 0)
      lock.withLock { heard.append(w) }
    }
  }
}
