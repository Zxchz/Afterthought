import Foundation

/// Memory brought in from other assistants. Parsing runs off the main actor; saving is one
/// transaction; every item is a suggestion until the owner keeps it.
extension Store {
  func previewImport(text: String, source: MemoryImport.Source) async -> MemoryImport.Preview {
    let existing = memories
    let dismissed = skippedQuestions
    return await Task.detached(priority: .userInitiated) {
      MemoryImport.preview(MemoryImport.facts(in: text), source: source, existing: existing, dismissed: dismissed)
    }.value
  }

  func previewImport(file url: URL, source: MemoryImport.Source) async throws -> MemoryImport.Preview {
    let existing = memories
    let dismissed = skippedQuestions
    return try await Task.detached(priority: .userInitiated) {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
      guard size <= MemoryImport.maxBytes else { throw MemoryImport.Failure.tooLarge }
      guard let data = try? Data(contentsOf: url) else { throw MemoryImport.Failure.unreadable }
      return MemoryImport.preview(try MemoryImport.facts(in: data), source: source, existing: existing, dismissed: dismissed)
    }.value
  }

  /// Saves the previewed items as suggestions. Returns how many were added, or nil on failure.
  @discardableResult
  func saveImport(_ preview: MemoryImport.Preview) -> Int? {
    guard let vault, canProcess, !restoring else { return nil }
    do {
      let added = try MemoryImport.save(preview, in: vault)
      try reload()
      scheduleBackup()
      return added.count
    } catch {
      notice = "Import didn’t finish. Nothing was added. Try again."
      try? reload()
      return nil
    }
  }

  var importBatches: [MemoryImport.Batch] { MemoryImport.batches(memories) }

  /// Keeps every suggestion in a batch in one action. They stay marked as imported.
  func keepBatch(_ batch: String) {
    guard let vault else { return }
    let now = Date()
    do {
      try vault.transaction {
        for var m in memories where m.status == .suggested && m.sources.contains(where: { $0.batch == batch }) {
          m.status = .confirmed
          m.updated = now
          try vault.put(m)
        }
      }
      try reload()
      scheduleBackup()
    } catch { notice = "Couldn’t keep those memories. Try again." }
  }

  /// Undoes a whole import: its items leave Memory, search, people and replies that cited them.
  func removeBatch(_ batch: String) {
    guard let vault else { return }
    let plan = MemoryImport.removal(batch, from: memories)
    cancelReply()
    vectors = [:]
    do {
      try vault.transaction {
        for id in plan.remove { try vault.remove(Memory.self, id: id) }
        for m in plan.update { try vault.put(m) }
        try redactReplies(citing: Set(plan.remove))
      }
      try reload()
      scheduleBackup()
    } catch { notice = "Couldn’t remove that import. Try again." }
  }
}
