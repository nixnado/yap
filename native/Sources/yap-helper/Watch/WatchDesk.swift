import Foundation

/// The user's Pebble on the Mac. The iPhone has it while it is near; when the iPhone is away this Mac finds the watch by
/// itself, with the key the iPhone gave it. It locks when the watch locks, and forgets what the wearer strikes. It asks the
/// watch for nothing about them: that is for the iPhone's journal.
///
/// The code under it is the iPhone's (`AloWatchManager`), and a test compares the two. Nothing here is logged.
@MainActor
final class WatchDesk {
    let manager: AloWatchManager
    private let ambient: AmbientRecordingController
    private let meeting: MeetingController
    private let isGhostNear: () -> Bool

    /// Nil in a test, and where using Bluetooth would have macOS end Yap, as with `GhostService.makeTransport`.
    static func makeRadio() -> AloWatchRadio? {
        guard !TestDataGuard.isRunningUnderXCTest, Bundle.main.object(forInfoDictionaryKey: GhostBluetooth.usageKey) != nil else { return nil }
        let radio = AloWatchBluetooth()
        guard getppid() == 1 || radio.wasAsked else { return nil }
        return radio
    }

    init(
        radio: AloWatchRadio, ambient: AmbientRecordingController, meeting: MeetingController, ghost: GhostService?, gate: PeoplePrivacyGate,
        keys: AloWatchKeyStore = AloWatchKeyStore(), folder: URL = Paths.support.appendingPathComponent("watch", isDirectory: true)
    ) {
        self.ambient = ambient
        self.meeting = meeting
        isGhostNear = { [weak ghost] in ghost?.isPausedNearby ?? false }
        // Privacy Mute is this Mac's Privacy Lock. Asked of the recorder itself, on any thread.
        manager = AloWatchManager(
            radio: radio, role: .guest, keys: keys, feed: AloReleaseFeed(isLocked: { ambient.isPrivacyMutedOrAboutToBe }), folder: folder)
        manager.host.isLocked = { [weak gate] in ambient.isPrivacyMutedOrAboutToBe || gate?.isScreenLocked ?? true }
        manager.host.isGhost = { [weak ghost] in ghost.map { $0.isOn || $0.isPausedNearby } ?? true }
        manager.host.isGhostOn = { [weak ghost] in ghost?.isOn ?? false }
        manager.host.setGhost = { [weak ghost] in ghost?.set($0) }
        manager.host.lock = { ambient.setPrivacyMuted(true) }
        manager.host.strike = { [weak self] in self?.strike(from: $0, to: $1) ?? false }
        gate.watch { [weak self] _ in self?.manager.refreshLock() }
        manager.start()
    }

    /// A strike that came at once. One from while the watch was alone is dealt with by the iPhone, which gets it too.
    private func strike(from start: Date, to end: Date) -> Bool {
        guard Date().timeIntervalSince(end) < 120 else { return false }
        ambient.dropWindow(from: start)
        meeting.dropWindow(from: start)
        // Somebody in Ghost Mode is near: they decide when it goes on.
        if !isGhostNear() {
            ambient.endWindow()
            meeting.endWindow()
        }
        return true
    }
}

// MARK: - The key, from the iPhone

/// What the Mac's end of `YapSealedParcel` needs.
struct WatchKeyHost: Sendable {
    var keys: @Sendable () async -> AloWatchKeyStore?
    /// The lock as it is right now. Asked again before anything is kept, and before anything is said.
    var isLocked: @Sendable () -> Bool
    /// There is another key than before. Any thread.
    var onKey: @Sendable () -> Void = {}
    /// The iPhone is back and looks for the watch, which has room for one. Any thread.
    var onWanted: @Sendable () -> Void = {}
}

extension WatchKeyHost {
    /// - Parameter desk: asked for with every request. Sync with the iPhone is set up before there is one.
    init(desk: @escaping @MainActor @Sendable () -> WatchDesk?, isLocked: @escaping @Sendable () -> Bool) {
        self.init(
            keys: { await MainActor.run { desk()?.manager.keyStore } }, isLocked: isLocked,
            onKey: { Task { @MainActor in desk()?.manager.keyArrived() } }, onWanted: { Task { @MainActor in desk()?.manager.giveUpWatch() } })
    }
}

extension PhoneSyncEngine {
    /// Nothing but a request that came sealed, from an iPhone whose lasting key was proven when it was paired, gets past
    /// the first lines.
    func respondToWatchKey(_ request: PhoneSyncHTTPRequest) async -> PhoneSyncHTTPResponse {
        guard request.method == "POST" else { return .error(405, "Method not allowed", headers: ["Allow": "POST"]) }
        guard authenticate(request) != nil else { return .error(401, "Unauthorized", headers: ["WWW-Authenticate": "Bearer"]) }
        guard let host = host.watchKey, let keys = await host.keys() else { return .error(404, "Not found") }
        guard let device = request.openedFor, device.e2eeVersion != nil, let phoneKey = device.publicKey, let macKey = try? identity.key()
        else { return .computeError(403, "Pair this iPhone again first", code: "disabled") }
        guard request.body.count <= YapSealedParcel.maxBodyBytes, let asked = try? JSONDecoder().decode(YapSealedParcel.Request.self, from: request.body)
        else { return .computeError(400, "Invalid request", code: "invalid") }
        let locked = PhoneSyncHTTPResponse.computeError(403, "Privacy Mute is on", code: "privacy_locked")
        guard !host.isLocked() else { return locked }
        guard let parcel = try? YapSealedParcel.open(asked.envelope, .toMac, with: macKey, from: phoneKey, nonce: asked.nonce)
        else { return .computeError(403, "Not from this iPhone", code: "not_allowed") }
        // Unpaired while this was on its way.
        guard devices.devices.contains(where: { $0.tokenHash == device.tokenHash }) else { return .error(401, "Unauthorized") }
        if asked.wantsWatch == true { host.onWanted() }
        do {
            guard !host.isLocked() else { return locked }
            if try keys.take(parcel: parcel) { host.onKey() }
            let envelope = try YapSealedParcel.seal(keys.parcel(), .toPhone, from: macKey, to: phoneKey, nonce: asked.nonce)
            guard !host.isLocked() else { return locked }
            return .json(200, YapSealedParcel.Answer(envelope: envelope))
        } catch { return .computeError(500, "Could not be saved on this Mac", code: "failed") }
    }
}
