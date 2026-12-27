import CryptoKit
import Foundation

// What can be put on a watch: `alo os` (`.pbz`), and apps and watchfaces (`.pbw`). Both are looked at as a whole
// before the first byte goes out, because a watch checks next to nothing by itself.

// MARK: - alo os

/// An `alo os` for one board, with a build for each half of the watch's flash.
public struct AloFirmwareBundle: Equatable, Sendable {
    public enum Failure: Error, Equatable, Sendable {
        /// Not what the list of the release says it is.
        case wrongDigest
        /// No firmware, or half of one.
        case malformed
        /// For another board than this watch has.
        case wrongBoard
    }

    struct Image: Equatable, Sendable {
        let firmware: Data
        let firmwareChecksum: UInt32
        let resources: Data
        let resourcesChecksum: UInt32
        var count: Int { firmware.count + resources.count }
    }

    public let board: AloWatchBoard
    public let version: AloOSVersion
    let tag: String
    let images: [Int: Image]

    public static let maxBytes = 16 * 1024 * 1024
    private static let maxPartBytes = 8 * 1024 * 1024

    private struct Manifest: Decodable {
        struct Firmware: Decodable {
            let name: String
            let type: String
            let hwrev: String
            let size: Int
            let crc: UInt32
            let versionTag: String
            let slot: Int
        }

        struct Resources: Decodable {
            let name: String
            let size: Int
            let crc: UInt32
        }

        let type: String
        let firmware: Firmware
        let resources: Resources
    }

    /// Throws unless `data` is the file the release lists, whole, and for `board` in every place that says so: in
    /// the manifest of each half, and in the firmware itself.
    public init(_ data: Data, sha256: Data, for board: AloWatchBoard) throws {
        guard data.count <= Self.maxBytes, sha256.count == 32, Data(SHA256.hash(data: data)) == sha256 else { throw Failure.wrongDigest }
        let zip: PebbleZip
        do { zip = try PebbleZip(data) } catch { throw Failure.malformed }
        var images: [Int: Image] = [:], tags: Set<String> = []
        for slot in 0...1 {
            let folder = "slot\(slot)/"
            guard let raw = try? zip.read(folder + "manifest.json", limit: 64 * 1024),
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: raw), manifest.type == "firmware", manifest.firmware.type == "normal"
            else { throw Failure.malformed }
            guard manifest.firmware.hwrev == board.hardware else { throw Failure.wrongBoard }
            guard manifest.firmware.slot == slot, !manifest.firmware.name.contains("/"), !manifest.resources.name.contains("/"),
                  let firmware = try? zip.read(folder + manifest.firmware.name, limit: Self.maxPartBytes),
                  let resources = try? zip.read(folder + manifest.resources.name, limit: Self.maxPartBytes),
                  firmware.count == manifest.firmware.size, !firmware.isEmpty, PebbleChecksum.of(firmware) == manifest.firmware.crc,
                  resources.count == manifest.resources.size, !resources.isEmpty, PebbleChecksum.of(resources) == manifest.resources.crc
            else { throw Failure.malformed }
            try Self.check(firmware, tag: manifest.firmware.versionTag, board: board, slot: slot)
            tags.insert(manifest.firmware.versionTag)
            images[slot] = Image(
                firmware: firmware, firmwareChecksum: manifest.firmware.crc, resources: resources, resourcesChecksum: manifest.resources.crc)
        }
        guard tags.count == 1, let tag = tags.first, let version = AloOSVersion(tag: tag) else { throw Failure.malformed }
        self.board = board
        self.version = version
        self.tag = tag
        self.images = images
    }

    /// A firmware has the same few lines about itself inside that the watch will tell the next phone
    /// (`FirmwareMetadata`): its tag in 32 bytes, its commit in 8, then flags and the number of its board. The manifest
    /// is only a note that somebody put next to it.
    private static func check(_ firmware: Data, tag: String, board: AloWatchBoard, slot: Int) throws {
        guard !tag.isEmpty, tag.utf8.count < 32 else { throw Failure.malformed }
        let field = Data(tag.utf8) + Data(count: 32 - tag.utf8.count)
        var from = firmware.startIndex, isFound = false
        while let place = firmware.range(of: field, in: from..<firmware.endIndex) {
            from = place.upperBound
            guard firmware.distance(from: from, to: firmware.endIndex) >= 11 else { break }
            let about = [UInt8](firmware[from..<firmware.index(from, offsetBy: 11)])
            // A commit is a few letters and digits, and the last byte is the version of these lines.
            guard about[..<7].allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }), about[7] == 0, about[10] == 1 else { continue }
            guard about[9] == board.rawValue else { throw Failure.wrongBoard }
            // Two halves, this one of them, and neither recovery nor a Bluetooth firmware.
            guard about[8] == (slot == 0 ? 0x0C : 0x04) else { throw Failure.malformed }
            isFound = true
        }
        guard isFound else { throw Failure.malformed }
    }
}

