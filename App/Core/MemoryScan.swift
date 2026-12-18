import Foundation

nonisolated extension Memory {
  static func dismissal(_ text: String, subject: String?) -> String {
    InboxFile.fingerprint("dismissed|" + (subject ?? "") + "|" + text.lowercased())
  }
}

nonisolated enum MemoryScan {
  static let version = 2

  static func candidates(_ recording: Entry, spans: [Entry], alias: String, ownerName: String?) -> [Memory] {
    var result = [Memory]()
    for s in spans where (s.speechConfidence ?? 1) >= 0.35 {
      let basis: Basis
      var subject: String?
      if s.speaker == "You" || (s.speaker != nil && s.speaker == ownerName) {
        basis = .heardFromYou
      } else if let name = s.speaker, !Segmenter.isAnonymous(name) {
        basis = .heardFromOther
        subject = name
      } else {
        continue
      }
      for (text, kind) in Extract.memories(s.text, spoken: true, alias: alias)
      where kind != .preference || s.text.lowercased().hasPrefix("i prefer ") {
        if kind == .fact && subject != nil { continue }
        let phrased = subject.map { name in
          Extract.thirdPerson(s.text.split(whereSeparator: { ".!?".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { Extract.memories($0, spoken: true, alias: alias).contains { $0.0 == text } } ?? text, name: name)
        } ?? text
        let source = SourceRef(entry: s.id, offset: s.offset, quote: s.text, label: recording.text,
                               date: recording.captured ?? recording.created)
        result.append(Memory(text: phrased, kind: subject == nil ? kind : .person, subject: subject,
                             sources: [source], basis: basis))
      }
    }
    return result
  }

  static func pending(_ recording: Entry) -> Bool {
    recording.kind == .recording && (recording.memoryScanVersion ?? 0) < version
  }

  /// Preserve existing decisions, including a correction that changed the subject.
  static func changes(_ candidates: [Memory], existing: [Memory], dismissed: Set<String>) -> [Memory] {
    var changed = [String: Memory]()
    var known = [String: Memory]()
    var corrected = Set<String>()
    func key(_ text: String, _ subject: String?) -> String {
      Memory.dismissal(text, subject: subject)
    }
    for memory in existing {
      let id = key(memory.text, memory.subject)
      if known[id]?.status != .confirmed { known[id] = memory }
      for previous in memory.history {
        corrected.insert(key(previous.text, memory.subject))
        for source in memory.sources {
          if let span = source.entry { corrected.insert(key(previous.text, span)) }
        }
      }
    }
    for candidate in candidates {
      guard let source = candidate.sources.first, let span = source.entry else { continue }
      let id = key(candidate.text, candidate.subject)
      guard !dismissed.contains(id), !corrected.contains(id),
            !corrected.contains(key(candidate.text, span)) else { continue }
      if var memory = known[id] {
        guard memory.status == .suggested else { continue }
        if memory.effectiveBasis == .heardUnattributed { memory.basis = candidate.basis }
        if !memory.sources.contains(where: { $0.entry == span }) { memory.sources.append(source) }
        guard memory != known[id] else { continue }
        known[id] = memory
        changed[id] = memory
      } else {
        known[id] = candidate
        changed[id] = candidate
      }
    }
    return Array(changed.values)
  }

  static func persist(_ changes: [Memory], recording: Entry, in vault: Vault) throws {
    guard pending(recording) else { return }
    var done = recording
    done.memoryScanVersion = version
    try vault.transaction {
      for memory in changes { try vault.put(memory) }
      try vault.save(done)
    }
  }
}
