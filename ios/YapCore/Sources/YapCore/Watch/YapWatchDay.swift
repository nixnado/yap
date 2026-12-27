import Foundation

// What a paired watch adds to a day of the Ambient timeline: why a quiet hour was quiet, what was playing, that a
// call was a call. Times and one word each. There is no step count here, no heart rate, nothing about how somebody
// slept, and nobody's name: what is not here cannot be shown, sent or lost.
//
// None of it is ever a row of its own. It is worked into the one line there may be between two things that were kept
// (`YapAmbientInterlude`), which says two things at most.

/// What the wearer was doing, as the watch sums it up in one byte.
public enum YapWatchBody: String, Codable, CaseIterable, Sendable {
    case still
    case onFeet
    case walking
    case inTransit
    case asleep
    case offWrist
    case onCharger

    /// The watch is on somebody who is awake.
    public var isWorn: Bool {
        switch self {
        case .still, .onFeet, .walking, .inTransit: return true
        case .asleep, .offWrist, .onCharger: return false
        }
    }
}

public struct YapWatchSpan: Codable, Equatable, Sendable {
    public var body: YapWatchBody
    public var start: Date
    public var end: Date

    public init(body: YapWatchBody, start: Date, end: Date) {
        self.body = body
        self.start = start
        self.end = max(start, end)
    }
}

/// A phone call. Who it was with is not known here.
public struct YapWatchCall: Codable, Equatable, Sendable {
    public enum Direction: String, Codable, Sendable {
        case incoming
        case outgoing
        /// The watch knows of the call and not who made it.
        case unknown
    }

    public var direction: Direction
    public var start: Date
    public var end: Date

    public init(direction: Direction, start: Date, end: Date) {
        self.direction = direction
        self.start = start
        self.end = max(start, end)
    }
}

/// An alarm that was got up to.
public struct YapWatchWake: Codable, Equatable, Sendable {
    public var date: Date
    public var snoozes: Int

    public init(date: Date, snoozes: Int) {
        self.date = date
        self.snoozes = max(0, snoozes)
    }
}

/// All a watch said of one day, or of several.
public struct YapWatchDay: Codable, Equatable, Sendable {
    /// Oldest first, and none over another.
    public var spans: [YapWatchSpan] = []
    public var calls: [YapWatchCall] = []
    public var runs: [DateInterval] = []
    public var wakes: [YapWatchWake] = []
    /// While there was talk, notifications came and were left alone. How many, from whom and from which app is not
    /// here: nobody told Yap the last two.
    public var undivided: [DateInterval] = []
    /// When this iPhone was unlocked or Yap was opened.
    public var turnedTo: [Date] = []
    public var songs: [YapSongStampCard] = []

    public init() {}

    public var isEmpty: Bool {
        spans.isEmpty && calls.isEmpty && runs.isEmpty && wakes.isEmpty && undivided.isEmpty && turnedTo.isEmpty && songs.isEmpty
    }

    private static func overlap(_ start: Date, _ end: Date, _ stretch: DateInterval) -> TimeInterval {
        max(0, min(end, stretch.end).timeIntervalSince(max(start, stretch.start)))
    }

    func seconds(of body: YapWatchBody, in stretch: DateInterval) -> TimeInterval {
        spans.reduce(0) { $0 + ($1.body == body ? Self.overlap($1.start, $1.end, stretch) : 0) }
    }

    /// The call that was going on in `stretch`, the longest if there were several.
    func call(in stretch: DateInterval) -> YapWatchCall? {
        calls.filter { Self.overlap($0.start, $0.end, stretch) > 0 }
            .max { $0.end.timeIntervalSince($0.start) < $1.end.timeIntervalSince($1.start) }
    }

    // MARK: What it makes of a day

    /// Shorter than this a walk is only the way to the kitchen.
    static let walkWorthALine: TimeInterval = 20 * 60
    /// So is a watch that was off for a shower.
    static let absenceWorthALine: TimeInterval = 30 * 60
    static let halt: TimeInterval = 10
    static let undividedWorthALine: TimeInterval = 10 * 60

    /// What there is to say about a quiet stretch instead of only how long it was. Nil when the watch does not know
    /// better.
    func reason(forQuiet quiet: DateInterval) -> YapAmbientInterlude.Part? {
        for (body, reason) in [(YapWatchBody.asleep, YapRecordingPauseReason.asleep), (.onCharger, .watchOnCharger), (.offWrist, .watchOffWrist)] {
            let seconds = seconds(of: body, in: quiet)
            if seconds >= Self.absenceWorthALine, seconds >= quiet.duration / 2 { return .notRecorded(reason, seconds: seconds) }
        }
        let walking = seconds(of: .walking, in: quiet)
        if walking >= Self.walkWorthALine, walking >= quiet.duration / 2 { return .walk(seconds: walking) }
        if quiet.duration >= YapAmbientJournal.quietWorthALine, seconds(of: .still, in: quiet) >= quiet.duration * 0.8 {
            return .still(seconds: quiet.duration)
        }
        return nil
    }

