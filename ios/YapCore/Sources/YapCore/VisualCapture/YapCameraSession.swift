import Foundation

// "Behind the Shot". What was taken from opening the camera to closing it belongs together, and a small
// video of the camera being used says how each photo came to be: the picture, the controls over it, where
// the finger went, and what was said meanwhile.
//
//   Asked      A switch in Settings, on to begin with (`YapSettings.cameraSessionReelEnabled`)
//   Shown      A light in the camera for as long as it rolls. A tap on it stops it
//   Kept       Only with a photo or a clip. Closed without one, everything of it is deleted
//   Bounded    A minute and a half before the first shot, and three minutes in all
//   Sound      Only what Yap was hearing already. It never switches the microphone on, and somebody in
//              Ghost Mode nearby, at any time in it, takes the sound of all of it
//   Locked     With the first of its photos that is locked or covered, and while that cannot be told
//
// It is made by Yap out of its own camera and its own controls, and not by recording the screen: a
// notification, a call or another app is never in it.

// MARK: - Records

public struct YapSessionReel: Codable, Equatable, Sendable {
    /// `<uuid>.reel.mov` inside `camera-sessions/`. Never a path.
    public var filename: String
    public var durationSeconds: Double
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var hasAudio: Bool
    public var byteCount: Int

    public init(
        filename: String = YapSessionReel.filename(for: UUID()), durationSeconds: Double, pixelWidth: Int, pixelHeight: Int,
        hasAudio: Bool, byteCount: Int
    ) {
        self.filename = filename
        self.durationSeconds = durationSeconds.isFinite ? max(0, durationSeconds) : 0
        self.pixelWidth = max(0, pixelWidth)
        self.pixelHeight = max(0, pixelHeight)
        self.hasAudio = hasAudio
        self.byteCount = max(0, byteCount)
    }

    private static let suffix = ".reel.mov"

    public static func filename(for id: UUID) -> String { id.uuidString.lowercased() + suffix }

    /// A UUID and `.reel.mov`, nothing else: no slash, no dot-dot.
    public static func isValidFilename(_ filename: String) -> Bool {
        guard filename.hasSuffix(suffix), filename.utf8.count == 36 + suffix.utf8.count else { return false }
        return UUID(uuidString: String(filename.dropLast(suffix.count))) != nil
    }
}

/// Something that was said, or a place, under the picture while it plays.
public struct YapSessionReelCaption: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable { case ambient, talkToIt, place }

    public var id: UUID
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var text: String
    public var source: Source
    /// When it began being said, in seconds since the camera was opened. Not its place in the reel, of which
    /// parts may have been left out.
    public var sessionTime: TimeInterval
    /// The line of Ambient or a meeting it is from. Deleted there, it is gone here.
    public var turnID: UUID?

    public init(
        id: UUID = UUID(), startTime: TimeInterval, endTime: TimeInterval, text: String, source: Source,
        sessionTime: TimeInterval? = nil, turnID: UUID? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.text = text
        self.source = source
        self.sessionTime = sessionTime ?? startTime
        self.turnID = turnID
    }
}

/// Something the user did in the camera, and when.
public struct YapCameraSessionActionEvent: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case film, ratio, border, kit, natural, zoom, focus, manualFocus, exposure, longExposure, assist, flip, look, page
        case photo, clip

        /// A chapter of its own along the line.
        public var isShutter: Bool { self == .photo || self == .clip }
        /// It moves under a finger, and is one event however far it goes.
        var isContinuous: Bool { self == .zoom || self == .manualFocus || self == .exposure }
    }

    public var id: UUID
    public var seconds: TimeInterval
    public var kind: Kind
    /// What it was changed to: `Portra 400`, `65:24`, `+0.7 EV`.
    public var label: String?
    /// What was taken, for the shutter.
    public var momentID: UUID?

    public init(id: UUID = UUID(), seconds: TimeInterval, kind: Kind, label: String? = nil, momentID: UUID? = nil) {
        self.id = id
        self.seconds = seconds
        self.kind = kind
        self.label = label
        self.momentID = momentID
    }

    public var title: String {
        let name = switch kind {
        case .film: "Film"
        case .ratio: "Shape"
        case .border: "Border"
        case .kit: "Kit"
        case .natural: "Natural"
        case .zoom: "Zoom"
        case .focus: "Focus"
        case .manualFocus: "Manual focus"
        case .exposure: "Exposure"
        case .longExposure: "Long exposure"
        case .assist: "Assist"
        case .flip: "Flip"
        case .look: "Look"
        case .page: "Page"
        case .photo: "Photo"
        case .clip: "Clip"
        }
        return label.map { "\(name) · \($0)" } ?? name
    }
}

