import Foundation

// Keep recording inventories and signed URLs out of Memo, history and tool receipts.
extension MCPClient {
  func plaudResult<T: Decodable & Sendable>(_ name: String, _ args: [String: Any], as: T.Type) async throws -> T {
    guard endpoint.absoluteString == PlaudImport.endpoint else { throw MCPError.address }
    try await ensure()
    let result = try await rpc("tools/call", ["name": name, "arguments": args])
    guard result["isError"] as? Bool != true, let object = result["structuredContent"] as? [String: Any]
    else { throw Issue.audio }
    return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
  }

  func plaudList() async throws -> [PlaudItem] {
    var items = [PlaudItem]()
    var seen = Set<String>()
    for index in 1...100 {
      let page = try await plaudResult("list_files", ["page": index, "page_size": 100], as: PlaudPage.self)
      guard page.page == index, page.page_size > 0 else { throw Issue.audio }
      for item in page.data where item.is_team_file != true {
        // Pages can shift while they are read, so a recording may come up twice.
        guard !item.id.isEmpty, seen.insert(item.id).inserted else { continue }
        items.append(item)
      }
      if page.data.count < page.page_size { return items }
    }
    throw MCPError.tooLarge
  }
}

nonisolated enum PlaudImport {
  static let endpoint = "https://mcp.plaud.ai/mcp"
  static let tools = ["list_files", "get_file"]

  /// When something was recorded, in whatever form it arrives: ISO 8601 with or without a zone,
  /// "2026-12-18 14:02:11", or seconds or milliseconds since 1970. Without a zone it is read as
  /// universal time, which is what servers send.
  static func date(_ value: Any?, zone: TimeZone = .gmt) -> Date? {
    if let n = value as? NSNumber { return plausible(n.doubleValue) }
    guard let raw = (value as? String)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
    if let n = Double(raw) { return plausible(n) }
    let pattern = #/^(\d{4})[-\/.](\d{1,2})[-\/.](\d{1,2})(?:[T _]+(\d{1,2})[:\-.](\d{2})(?:[:\-.](\d{2}))?(?:\.\d+)?)?\s*(Z|[+\-]\d{2}:?\d{2})?/#
    guard let m = raw.firstMatch(of: pattern) else { return nil }
    var c = DateComponents()
    c.year = Int(m.1); c.month = Int(m.2); c.day = Int(m.3)
    // A day alone is placed at noon, so no time zone moves it to another day.
    c.hour = m.4.flatMap { Int($0) } ?? 12
    c.minute = m.5.flatMap { Int($0) } ?? 0
    c.second = m.6.flatMap { Int($0) } ?? 0
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    if let offset = m.7, offset != "Z" {
      let digits = offset.dropFirst().filter(\.isNumber)
      let minutes = (Int(digits.prefix(2)) ?? 0) * 60 + (Int(digits.suffix(2)) ?? 0)
      calendar.timeZone = TimeZone(secondsFromGMT: (offset.first == "-" ? -60 : 60) * minutes) ?? .gmt
    } else if m.7 != nil { calendar.timeZone = .gmt }
    guard (1...12).contains(c.month ?? 0), (1...31).contains(c.day ?? 0), (0...24).contains(c.hour ?? 0),
          let date = calendar.date(from: c) else { return nil }
    return plausible(date.timeIntervalSince1970)
  }

  private static func plausible(_ n: Double) -> Date? {
    let seconds = n > 100_000_000_000 ? n / 1_000 : n
    // From 2015 to tomorrow. Anything else isn't when a NotePin recorded something.
    guard seconds > 1_420_000_000, seconds < Date().timeIntervalSince1970 + 86_400 else { return nil }
    return Date(timeIntervalSince1970: seconds)
  }

  /// A name a person or Plaud gave the recording, or nil when it is only a date or a placeholder.
  static func title(_ name: String?) -> String? {
    guard var s = name?.replacingOccurrences(of: "_", with: " ") else { return nil }
    s = s.replacingOccurrences(of: #"\.(?:mp3|wav|m4a|opus|ogg)$"#, with: "", options: [.regularExpression, .caseInsensitive])
    s = s.replacingOccurrences(of: #"^\d{4}[-\/.]?\d{1,2}[-\/.]?\d{1,2}[T ]?(?:\d{1,2}[-:.]\d{2}(?:[-:.]\d{2})?)?\s*[-·:]?\s*"#, with: "", options: .regularExpression)
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard s.filter(\.isLetter).count >= 3,
          s.range(of: #"^(?:new |plaud |notepin |audio |voice )*(?:recording|note|memo|file|untitled)\b[\s\d()-]*$"#, options: [.regularExpression, .caseInsensitive]) == nil
    else { return nil }
    return String(s.prefix(120))
  }
}

/// One recording in Plaud's list. Only the identifier is needed; everything else is read if it is
/// there, whatever it is called, because Plaud doesn't document the fields.
nonisolated struct PlaudItem: Decodable, Sendable {
  let id: String
  let recorded: Date?
  let title: String?
  let is_team_file: Bool?

  init(id: String, recorded: Date? = nil, title: String? = nil, is_team_file: Bool? = nil) {
    self.id = id; self.recorded = recorded; self.title = title; self.is_team_file = is_team_file
  }

  private struct Key: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    func text(_ k: String) -> String? { try? c.decode(String.self, forKey: Key(stringValue: k)) }
    func value(_ k: String) -> Any? { text(k) ?? (try? c.decode(Double.self, forKey: Key(stringValue: k))).map { NSNumber(value: $0) } }
    id = try text("id") ?? String(c.decode(Int.self, forKey: Key(stringValue: "id")))
    is_team_file = try? c.decode(Bool.self, forKey: Key(stringValue: "is_team_file"))
    let name = ["name", "filename", "file_name", "title"].lazy.compactMap(text).first
    title = PlaudImport.title(name)
    // Plaud names a recording after its start on the owner's clock, so a full time there comes first.
    let named = name.flatMap { $0.range(of: #"^\d{4}[-\/.]\d{1,2}[-\/.]\d{1,2}[T _]\d{1,2}[:\-.]\d{2}"#, options: .regularExpression) == nil ? nil : PlaudImport.date($0, zone: .current) }
    recorded = named ?? ["start_time", "start_at", "started_at", "recorded_at", "recorded_time", "record_time", "recording_time", "created_at", "create_time", "created_time"]
      .lazy.compactMap { PlaudImport.date(value($0)) }.first
  }
}
nonisolated struct PlaudPage: Decodable, Sendable {
  let data: [PlaudItem]
  let page: Int
  let page_size: Int
}
nonisolated struct PlaudInventory: Decodable, Sendable {
  let presigned_url: String
}
