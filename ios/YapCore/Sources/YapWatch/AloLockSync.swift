import Foundation

/// Privacy Lock on this device and on the watch, held together. Either one locks the other. Only somebody who
/// unlocked this device unlocks the watch, and only for the lock they saw: one that came after it stays.
///
/// The number is that of the watch, which counts up each time it locks.
struct AloLockSync: Codable, Equatable, Sendable {
    enum Action: Equatable {
        case lockWatch
        case unlockWatch(UInt32)
        /// The wearer locked it, or it was locked while nobody was there. The two cannot be told apart, so this
        /// device locks as well.
        case lockHere
    }

    /// The lock the watch was last known to be in, or nil when it was open.
    private(set) var watchLock: UInt32?
    /// The number the watch last gave, locked or not.
    private(set) var number: UInt32 = 0
    /// The user unlocked this device after they had seen the watch in this lock. Good until it is open, or until one
    /// of the two is locked again.
    private(set) var consent: UInt32?
    /// The number that a lock asked for here will have, until the watch says so itself.
    private var asked: UInt32?

    /// What the watch says of itself when a session opens, and when it is asked.
    mutating func status(isLocked: Bool, number: UInt32, isLockedHere: Bool) -> Action? {
        (watchLock, self.number) = (isLocked ? number : nil, number)
        if !isLocked || isLockedHere || consent != number { consent = nil }
        asked = !isLocked && isLockedHere ? number &+ 1 : nil
        switch (isLocked, isLockedHere) {
        case (false, true): return .lockWatch
        // One that crosses the word to unlock it is still in the lock that was seen.
        case (true, false): return consent == number ? .unlockWatch(number) : .lockHere
        default: return nil
        }
    }

    /// The wearer locked it just now.
    mutating func watchLocked(_ number: UInt32, isLockedHere: Bool) -> Action? {
        (watchLock, self.number, consent, asked) = (number, number, nil, nil)
        return isLockedHere ? nil : .lockHere
    }

    /// Privacy Lock was switched on this device.
    mutating func switched(isLockedHere: Bool, isConnected: Bool) -> Action? {
        guard !isLockedHere else {
            consent = nil
            guard isConnected, watchLock == nil else { return nil }
            asked = number &+ 1
            return .lockWatch
        }
        // Switched on and off again before the watch could say anything: it is the one lock that was asked for here.
        consent = watchLock ?? asked
        return isConnected ? watchLock.map(Action.unlockWatch) : nil
    }

    mutating func unlocked() { (watchLock, consent, asked) = (nil, nil, nil) }
}

/// What this device remembers of the watch between two launches. No key, and nothing private.
struct AloWatchCard: Codable, Equatable, Sendable {
    /// What this device's Bluetooth calls it. Another device has another name for it.
    var id: UUID?
    /// Optional user-chosen display name for this watch on this device.
    var name: String?
    var board: AloWatchBoard?
    var version: AloOSVersion?
    /// This app paired the watch with the phone, so no other app has the Pebble Protocol of it, and the watch looks to
    /// this one for the time and for its watchfaces.
    var isPairedHere = false
    /// The best protocol this watch has spoken. It is not spoken to in an older one again: whoever is in between could
    /// say that it knows no better.
    var spoken: UInt8 = 1
    var lock = AloLockSync()
    /// On a Mac: the last lock of the watch that it has followed.
    var followedLock: UInt32?
    /// The user let this device listen through the watch. Nil is no.
    var mayListen: Bool?
    /// Accept voice dictations initiated on the watch (`alo Record`, watchface, Quick Launch). Nil is yes.
    var allowVoiceNotes: Bool?
    /// Accept timeline marks from the watch (`alo Mark`, swipe up). Nil is yes.
    var allowMarks: Bool?
    /// Accept swipe-down strike requests from the watch. Nil is yes.
    var allowStrikes: Bool?
    /// Draw today's activity ring on the `alo` watchface (timing only, zero words). Nil is yes.
    var showDayRing: Bool?
    /// Official PebbleOS watch preferences (display, quiet time, vibration, quick launch, clock/units).
    var watchPrefs: PebbleWatchPrefs?
    /// True when local watch preferences have changes waiting to be synced to the watch over BlobDB.
    var pendingPrefsSync: Bool?
    /// Pebble Timeline Ambient & Activity pin sync preferences.
    var timelineSettings: PebbleTimelineSettings?
    /// Active watchface UUID last launched from alo.
    var activeWatchfaceID: UUID?
    /// Opaque deterministic pin UUID -> content SHA-256 digest currently pushed to the watch's Timeline BlobDB.
    /// Contains zero transcript text or titles; cleared on Privacy Lock wipe or Forget.
    var syncedPinDigests: [UUID: String]?
    /// Numbers of the last events that were dealt with. They can come again.
    var handled: [UInt32] = []

    static let maxHandled = 64

    mutating func handle(_ number: UInt32) { handled = Array((handled.filter { $0 != number } + [number]).suffix(Self.maxHandled)) }
}

struct AloWatchCardFile: Sendable {
    let url: URL

    init(folder: URL) { url = folder.appendingPathComponent("watch.json") }

    func load() -> AloWatchCard {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AloWatchCard.self, from: $0) } ?? AloWatchCard()
    }

    func save(_ card: AloWatchCard) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try? JSONEncoder().encode(card).write(to: url, options: options)
    }
}
