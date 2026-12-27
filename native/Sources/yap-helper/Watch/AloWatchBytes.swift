import Foundation

/// Reads numbers off the front of a message, and never past its end.
struct AloByteReader {
    enum Failure: Error { case tooShort }

    private let data: Data
    private var index: Data.Index

    init(_ data: Data) {
        self.data = data
        index = data.startIndex
    }

    var left: Int { data.distance(from: index, to: data.endIndex) }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, count <= left else { throw Failure.tooShort }
        let end = data.index(index, offsetBy: count)
        defer { index = end }
        return Data(data[index..<end])
    }

    mutating func rest() -> Data {
        defer { index = data.endIndex }
        return Data(data[index...])
    }

    mutating func skip(_ count: Int) throws { _ = try bytes(count) }
    mutating func byte() throws -> UInt8 { try bytes(1)[0] }

    mutating func little<T: FixedWidthInteger>(_ type: T.Type = T.self) throws -> T {
        try bytes(MemoryLayout<T>.size).reversed().reduce(0) { $0 << 8 | T(truncatingIfNeeded: $1) }
    }

    mutating func big<T: FixedWidthInteger>(_ type: T.Type = T.self) throws -> T {
        try bytes(MemoryLayout<T>.size).reduce(0) { $0 << 8 | T(truncatingIfNeeded: $1) }
    }

    /// Text in a field of a fixed size, up to its first zero.
    mutating func text(_ count: Int) throws -> String {
        String(decoding: try bytes(count).prefix { $0 != 0 }, as: UTF8.self)
    }
}

extension Data {
    mutating func little<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func big<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) } }

    /// `text` in a field of `count` bytes, cut between two characters if it is too long, and always with a zero after it.
    mutating func text(_ text: String, _ count: Int) {
        var kept = text
        while kept.utf8.count >= count { kept.removeLast() }
        append(contentsOf: Data(kept.utf8))
        append(Data(count: count - kept.utf8.count))
    }

    var uuid: UUID? {
        guard count == 16 else { return nil }
        let b = [UInt8](self)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

extension UUID {
    var data: Data { Swift.withUnsafeBytes(of: uuid) { Data($0) } }
}

/// The checksum a Pebble wants of everything it is sent: CRC-32 with the polynomial the right way round, over
/// words whose four bytes are read last to first. The last word, when it is not whole, is not turned round but has
/// zeros put before it.
struct PebbleChecksum {
    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index) << 24) { value, _ in value & 0x8000_0000 != 0 ? value << 1 ^ 0x04C1_1DB7 : value << 1 }
    }

    static func of(_ data: Data) -> UInt32 {
        table.withUnsafeBufferPointer { table in
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var value = UInt32.max
                func add(_ byte: UInt8) { value = value << 8 ^ table[Int(UInt8(value >> 24) ^ byte)] }
                let whole = bytes.count & ~3
                var at = 0
                while at < whole {
                    add(bytes[at + 3])
                    add(bytes[at + 2])
                    add(bytes[at + 1])
                    add(bytes[at])
                    at += 4
                }
                if whole < bytes.count {
                    for _ in 0..<(4 - (bytes.count - whole)) { add(0) }
                    for index in whole..<bytes.count { add(bytes[index]) }
                }
                return value
            }
        }
    }
}
