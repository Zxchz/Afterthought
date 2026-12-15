import Foundation

extension Store {
  func mentions(of name: String) -> [Entry] {
    rows.filter { $0.kind == .span && $0.source != nil && $0.speaker != name && PeopleIndex.mentions(name, in: $0.text) }
      .sorted { $0.created > $1.created }
  }

  func answer(_ question: PersonQuestion, name: String, detail: String) -> Bool {
    let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let fact = detail.trimmingCharacters(in: .whitespacesAndNewlines)
    guard canProcess, !restoring, !typed.isEmpty, !fact.isEmpty, !isOwner(typed),
          !Segmenter.isAnonymous(typed), !["me", "you"].contains(PeopleIndex.key(typed)) else { return false }
    let person = people.first { PeopleIndex.key($0.name) == PeopleIndex.key(typed) }?.name ?? typed
    let sources = question.evidence.compactMap { span -> SourceRef? in
      guard entry(span.id) == span, let parent = entry(span.source) else { return nil }
      return SourceRef(entry: span.id, offset: span.offset, quote: span.text, label: parent.text, date: parent.captured ?? parent.created)
    }
    guard !sources.isEmpty else { return false }
    let text = PeopleIndex.mentions(person, in: fact) ? fact : person + " — " + fact
    var memory = memories.first { $0.subject == person && $0.text == text }
      ?? Memory(text: text, kind: .person, status: .confirmed, subject: person)
    memory.status = .confirmed
    memory.basis = .told
    memory.updated = Date()
    for source in sources where !memory.sources.contains(where: { $0.entry == source.entry }) {
      memory.sources.append(source)
    }
    guard put(memory) else { return false }
    skippedQuestions.insert(question.id)
    return true
  }
}