/// What a reel has in the vault.
public struct YapSessionProtection: Codable, Equatable, Sendable {
    public var reel: String?
    /// The captions and events, encrypted.
    public var words: String?
    /// It is locked for what was in it, and not for one of its photos: a private paper was in the picture.
    public var isForItself: Bool

    public init(reel: String? = nil, words: String? = nil, isForItself: Bool = false) {
        self.reel = reel
        self.words = words
        self.isForItself = isForItself
    }

    private enum CodingKeys: String, CodingKey { case reel, words, isForItself }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func name(_ key: CodingKeys) -> String? { c.yapString(key).flatMap { YapVisualProtection.isValidFilename($0) ? $0 : nil } }
        reel = name(.reel)
        words = name(.words)
        isForItself = (try? c.decodeIfPresent(Bool.self, forKey: .isForItself)) ?? true
    }

    var filenames: [String] { [reel, words].compactMap { $0 } }
}

/// One opening of the camera. Which photos are of it, they say themselves (`YapVisualMoment.cameraSessionID`).
public struct YapCameraSessionGroup: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var startedAt: Date
    public var endedAt: Date
    public var reel: YapSessionReel?
    public var captions: [YapSessionReelCaption]
    public var events: [YapCameraSessionActionEvent]
    public var protection: YapSessionProtection?

    public init(
        id: UUID = UUID(), startedAt: Date, endedAt: Date, reel: YapSessionReel? = nil, captions: [YapSessionReelCaption] = [],
        events: [YapCameraSessionActionEvent] = [], protection: YapSessionProtection? = nil
    ) {
        self.id = id
        // Whole seconds, which is what is written: the record read back is the one that was written.
        self.startedAt = Date(timeIntervalSince1970: startedAt.timeIntervalSince1970.rounded(.down))
        self.endedAt = Date(timeIntervalSince1970: max(startedAt, endedAt).timeIntervalSince1970.rounded(.up))
        self.reel = reel
        self.captions = captions
        self.events = events
        self.protection = protection
    }

    private enum CodingKeys: String, CodingKey { case id, startedAt, endedAt, reel, captions, events, protection }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = (try? c.decodeIfPresent(Date.self, forKey: .endedAt)) ?? startedAt
        let found = try? c.decodeIfPresent(YapSessionReel.self, forKey: .reel)
        reel = found.flatMap { YapSessionReel.isValidFilename($0.filename) ? $0 : nil }
        captions = (try? c.decodeIfPresent([YapSessionReelCaption].self, forKey: .captions)) ?? []
        events = (try? c.decodeIfPresent([YapCameraSessionActionEvent].self, forKey: .events)) ?? []
        if c.contains(.protection) {
            // A lock that cannot be read is a lock.
            protection = (try? c.decodeIfPresent(YapSessionProtection.self, forKey: .protection)) ?? YapSessionProtection(isForItself: true)
        }
    }

    /// The lock is in the record. Whether it may be shown is `YapSharedStore.cameraSession(_:)`'s to say.
    public var isSealed: Bool { protection != nil }

    var filenames: [String] { (protection.map(\.filenames) ?? []) + (isSealed ? [] : [reel?.filename].compactMap { $0 }) }

    /// Where each photo and clip was taken, along the reel.
    public var shutterMarks: [YapCameraSessionActionEvent] { events.filter { $0.kind.isShutter }.sorted { $0.seconds < $1.seconds } }

    /// The caption under the picture `seconds` in. Of two at once, the one that was said to the camera.
    public func caption(at seconds: Double) -> YapSessionReelCaption? {
        captions.filter { seconds >= $0.startTime && seconds < $0.endTime }
            .max { ($0.source == .talkToIt ? 1 : 0, $0.startTime) < ($1.source == .talkToIt ? 1 : 0, $1.startTime) }
    }

    /// The last thing that was done, for a moment after it was.
    public func event(at seconds: Double) -> YapCameraSessionActionEvent? {
        events.last { $0.seconds <= seconds && seconds - $0.seconds < 1.6 }
    }
}

