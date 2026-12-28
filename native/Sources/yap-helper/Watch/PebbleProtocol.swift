import Foundation

// The messages of the Pebble Protocol that putting something on a watch takes, and no others. Numbers are big-endian
// unless it says otherwise: BlobDB and the system messages are little-endian.

public struct PebbleMessage: Equatable, Sendable {
    public enum Endpoint {
        static let time: UInt16 = 0x000B
        static let watchVersion: UInt16 = 0x0010
        static let phoneVersion: UInt16 = 0x0011
        static let system: UInt16 = 0x0012
        static let runState: UInt16 = 0x0034
        static let ping: UInt16 = 0x07D1
        static let appFetch: UInt16 = 0x1771
        static let timelineActions: UInt16 = 0x2CB0
        static let appReorder: UInt16 = 0xABCD
        static let blobDB: UInt16 = 0xB1DB
        static let blobDB2: UInt16 = 0xB2DB
        static let putBytes: UInt16 = 0xBEEF
    }

    public let endpoint: UInt16
    public let payload: Data

    init(_ endpoint: UInt16, _ payload: Data) {
        self.endpoint = endpoint
        self.payload = payload
    }

    /// The most a watch takes in one message.
    static let maxPayload = 2_044

    var framed: Data {
        var data = Data()
        data.big(UInt16(payload.count))
        data.big(endpoint)
        return data + payload
    }
}

/// Cuts the stream back into messages.
struct PebbleDeframer {
    private var buffer = Data()

    mutating func reset() { buffer = Data() }

    mutating func feed(_ data: Data) -> [PebbleMessage] {
        buffer.append(data)
        var messages: [PebbleMessage] = []
        while true {
            var reader = AloByteReader(buffer)
            guard let length = try? reader.big(UInt16.self), let endpoint = try? reader.big(UInt16.self),
                  let payload = try? reader.bytes(Int(length)) else { return messages }
            messages.append(PebbleMessage(endpoint, payload))
            buffer = reader.rest()
        }
    }
}

// MARK: - Who the watch is

public struct PebbleFirmwareInfo: Equatable, Sendable {
    public let tag: String
    public let commit: String
    public let isRecovery: Bool
    /// The half of its flash it runs from. Nil for a watch that has no two halves, or in recovery.
    public let slot: Int?
    /// The number of the board it was built for.
    public let platform: UInt8

    static let size = 47

    init(_ reader: inout AloByteReader) throws {
        try reader.skip(4)
        tag = try reader.text(32)
        commit = try reader.text(8)
        let flags = try reader.byte()
        platform = try reader.byte()
        try reader.skip(1)
        isRecovery = flags & 0x01 != 0
        slot = flags & 0x04 != 0 && !isRecovery ? (flags & 0x08 != 0 ? 0 : 1) : nil
    }

    public var aloVersion: AloOSVersion? { AloOSVersion(tag: tag) }
}

/// The answer to the question every phone asks first. The serial number in it is not looked at.
public struct PebbleWatchVersion: Equatable, Sendable {
    public let running: PebbleFirmwareInfo
    public let recovery: PebbleFirmwareInfo

    init(_ payload: Data) throws {
        var reader = AloByteReader(payload)
        guard try reader.byte() == 1 else { throw AloByteReader.Failure.tooShort }
        running = try PebbleFirmwareInfo(&reader)
        recovery = try PebbleFirmwareInfo(&reader)
    }

    public var board: AloWatchBoard? { AloWatchBoard(rawValue: running.platform) }
}

// MARK: - What is asked and said

enum PebbleRequest {
    static let watchVersion = PebbleMessage(PebbleMessage.Endpoint.watchVersion, Data([0]))

    /// Who this side is: an iPhone or a Mac that speaks AppRunState, BlobDB v2/settings sync, Timeline pins,
    /// health params, and smooth firmware install progress.
    static func phoneVersion(isMac: Bool) -> PebbleMessage {
        var data = Data([1])
        data.big(UInt32.max)
        data.big(UInt32(0))
        data.big(UInt32(isMac ? 3 : 1))
        data += [2, 4, 4, 2]
        let caps: UInt64 =
            (1 << 0)  // SupportsAppRunStateProtocol
            | (1 << 3)  // SupportsTwoWayDismissal
            | (1 << 6)  // SupportsHealthInsights
            | (1 << 14) // SupportsSmoothFwInstallProgress
            | (1 << 22) // SupportsBlobDbVersion
            | (1 << 23) // SupportsSettingsSync
            | (1 << 25) // SupportsUnknownTimelineAttributes
        data.little(caps)
        return PebbleMessage(PebbleMessage.Endpoint.phoneVersion, data)
    }

