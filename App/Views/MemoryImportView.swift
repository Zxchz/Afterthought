import SwiftUI
import UniformTypeIdentifiers

/// Bring what another assistant remembers into Memo: copy a prompt, paste the reply or choose an
/// export file, review what was found, then add it as suggestions.
struct MemoryImportView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  /// A file opened from another app or the share sheet.
  var file: URL?
  @State private var source = MemoryImport.Source.chatgpt
  @State private var text = ""
  @State private var choosing = false
  @State private var preview: MemoryImport.Preview?
  @State private var working = false
  @State private var failure: String?
  @State private var copied = false

  static let types: [UTType] = [.plainText, .json, .text, UTType(filenameExtension: "md") ?? .plainText]

  var body: some View {
    NavigationStack {
      Group {
        if let preview { review(preview) } else { entry }
      }
      .navigationTitle(preview == nil ? "Import memory" : "Review import")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(preview == nil ? "Cancel" : "Back") {
            if preview == nil { dismiss() } else { preview = nil }
          }
        }
        if preview == nil {
          ToolbarItem(placement: .confirmationAction) {
            Button("Review") { Task { await read(text: text) } }
              .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
          }
        }
      }
      .fileImporter(isPresented: $choosing, allowedContentTypes: Self.types) { result in
        if case .success(let url) = result { Task { await read(file: url) } }
      }
      .task {
        if let file { await read(file: file) }
      }
    }
  }

  private var entry: some View {
    Form {
      Section {
        Picker("From", selection: $source) {
          ForEach(MemoryImport.Source.allCases) { Text($0 == .other ? "Other" : $0.name).tag($0) }
        }
      }
      Section {
        Text(MemoryImport.prompt)
          .font(Typeface.callout)
          .foregroundStyle(Palette.secondary)
          .textSelection(.enabled)
        Button(copied ? "Copied" : "Copy prompt", systemImage: copied ? "checkmark" : "doc.on.doc") {
          UIPasteboard.general.string = MemoryImport.prompt
          copied = true
          UIAccessibility.post(notification: .announcement, argument: "Prompt copied")
        }
      } header: {
        Text("Ask \(source == .other ? "the other assistant" : source.name)")
      }
      Section {
        // A text editor keeps line breaks; each line of the reply is one fact.
        TextEditor(text: $text)
          .font(Typeface.body)
          .frame(minHeight: 140)
          .scrollContentBackground(.hidden)
          .overlay(alignment: .topLeading) {
            if text.isEmpty {
              Text("Paste the reply here").font(Typeface.body).foregroundStyle(Palette.tertiary)
                .padding(.top, 8).padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
            }
          }
          .accessibilityLabel("Reply from the other assistant")
          .onChange(of: text) { failure = nil }
        Button("Choose an export file", systemImage: "folder") { choosing = true }
      } header: {
        Text("Then paste its reply")
      } footer: {
        Text(failure ?? "Everything arrives as a suggestion for you to review.")
          .foregroundStyle(failure == nil ? Palette.tertiary : Palette.critical)
      }
      if working {
        Section { ProgressView("Reading…") }
      }
    }
    .formStyle()
  }

  private func review(_ p: MemoryImport.Preview) -> some View {
    Form {
      if p.items.isEmpty {
        Section {
          Text(p.duplicates > 0 ? "Afterthought already has everything in this import." : "No facts were found in this import.")
            .font(Typeface.body).foregroundStyle(Palette.ink)
        }
      } else {
        Section {
          ForEach(p.items) { item in
            VStack(alignment: .leading, spacing: Space.xxs) {
              Text(item.text).font(Typeface.body).foregroundStyle(Palette.ink)
              if let id = item.conflict, let old = store.memories.first(where: { $0.id == id }) {
                Label("Differs from “\(old.text)”", systemImage: "exclamationmark.triangle")
                  .font(Typeface.callout).foregroundStyle(Palette.caution)
              } else {
                Text(item.kind.label).font(Typeface.meta).foregroundStyle(Palette.tertiary)
              }
            }
            .accessibilityElement(children: .combine)
          }
        } header: {
          let conflicts = p.items.filter { $0.conflict != nil }.count
          Text(conflicts == 0 ? "\(p.items.count) new" : "\(p.items.count) new · \(conflicts) differ from Afterthought")
        } footer: {
          if p.duplicates > 0 { Text("\(p.duplicates) already in Afterthought, skipped.") }
        }
      }
      if !p.held.isEmpty {
        Section {
          ForEach(Array(p.held.enumerated()), id: \.offset) { _, h in
            VStack(alignment: .leading, spacing: Space.xxs) {
              Text(h.hold == .secret ? "Hidden for your safety" : h.text).font(Typeface.body).foregroundStyle(Palette.secondary)
                .lineLimit(2)
              Text(h.hold.reason).font(Typeface.meta).foregroundStyle(Palette.tertiary)
            }
            .accessibilityElement(children: .combine)
          }
        } header: {
          Text("Not imported")
        }
      }
    }
    .formStyle()
    .safeAreaInset(edge: .bottom) {
      Button {
        if !p.items.isEmpty, store.saveImport(p) == nil { failure = store.notice; preview = nil; return }
        text = ""
        dismiss()
      } label: {
        Text(p.items.isEmpty ? "Done" : "Add \(p.items.count) to review")
          .font(Typeface.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
      }
      .buttonStyle(.borderedProminent)
      .padding(.horizontal, Space.page).padding(.bottom, Space.xs)
    }
  }

  private func read(text: String) async {
    working = true
    failure = nil
    let p = await store.previewImport(text: text, source: source)
    working = false
    if p.isEmpty { failure = MemoryImport.Failure.empty.message } else { preview = p }
  }

  private func read(file url: URL) async {
    working = true
    failure = nil
    defer { working = false }
    do {
      let p = try await store.previewImport(file: url, source: source)
      if p.isEmpty { failure = MemoryImport.Failure.empty.message } else { preview = p }
    } catch {
      failure = (error as? MemoryImport.Failure)?.message ?? MemoryImport.Failure.unreadable.message
    }
    // A copy handed over by another app is not kept after it has been read.
    if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
  }
}