// MARK: - Whether It Rolls

public enum YapSessionReelPolicy {
    /// Before the first shot no more than this is kept, and in all no more than that.
    public static let leadIn: TimeInterval = 90
    public static let longest: TimeInterval = 180
    /// It is written in pieces, and what is not kept is whole pieces.
    public static let pieceLength: TimeInterval = 6
    /// A private paper, or a code, was in the picture before it was known to be one. What was filmed this long before
    /// is taken out again.
    public static let sightingReach: TimeInterval = 6
    public static let framesPerSecond = 15
    /// The short side, in pixels.
    public static let shortEdge = 360
    public static let longestEdge = 800
    public static let bitRate = 900_000
    /// What all of them take. Past it the oldest go, and their photos stay.
    public static let byteLimit = 400 * 1_024 * 1_024

    public static let settingTitle = "Behind-the-Shot Reel"
    public static let settingFooter = "Records a low-res clip while the camera is open and groups photos from the same session with captions. Discarded if you don’t take a photo."
    public static let indicator = "Reel"

    /// - Parameter isPrivacyLocked: what the saved settings say now. Unreadable ones say yes.
    public static func rolls(isEnabled: Bool, isPrivacyLocked: Bool, wasStoppedByUser: Bool = false) -> Bool {
        isEnabled && !isPrivacyLocked && !wasStoppedByUser
    }

    /// Whether what Yap hears goes into it. The microphone is never switched on for it.
    public static func hearsSound(isListening: Bool, isPrivacyLocked: Bool, wasGhostNearby: Bool) -> Bool {
        isListening && !isPrivacyLocked && !wasGhostNearby
    }

    public enum Ending: Equatable, Sendable { case keep, discard }

    /// - Parameter kept: the photos and clips of it that are still there as the camera closes.
    /// - Parameter isPrivacyLocked: also when it was on at any time since the camera was opened.
    public static func ending(kept: Int, isEnabled: Bool, isPrivacyLocked: Bool) -> Ending {
        kept > 0 && isEnabled && !isPrivacyLocked ? .keep : .discard
    }

    /// The size of the picture for a screen, in whole even pixels, which is what a video has.
    public static func size(screenWidth: Double, screenHeight: Double) -> (width: Int, height: Int) {
        guard screenWidth > 0, screenHeight > 0, screenWidth.isFinite, screenHeight.isFinite else { return (shortEdge, shortEdge * 16 / 9) }
        func even(_ value: Double) -> Int { max(2, Int((value / 2).rounded()) * 2) }
        let long = min(Double(longestEdge), Double(shortEdge) * max(screenWidth, screenHeight) / min(screenWidth, screenHeight))
        return screenWidth <= screenHeight ? (shortEdge, even(long)) : (even(long), shortEdge)
    }
}

// MARK: - The Pieces

/// Which pieces of what was filmed are kept, and where a time in the session is in what is left of it.
public struct YapSessionReelCut: Equatable, Sendable {
    public struct Piece: Equatable, Sendable {
        public let index: Int
        /// Seconds since the camera was opened.
        public let start: TimeInterval
        public let duration: TimeInterval

        public init(index: Int, start: TimeInterval, duration: TimeInterval) {
            self.index = index
            self.start = start
            self.duration = duration
        }

        public var end: TimeInterval { start + duration }
    }

    /// In order.
    public let pieces: [Piece]

