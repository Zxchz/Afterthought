import Foundation

@main struct Run {
  static func main() async throws {
    for dict in [false, true] {
      for arg in CommandLine.arguments.dropFirst() {
        let time = Date()
        do {
          let rows = try await Audio.scan(URL(fileURLWithPath: arg), start: 0, dictation: dict)
          print(dict, time.distance(to: Date()), rows.0.map(\.text).joined())
        } catch { print(error.localizedDescription) }
      }
    }
  }
}
