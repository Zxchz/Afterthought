import Foundation
import AVFoundation

@main struct PlaudPackets {
  static func main() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let db = try Vault(root)
    let raw = root.appending(path: "test")
    let output = root.appending(path: "test.caf")
    // Synthetic 440 Hz sine encoded by libopus at 32 kb/s, mono 16 kHz, 20 ms.
    let packet = Data(base64Encoded: "uH60QCiH09yX4oDbson0hk19oubagdf/5uJ4AgVFj58YBsQyQCp6JNuODEXVBQBxIITkDJw4dJowDIKDgGsE/HL5aOcthOd0U0IqUW5UNyE=")!
    var data = Data()
    for _ in 0..<2400 { data.append(packet) }
    for invalid in [Data(), data.dropLast(), Data(repeating: 0, count: 80), data + Data(repeating: 0, count: 80)] {
      try invalid.write(to: raw)
      do { try PlaudAudio.wrap(raw, at: output); fatalError("Accepted unknown layout") }
      catch { precondition(!FileManager.default.fileExists(atPath: output.path)) }
    }
    try data.write(to: raw)
    try PlaudAudio.wrap(raw, at: output)
    let first = try await Audio.ingest(output, dir: root)
    try db.transaction { try db.save(first) }
    try FileManager.default.removeItem(at: output)
    try PlaudAudio.wrap(raw, at: output)
    let second = try await Audio.ingest(output, dir: root)
    let entries = try Vault(root).load()
    precondition(first.digest != nil && entries.count == 1 && entries.first?.digest == second.digest)
    print("Packet bounds, malformed input, cleanup, multi-chunk import and restart digest passed")
  }
}