    /// Those that are kept of `pieces`, by now.
    ///
    /// - Parameter shots: when something was taken, and is still there.
    public init(_ pieces: [Piece], shots: [TimeInterval], now: TimeInterval) {
        let pieces = pieces.sorted { $0.start < $1.start }
        guard let first = shots.min() else {
            self.pieces = pieces.filter { $0.end > now - YapSessionReelPolicy.leadIn }
            return
        }
        /// How far a piece is from the nearest shot, and nothing for one that has it.
        func distance(_ piece: Piece) -> TimeInterval {
            shots.map { $0 < piece.start ? piece.start - $0 : max(0, $0 - piece.end) }.min() ?? .infinity
        }
        var left = YapSessionReelPolicy.longest
        var kept = Set<Int>()
        let wanted = pieces.filter { $0.end > first - YapSessionReelPolicy.leadIn }.map { ($0, distance($0)) }
        for (piece, _) in wanted.sorted(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.start < $1.0.start }) {
            // The nearest that no longer fits ends it: a gap is not filled with something from further away.
            guard piece.duration <= left + 0.01 else { break }
            left -= piece.duration
            kept.insert(piece.index)
        }
        self.pieces = pieces.filter { kept.contains($0.index) }
    }

    public var duration: TimeInterval { pieces.reduce(0) { $0 + $1.duration } }

    /// Where `time` is in the reel. `nil` when it was not kept.
    ///
    /// A piece ends with its last frame, and the next one begins with the next. In between the camera had its hands
    /// full, most of all with a photo: what was done then is where the picture goes on.
    public func place(of time: TimeInterval) -> TimeInterval? {
        var before = 0.0
        var last: Piece?
        for piece in pieces {
            if let last, piece.index == last.index + 1, time >= last.end, time < piece.start { return before }
            last = piece
            // The end of one is the beginning of the next.
            if time >= piece.start, time < piece.end || (piece == pieces.last && time <= piece.end) { return before + time - piece.start }
            before += piece.duration
        }
        return nil
    }

    /// The same for a photo or a clip, which is in the reel also when the camera was closed before another frame came,
    /// or when it was taken before the first.
    public func place(ofShot time: TimeInterval) -> TimeInterval? {
        if let place = place(of: time) { return place }
        guard let first = pieces.first, let last = pieces.last else { return nil }
        if time < first.start, first.start - time <= Self.shotReach { return 0 }
        return time > last.end && time - last.end <= Self.shotReach ? duration : nil
    }

    private static let shotReach: TimeInterval = 3

    /// What is left of a stretch: the longest part of it that is in one go.
    public func place(from start: TimeInterval, to end: TimeInterval) -> ClosedRange<TimeInterval>? {
        var before = 0.0
        var runs: [(lower: TimeInterval, upper: TimeInterval)] = []
        for piece in pieces {
            let from = max(start, piece.start), to = min(end, piece.end)
            if to > from {
                let (lower, upper) = (before + from - piece.start, before + to - piece.start)
                if let last = runs.last, abs(last.upper - lower) < 0.001 { runs[runs.count - 1].upper = upper } else { runs.append((lower, upper)) }
            }
            before += piece.duration
        }
        return runs.max { $0.upper - $0.lower < $1.upper - $1.lower }.map { $0.lower...$0.upper }
    }
}

// MARK: - What Was Done and Said

/// What the user does in the camera, as it is done. A finger that goes on moving is one event.
public struct YapCameraActionLog: Equatable, Sendable {
    static let gap: TimeInterval = 0.9
    static let limit = 400

    public private(set) var events: [YapCameraSessionActionEvent] = []

    public init() {}

    public mutating func note(_ kind: YapCameraSessionActionEvent.Kind, _ label: String? = nil, momentID: UUID? = nil, at seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0 else { return }
        if kind.isContinuous, let last = events.last, last.kind == kind, seconds - lastMoved < Self.gap {
            events[events.count - 1].label = label
            lastMoved = seconds
            return
        }
        lastMoved = seconds
        events.append(YapCameraSessionActionEvent(seconds: seconds, kind: kind, label: label, momentID: momentID))
        // The shutter's stay, however much was turned in between.
        if events.count > Self.limit, let place = events.firstIndex(where: { !$0.kind.isShutter }) { events.remove(at: place) }
    }

    /// It was undone, or deleted, while the camera was still open.
    public mutating func forget(_ momentID: UUID) { events.removeAll { $0.momentID == momentID } }

    public var shots: [TimeInterval] { events.filter { $0.kind.isShutter }.map(\.seconds) }

    /// With the times they have in the reel. One in a part that was not kept is not there.
    public func placed(in cut: YapSessionReelCut) -> [YapCameraSessionActionEvent] {
        events.compactMap { event in
            (event.kind.isShutter ? cut.place(ofShot: event.seconds) : cut.place(of: event.seconds)).map {
                var placed = event
                placed.seconds = $0
                return placed
            }
        }
    }

    private var lastMoved: TimeInterval = 0
}

