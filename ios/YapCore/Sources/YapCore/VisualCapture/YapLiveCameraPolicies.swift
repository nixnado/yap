import Foundation

// What the camera offers around a photo, and when. Each is a rule and nothing else: no picture is looked at
// here, no language model is asked, and nobody is recognized. Whoever asks has read the saved Privacy Lock,
// and says what it said; every rule offers nothing under it.

/// What has to be so before anything that was said may go near a photo.
public struct YapCameraWordsGate: Equatable, Sendable {
    public var isPrivacyLocked: Bool
    public var isPhotoLocked: Bool
    /// Whether what began being said at a time was said while somebody in Ghost Mode was near. Asked and
    /// never kept: that there was such a time is not to be found anywhere afterwards.
    public var isGhostNearby: Bool

    public init(isPrivacyLocked: Bool, isPhotoLocked: Bool, isGhostNearby: Bool) {
        self.isPrivacyLocked = isPrivacyLocked
        self.isPhotoLocked = isPhotoLocked
        self.isGhostNearby = isGhostNearby
    }

    public var isOpen: Bool { !isPrivacyLocked && !isPhotoLocked && !isGhostNearby }
}

// MARK: - The Back of the Photo

/// The sentence that was said as the photo was taken, for the line that says where it was saved.
public enum YapPhotoBackPolicy {
    /// How long before the shutter a sentence may have begun, and how long after.
    public static let before: TimeInterval = 8
    public static let after: TimeInterval = 12
    public static let limit = 140

    /// - Parameter isQuarantined: whether what began at a time was said near somebody in Ghost Mode.
    public static func sentence(
        for shutter: Date, turns: [YapTranscriptTurn], gate: YapCameraWordsGate, isQuarantined: (Date) -> Bool
    ) -> String? {
        guard gate.isOpen else { return nil }
        let near = turns.filter { turn in
            let offset = turn.timestamp.timeIntervalSince(shutter)
            return turn.duplicateOfTurnID == nil && offset >= -before && offset <= after && !isQuarantined(turn.timestamp)
        }
        // What was said right after the photo is more often about it than what was said right before.
        let closest = near.min { one, other in
            distance(one.timestamp.timeIntervalSince(shutter)) < distance(other.timestamp.timeIntervalSince(shutter))
        }
        return closest.flatMap { firstSentence(of: $0.text) }
    }

    private static func distance(_ offset: TimeInterval) -> TimeInterval { offset >= 0 ? offset : -offset * 1.5 }

    static func firstSentence(of text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace)
        var kept: [Substring] = []
        var length = 0
        for word in words {
            guard length + word.count + 1 <= limit else { return kept.isEmpty ? nil : kept.joined(separator: " ") + "…" }
            kept.append(word)
            length += word.count + 1
            if kept.count >= 3, let last = word.last, ".!?…।".contains(last) { break }
        }
        return kept.isEmpty ? nil : kept.joined(separator: " ")
    }
}

// MARK: - Talk to It

/// Whether what was said after the shutter was said to the photo. It is offered as the caption, and is
/// only one once the user takes it.
public enum YapTalkToItPolicy {
    public static let window: TimeInterval = 10

    private enum Lead {
        /// Belongs to the caption: "This is Amma's kitchen".
        case kept(String)
        /// Is only said to the camera: "Note that the switch is behind the door".
        case dropped(String)
    }

    /// The longer ones first, where one begins like another.
    private static let leads: [Lead] = [
        .dropped("make a note that"), .dropped("note that"), .dropped("remember that"), .dropped("caption this"), .dropped("caption"),
        .dropped("yeh dekho"), .dropped("ye dekho"), .dropped("yeh dekh"), .dropped("ye dekh"), .dropped("look at this"), .dropped("dekho"),
        .kept("this is"), .kept("these are"), .kept("this was"), .kept("here is"), .kept("here's"), .kept("yeh hai"), .kept("ye hai")
    ]
    private static let fillers: Set<String> = ["ok", "okay", "so", "um", "uh", "and", "acha", "accha", "arre", "hey"]

