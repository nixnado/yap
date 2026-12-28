import Foundation
#if canImport(YapCore)
import YapCore
#endif

/// Non-transcript watch state & live resource telemetry synced E2EE between the user's own iPhone and Mac
/// inside `AloWatchRecord` so desktop Settings shows the exact same watch name, model, OS version, battery,
/// signal, and resource usage even while the watch is connected to the iPhone.
public struct AloWatchSyncedSnapshot: Codable, Equatable, Sendable {
    public var name: String?
    public var board: AloWatchBoard?
    public var version: AloOSVersion?
    public var battery: Int?
    public var isCharging: Bool?
    public var bodyRaw: UInt8?
    public var rssi: Int?
    public var writeLimitBytes: Int?
    public var protocolVersion: UInt8?
    public var firmwareTag: String?
    public var firmwareCommit: String?
    public var runningSlot: Int?
    public var installedAppsCount: Int?
    public var installedAppsBytes: Int?
    public var isConnectedOnPeer: Bool?
    public var packetsSent: Int?
    public var packetsReceived: Int?
    public var audioFramesReceived: Int?
    public var audioFramesDropped: Int?
    public var audioBytesReceived: Int?
    public var updatedAt: Date

    public init(
        name: String? = nil,
        board: AloWatchBoard? = nil,
        version: AloOSVersion? = nil,
        battery: Int? = nil,
        isCharging: Bool? = nil,
        bodyRaw: UInt8? = nil,
        rssi: Int? = nil,
        writeLimitBytes: Int? = nil,
        protocolVersion: UInt8? = nil,
        firmwareTag: String? = nil,
        firmwareCommit: String? = nil,
        runningSlot: Int? = nil,
        installedAppsCount: Int? = nil,
        installedAppsBytes: Int? = nil,
        isConnectedOnPeer: Bool? = nil,
        packetsSent: Int? = nil,
        packetsReceived: Int? = nil,
        audioFramesReceived: Int? = nil,
        audioFramesDropped: Int? = nil,
        audioBytesReceived: Int? = nil,
        updatedAt: Date
    ) {
        self.name = name
        self.board = board
        self.version = version
        self.battery = battery
        self.isCharging = isCharging
        self.bodyRaw = bodyRaw
        self.rssi = rssi
        self.writeLimitBytes = writeLimitBytes
        self.protocolVersion = protocolVersion
        self.firmwareTag = firmwareTag
        self.firmwareCommit = firmwareCommit
        self.runningSlot = runningSlot
        self.installedAppsCount = installedAppsCount
        self.installedAppsBytes = installedAppsBytes
        self.isConnectedOnPeer = isConnectedOnPeer
        self.packetsSent = packetsSent
        self.packetsReceived = packetsReceived
        self.audioFramesReceived = audioFramesReceived
        self.audioFramesDropped = audioFramesDropped
        self.audioBytesReceived = audioBytesReceived
        self.updatedAt = Date(timeIntervalSince1970: updatedAt.timeIntervalSince1970.rounded())
    }
}

/// A user's one watch, as each of their devices knows it. The same on all of them.
public struct AloWatchRecord: Equatable, Sendable, YapperSecret {
    /// Nil once the watch was forgotten, so that a device that was away hears of that as well.
    var key: AloWatchKey?
    /// When it was paired or forgotten. The later one counts.
    var changedAt: Date
    /// Optional latest watch identity & resource telemetry snapshot synced from whichever device holds the watch.
    var snapshot: AloWatchSyncedSnapshot?

    private struct Stored: Codable {
        let format: Int
        let key: Data?
        let changedAt: Double
        let snapshot: AloWatchSyncedSnapshot?
    }

    var data: Data {
        get throws {
            try JSONEncoder().encode(Stored(
                format: 1, key: key?.data, changedAt: changedAt.timeIntervalSince1970, snapshot: snapshot))
        }
    }

