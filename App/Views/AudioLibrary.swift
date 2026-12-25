import SwiftUI

/// Which recordings have their audio on this iPhone and which only have a transcript, and the way
/// to bring the audio back.
struct AudioLibraryView: View {
  @Environment(Store.self) private var store
  @AppStorage(AudioKeeping.key) private var keepDays = AudioKeeping.usual
  @AppStorage(RecordingSpeech.preferenceKey) private var engine = RecordingSpeech.apple
  @State private var showing: Shelf?
  @State private var sizes = [String: Int64]()
  @State private var confirmDownload = false
  @State private var confirmReprocess = false

  private enum Shelf: Hashable { case here, missing }

  private var ready: [Entry] { store.recordings.filter { $0.state == .ready } }
  private var here: [Entry] { ready.filter { $0.evidence != nil } }
  private var missing: [Entry] { ready.filter { $0.evidence == nil } }
  /// Opens on whichever list needs the owner: what is missing, if anything is.
  private var shelf: Shelf { showing ?? (missing.isEmpty ? .here : .missing) }

  var body: some View {
    let here = here, missing = missing, away = store.missingAudio
    Form {
      Section {
        LabeledContent("With audio", value: "\(here.count) of \(here.count + missing.count)")
        LabeledContent("Space used", value: sizes.values.reduce(0, +).formatted(.byteCount(style: .file)))
        Picker("Keep Plaud audio", selection: $keepDays) {
          Text("Always").tag(AudioKeeping.always)
          Text("30 days").tag(30)
          Text("7 days").tag(7)
          Text("Until transcribed").tag(0)
        }
      } footer: { Text(keepFooter) }

      if let run = store.reprocessRun {
        Section {
          ReprocessStatus(run: run)
          Button("Stop", role: .destructive) { store.stopReprocessing() }
        } footer: {
          Text("Continues where it stopped if you lock the iPhone or close the app.")
        }
      } else if !ready.isEmpty {
        Section {
          if !away.isEmpty {
            Button("Download missing audio") { confirmDownload = true }
              .confirmationDialog("Download audio for \(away.count) recording\(away.count == 1 ? "" : "s")?", isPresented: $confirmDownload, titleVisibility: .visible) {
                Button("Download") { store.startDownload(away.map(\.id)) }
              } message: {
                Text("About \(size(away, AudioKeeping.bytesPerSecond)) from Plaud, one at a time. " + (keepDays == AudioKeeping.always
                  ? "It takes about \(size(away, SmallAudio.usualBytesPerSecond)) here once made smaller. " : "Anything older than your limit is removed again. ")
                  + "Transcripts stay as they are.")
              }
          }
          Button("Transcribe everything again") { confirmReprocess = true }
            .confirmationDialog("Transcribe everything again?", isPresented: $confirmReprocess, titleVisibility: .visible) {
              Button("Transcribe again") { store.startReprocessAll() }
            } message: { Text(reprocessMessage(away)) }
        } footer: {
          Text("Transcribing again also downloads any missing audio first.")
        }
      }

      Section {
        Picker("Show", selection: Binding(get: { shelf }, set: { showing = $0 })) {
          Text("Audio here · \(here.count)").tag(Shelf.here)
          Text("Transcript only · \(missing.count)").tag(Shelf.missing)
        }
        .pickerStyle(.segmented)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
      }
      Section {
        let shown = shelf == .here ? here : missing
        if shown.isEmpty {
          Text(shelf == .here ? "No audio on this iPhone." : "Every recording has its audio here.")
            .font(Typeface.callout).foregroundStyle(Palette.secondary)
        }
        ForEach(shown) { e in
          NavigationLink(value: Route.recording(e.id)) { AudioRow(e: e, bytes: sizes[e.id]) }
        }
      }
    }
    .formStyle()
    .navigationTitle("Audio")
    .navigationBarTitleDisplayMode(.inline)
    .task(id: store.revision) { sizes = await store.audioSizes() }
  }

  private var keepFooter: String {
    let more = " Audio you record in Afterthought always stays, untouched."
    switch keepDays {
    case AudioKeeping.always: return "After transcribing, audio is made about three times smaller and kept, so you can replay it or transcribe it again." + more
    case 0: return "Audio from Plaud is removed once it’s transcribed. Plaud keeps the original." + more
    default: return "After transcribing, audio is made about three times smaller. It’s removed when the recording is \(keepDays) days old. Plaud keeps the original." + more
    }
  }

  private func size(_ list: [Entry], _ rate: Double) -> String {
    Int64(list.compactMap(\.duration).reduce(0, +) * rate).formatted(.byteCount(style: .file))
  }

  private func reprocessMessage(_ away: [Entry]) -> String {
    let speech = store.speech.installed.contains(engine) ? engine : .apple
    var text = "Uses \(speech.title)."
    if !away.isEmpty { text += " Downloads audio for \(away.count) from Plaud first, about \(size(away, AudioKeeping.bytesPerSecond))." }
    return text + " Names, titles, requests and memories stay. It can take a while, and continues where it stopped."
  }
}

/// Its own view, so progress redraws this line and not the list below it.
struct ReprocessStatus: View {
  @Environment(Store.self) private var store
  let run: ReprocessRun
  var body: some View {
    let going = store.reprocessing != nil
    Status(text: going ? store.importLine ?? "Working" : "Paused · \(run.done) of \(run.total)",
           symbol: going ? "arrow.down.circle" : "pause.circle", tone: going ? .live : .caution)
      .monospacedDigit()
  }
}

private struct AudioRow: View {
  @Environment(Store.self) private var store
  let e: Entry
  let bytes: Int64?
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(store.title(of: e)).font(Typeface.body).foregroundStyle(Palette.ink).lineLimit(2)
      Text(detail).font(Typeface.meta).foregroundStyle(Palette.tertiary)
    }
    .accessibilityElement(children: .combine)
  }
  private var detail: String {
    var parts = [String]()
    if let day = e.captured { parts.append(day.dayLabel) }
    if let d = e.duration { parts.append(Entry.length(d)) }
    if let bytes { parts.append(bytes.formatted(.byteCount(style: .file))) }
    if e.evidence == nil, !AudioReturn.isFromPlaud(e) { parts.append("not from Plaud") }
    return parts.joined(separator: " · ")
  }
}
