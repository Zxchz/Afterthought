import Foundation

extension Store {
  /// Replaces a transcribed recording's audio with a much smaller copy. The original file goes only
  /// after the copy has played from start to end and the library points at it, so an interruption
  /// at any point leaves one good file. `digest` keeps describing the original, which is how a
  /// repeated import or a Plaud download is recognized.
  /// - Parameter owned: the caller is the one working on this recording, so nothing else reads it.
  func shrink(_ id: String, owned: Bool) async {
    guard canProcess, !restoring, let e = entry(id), SmallAudio.eligible(e, rows: rows), let source = file(e) else { return }
    guard let size = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
          Double(size) / max(e.duration ?? 0, 1) > SmallAudio.smallEnough else { return }
    let target = dir.appending(path: SmallAudio.name(for: source.lastPathComponent))
    let work = Task.detached(priority: .utility) { try SmallAudio.write(source, to: target) }
    let made: Bool
    do {
      try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
      made = true
    } catch { made = false }
    guard made else { return }  // The original stays. It is tried again the next time the app opens.
    // Work that started meanwhile may be reading the original.
    guard owned || (!busy && scanning == nil && reprocessing == nil), canProcess, !restoring,
          var latest = entry(id), latest.evidence == e.evidence else {
      try? FileManager.default.removeItem(at: target)
      return
    }
    latest.evidence = target.lastPathComponent
    guard commit([latest]) else {
      try? FileManager.default.removeItem(at: target)
      return
    }
    try? FileManager.default.removeItem(at: source)
  }

  /// Audio saved before this existed, or left large by an interruption.
  func shrinkAll() async {
    for e in recordings where SmallAudio.eligible(e, rows: rows) {
      guard canProcess, !restoring, !busy, scanning == nil, reprocessing == nil else { return }
      await shrink(e.id, owned: false)
    }
    sweepReplaced()
  }

  /// Originals whose smaller copy is already in use, left by a crash between the two steps.
  private func sweepReplaced() {
    let small = Set(recordings.compactMap(\.evidence).filter { $0.hasSuffix(SmallAudio.suffix) })
    guard !small.isEmpty, canProcess, !restoring,
          let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
    let used = Set(recordings.compactMap(\.evidence))
    for name in names where !used.contains(name) && SmallAudio.isReplaced(name, by: small) {
      try? FileManager.default.removeItem(at: dir.appending(path: name))
    }
  }

  /// Whether this recording can be played and transcribed again without a download.
  func hasAudio(_ e: Entry) -> Bool {
    file(e).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
  }

  /// Bytes of audio on this iPhone for each recording that has any.
  func audioSizes() async -> [String: Int64] {
    let files = recordings.compactMap { e in file(e).map { (e.id, $0) } }
    return await Task.detached(priority: .userInitiated) {
      var out = [String: Int64]()
      for (id, url) in files { if let n = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize { out[id] = Int64(n) } }
      return out
    }.value
  }
}