/// A row for one import in Memory: keep everything in it, or take it all back.
struct ImportBatchRow: View {
  @Environment(Store.self) private var store
  let batch: MemoryImport.Batch
  @State private var confirming = false

  var body: some View {
    VStack(alignment: .leading, spacing: Space.xs) {
      Text(batch.label).font(Typeface.body).foregroundStyle(Palette.ink)
      Text(detail).font(Typeface.meta).foregroundStyle(Palette.secondary)
      HStack(spacing: Space.xs) {
        if batch.suggested > 0 {
          Button("Keep all \(batch.suggested)") { store.keepBatch(batch.id) }.buttonStyle(.chip)
        }
        Button("Remove import") { confirming = true }
          .font(Typeface.callout).foregroundStyle(Palette.critical).buttonStyle(.press)
          .padding(.horizontal, Space.xs).frame(minHeight: 44)
      }
    }
    .padding(.vertical, 6)
    .confirmationDialog("Remove this import?", isPresented: $confirming, titleVisibility: .visible) {
      Button("Remove \(batch.suggested + batch.confirmed) memories", role: .destructive) { store.removeBatch(batch.id) }
    } message: {
      Text("Memories you added another way stay.")
    }
  }

  private var detail: String {
    var parts = [batch.date.formatted(date: .abbreviated, time: .omitted)]
    if batch.suggested > 0 { parts.append("\(batch.suggested) to review") }
    if batch.confirmed > 0 { parts.append("\(batch.confirmed) kept") }
    return parts.joined(separator: " · ")
  }
}