    init(key: AloWatchKey?, changedAt: Date, snapshot: AloWatchSyncedSnapshot? = nil) {
        self.key = key
        // As it is written down, so that a record equals itself read back.
        self.changedAt = Date(timeIntervalSince1970: changedAt.timeIntervalSince1970.rounded())
        self.snapshot = snapshot
    }

    init(data: Data) throws {
        let stored = try JSONDecoder().decode(Stored.self, from: data)
        guard stored.format == 1, stored.changedAt.isFinite else { throw AloWatchKeyStore.Failure.unreadable }
        if let raw = stored.key {
            guard let key = AloWatchKey(raw) else { throw AloWatchKeyStore.Failure.unreadable }
            self.key = key
        }
        changedAt = Date(timeIntervalSince1970: stored.changedAt)
        snapshot = stored.snapshot
    }

    /// The one of two records that counts, on whichever device it is asked.
    static func latest(_ a: AloWatchRecord?, _ b: AloWatchRecord?) -> AloWatchRecord? {
        guard let a else { return b }
        guard let b else { return a }
        if a.changedAt != b.changedAt { return a.changedAt > b.changedAt ? a : b }
        // Both in one second: forgetting counts for more, and of two keys either will do, but the same one.
        guard let one = a.key, let two = b.key else { return a.key == nil ? a : b }
        if one != two {
            return one.fingerprint.lexicographicallyPrecedes(two.fingerprint) ? b : a
        }
        // Same key & changedAt: keep whichever carries the fresher watch snapshot.
        switch (a.snapshot, b.snapshot) {
        case (nil, nil): return a
        case (nil, .some): return b
        case (.some, nil): return a
        case (.some(let sa), .some(let sb)):
            return sb.updatedAt > sa.updatedAt ? b : a
        }
    }
}

/// The watch key, in the Keychain of this device: never in a backup that another device can open, and not in iCloud.
/// It goes to the user's other devices over the encrypted sync they have anyway.
public final class AloWatchKeyStore: @unchecked Sendable {
    public enum Failure: Error, Equatable, Sendable { case unreadable }

    private static let account = "watch-key"
    private let secrets: YapperSecretStoring
    private let lock = NSLock()

    public init(secrets: YapperSecretStoring = YapperKeychain(service: "com.yap-dictate.alo-watch")) { self.secrets = secrets }

    /// Nil when there never was a watch. Throws when that cannot be told.
    func record() throws -> AloWatchRecord? {
        try lock.withLock { try read() }
    }

    private func read() throws -> AloWatchRecord? { try secrets.secret(Self.account).map(AloWatchRecord.init(data:)) }

    @discardableResult
    func keep(_ record: AloWatchRecord) throws -> AloWatchRecord {
        try lock.withLock {
            try secrets.save(record.data, Self.account)
            return record
        }
    }

    /// Takes in what another device of the user has, and says what counts now. Changes nothing when it is older.
    ///
    /// A time from the future, by a clock that is wrong, would win for ever: it is taken for now.
    func merge(_ theirs: AloWatchRecord?, now: Date = Date()) throws -> (record: AloWatchRecord?, isNews: Bool) {
        try lock.withLock {
            let mine = try read()
            var theirs = theirs
            let roundedNow = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded())
            if let date = theirs?.changedAt, date > now { theirs?.changedAt = roundedNow }
            if let snapDate = theirs?.snapshot?.updatedAt, snapDate > now { theirs?.snapshot?.updatedAt = roundedNow }
            let latest = AloWatchRecord.latest(mine, theirs)
            guard let latest, latest != mine else { return (latest, false) }
            try secrets.save(latest.data, Self.account)
            return (latest, latest.key != mine?.key || latest.snapshot != mine?.snapshot)
        }
    }

    // MARK: - To the user's other devices

    /// What goes to another device of the user, sealed for it by whoever carries it. Empty when there is nothing.
    public func parcel() throws -> Data { try record()?.data ?? Data() }

    /// Takes such a parcel in. Returns whether there is another key or newer watch details now than before.
    public func take(parcel: Data) throws -> Bool {
        try merge(parcel.isEmpty ? nil : AloWatchRecord(data: parcel)).isNews
    }
}
