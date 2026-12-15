import CryptoKit
import Foundation
import zlib

nonisolated enum BackupError: String, LocalizedError {
  case invalid =
    "This copy is incomplete, damaged or uses a different recovery key. Try the original key or another version."
  case newer = "This library needs a newer version of Afterthought. Your data hasn’t been replaced."
  case occupied = "Restore needs an empty library. Keep this library and restore on a fresh installation."
  case drive = "Couldn’t verify the Google Drive backup. Check your connection, sign-in and storage, then try again."
  case destination = "Couldn’t verify the backup folder. Check access and space in Files, or choose another folder."
  case key = "Unlock this iPhone or enter your saved recovery key."
  case tooLarge = "An individual record is too large to back up. Keep the original library."
  var errorDescription: String? { rawValue }
}

nonisolated enum RecoveryKey {
  static func generate() -> String {
    SymmetricKey(size: .bits256).withUnsafeBytes { bytes in
      stride(from: 0, to: bytes.count, by: 4).map { start in
        bytes[start..<start + 4].map { String(format: "%02X", $0) }.joined()
      }.joined(separator: "-")
    }
  }

  static func parse(_ text: String) throws -> SymmetricKey {
    guard text.utf8.count <= 160 else { throw BackupError.key }
    let chars = Array(text.filter { !$0.isWhitespace && $0 != "-" }.utf8)
    guard chars.count == 64 else { throw BackupError.key }
    let bytes = try stride(from: 0, to: 64, by: 2).map { i in
      guard let b = UInt8(String(decoding: chars[i...i + 1], as: UTF8.self), radix: 16)
      else { throw BackupError.key }
      return b
    }
    return SymmetricKey(data: bytes)
  }
}

// File format documented in BACKUP.md. A file-specific key, ordered authenticated
// frames and a mandatory sealed terminator prevent reordering, splicing and truncation.
nonisolated enum Archive {
  static let magic = Data("ATBK0001".utf8)
  static let maxFrame = 8 * 1024 * 1024
  static func number(_ value: Int) -> Data {
    withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) }
  }
  static func derive(_ key: SymmetricKey, _ header: Data) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: header.suffix(16), info: magic, outputByteCount: 32)
  }
  static func digest(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    while let data = try handle.read(upToCount: 262144), !data.isEmpty {
      try Task.checkCancellation()
      hash.update(data: data)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  final class Writer {
    let header = magic + SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    let key: SymmetricKey
    let handle: FileHandle
    var index = 0
    var buffer = Data()
    let encoder = JSONEncoder()

    init(_ url: URL, key: SymmetricKey) throws {
      self.key = derive(key, header)
      try header.write(to: url, options: [.withoutOverwriting, .completeFileProtection])
      handle = try FileHandle(forWritingTo: url)
      try handle.seekToEnd()
    }
    func append(_ row: BackupRow) throws {
      try Task.checkCancellation()
      let line = try encoder.encode(row)
      guard line.count < maxFrame else { throw BackupError.tooLarge }
      if !buffer.isEmpty && buffer.count + line.count >= 262144 { try flush() }
      buffer.append(line)
      buffer.append(10)
    }
    private func flush() throws {
      let count = buffer.count
      var length = compressBound(UInt(count))
      var packed = Data(count: Int(length))
      if count > 0 {
        let status = buffer.withUnsafeBytes { src in
          packed.withUnsafeMutableBytes { dst in
            compress2(
              dst.bindMemory(to: Bytef.self).baseAddress, &length,
              src.bindMemory(to: Bytef.self).baseAddress, UInt(count), 6)
          }
        }
        guard status == Z_OK else { throw Issue.storage }
        packed.count = Int(length)
      } else {
        packed = Data()
      }
      let lengths = number(count) + number(packed.count)
      let box = try AES.GCM.seal(packed, using: key, authenticating: header + number(index) + lengths)
      guard let combined = box.combined else { throw Issue.storage }
      try handle.write(contentsOf: lengths + combined)
      index += 1
      buffer.removeAll(keepingCapacity: false)
    }
    func finish() throws {
      if !buffer.isEmpty { try flush() }
      try flush()
      try handle.synchronize()
      try handle.close()
    }
  }

  static func read(_ url: URL, key: SymmetricKey, consume: (BackupRow) throws -> Void) throws {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    func exact(_ n: Int) throws -> Data {
      var bytes = Data()
      while bytes.count < n {
        guard let part = try handle.read(upToCount: n - bytes.count), !part.isEmpty else { throw BackupError.invalid }
        bytes.append(part)
      }
      return bytes
    }
    let header = try exact(24)
    guard header.prefix(8) == magic else { throw BackupError.invalid }
    let fileKey = derive(key, header)
    let decoder = JSONDecoder()
    for i in 0..<Int(UInt32.max) {
      try Task.checkCancellation()
      let lengths = try exact(8)
      let raw = lengths.prefix(4).reduce(0) { $0 * 256 + Int($1) }
      let packed = lengths.suffix(4).reduce(0) { $0 * 256 + Int($1) }
      guard raw <= maxFrame, packed <= compressBound(UInt(raw)) else { throw BackupError.invalid }
      let box = try AES.GCM.SealedBox(combined: exact(packed + 28))
      let data = try AES.GCM.open(box, using: fileKey, authenticating: header + number(i) + lengths)
      if raw == 0 {
        guard i > 0, packed == 0, (try handle.read(upToCount: 1))?.isEmpty != false else { throw BackupError.invalid }
        return
      }
      var length = UInt(raw)
      var plain = Data(count: raw)
      let status = data.withUnsafeBytes { src in
        plain.withUnsafeMutableBytes { dst in
          uncompress(
            dst.bindMemory(to: Bytef.self).baseAddress, &length,
            src.bindMemory(to: Bytef.self).baseAddress, UInt(packed))
        }
      }
      guard status == Z_OK, length == raw, plain.last == 10 else { throw BackupError.invalid }
      for line in plain.split(separator: 10) { try consume(decoder.decode(BackupRow.self, from: line)) }
    }
    throw BackupError.invalid
  }
}