    /// - Parameter offset: seconds from the shutter to when it began being said.
    public static func caption(from spoken: String, offset: TimeInterval, gate: YapCameraWordsGate) -> String? {
        guard gate.isOpen, offset >= 0, offset <= window else { return nil }
        var words = spoken.split(whereSeparator: \.isWhitespace).map(String.init)
        while let first = words.first, fillers.contains(bare(first)) { words.removeFirst() }
        for lead in leads {
            let (phrase, isKept): (String, Bool) = switch lead {
            case .kept(let phrase): (phrase, true)
            case .dropped(let phrase): (phrase, false)
            }
            let said = phrase.split(separator: " ").map(String.init)
            guard words.count > said.count, zip(words, said).allSatisfy({ bare($0) == $1 }) else { continue }
            let rest = isKept ? words : Array(words.dropFirst(said.count))
            return tidy(rest)
        }
        return nil
    }

    private static func bare(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: ",.!?…:;\"“”"))
    }

    private static func tidy(_ words: [String]) -> String? {
        let text = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,:;"))
        guard text.contains(where: \.isLetter) else { return nil }
        return YapPhotoBackPolicy.firstSentence(of: text.prefix(1).uppercased() + text.dropFirst())
    }
}

// MARK: - The One After

/// Which of the frames from right after the shutter is better than the photo, if any. There are never any
/// from before it: nobody has pressed anything then.
public enum YapOneAfterPolicy {
    /// How long frames are kept after the shutter, and how many of them.
    public static let window: TimeInterval = 1.5
    public static let maximumFrames = 6
    /// How much better the faces have to have come out.
    static let margin = 0.12

    public struct Frame: Equatable, Sendable {
        /// Seconds after the shutter.
        public var offset: TimeInterval
        /// How each face came out, 0 to 1, in no order. Not whose they are.
        public var faceQualities: [Double]
        /// Somebody laughed as it was taken.
        public var hasLaughter: Bool

        public init(offset: TimeInterval, faceQualities: [Double], hasLaughter: Bool = false) {
            self.offset = offset
            self.faceQualities = faceQualities
            self.hasLaughter = hasLaughter
        }
    }

    /// Whether a frame may be kept at all.
    public static func accepts(offset: TimeInterval, kept: Int) -> Bool { offset > 0 && offset <= window && kept < maximumFrames }

    /// The place of the frame to offer in `frames`. `nil` when the photo is as good, and then all are let go of.
    public static func choice(photo: [Double], frames: [Frame], isPrivacyLocked: Bool) -> Int? {
        guard !isPrivacyLocked, !photo.isEmpty else { return nil }
        let scored = frames.enumerated().compactMap { place, frame -> (Int, Double)? in
            // With a face fewer somebody has turned away.
            guard accepts(offset: frame.offset, kept: 0), frame.faceQualities.count >= photo.count else { return nil }
            return (place, score(frame.faceQualities) + (frame.hasLaughter ? margin : 0))
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= score(photo) + margin else { return nil }
        return best.0
    }

    /// A group is as good as its worst face, for the most part.
    private static func score(_ faces: [Double]) -> Double {
        guard let worst = faces.min() else { return 0 }
        return worst * 0.7 + faces.reduce(0, +) / Double(faces.count) * 0.3
    }
}

// MARK: - The Door

/// What is asked as a photo is on its way out, and never before. Faces are counted. Whose they are is not
/// known here and is not looked for.
public enum YapPhotoDoorPolicy {
    public struct Offer: Equatable, Sendable {
        public var faces: Int
        /// They are covered unless the user says otherwise.
        public var coversByDefault: Bool

        public init(faces: Int, coversByDefault: Bool) {
            self.faces = faces
            self.coversByDefault = coversByDefault
        }

        public var title: String { faces == 1 ? "Cover 1 Face" : "Cover \(faces) Faces" }
    }

    /// - Parameter peopleNearby: how many of the user's contacts are near, the user counted. With as many
    ///   faces as that, everybody in the photo may well be among them, and nothing is asked.
    /// - Parameter isGhostNearby: somebody asks not to be recorded. Nothing says so, and nothing says who.
    public static func offer(faces: Int, peopleNearby: Int, isGhostNearby: Bool, isAlreadyCovered: Bool) -> Offer? {
        guard faces > 0, !isAlreadyCovered else { return nil }
        guard isGhostNearby || faces > max(0, peopleNearby) else { return nil }
        return Offer(faces: faces, coversByDefault: isGhostNearby)
    }

    /// The faces to cover: all of them but the ones that were tapped.
    public static func covered(_ faces: [YapRedactionRect], sparing spared: Set<Int>) -> [YapRedactionRect] {
        faces.enumerated().filter { !spared.contains($0.offset) }.map(\.element)
    }
}

// MARK: - Same Window, Later

/// Where a photo was taken from, as numbers that say nothing to anybody else: a token for the place, which
/// is made with a key of this iPhone's, and what the picture looks like. Neither is a coordinate.
public struct YapPhotoPlace: Codable, Equatable, Sendable {
    public var token: String
    public var fingerprint: Data

