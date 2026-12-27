import Foundation

/// Paired watches, the lock one of them set, and how alo Ink paints, in `wearables.json` (mode 0600).
/// A file that is there and cannot be read lets nobody in and counts as locked, and is not written over.
final class WearableStore: @unchecked Sendable {
    static let maxDevices = 6

    private struct File: Codable {
        var devices: [WearableDevice] = []
        var isLocked = false
        var style = WearableFaceStyle.enso
        /// Recordings that were handed to the finalizer and have not come back from it.
        var unfinished: [String] = []
    }

    struct Unsaved: Error {}

    private let url: URL
    private let lock = NSLock()

    init(url: URL = Paths.support.appendingPathComponent("wearables.json")) { self.url = url }

    private func read() -> File? {
        guard let data = try? PhoneSyncFiles.readPrivate(url, maxBytes: 256 * 1024) else {
            return FileManager.default.fileExists(atPath: url.path) ? nil : File()
        }
        return try? JSONDecoder().decode(File.self, from: data)
    }

    private func change(_ edit: (inout File) -> Void) throws {
        try lock.withLock {
            guard var file = read() else { throw Unsaved() }
            edit(&file)
            guard let data = try? JSONEncoder().encode(file), PhoneSyncFiles.writePrivate(data, to: url) else { throw Unsaved() }
        }
    }

    var devices: [WearableDevice] { lock.withLock { read()?.devices ?? [] } }
    /// Locked from the wrist. Only this Mac undoes it.
    var isLocked: Bool { lock.withLock { read()?.isLocked ?? true } }
    var style: WearableFaceStyle { lock.withLock { read()?.style ?? .enso } }
    var unfinished: [String] { lock.withLock { read()?.unfinished ?? [] } }

    /// A file that cannot be read is let go of, and with it every pairing.
    func unlock() {
        guard (try? setLocked(false)) == nil else { return }
        lock.withLock { try? FileManager.default.removeItem(at: url) }
    }

    func setLocked(_ on: Bool) throws { try change { $0.isLocked = on } }
    func setStyle(_ style: WearableFaceStyle) throws { try change { $0.style = style } }
    func unpair(_ id: String) throws { try change { $0.devices.removeAll { $0.id == id } } }
    func setUnfinished(_ id: String, _ on: Bool) throws {
        try change { file in
            file.unfinished.removeAll { $0 == id }
            if on { file.unfinished.append(id) }
        }
    }

    func seen(_ id: String, at now: Date) {
        // Only what Settings shows, so once a minute does.
        guard let device = devices.first(where: { $0.id == id }), now.timeIntervalSince1970 - (device.lastSeenAt ?? 0) > 60 else { return }
        try? change { file in
            for index in file.devices.indices where file.devices[index].id == id { file.devices[index].lastSeenAt = now.timeIntervalSince1970 }
        }
    }

    /// Returns its new token, which is kept nowhere here.
    func pair(name: String, app: WearableDevice.App, now: Date) throws -> String {
        let token = PhoneSyncCrypto.makeToken()
        try change { file in
            // The same watch again, after its app was installed anew: the old token is of no more use.
            file.devices.removeAll { $0.name == name && $0.app == app }
            file.devices.append(WearableDevice(
                id: UUID().uuidString, name: name, app: app, tokenHash: PhoneSyncCrypto.sha256Hex(token), pairedAt: now.timeIntervalSince1970))
            file.devices.removeFirst(max(0, file.devices.count - Self.maxDevices))
        }
        return token
    }
}