public enum YapSessionReelCaptions {
    /// What was said while the camera was open, phrase by phrase, and what was said to it.
    ///
    /// - Parameters:
    ///   - notes: what became a caption by being said to a photo, with when it was, in the session's time.
    ///   - isQuarantined: whether what began at a time was said near somebody in Ghost Mode.
    public static func make(
        turns: [YapTranscriptTurn], startedAt: Date, cut: YapSessionReelCut, notes: [(seconds: TimeInterval, text: String)] = [],
        place: String? = nil, isPrivacyLocked: Bool, isQuarantined: (Date) -> Bool
    ) -> [YapSessionReelCaption] {
        guard !isPrivacyLocked, let last = cut.pieces.last else { return [] }
        var captions: [YapSessionReelCaption] = []
        func add(_ text: String, from start: TimeInterval, to end: TimeInterval, _ source: YapSessionReelCaption.Source, turn: UUID? = nil) {
            guard let range = cut.place(from: start, to: end), range.upperBound - range.lowerBound > 0.2 else { return }
            captions.append(YapSessionReelCaption(
                startTime: range.lowerBound, endTime: range.upperBound, text: text, source: source, sessionTime: start, turnID: turn
            ))
        }
        var heard: [(TimeInterval, YapTranscriptTurn)] = []
        for turn in turns where turn.duplicateOfTurnID == nil && !isQuarantined(turn.timestamp) {
            let offset = turn.timestamp.timeIntervalSince(startedAt)
            if offset > -30, offset < last.end { heard.append((offset, turn)) }
        }
        heard.sort { $0.0 < $1.0 }
        for (place, (offset, turn)) in heard.enumerated() {
            // Until the next one begins, whoever says it.
            let next = place + 1 < heard.count ? heard[place + 1].0 : .infinity
            var at = offset
            for phrase in YapMomentTranscript.phrases(of: turn.text) {
                let end = min(next, at + seconds(for: phrase))
                // A phrase that began while somebody was near goes too, in a turn that began before.
                if end > at, !isQuarantined(startedAt.addingTimeInterval(at)) { add(phrase, from: at, to: end, .ambient, turn: turn.id) }
                at += seconds(for: phrase)
            }
        }
        for note in notes where !isQuarantined(startedAt.addingTimeInterval(note.seconds)) {
            add(note.text, from: note.seconds, to: note.seconds + max(2.5, seconds(for: note.text)), .talkToIt)
        }
        if let place, !place.isEmpty { add(place, from: 0, to: last.end, .place) }
        // The place is under the first few seconds, and not under all of it.
        for index in captions.indices where captions[index].source == .place {
            captions[index].endTime = min(captions[index].endTime, captions[index].startTime + 3)
        }
        return captions.sorted { $0.startTime < $1.startTime }
    }

    private static func seconds(for phrase: String) -> TimeInterval {
        max(0.8, Double(phrase.split(whereSeparator: \.isWhitespace).count) / YapPlaybackTimeline.wordsPerSecond)
    }
}

/// Which photos of a page belong to one opening of the camera.
public enum YapCameraSessionGrouping {
    /// The openings of the camera that `moments` are from, each once, in the order they come in.
    public static func order(of moments: [YapVisualMoment]) -> [UUID] {
        var seen = Set<UUID>()
        return moments.compactMap(\.cameraSessionID).filter { seen.insert($0).inserted }
    }

    /// The moments of each session in the order they were taken, for the sessions with more than one of them
    /// or with a reel.
    public static func groups(_ moments: [YapVisualMoment]) -> [UUID: [YapVisualMoment]] {
        Dictionary(grouping: moments.filter { $0.cameraSessionID != nil }, by: { $0.cameraSessionID! })
            .mapValues { $0.sorted { $0.capturedAt < $1.capturedAt } }
    }

    /// What was said in the sessions, by the row in the timeline of the first photo of each: a sentence is found
    /// once, and leads to the photos it was said around. Of a session with a locked photo there is nothing.
    public static func tags(_ moments: [YapVisualMoment], words: [UUID: [String]]) -> [String: [String]] {
        guard !words.isEmpty else { return [:] }
        return groups(moments).reduce(into: [:]) { tags, session in
            guard let said = words[session.key], !said.isEmpty, !session.value.contains(where: { $0.isLocked || $0.isRedacted }),
                  let first = session.value.first else { return }
            tags[YapAmbientTimelineItem.visual(first).id] = said
        }
    }
}