    /// Somebody who was walking stopped, and within a moment there was talk: they met somebody. Not when the
    /// telephone rang.
    func isStopToTalk(_ episode: YapAmbientEpisode) -> Bool {
        guard let walk = spans.last(where: { $0.body == .walking && $0.start < episode.start }),
              walk.end.timeIntervalSince(walk.start) >= 60, (-2...Self.halt).contains(episode.start.timeIntervalSince(walk.end)) else { return false }
        // They stood there, or the watch had nothing more to say. Whoever sat down in a train did not stop to talk.
        if let next = spans.first(where: { $0.start >= walk.end }), next.body != .still, next.body != .onFeet { return false }
        return call(in: DateInterval(start: walk.end, end: max(walk.end, episode.end))) == nil
    }

    /// Something wanted attention during all of this, and got none: neither the watch nor this iPhone was turned to.
    func isUndivided(_ episode: YapAmbientEpisode) -> Bool {
        let time = DateInterval(start: episode.start, end: max(episode.start, episode.end))
        return episode.durationSeconds >= Self.undividedWorthALine && undivided.contains { Self.overlap($0.start, $0.end, time) > 0 }
            && !turnedTo.contains(where: time.contains) && call(in: time) == nil
    }

    /// What to say of the moment on the card above the line.
    func remark(on episode: YapAmbientEpisode) -> YapAmbientInterlude.Part? {
        let named = episode.speakers.filter { !YapEditorialFormat.isGenericSpeaker($0) && !YapSpeakerPalette.isYou($0) }
        let name = named.count == 1 ? named[0] : nil
        if isStopToTalk(episode) { return .stoppedToTalk(with: name, seconds: episode.durationSeconds) }
        if isUndivided(episode) { return .undivided(with: name, seconds: episode.durationSeconds) }
        return nil
    }

    /// What happened in `stretch`, in the order it did.
    func events(in stretch: DateInterval) -> [YapAmbientInterlude.Part] {
        var found: [(Date, YapAmbientInterlude.Part)] = []
        found += wakes.filter { stretch.contains($0.date) }.map { ($0.date, .woke(at: $0.date, snoozes: $0.snoozes)) }
        found += runs.filter { stretch.contains($0.start) && $0.duration >= 5 * 60 }.map { ($0.start, .ran(seconds: $0.duration)) }
        found += calls.filter { stretch.contains($0.start) && $0.end.timeIntervalSince($0.start) >= 60 }
            .map { ($0.start, .call($0.direction, seconds: $0.end.timeIntervalSince($0.start))) }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// The song heard last in `stretch`.
    func song(in stretch: DateInterval) -> YapAmbientInterlude.Part? {
        songs.last { stretch.contains($0.stampedAt) }.map { .song($0.title) }
    }
}

// MARK: - By day

public extension YapAmbientTimeline {
    /// What the watch said, by day.
    ///
    /// None at all under Privacy Lock, as with gaps: this is the only way it gets to the Ambient tab.
    static func watchByDay(_ watch: YapWatchDay, isPrivacyLocked: Bool, calendar: Calendar = .current) -> [String: YapWatchDay] {
        guard !isPrivacyLocked else { return [:] }
        var days: [String: YapWatchDay] = [:]
        func add(_ date: Date, _ change: (inout YapWatchDay) -> Void) {
            change(&days[YapVibesDates.dayKey(for: date, calendar: calendar), default: YapWatchDay()])
        }
        for span in watch.spans {
            add(span.start) { $0.spans.append(span) }
            // A night is part of the morning too.
            if !calendar.isDate(span.start, inSameDayAs: span.end) { add(span.end) { $0.spans.append(span) } }
        }
        watch.calls.forEach { call in add(call.start) { $0.calls.append(call) } }
        watch.runs.forEach { run in add(run.start) { $0.runs.append(run) } }
        watch.wakes.forEach { wake in add(wake.date) { $0.wakes.append(wake) } }
        watch.undivided.forEach { span in add(span.start) { $0.undivided.append(span) } }
        watch.turnedTo.forEach { date in add(date) { $0.turnedTo.append(date) } }
        watch.songs.forEach { song in add(song.stampedAt) { $0.songs.append(song) } }
        return days
    }
}