// MARK: - Apps and watchfaces

/// The first lines of the program in a `.pbw`.
public struct PebbleAppHeader: Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let maker: String
    public let isWatchface: Bool
    let sdk: (major: UInt8, minor: UInt8)
    /// How the watch lists the app.
    let record: Data

    init(program: Data) throws {
        var reader = AloByteReader(program)
        guard try reader.bytes(8) == Data("PBLAPP\0\0".utf8) else { throw PebbleAppBundle.Failure.malformed }
        try reader.skip(2)
        let sdkVersion = try reader.bytes(2), version = try reader.bytes(2)
        try reader.skip(10)
        name = try reader.text(32)
        maker = try reader.text(32)
        let icon = try reader.little(UInt32.self)
        try reader.skip(4)
        let flags = try reader.little(UInt32.self)
        try reader.skip(4)
        let rawID = try reader.bytes(16)
        guard let id = rawID.uuid, rawID.contains(where: { $0 != 0 }), rawID.contains(where: { $0 != 0xFF }), !name.isEmpty
        else { throw PebbleAppBundle.Failure.malformed }
        self.id = id
        sdk = (sdkVersion[0], sdkVersion[1])
        isWatchface = flags & 1 != 0
        var record = rawID
        record.little(flags)
        record.little(icon)
        record += version + sdkVersion + [0, 0]
        record.text(name, 96)
        self.record = record
    }

    public static func == (a: PebbleAppHeader, b: PebbleAppHeader) -> Bool { a.record == b.record && a.maker == b.maker }
}

/// An app or a watchface, as one kind of watch gets it.
public struct PebbleAppBundle: Equatable, Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case malformed
        /// Its maker did not build it for this watch.
        case notForThisWatch
    }

    public let header: PebbleAppHeader
    let program: Data
    let resources: Data?
    let worker: Data?

    public static let maxBytes = 16 * 1024 * 1024
    private static let maxPartBytes = 4 * 1024 * 1024

    var count: Int { program.count + (resources?.count ?? 0) + (worker?.count ?? 0) }

    private struct Manifest: Decodable {
        struct Part: Decodable {
            let name: String
            let size: Int?
            let crc: UInt32?
        }

        let application: Part?
        let resources: Part?
        let worker: Part?
    }

    public init(_ data: Data, for kind: AloWatchKind) throws {
        guard data.count <= Self.maxBytes, let zip = try? PebbleZip(data) else { throw Failure.malformed }
        for (folder, maxSDKMinor) in kind.appFolders where zip.contains(folder + "manifest.json") {
            guard let raw = try? zip.read(folder + "manifest.json", limit: 256 * 1024),
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: raw), let application = manifest.application else { throw Failure.malformed }
            func part(_ part: Manifest.Part) throws -> Data {
                guard !part.name.contains(".."), let file = try? zip.read(folder + part.name, limit: Self.maxPartBytes), !file.isEmpty,
                      part.size ?? file.count == file.count, part.crc.map({ $0 == PebbleChecksum.of(file) }) ?? true else { throw Failure.malformed }
                return file
            }
            let program = try part(application), header: PebbleAppHeader
            do { header = try PebbleAppHeader(program: program) } catch { throw Failure.malformed }
            if let maxSDKMinor, header.sdk.major > 5 || header.sdk.major == 5 && header.sdk.minor > maxSDKMinor { continue }
            self.header = header
            self.program = program
            resources = try manifest.resources.map(part)
            worker = try manifest.worker.map(part)
            return
        }
        throw Failure.notForThisWatch
    }
}
