import Compression
import Foundation

/// Reads a `.pbz` or a `.pbw`, which are zip files. Only what those are made with: files that are stored or
/// deflated, no parts, no passwords, nothing over 4 GB. Anything else is not opened, and nothing of it is ever written
/// to a path that is in it.
struct PebbleZip {
    enum Failure: Error, Equatable {
        case notZip
        case unsupported
        case damaged
        case missing(String)
        case tooLarge
    }

    private struct Entry {
        let method: UInt16
        let checksum: UInt32
        let packed: Int
        let size: Int
        let header: Int
    }

    private let data: Data
    private let entries: [String: Entry]

    var names: Set<String> { Set(entries.keys) }

    init(_ raw: Data) throws {
        data = Data(raw)
        // The list of files is at the end, before a comment of up to 64 KB.
        let from = max(0, data.count - 22 - 65_535)
        guard data.count >= 22, let end = data.range(of: Data([0x50, 0x4B, 5, 6]), options: .backwards, in: from..<data.count)?.lowerBound
        else { throw Failure.notZip }
        do {
            var tail = AloByteReader(data[(end + 4)...])
            let disk = try tail.little(UInt16.self), listDisk = try tail.little(UInt16.self)
            let here = try tail.little(UInt16.self), count = try tail.little(UInt16.self)
            let size = Int(try tail.little(UInt32.self)), start = Int(try tail.little(UInt32.self))
            guard disk == 0, listDisk == 0, here == count, count < 4_096 else { throw Failure.unsupported }
            guard start + size <= end else { throw Failure.damaged }
            var list = AloByteReader(data[start..<start + size]), entries: [String: Entry] = [:]
            for _ in 0..<count {
                guard try list.little(UInt32.self) == 0x0201_4B50 else { throw Failure.damaged }
                try list.skip(4)
                let flags = try list.little(UInt16.self), method = try list.little(UInt16.self)
                try list.skip(4)
                let checksum = try list.little(UInt32.self)
                let packed = Int(try list.little(UInt32.self)), size = Int(try list.little(UInt32.self))
                let name = Int(try list.little(UInt16.self)), extra = Int(try list.little(UInt16.self)), comment = Int(try list.little(UInt16.self))
                try list.skip(8)
                let header = Int(try list.little(UInt32.self))
                let title = String(decoding: try list.bytes(name), as: UTF8.self)
                try list.skip(extra + comment)
                guard flags & 1 == 0, method == 0 || method == 8 else { throw Failure.unsupported }
                // Two files of one name would let one be looked at and the other be installed.
                guard entries[title] == nil else { throw Failure.damaged }
                entries[title] = Entry(method: method, checksum: checksum, packed: packed, size: size, header: header)
            }
            self.entries = entries
        } catch is AloByteReader.Failure { throw Failure.damaged }
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    /// The file as it was, checked. `limit`: the most it may be, unpacked.
    func read(_ name: String, limit: Int) throws -> Data {
        guard let entry = entries[name] else { throw Failure.missing(name) }
        guard entry.size <= limit, entry.packed <= data.count else { throw Failure.tooLarge }
        do {
            guard entry.header < data.count else { throw Failure.damaged }
            var head = AloByteReader(data[entry.header...])
            guard try head.little(UInt32.self) == 0x0403_4B50 else { throw Failure.damaged }
            try head.skip(22)
            let name = Int(try head.little(UInt16.self)), extra = Int(try head.little(UInt16.self))
            try head.skip(name + extra)
            let packed = try head.bytes(entry.packed)
            let file = entry.method == 0 ? packed : try Self.inflate(packed, to: entry.size)
            guard file.count == entry.size, Self.checksum(file) == entry.checksum else { throw Failure.damaged }
            return file
        } catch is AloByteReader.Failure { throw Failure.damaged }
    }

    private static func inflate(_ packed: Data, to size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        // One more than it should be, so that a file that goes on is noticed.
        var file = Data(count: size + 1)
        let count = file.withUnsafeMutableBytes { out in
            packed.withUnsafeBytes { input -> Int in
                guard let from = input.bindMemory(to: UInt8.self).baseAddress, let to = out.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(to, size + 1, from, packed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard count == size else { throw Failure.damaged }
        return Data(file.prefix(size))
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 != 0 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
    }

    static func checksum(_ data: Data) -> UInt32 {
        ~table.withUnsafeBufferPointer { table in
            data.withUnsafeBytes { bytes in bytes.reduce(UInt32.max) { $0 >> 8 ^ table[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] } }
        }
    }
}
