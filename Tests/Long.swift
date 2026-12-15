import Foundation

@main struct LongTest {
  static func main() async throws {
    for dict in [false, true] {
      var start = 0.0
      let began = Date()
      while true {
        let (rows, end, done) = try await Audio.scan(
          URL(fileURLWithPath: CommandLine.arguments[1]), start: start, dictation: dict)
        print(
          dict, start, end, done, rows.count,
          rows.filter { Entry.cue($0.text, alias: "Memo") }.count, began.distance(to: Date()))
        guard end > start else { throw Issue.audio }
        start = end
        if done { break }
      }
    }
  }
}
