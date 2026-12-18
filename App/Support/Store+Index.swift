import Foundation

/// Lists derived from the library, computed once per relevant change instead of on every view
/// update. Each accessor reads its source property first, so SwiftUI still observes the source.
struct Derived {
  var entryIndex: [String: Int]?
  var spans: [String: [Entry]]?
  var attention: [Entry]?
  var items: [Entry]?
  var recentTopics: [Topic]?
  var topicsByRecording: [String: [Topic]]?
  var chats: [Conversation]?
  var people: [Person]?
  var libraryDays: [LibraryDay]?

  mutating func rowsChanged() {
    entryIndex = nil
    spans = nil
    attention = nil
    items = nil
    recentTopics = nil
    people = nil
    libraryDays = nil
  }
  mutating func topicsChanged() {
    recentTopics = nil
    topicsByRecording = nil
    people = nil
    libraryDays = nil
  }
  mutating func memoriesChanged() {
    people = nil
  }
}

extension Store {
  var entryIndex: [String: Int] {
    if let cached = derived.entryIndex { return cached }
    var index = [String: Int](minimumCapacity: rows.count)
    for (i, e) in rows.enumerated() where index[e.id] == nil { index[e.id] = i }
    derived.entryIndex = index
    return index
  }

  func entry(_ id: String?) -> Entry? {
    guard let id else { return nil }
    let all = rows
    guard let i = entryIndex[id], i < all.count, all[i].id == id else { return nil }
    return all[i]
  }

  func spans(of recording: Entry) -> [Entry] { spans(of: recording.id) }

  func spans(of recording: String) -> [Entry] { spansByRecording[recording] ?? [] }

  /// Transcript lines by recording, in time order.
  var spansByRecording: [String: [Entry]] {
    _ = rows
    if let cached = derived.spans { return cached }
    var grouped = [String: [Entry]]()
    for e in rows where e.kind == .span { grouped[e.source ?? "", default: []].append(e) }
    for key in grouped.keys { grouped[key]?.sort { $0.offset < $1.offset } }
    derived.spans = grouped
    return grouped
  }

  var recordings: [Entry] { rows.filter { $0.kind == .recording } }

  /// Recordings and notes, newest capture first: the Library's order.
  var libraryItems: [Entry] {
    _ = rows
    if let cached = derived.items { return cached }
    let list = rows.filter { $0.kind == .recording || $0.kind == .note }
      .sorted { ($0.captured ?? $0.created) > ($1.captured ?? $1.created) }
    derived.items = list
    return list
  }

  var attention: [Entry] {
    _ = rows
    if let cached = derived.attention { return cached }
    let priority: [Stage: Int] = [.checking: 0, .blocked: 1, .review: 2, .queued: 3]
    let list = rows.filter {
      ($0.kind == .task || $0.kind == .action)
        && [.review, .queued, .checking, .blocked].contains($0.state)
    }.sorted {
      (priority[$0.state] ?? 4, $0.created) < (priority[$1.state] ?? 4, $1.created)
    }
    derived.attention = list
    return list
  }

  /// The four most recent conversations for Home.
  var recentTopics: [Topic] {
    _ = rows
    _ = topics
    if let cached = derived.recentTopics { return cached }
    let dated = topics.map { ($0, date(of: $0)) }
    let list = Array(dated.sorted { $0.1 > $1.1 }.prefix(4).map(\.0))
    derived.recentTopics = list
    return list
  }

  func topics(in recording: String) -> [Topic] { topicsByRecording[recording] ?? [] }

  /// Conversations by recording, in time order.
  var topicsByRecording: [String: [Topic]] {
    _ = topics
    if let cached = derived.topicsByRecording { return cached }
    let grouped = Dictionary(grouping: topics, by: \.recording).mapValues { $0.sorted { $0.start < $1.start } }
    derived.topicsByRecording = grouped
    return grouped
  }

  /// The unfiltered Library, grouped by day.
  var libraryDays: [LibraryDay] {
    _ = rows
    _ = topics
    if let cached = derived.libraryDays { return cached }
    let days = LibrarySearch.days(items: libraryItems, spans: [:], topics: topicsByRecording, query: "")
    derived.libraryDays = days
    return days
  }

  /// One search per query, off the main actor. Cancelling the caller cancels the work.
  func librarySearch(_ raw: String) async -> [LibraryDay] {
    let query = raw.trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return libraryDays }
    let indexed = Set((vault?.lexical(query, limit: 60) ?? []).compactMap { hit in
      entry(hit.id).map { $0.kind == .span ? $0.source ?? "" : $0.id }
    })
    let items = libraryItems, spans = spansByRecording, topics = topicsByRecording
    let work = Task.detached(priority: .userInitiated) {
      LibrarySearch.days(items: items, spans: spans, topics: topics, query: query, indexed: indexed)
    }
    return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
  }

  func canReview(_ memory: Memory) -> Bool {
    guard memory.reviewable else { return false }
    guard memory.effectiveBasis == .summarized else { return true }
    return memory.sources.contains { source in
      guard let id = source.entry, let span = entry(id), span.kind == .span else { return false }
      return isOwner(span.speaker)
    }
  }

  var suggestedMemories: Int {
    memories.filter(canReview).count
  }

  /// Chats, most recently updated first, for the drawer.
  var chats: [Conversation] {
    _ = conversations
    if let cached = derived.chats { return cached }
    let list = conversations.sorted { $0.updated > $1.updated }
    derived.chats = list
    return list
  }
}
