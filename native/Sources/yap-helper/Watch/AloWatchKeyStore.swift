import Foundation
#if canImport(YapCore)
import YapCore
#endif

/// A user's one watch, as each of their devices knows it. The same on all of them.
public struct AloWatchRecord: Equatable, Sendable, YapperSecret {
    /// Nil once the watch was forgotten, so that a device that was away hears of that as well.
    var key: AloWatchKey?
    /// When it was paired or forgotten. The later one counts.
    var changedAt: Date

    private struct Stored: Codable {
        let format: Int
        let key: Data?
        let changedAt: Double
    }

    var data: Data {
        get throws {
            try JSONEncoder().encode(Stored(format: 1, key: key?.data, changedAt: changedAt.timeIntervalSince1970))
        }
    }

    init(key: AloWatchKey?, changedAt: Date) {
        self.key = key
        // As it is written down, so that a record equals itself read back.
        self.changedAt = Date(timeIntervalSince1970: changedAt.timeIntervalSince1970.rounded())
    }

    init(data: Data) throws {
        let stored = try JSONDecoder().decode(Stored.self, from: data)
        guard stored.format == 1, stored.changedAt.isFinite else { throw AloWatchKeyStore.Failure.unreadable }
        if let raw = stored.key {
            guard let key = AloWatchKey(raw) else { throw AloWatchKeyStore.Failure.unreadable }
            self.key = key
        }
        changedAt = Date(timeIntervalSince1970: stored.changedAt)
    }

    /// The one of two records that counts, on whichever device it is asked.
    static func latest(_ a: AloWatchRecord?, _ b: AloWatchRecord?) -> AloWatchRecord? {
        guard let a else { return b }
        guard let b else { return a }
        if a.changedAt != b.changedAt { return a.changedAt > b.changedAt ? a : b }
        // Both in one second: forgetting counts for more, and of two keys either will do, but the same one.
        guard let one = a.key, let two = b.key else { return a.key == nil ? a : b }
        return one.fingerprint.lexicographicallyPrecedes(two.fingerprint) ? b : a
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
            if let date = theirs?.changedAt, date > now { theirs?.changedAt = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded()) }
            let latest = AloWatchRecord.latest(mine, theirs)
            guard let latest, latest != mine else { return (latest, false) }
            try secrets.save(latest.data, Self.account)
            return (latest, latest.key != mine?.key)
        }
    }

    // MARK: - To the user's other devices

    /// What goes to another device of the user, sealed for it by whoever carries it. Empty when there is nothing.
    public func parcel() throws -> Data { try record()?.data ?? Data() }

    /// Takes such a parcel in. Returns whether there is another key now than before.
    public func take(parcel: Data) throws -> Bool {
        try merge(parcel.isEmpty ? nil : AloWatchRecord(data: parcel)).isNews
    }
}
