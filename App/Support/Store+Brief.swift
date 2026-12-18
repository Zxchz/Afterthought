import Foundation

/// Recording briefs (see `Brief`), made on demand from the transcript and cached until it changes.
extension Store {
  func brief(of recording: Entry) -> Brief.Result? {
    let lines = spans(of: recording)
    guard !lines.isEmpty else { return nil }
    var hasher = Hasher()
    hasher.combine(lines.count)
    hasher.combine(ownerName)
    for line in lines {
      hasher.combine(line.id)
      hasher.combine(line.revision)
      hasher.combine(line.speaker)
    }
    hasher.combine(recording.captured ?? recording.created)
    let key = hasher.finalize()
    if let cached = briefCache[recording.id], cached.key == key { return cached.brief }
    let made = Brief.make(
      lines.map { Brief.Line(id: $0.id, offset: $0.offset, speaker: $0.speaker, owner: isOwner($0.speaker), text: $0.text) },
      captured: recording.captured ?? recording.created)
    if briefCache.count > 400 { briefCache.removeAll() }
    briefCache[recording.id] = (key, made)
    return made
  }

  /// A heard item with the recording it came from.
  struct HeardItem: Identifiable, Hashable {
    var item: Brief.Item
    var recording: Entry
    var id: String { recording.id + item.id }
  }

  /// Dates heard in recent recordings that haven't passed, soonest first.
  func comingUp(days: Int = 21, limit: Int = 4, now: Date = .now) -> [HeardItem] {
    let today = Calendar.current.startOfDay(for: now)
    let since = now.addingTimeInterval(-Double(days) * 86_400)
    var items = [HeardItem]()
    var seen = Set<String>()
    for rec in recordings where rec.state == .ready && (rec.captured ?? rec.created) >= since {
      for item in brief(of: rec)?.dates ?? [] {
        guard let date = item.date, date >= today else { continue }
        let key = item.label.lowercased() + String(Int(date.timeIntervalSince1970 / 86_400))
        if seen.insert(key).inserted { items.append(HeardItem(item: item, recording: rec)) }
      }
    }
    return Array(items.sorted { ($0.item.date ?? .distantFuture) < ($1.item.date ?? .distantFuture) }.prefix(limit))
  }

  /// Things others asked of the owner, or the owner promised, in the last few days. Newest first.
  func openAsks(days: Int = 3, limit: Int = 3, now: Date = .now) -> [HeardItem] {
    let since = now.addingTimeInterval(-Double(days) * 86_400)
    let recent = recordings.filter { $0.state == .ready && ($0.captured ?? $0.created) >= since }
      .sorted { ($0.captured ?? $0.created) > ($1.captured ?? $1.created) }
    var items = [HeardItem]()
    for rec in recent {
      guard let b = brief(of: rec) else { continue }
      items += (b.asks + b.promises).map { HeardItem(item: $0, recording: rec) }
      if items.count >= limit { break }
    }
    return Array(items.prefix(limit))
  }

  /// Plain questions worth asking about recent recordings, for Home.
  func suggestedQuestions(now: Date = .now) -> [String] {
    var out = [String]()
    let calendar = Calendar.current
    let recent = recordings.filter { $0.state == .ready }
      .sorted { ($0.captured ?? $0.created) > ($1.captured ?? $1.created) }.prefix(6)
    for rec in recent {
      guard let b = brief(of: rec) else { continue }
      let date = rec.captured ?? rec.created
      let when = calendar.isDateInToday(date) ? "today's" : calendar.isDateInYesterday(date) ? "yesterday's" : nil
      if b.kind == .lecture, let when { out.append("What was covered in \(when) class?") }
      if b.kind == .meeting, let when { out.append("What was decided in \(when) meeting?") }
      if out.count >= 2 { break }
    }
    if let next = comingUp(limit: 1, now: now).first {
      let label = next.item.label
      out.append(["Due", "Deadline", "Rent"].contains(label) ? "What’s due soon?" : "What do I need to know for the \(label.lowercased())?")
    }
    if out.isEmpty, recordings.contains(where: {
      $0.state == .ready && calendar.isDateInToday($0.captured ?? $0.created) && !spans(of: $0).isEmpty
    }) {
      out.append("What did I talk about today?")
    }
    var unique = [String]()
    for q in out where !unique.contains(q) { unique.append(q) }
    return Array(unique.prefix(3))
  }
}
