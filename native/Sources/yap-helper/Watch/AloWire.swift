import Foundation

// The bytes of the alo service, as `docs/alo-ble-protocol.md` in alo os has them. Every number is little-endian.
// Whatever does not have exactly the shape it should have is nothing at all.

public enum AloChannel: UInt8, CaseIterable, Sendable {
    case control = 1
    case audio = 2
    case enso = 3
}

enum AloOp: UInt8 {
    case pairStart = 0x01, pairKey, pairReveal, pairConfirm, pairFinish, pairDone, pairAbort
    case authHello = 0x10, authChallenge, authProof
    case authFail = 0x1F
    case statusRequest = 0x20, status, phoneState, lock, unlock, ghostMode, mark, strikeThat, askStop, haptic, recordState, recordStop, unpair, eventAck, result, enso
    // Version 2.
    case offTheRecord = 0x30
    case context = 0x33
}

/// What the watch says to a command.
public enum AloResult: UInt8, Sendable {
    case done = 0, unsupported, malformed, locked, staleLock, quietTime, failed, notWorn
}

public enum AloPairFailure: UInt8, Error, Sendable {
    case declined = 1, timeout, locked, alreadyPaired, mismatch, version, busy, failed
}

public enum AloAuthFailure: UInt8, Error, Sendable {
    /// The watch knows no key: ours is of no use any more.
    case notPaired = 1
    case wrongProof
    /// The phone may be about to come back, and its turn is first.
    case wait
    case version
}

/// What anybody may read of a watch, paired or not.
public struct AloWatchInfo: Equatable, Sendable {
    /// The oldest protocol it speaks, and the newest. Anybody could have changed the second on its way here: a
    /// session says once more, and cannot be made to lie (`AloWatchStatus.speaksNewer`).
    public let protocolVersion: UInt8
    public let newestVersion: UInt8
    /// Nil for a board this app does not know.
    public let board: AloWatchBoard?
    public let isPaired: Bool
    public let canPair: Bool
    /// It can listen by itself while Ambient Listening is on.
    public let canListen: Bool
    public let version: AloOSVersion
    public let tag: String

    static let size = 44

    init?(_ data: Data) {
        guard data.count >= Self.size else { return nil }
        var reader = AloByteReader(data)
        do {
            protocolVersion = try reader.byte()
            let model = try reader.byte(), board = AloWatchBoard(rawValue: try reader.byte())
            // The two have to agree on what watch this is.
            self.board = board.flatMap { $0.kind == .round2 && model == 1 || $0.kind == .time2 && model == 2 ? $0 : nil }
            let state = try reader.byte()
            isPaired = state & 1 != 0
            canPair = state & 2 != 0
            canListen = try reader.little(UInt32.self) & 1 << 9 != 0
            version = AloOSVersion(try reader.byte(), try reader.byte(), try reader.byte())
            // Zero from a watch from before there was a second one.
            newestVersion = max(protocolVersion, try reader.byte())
            tag = try reader.text(32)
        } catch { return nil }
    }
}

public struct AloWatchStatus: Equatable, Sendable {
    public let isLocked: Bool
    public let isGhost: Bool
    public let isRecording: Bool
    public let isCharging: Bool
    /// The watch speaks a newer version than the one this session was opened in: somebody in between had us believe
    /// that it does not.
    public let speaksNewer: Bool
    /// In percent.
    public let battery: Int
    /// Counts up each time the watch locks.
    public let lockNumber: UInt32
    public let clock: Date
    /// Nil from a session of version 1.
    public let body: AloBody?
    /// Its microphone is on by itself: a tenth of each second, or for as long as somebody speaks.
    public let isListening: Bool

    init(_ data: Data) throws {
        var reader = AloByteReader(data)
        let flags = try reader.little(UInt16.self)
        isLocked = flags & 1 != 0
        isGhost = flags & 2 != 0
        isRecording = flags & 4 != 0
        isCharging = flags & 8 != 0
        speaksNewer = flags & 32 != 0
        battery = min(100, Int(try reader.byte()))
        try reader.skip(1)
        lockNumber = try reader.little()
        try reader.skip(2)
        clock = try reader.wallClock()
        try reader.skip(8)
        guard reader.left >= 4 else {
            (body, isListening) = (nil, false)
            return
        }
        body = AloBody(rawValue: try reader.byte())
        isListening = try reader.byte() != 0
    }
}

/// What the wearer is doing, in one byte. The watch does not say that they are asleep: it only asks for a pause. One
/// that does not know, as after it started again, is as good as off the wrist.
public enum AloBody: UInt8, Sendable {
    case unknown = 0, still, onFeet, walking, inTransit, asleep, offWrist, onCharger
}

