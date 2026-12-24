import SwiftUI

/// Speech model downloads and deletes. Lives with the app rather than the settings page, so leaving
/// the page doesn't lose sight of a download.
@MainActor @Observable final class SpeechModels {
  private(set) var downloading: RecordingSpeech?
  private(set) var progress = 0.0
  /// What is ready, and how much space each model takes. Read from disk by `refresh`.
  private(set) var installed = Set<RecordingSpeech>()
  private(set) var sizes: [RecordingSpeech: Int64] = [:]
  var error: String?
  @ObservationIgnored private var task: Task<Void, Never>?

  init() { installed = Set(RecordingSpeech.allCases.filter(\.installed)) }

  func refresh() async {
    let found = await Task.detached(priority: .userInitiated) {
      RecordingSpeech.allCases.map { ($0, $0.installed, $0.bytesOnDisk) }
    }.value
    installed = Set(found.filter(\.1).map(\.0))
    sizes = Dictionary(uniqueKeysWithValues: found.map { ($0.0, $0.2) })
  }

  /// Downloads a model and switches to it.
  func download(_ model: RecordingSpeech) {
    guard downloading == nil, model != .apple else { return }
    error = nil
    progress = 0
    downloading = model
    // A locked phone would stop it.
    UIApplication.shared.isIdleTimerDisabled = true
    task = Task {
      do {
        try await model.install { value in
          Task { @MainActor [weak self] in
            guard let self, self.downloading == model else { return }
            self.progress = max(self.progress, value)
          }
        }
        UserDefaults.standard.set(model.rawValue, forKey: RecordingSpeech.preferenceKey)
      } catch {
        if Task.isCancelled {
          try? model.remove()
        } else {
          self.error = "Couldn’t download \(model.title). Check your connection and free storage, then try again. It picks up where it stopped."
        }
      }
      UIApplication.shared.isIdleTimerDisabled = false
      downloading = nil
      task = nil
      await refresh()
    }
  }

  func cancel() { task?.cancel() }

  /// Deletes a download. If it was the chosen model, the best one left takes over.
  /// `idle` is false while another model is transcribing, whose prepared copy has to stay.
  func delete(_ model: RecordingSpeech, idle: Bool) async {
    guard downloading != model, model != .apple else { return }
    error = nil
    do {
      try await Task.detached(priority: .userInitiated) {
        try model.remove()
        if idle { RecordingSpeech.clearPrepared() }
      }.value
    } catch {
      self.error = "Couldn’t delete \(model.title). Try again."
    }
    if UserDefaults.standard.string(forKey: RecordingSpeech.preferenceKey) == model.rawValue, !model.installed {
      UserDefaults.standard.set(RecordingSpeech.best.rawValue, forKey: RecordingSpeech.preferenceKey)
    }
    await refresh()
  }

  /// What new recordings would use if this model were deleted.
  func successor(of model: RecordingSpeech) -> RecordingSpeech {
    [.cohereNano, .parakeetEnglish].first { $0 != model && installed.contains($0) } ?? .apple
  }
}