    public init(token: String, fingerprint: Data) {
        self.token = token
        self.fingerprint = fingerprint
    }
}

public enum YapSameWindowPolicy {
    /// The same afternoon is not "later".
    public static let minimumAge: TimeInterval = 20 * 60 * 60
    /// Two pictures from the same spot are closer than this (`YapPhotoPlace.fingerprint`). Measured for Spaces:
    /// the same room is 0.05 to 0.14 apart, and different ones are 0.27 and more.
    public static let maximumDistance = 0.16

    public struct Match: Equatable, Sendable {
        public let momentID: UUID
        public let takenAt: Date
    }

    /// The photo that was taken from here before: the one that looks most like it. None that is locked, or
    /// was covered since: the ghost of it over the picture would show what is under the covers.
    ///
    /// - Parameter tokens: the places this may be. The edge of one is the middle of the next.
    public static func match(
        tokens: Set<String>, now: Date, moments: [YapVisualMoment], isPrivacyLocked: Bool, distance: (YapPhotoPlace) -> Double?
    ) -> Match? {
        guard !isPrivacyLocked, !tokens.isEmpty else { return nil }
        return moments.compactMap { moment -> (Match, Double)? in
            guard !moment.isLocked, !moment.isRedacted, !moment.isVideo, let place = moment.place, tokens.contains(place.token),
                  now.timeIntervalSince(moment.capturedAt) >= minimumAge, let apart = distance(place),
                  apart.isFinite, apart <= maximumDistance else { return nil }
            return (Match(momentID: moment.id, takenAt: moment.capturedAt), apart)
        }
        .min { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.takenAt > $1.0.takenAt }?.0
    }

    /// The day and nothing else: not the place's name, nor what is in the photo.
    public static func line(for match: Match, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.wide)
        if !calendar.isDate(match.takenAt, equalTo: now, toGranularity: .year) { style = style.year() }
        return "You stood here on \(match.takenAt.formatted(style))"
    }
}

// MARK: - Pick It Up

/// Something is held close to the lens and is held still. Told from where the lens is, so that it works on an
/// iPhone without LiDAR.
public struct YapPickItUpDetector: Equatable, Sendable {
    /// The lens is this near to its closest, from 0, the closest, to 1.
    public static let closest = 0.32
    /// It lets go a little further out, so that it does not come and go at the edge.
    static let release = 0.42
    static let steadiness = 0.035
    static let holdTime: TimeInterval = 0.6

    public private(set) var isHolding = false
    private var steadySince: TimeInterval?
    private var last: Double?

    public init() {}

    /// - Parameter lens: where the lens is. `nil` when another lens has the picture, or it is the user's.
    /// Returns whether it changed.
    public mutating func see(lens: Double?, at time: TimeInterval) -> Bool {
        let before = isHolding
        defer { last = lens }
        guard let lens, lens.isFinite, lens <= (isHolding ? Self.release : Self.closest) else {
            steadySince = nil
            isHolding = false
            return before
        }
        guard let last, abs(lens - last) <= Self.steadiness else {
            // It moves, and is still close: what is held stays held.
            if !isHolding { steadySince = time }
            return false
        }
        if steadySince == nil { steadySince = time }
        if let steadySince, time - steadySince >= Self.holdTime { isHolding = true }
        return isHolding != before
    }

    public mutating func reset() { self = YapPickItUpDetector() }
}

// MARK: - Keep This Room

/// The iPhone is turned slowly round a room Yap does not know. What follows is an offer. ARKit is not started
/// for it, and not before the user has taken it.
public struct YapRoomSweepDetector: Equatable, Sendable {
    /// Radians a second, round the upright.
    static let slowest = 0.12, fastest = 0.95
    static let wanted = Double.pi * 0.75
    /// A pause this long is the end of a sweep.
    static let pause: TimeInterval = 1.2

    private var swept = 0.0
    private var lastTime: TimeInterval?
    private var idle: TimeInterval = 0
    /// Once each time the camera is opened: it was seen, or was taken.
    public private(set) var hasOffered = false

    public init() {}