/// Something that happened around the wearer. Only sent while this device says that Ambient Listening is on, and
/// never kept by the watch for later.
public enum AloContext: Equatable, Sendable {
    public enum Call: UInt8, Sendable { case ringing = 1, answered, ended, missed, gone }

    case body(AloBody)
    /// Nothing plays when it is nil.
    case playing(title: String, artist: String, album: String)
    case silence
    /// Notifications were left alone during so many seconds of talk.
    case undivided(seconds: TimeInterval)
    /// The wearer is up, after the alarm rang so many times.
    case alarm(count: Int)
    case ran(seconds: TimeInterval)
    case call(Call, isOutgoing: Bool)

    /// The time, and a list of small things, each with its type and its length. What is not known is passed over.
    static func read(_ data: Data) -> (date: Date, all: [AloContext])? {
        var reader = AloByteReader(data)
        guard let date = try? reader.wallClock() else { return nil }
        var all: [AloContext] = [], title: String?, artist = "", album = "", isPlaying: Bool?
        while reader.left > 0 {
            guard let type = try? reader.byte(), let count = try? reader.byte(), let value = try? reader.bytes(Int(count)) else { return nil }
            var part = AloByteReader(value)
            func text() -> String { String(decoding: value, as: UTF8.self) }
            switch type {
            case 0x01: if let body = (try? part.byte()).flatMap(AloBody.init) { all.append(.body(body)) }
            case 0x10: title = text()
            case 0x11: artist = text()
            case 0x12: album = text()
            case 0x13: isPlaying = (try? part.byte()).map { $0 != 0 }
            case 0x20:
                if let count = try? part.byte(), count > 0, let seconds = try? part.little(UInt16.self) { all.append(.undivided(seconds: TimeInterval(seconds))) }
            case 0x21: if let count = try? part.byte(), count > 0 { all.append(.alarm(count: Int(count))) }
            case 0x22:
                // The end of a run. A walk is seen by itself, and nobody needs to know that one was paused.
                if (try? part.byte()) == 4, (try? part.byte()) == 2, let seconds = try? part.little(UInt32.self) {
                    all.append(.ran(seconds: TimeInterval(seconds)))
                }
            case 0x23:
                if let state = (try? part.byte()).flatMap(Call.init), let direction = try? part.byte() { all.append(.call(state, isOutgoing: direction == 1)) }
            default: break
            }
        }
        if isPlaying == false { all.append(.silence) } else if let title, !title.isEmpty { all.append(.playing(title: title, artist: artist, album: album)) }
        return (date, all)
    }
}

/// The wearer covered the watch with their palm, or the watch has a reason of its own, which it keeps to itself.
public struct AloPauseRequest: Equatable, Sendable {
    /// Zero when the watch's own reason is over.
    public let minutes: Int
    public let isByWatch: Bool

    init(_ data: Data) throws {
        var reader = AloByteReader(data)
        minutes = Int(try reader.little(UInt16.self))
        isByWatch = try reader.byte() == 7
    }
}

/// Something the wearer did. Kept by the watch until it is acknowledged, so it may come twice, and hours later.
public struct AloWatchEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case mark
        /// Everything taken in during the seconds before is to be forgotten.
        case strike(seconds: TimeInterval)
        case stopAnswer
    }

    public let kind: Kind
    public let number: UInt32
    public let date: Date
    /// By tapping the glass twice.
    public let isDoubleTap: Bool
    /// It happened while this device was away.
    public let isLate: Bool

    init(_ op: AloOp, _ data: Data) throws {
        var reader = AloByteReader(data)
        number = try reader.little()
        date = try reader.wallClock()
        try reader.skip(8)
        isDoubleTap = try reader.byte() == 2
        isLate = try reader.byte() & 1 != 0
        switch op {
        case .mark:
            try reader.skip(6)
            kind = .mark
        case .strikeThat: kind = .strike(seconds: TimeInterval(try reader.little(UInt16.self)))
        default: kind = .stopAnswer
        }
    }
}

public struct AloPhoneState: OptionSet, Equatable, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let ambient = AloPhoneState(rawValue: 1)
    public static let meeting = AloPhoneState(rawValue: 2)
    public static let answering = AloPhoneState(rawValue: 4)
    /// Ambient Listening is paused. Only this has the watch say so, after it asked. Version 2.
    public static let paused = AloPhoneState(rawValue: 8)
    /// The watch may turn its own microphone on, for speech, as long as Ambient Listening is on and not paused. A
    /// consent of its own, which the user gives and which the manager takes out again whenever something speaks
    /// against it. Version 2.
    public static let mayListen = AloPhoneState(rawValue: 16)

    /// What a session of this version may say. An older watch takes nothing with a bit it does not know.
    func known(in version: UInt8) -> AloPhoneState { version >= 2 ? self : intersection([.ambient, .meeting, .answering]) }
}

