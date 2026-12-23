import Foundation

extension Store {
  func mentions(of name: String) -> [Entry] {
    rows.filter { $0.kind == .span && $0.source != nil && $0.speaker != name && PeopleIndex.mentions(name, in: $0.text) }
      .sorted { $0.created > $1.created }
  }
}