    /// The time in UTC, how far the clock here is from it, and the name of the time zone, by which the watch knows
    /// when summer time begins.
    static func setTime(_ date: Date, in zone: TimeZone) -> PebbleMessage {
        var data = Data([3])
        data.big(UInt32(clamping: Int64(date.timeIntervalSince1970)))
        data.big(Int16(clamping: zone.secondsFromGMT(for: date) / 60))
        // One that does not fit is no name of any zone the watch knows. The distance is enough then.
        let name = Data(zone.identifier.utf8), fits = name.count <= 32 ? name : Data()
        return PebbleMessage(PebbleMessage.Endpoint.time, data + [UInt8(fits.count)] + fits)
    }

    // MARK: Firmware

    static let firmwareStatus = PebbleMessage(PebbleMessage.Endpoint.system, Data([0, 0x0B]))
    static let firmwareDone = PebbleMessage(PebbleMessage.Endpoint.system, Data([0, 0x02]))
    static let firmwareFailed = PebbleMessage(PebbleMessage.Endpoint.system, Data([0, 0x03]))

    static func firmwareStart(there: Int, toCome: Int) -> PebbleMessage {
        var data = Data([0, 0x01])
        data.little(UInt32(there))
        data.little(UInt32(toCome))
        return PebbleMessage(PebbleMessage.Endpoint.system, data)
    }

    // MARK: BlobDB & Apps

    enum BlobDatabase: UInt8, Sendable {
        case test = 0
        case pin = 1
        case app = 2
        case reminder = 3
        case notification = 4
        case weather = 5
        case cannedResponses = 6
        case healthParams = 7
        case contacts = 8
        case appConfigs = 9
        case healthStats = 10
        case appGlance = 11
        case watchPrefs = 12
    }

    static func blobInsert(database: BlobDatabase, key: Data, value: Data, token: UInt16) -> PebbleMessage {
        var data = Data([0x01])
        data.little(token)
        data += [database.rawValue, UInt8(clamping: key.count)] + key
        data.little(UInt16(clamping: value.count))
        return PebbleMessage(PebbleMessage.Endpoint.blobDB, data + value)
    }

    static func blobInsertWithTimestamp(
        database: BlobDatabase, key: Data, value: Data, timestamp: Date, token: UInt16
    ) -> PebbleMessage {
        var data = Data([0x0D])
        data.little(token)
        data += [database.rawValue]
        data.little(UInt32(clamping: Int64(timestamp.timeIntervalSince1970)))
        data += [UInt8(clamping: key.count)] + key
        data.little(UInt16(clamping: value.count))
        return PebbleMessage(PebbleMessage.Endpoint.blobDB, data + value)
    }

    static func blobDelete(database: BlobDatabase, key: Data, token: UInt16) -> PebbleMessage {
        var data = Data([0x04])
        data.little(token)
        return PebbleMessage(PebbleMessage.Endpoint.blobDB, data + [database.rawValue, UInt8(clamping: key.count)] + key)
    }

    static func blobClear(database: BlobDatabase, token: UInt16) -> PebbleMessage {
        var data = Data([0x05])
        data.little(token)
        return PebbleMessage(PebbleMessage.Endpoint.blobDB, data + [database.rawValue])
    }

    static func insert(app header: PebbleAppHeader, token: UInt16) -> PebbleMessage {
        blobInsert(database: .app, key: header.id.data, value: header.record, token: token)
    }

    static func remove(app id: UUID, token: UInt16) -> PebbleMessage {
        blobDelete(database: .app, key: id.data, token: token)
    }

    static func start(app id: UUID) -> PebbleMessage { PebbleMessage(PebbleMessage.Endpoint.runState, Data([1]) + id.data) }

    static func stop(app id: UUID) -> PebbleMessage { PebbleMessage(PebbleMessage.Endpoint.runState, Data([2]) + id.data) }

    static func reorderApps(_ ids: [UUID]) -> PebbleMessage {
        let capped = Array(ids.prefix(Int(UInt8.max)))
        var data = Data([0x01, UInt8(capped.count)])
        for id in capped { data.append(id.data) }
        return PebbleMessage(PebbleMessage.Endpoint.appReorder, data)
    }

    static func ping(cookie: UInt32) -> PebbleMessage {
        var data = Data([0x00])
        data.big(cookie)
        return PebbleMessage(PebbleMessage.Endpoint.ping, data)
    }

    enum FetchAnswer: UInt8 {
        case starting = 1
        case busy = 2
        case unknownApp = 3
    }

    static func fetch(_ answer: FetchAnswer) -> PebbleMessage {
        PebbleMessage(PebbleMessage.Endpoint.appFetch, Data([1, answer.rawValue]))
    }
}