    /// - Parameter turn: how fast it turns round the upright, with its sign.
    /// Returns whether to offer it now.
    public mutating func see(turn: Double, at time: TimeInterval, hasLiDAR: Bool, isKnownRoom: Bool, isPrivacyLocked: Bool) -> Bool {
        defer { lastTime = time }
        guard hasLiDAR, !isKnownRoom, !isPrivacyLocked, !hasOffered, turn.isFinite else {
            swept = 0
            return false
        }
        guard let lastTime, time > lastTime, time - lastTime < 0.5 else { return false }
        let step = time - lastTime
        guard abs(turn) >= Self.slowest else {
            idle += step
            if idle >= Self.pause { swept = 0 }
            return false
        }
        idle = 0
        // Whipped round, or back the other way, it is somebody looking for something.
        guard abs(turn) <= Self.fastest, swept == 0 || swept.sign == turn.sign else {
            swept = 0
            return false
        }
        swept += turn * step
        guard abs(swept) >= Self.wanted else { return false }
        hasOffered = true
        return true
    }

    public static let title = "Keep this room?"
}

// MARK: - Dark and Still

/// A long exposure is worth offering: the sensor is turned far up, and the iPhone lies or stands somewhere. It can
/// be chosen at any time; this only says when to mention it.
public struct YapDarkAndStillDetector: Equatable, Sendable {
    /// How far up the sensor is, of as far as it goes.
    static let dark = 0.3
    /// Radians a second. No hand is as still.
    static let still = 0.02
    static let holdTime: TimeInterval = 1.5

    public private(set) var isDarkAndStill = false
    private var since: TimeInterval?

    public init() {}

    /// Returns whether it changed.
    public mutating func see(isoFraction: Double, turn: Double, at time: TimeInterval) -> Bool {
        let before = isDarkAndStill
        if isoFraction.isFinite, turn.isFinite, isoFraction >= Self.dark, abs(turn) <= Self.still {
            if since == nil { since = time }
            if let since, time - since >= Self.holdTime { isDarkAndStill = true }
        } else {
            since = nil
            isDarkAndStill = false
        }
        return before != isDarkAndStill
    }
}

// MARK: - The Other Side of the Table

/// Two people at the same table took a photo within seconds of each other, and each may like the other's.
/// Nothing is sent for that. Whoever took a photo says whether it goes, for that photo alone.
public struct YapTableSwap: Equatable, Sendable {
    public static let window: TimeInterval = 8

    public struct Shot: Equatable, Sendable {
        public let id: UUID
        public let table: UUID
        /// Which seat took it.
        public let seat: Data
        public let takenAt: Date

        public init(id: UUID, table: UUID, seat: Data, takenAt: Date) {
            self.id = id
            self.table = table
            self.seat = seat
            self.takenAt = takenAt
        }
    }

    public let mine: Shot
    public let theirs: Shot
    /// Mine may go to them. Only the user says so.
    public private(set) var isMineApproved = false
    /// They said so of theirs.
    public private(set) var isTheirsApproved = false

    /// `nil` when they do not go together.
    public init?(mine: Shot, theirs: Shot) {
        guard mine.table == theirs.table, mine.seat != theirs.seat, mine.id != theirs.id,
              abs(mine.takenAt.timeIntervalSince(theirs.takenAt)) <= Self.window else { return nil }
        self.mine = mine
        self.theirs = theirs
    }

    public mutating func approveMine() { isMineApproved = true }
    public mutating func theyApproved() { isTheirsApproved = true }

    /// Whether the user's photo may go now. As it is now: it may have been locked since it was offered.
    public func sendsMine(moment: YapVisualMoment?, isPrivacyLocked: Bool, isGhostNearby: Bool) -> Bool {
        guard isMineApproved, isTheirsApproved, !isPrivacyLocked, let moment, moment.id == mine.id, !moment.isLocked else { return false }
        return !isGhostNearby || moment.isRedacted
    }

    /// The shot across the table that goes with `mine`: the one taken closest to it.
    public static func offer(for mine: Shot, among shots: [Shot], isPrivacyLocked: Bool, isPhotoLocked: Bool) -> YapTableSwap? {
        guard !isPrivacyLocked, !isPhotoLocked else { return nil }
        return shots.compactMap { YapTableSwap(mine: mine, theirs: $0) }.min {
            abs($0.theirs.takenAt.timeIntervalSince(mine.takenAt)) < abs($1.theirs.takenAt.timeIntervalSince(mine.takenAt))
        }
    }
}
