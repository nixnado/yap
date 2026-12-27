import Foundation

// A Pebble as Yap on this Mac knows it. What it asks comes from alo's PebbleKit JS in the Pebble app
// (`pebble/src/pkjs`), over the listener of iPhone Sync and sealed the same way. A watch's token opens
// what is under `/v1/wearable/` and nothing else, and no iPhone's opens that.

enum WearableRoute {
    static let prefix = "/v1/wearable/"
    static let pair = "/v1/wearable/pair"
    /// The six digits alone, in the clear. Only over Tailscale, which encrypts it.
    static let pairWithCode = "/v1/wearable/pair-code"
    static let status = "/v1/wearable/status"
    static let action = "/v1/wearable/action"
    static let day = "/v1/wearable/day"
    static let audioStart = "/v1/wearable/audio/start"
    static let audioChunk = "/v1/wearable/audio/chunk"
    static let audioFinish = "/v1/wearable/audio/finish"
    static let audioCancel = "/v1/wearable/audio/cancel"

    /// A paired iPhone's: a setup line for the watch beside it, and what its Pebble page shows.
    static let pairViaPhone = "/v1/wearables/pair-via-phone"
    static let list = "/v1/wearables"

    static func isWatch(_ path: String) -> Bool { path.hasPrefix(prefix) }
    static func isPhone(_ path: String) -> Bool { path == pairViaPhone || path == list }
}

struct WearableDevice: Codable, Equatable, Identifiable, Sendable {
    enum App: String, Codable, Sendable {
        case alo
        /// alo Ink. It is told the shape of the day and nothing else.
        case face
    }

    var id: String
    var name: String
    var app: App
    /// SHA-256 of its token. As secret as the token: never logged.
    var tokenHash: String
    var pairedAt: Double
    var lastSeenAt: Double?
}

/// How alo Ink paints. The raw values go to the watch.
enum WearableFaceStyle: Int, Codable, CaseIterable, Identifiable, Sendable {
    case enso = 0
    case dryBrush = 1
    case night = 2

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .enso: return "Ensō"
        case .dryBrush: return "Dry Brush"
        case .night: return "Night"
        }
    }
}

/// What the watch is told Ambient is doing.
enum WearableAmbient: String, Codable, Sendable {
    case listening, paused, held, meeting, off
}

enum WearableMeeting: String, Codable, Sendable {
    case none, recording, paused, finalizing
}

/// This Mac right now, without a word of what was said.
struct WearableFacts: Equatable, Sendable {
    /// Until the app says otherwise it is locked.
    var isLocked = true
    var isGhost = true
    var ambient = WearableAmbient.held
    var meeting = WearableMeeting.none
    var elapsed = 0.0
}

enum WearableKind: String, Codable, CaseIterable, Sendable {
    case note, ambient, meeting

    var maxSeconds: Double {
        switch self {
        case .note: return 5 * 60
        case .ambient: return 30 * 60
        case .meeting: return 4 * 60 * 60
        }
    }

    var title: String {
        switch self {
        case .note: return "Voice note"
        // One of the names Yap takes for no name, so it finds a better one.
        case .ambient: return "Conversation"
        case .meeting: return "Watch meeting"
        }
    }
}

/// Why the watch does not get what it asked for. The raw values go to the watch, which has words for each.
enum WearableRefusal: String, Error, Equatable, Sendable {
    case locked, paused, ghost, held
    case inMeeting = "in_meeting", ambientOff = "ambient_off", declined, busy
    case tooShort = "too_short", silent, tooLong = "too_long", gone, outOfOrder = "out_of_order"
    case nothingToMark = "nothing_to_mark", noGhost = "no_ghost"