/// Response from PebbleOS BlobDB v1 (`0xB1DB`): `[token: UInt16 LE, status: UInt8]`.
public struct PebbleBlobResponse: Equatable, Sendable {
    public enum Status: UInt8, Equatable, Sendable {
        case success = 0x01
        case generalFailure = 0x02
        case invalidOperation = 0x03
        case invalidDatabaseID = 0x04
        case invalidData = 0x05
        case keyDoesNotExist = 0x06
        case databaseFull = 0x07
        case dataStale = 0x08
        case notSupported = 0x09
        case locked = 0x0A
        case tryLater = 0x0B
    }

    public let token: UInt16
    public let status: Status

    init?(_ payload: Data) {
        var reader = AloByteReader(payload)
        guard let token = try? reader.little(UInt16.self),
              let raw = try? reader.byte(),
              let status = Status(rawValue: raw) else { return nil }
        self.token = token
        self.status = status
    }
}

/// Response from PebbleOS Ping (`0x07D1`): `[0x01, cookie: UInt32 BE]`.
struct PebblePong: Equatable {
    let cookie: UInt32

    init?(_ payload: Data) {
        var reader = AloByteReader(payload)
        guard (try? reader.byte()) == 0x01, let cookie = try? reader.big(UInt32.self) else { return nil }
        self.cookie = cookie
    }
}

/// The watch wants the files of an app it only has the name of.
struct PebbleAppFetch: Equatable {
    let id: UUID
    /// What this watch calls the app. Goes with every part that is sent.
    let number: UInt32

    init?(_ message: PebbleMessage) {
        guard message.endpoint == PebbleMessage.Endpoint.appFetch else { return nil }
        var reader = AloByteReader(message.payload)
        guard (try? reader.byte()) == 1, let id = try? reader.bytes(16).uuid, let number = try? reader.little(UInt32.self) else { return nil }
        self.id = id
        self.number = number
    }
}

/// How much of an earlier, broken-off update is still on the watch.
struct PebbleFirmwareProgress: Equatable {
    struct Part: Equatable {
        let count: Int
        let checksum: UInt32

        /// Where to go on with `data`, or 0 when what is there is of something else.
        func resumePoint(in data: Data) -> Int {
            guard count > 0, count < data.count, PebbleChecksum.of(data.prefix(count)) == checksum else { return 0 }
            return count
        }
    }

    let resources: Part
    let firmware: Part

    init?(_ payload: Data) {
        var reader = AloByteReader(payload)
        func part() throws -> Part { Part(count: Int(try reader.little(UInt32.self)), checksum: try reader.little()) }
        guard (try? reader.skip(1)) != nil, (try? reader.byte()) == 0x0C, (try? reader.skip(2)) != nil,
              let resources = try? part(), let firmware = try? part() else { return nil }
        self.resources = resources
        self.firmware = firmware
    }
}

// MARK: - PutBytes

enum PebblePutBytes {
    enum Object: UInt8 {
        case firmware = 1
        case systemResources = 3
        case appResources = 4
        case app = 5
        case worker = 7
    }

    /// Under the 2,044 bytes a message may have, with room for what goes before it.
    static let chunk = 2_000
    private static let resumeMark: UInt32 = 0xBE43_54EF

    private static func message(_ data: Data) -> PebbleMessage { PebbleMessage(PebbleMessage.Endpoint.putBytes, data) }

    /// - Parameters:
    ///   - count: how many bytes are to come, without what is there already.
    ///   - offset: how many are.
    static func begin(_ object: Object, count: Int, offset: Int = 0) -> PebbleMessage {
        var data = Data([1])
        data.big(UInt32(count))
        data += [object.rawValue, 0]
        if offset > 0 {
            data.big(resumeMark)
            data.big(UInt32(offset))
        }
        return message(data)
    }

    static func begin(_ object: Object, count: Int, app number: UInt32) -> PebbleMessage {
        var data = Data([1])
        data.big(UInt32(count))
        data += [object.rawValue | 0x80]
        data.big(number)
        return message(data)
    }

    static func put(_ part: Data, _ token: UInt32) -> PebbleMessage {
        var data = Data([2])
        data.big(token)
        data.big(UInt32(part.count))
        return message(data + part)
    }

    /// `checksum` is of the whole object, also when only the end of it was sent.
    static func commit(_ checksum: UInt32, _ token: UInt32) -> PebbleMessage {
        var data = Data([3])
        data.big(token)
        data.big(checksum)
        return message(data)
    }

    private static func short(_ command: UInt8, _ token: UInt32) -> PebbleMessage {
        var data = Data([command])
        data.big(token)
        return message(data)
    }

    static func abort(_ token: UInt32) -> PebbleMessage { short(4, token) }
    static func install(_ token: UInt32) -> PebbleMessage { short(5, token) }

    struct Answer: Equatable {
        let isYes: Bool
        let token: UInt32

        init?(_ payload: Data) {
            var reader = AloByteReader(payload)
            guard let code = try? reader.byte(), let token = try? reader.big(UInt32.self) else { return nil }
            isYes = code == 1
            self.token = token
        }
    }
}
