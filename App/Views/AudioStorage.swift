import SwiftUI
import UniformTypeIdentifiers

struct AudioStorageRow: View {
  @Environment(Store.self) private var store
  let entry: Entry
  @State private var choose = false
  @State private var busy = false
  @State private var confirm = false
  @State private var reference = ""
  @State private var error: String?
  private var missing: Bool {
    guard let file = store.file(entry) else { return true }
    return !FileManager.default.fileExists(atPath: file.path)
  }

  private var size: String {
    guard let bytes = store.file(entry).flatMap({ try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }) else { return "" }
    return " · " + Int64(bytes).formatted(.byteCount(style: .file))
  }

  var body: some View {
    DisclosureGroup(missing ? (entry.audioReleased != nil ? AudioReturn.isFromPlaud(entry) ? "Audio removed · in Plaud" : "Audio removed after transcription" : "Audio offline · restore playback") : "Audio on this iPhone" + size) {
      VStack(alignment: .leading, spacing: Space.s) {
        if let name = entry.sourceFilename { Text(name).textSelection(.enabled) }
        if let ref = entry.plaudReference { Text("Plaud · " + ref) }
        if let date = entry.copyMatched {
          Text("A separate export matched on \(date.formatted()).")
        }
        if missing {
          if let date = entry.audioReleased {
            Text("Removed from this iPhone on \(date.formatted(date: .abbreviated, time: .omitted)). The transcript stays, and the original stays where it came from.")
          }
          if AudioReturn.isFromPlaud(entry) {
            Button("Download from Plaud") { store.startDownload([entry.id]) }.buttonStyle(.chip)
              .disabled(store.reprocessRun != nil)
          }
          Text(
            "To play it here from a file, download the same file from Plaud and attach it. A re-encoded copy won’t match."
          )
          Button("Attach matching audio") { choose = true }.buttonStyle(.chip)
        } else if entry.mayReleaseAudio(matching: entry.digest ?? "", rows: store.rows) {
          Text(
            "Download this recording again from Plaud Web, then choose the file to compare. Turning off Plaud sync can delete its cloud copy."
          )
          TextField("Title or recording ID in Plaud", text: $reference)
            .textFieldStyle(.roundedBorder).autocorrectionDisabled()
          Button("Check Plaud export") { confirm = true }.buttonStyle(.chip)
            .disabled(reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reference.contains("://"))
        } else {
          Text("Kept on this iPhone. Save irreplaceable recordings separately with Share audio.")
        }
        if busy { ProgressView("Checking audio…") }
        if let error { Text(error).foregroundStyle(Palette.caution) }
      }.padding(.vertical, Space.xs)
    }
    .font(Typeface.callout)
    .disabled(busy || store.busy || store.recording)
    .confirmationDialog("Remove the local audio if the files match?", isPresented: $confirm, titleVisibility: .visible)
    {
      Button("I checked Plaud Web · compare and remove", role: .destructive) { choose = true }
    } message: {
      Text(
        "Choose a fresh download from Plaud. Afterthought compares the audio but can’t check your Plaud account."
      )
    }
    .fileImporter(isPresented: $choose, allowedContentTypes: [.audio]) { result in
      guard let url = try? result.get() else { return }
      let original = entry
      let attaching = missing
      let ref = String(reference.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
      busy = true
      error = nil
      Task {
        defer { busy = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let hash = await Task.detached { try? InboxFile.digest(url) }.value
        guard let hash, hash == original.digest, store.entry(original.id) == original, store.canProcess,
          !store.busy, !store.recording
        else {
          error = "Couldn’t confirm an exact match. Nothing changed."
          return
        }
        if attaching {
          await store.ingest(url, matching: original.id)
        } else if original.mayReleaseAudio(matching: hash, rows: store.rows),
          let file = store.file(original), file.standardizedFileURL != url.standardizedFileURL
        {
          var updated = original
          updated.evidence = nil
          updated.plaudReference = ref
          updated.copyMatched = Date()
          guard store.commit([updated]) else { return }
          do { try FileManager.default.removeItem(at: file) } catch {
            if var current = store.entry(original.id) {
              current.evidence = original.evidence
              store.commit([current])
            }
            self.error = "Couldn’t remove the local copy."
          }
        } else {
          error = "Finish processing and review pending requests first."
        }
      }
    }
  }
}