    /// Why a recording of `kind` may not be made on the watch, or nil when it may.
    ///
    /// Privacy Mute is what this Mac has for a Privacy Lock, so it stops every kind. Ghost Mode, here or
    /// nearby, stops what takes in the room. A voice note is somebody talking to their own watch.
    static func recording(_ kind: WearableKind, _ facts: WearableFacts) -> WearableRefusal? {
        if facts.isLocked { return .locked }
        if facts.ambient == .paused { return .paused }
        if kind == .note { return nil }
        if facts.isGhost { return .ghost }
        if facts.ambient == .held || facts.meeting == .paused { return .held }
        guard kind == .ambient else { return nil }
        if facts.ambient == .meeting { return .inMeeting }
        return facts.ambient == .off ? .ambientOff : nil
    }
}

enum WearableAction: String, Codable, Sendable {
    case mark, pause, resume, meetingStart, meetingStop, lock, strike, ghostOn, ghostOff
}

/// The app's side, as closures, so a test drives the engine with a Mac of its own. Until the app supplies
/// the real thing the Mac is locked and does nothing.
struct WearableHost {
    var facts: () async -> WearableFacts = { WearableFacts() }
    /// The last thing said, and how many moments are marked. Asked only while neither locked nor paused.
    var words: () async -> (line: String?, marks: Int) = { (nil, 0) }
    /// Everything but `lock`, and what the watch is recording itself. The date is when it was asked for,
    /// for a mark; for `strike`, from when on to forget.
    var perform: @MainActor (WearableAction, Date) async -> WearableRefusal? = { _, _ in .declined }
    /// Privacy Mute, with a lock from the wrist.
    var mute: @MainActor () -> Void = {}
    var transcribe: ([Float]) async throws -> String = { _ in throw PhoneSyncComputeFailure.unavailable }
    /// A session's folder is complete but for its transcript.
    var finalize: @MainActor (URL) -> Void = { _ in }
    /// Today's sessions, those that are sealed left out.
    var today: @MainActor () -> [WearableDay.Span] = { [] }
    var meetingsRoot: URL?
}

/// The shape of a day for alo Ink: where in it something was recorded, and nothing of what or who. Time in
/// Ghost Mode has nothing in it, like any other quiet.
enum WearableDay {
    static let slots = 144

    struct Span: Equatable, Sendable {
        var start: Date
        var end: Date
        var isMeeting: Bool
    }

    /// One digit for every ten minutes from midnight: 0 quiet, 1 Ambient, 2 a meeting.
    static func beats(_ spans: [Span], now: Date, calendar: Calendar = .current) -> String {
        let midnight = calendar.startOfDay(for: now)
        var beats = [UInt8](repeating: 0, count: slots)
        for span in spans {
            let from = max(span.start, midnight), to = min(span.end, now)
            guard from <= to else { continue }
            // By the clock's hands, so the ring is right on a day that has 23 or 25 hours.
            func slot(_ date: Date) -> Int {
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                return min(slots - 1, ((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) / 10)
            }
            let first = slot(from), last = slot(to)
            guard first <= last else { continue }
            for index in first...last { beats[index] = max(beats[index], span.isMeeting ? 2 : 1) }
        }
        return beats.map(String.init).joined()
    }
}

/// Whether this Mac is locked to a watch, from what is saved. Read anew every time. A settings file that is
/// missing, damaged or incomplete counts as locked, which is stricter than for a command run on this Mac.
enum WearableLock {
    static func isLocked(configURL: URL = Paths.config) -> Bool {
        guard let data = try? Data(contentsOf: configURL),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return true }
        // Yap on the Mac does not write it. Present, only `false` is off.
        if let lock = saved["privacyLockEnabled"], lock as? Bool != false { return true }
        return saved["ambientEncryptWithSecureEnclave"] as? Bool != false
    }
}

/// Everything a phone needs to pair a watch, in one line: where this Mac is, and a key that is good for one
/// pairing within five minutes. It is made to be copied or handed on in a link, so it is no token itself.
struct WearableSetup: Equatable, Sendable {
    static let lifetime: TimeInterval = 5 * 60
    static let maxGuesses = 5

    let key: String
    let code: String
    let expiresAt: Date
    var guesses = 0

    static func line(hosts: [String], port: UInt16, key: String) -> String { "alo1:\(hosts.joined(separator: ",")):\(port):\(key)" }
}