/// The ring of the `alo` watchface: how much there was in each half hour of the day, as "more" and "less". There is
/// no room in it for a word, a name or a number.
public struct AloEnsoDay: Equatable, Sendable {
    public static let beats = 48
    let day: UInt32
    let minutes: UInt16
    let levels: [UInt8]

    /// - Parameter spoken: when something was said that day.
    public init(_ spoken: [DateInterval], on date: Date, calendar: Calendar, minutes: UInt16 = 60) {
        let start = calendar.startOfDay(for: date), offset = calendar.timeZone.secondsFromGMT(for: start)
        day = UInt32(clamping: Int((start.timeIntervalSince1970 + Double(offset)) / 86_400))
        self.minutes = minutes
        var seconds = [Double](repeating: 0, count: Self.beats)
        for span in spoken {
            for beat in 0..<Self.beats {
                let from = start.addingTimeInterval(Double(beat) * 1_800)
                seconds[beat] += max(0, min(span.end, from.addingTimeInterval(1_800)).timeIntervalSince(max(span.start, from)))
            }
        }
        // In five steps, so that it says no more than it shows.
        levels = seconds.map { $0 <= 0 ? 0 : UInt8(min(5, ($0 / 360).rounded(.up))) * 3 }
    }

    var data: Data {
        // Format, thickness by level, the accent's color.
        var data = Data([1, 0, 0b11_11_01_00, 0])
        data.little(day)
        data.little(minutes)
        data.little(UInt16(0))
        return data + levels
    }
}

public enum AloCommand: Equatable, Sendable {
    case requestStatus
    case phoneState(AloPhoneState)
    case lock
    case unlock(UInt32)
    case ghostMode(Bool, lock: UInt32)
    /// On and off in turn, in milliseconds, beginning with on.
    case haptic([UInt16])
    case stopRecording
    case unpair
    case acknowledge(UInt32)
    case enso(AloEnsoDay)

    var op: AloOp {
        switch self {
        case .requestStatus: return .statusRequest
        case .phoneState: return .phoneState
        case .lock: return .lock
        case .unlock: return .unlock
        case .ghostMode: return .ghostMode
        case .haptic: return .haptic
        case .stopRecording: return .recordStop
        case .unpair: return .unpair
        case .acknowledge: return .eventAck
        case .enso: return .enso
        }
    }

    var channel: AloChannel { if case .enso = self { return .enso } else { return .control } }

    func plain(in version: UInt8) -> Data {
        if case .enso(let day) = self { return day.data }
        var data = Data([op.rawValue])
        switch self {
        case .phoneState(let state): data.little(state.known(in: version).rawValue)
        case .unlock(let number), .acknowledge(let number): data.little(number)
        case .ghostMode(let isOn, let number):
            data += [isOn ? 1 : 0]
            data.little(number)
        case .haptic(let steps):
            // Ten of up to a second each, and five seconds in all.
            var left = 5_000
            let kept = steps.prefix(10).map { min($0, 1_000) }.prefix { step in
                left -= Int(step)
                return step > 0 && left >= 0
            }
            data += [0, UInt8(kept.count)]
            kept.forEach { data.little($0) }
        case .requestStatus, .lock, .stopRecording, .unpair, .enso: break
        }
        return data
    }
}

public enum AloMessage: Equatable, Sendable {
    case status(AloWatchStatus)
    case locked(UInt32)
    case ghostMode(Bool, lock: UInt32)
    case event(AloWatchEvent)
    case recording(AloRecordState)
    case unpaired
    case result(UInt8, AloResult)
    case pause(AloPauseRequest)
    case context(Date, [AloContext])

    /// Nil for what this app does not know, which a newer watch may well say.
    init?(_ plain: Data) {
        guard let op = plain.first.flatMap(AloOp.init) else { return nil }
        let payload = Data(plain.dropFirst())
        var reader = AloByteReader(payload)
        do {
            switch op {
            case .status: self = .status(try AloWatchStatus(payload))
            case .lock: self = .locked(try reader.little())
            case .ghostMode: self = .ghostMode(try reader.byte() != 0, lock: try reader.little())
            case .mark, .strikeThat, .askStop: self = .event(try AloWatchEvent(op, payload))
            case .recordState: self = .recording(try AloRecordState(payload))
            case .unpair: self = .unpaired
            case .result:
                let answered = try reader.byte()
                guard let result = AloResult(rawValue: try reader.byte()) else { return nil }
                self = .result(answered, result)
            case .offTheRecord: self = .pause(try AloPauseRequest(payload))
            case .context:
                guard let (date, all) = AloContext.read(payload) else { return nil }
                self = .context(date, all)
            default: return nil
            }
        } catch { return nil }
    }
}

extension AloByteReader {
    /// Milliseconds since 1970.
    mutating func wallClock() throws -> Date { Date(timeIntervalSince1970: Double(try little(UInt64.self)) / 1_000) }
}
