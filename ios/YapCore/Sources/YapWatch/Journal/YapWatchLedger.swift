import Foundation
import YapCore

/// Takes down what a watch says, while it may. Whoever tells it asks first whether that is so
/// (`YapWatchLedger.Admission`): what came in while it was not is dropped, and never asked for again.
public struct YapWatchLedger: Codable, Equatable, Sendable {
    /// Whether anything of a watch may be taken down right now. Each of the three is asked anew for every message.
    public struct Admission: Equatable, Sendable {
        /// Privacy Lock is on, or nobody can tell.
        public var isLocked: Bool
        /// Ghost Mode, here, on the watch or of somebody nearby.
        public var isGhost: Bool
        public var isAmbientOn: Bool

        public init(isLocked: Bool, isGhost: Bool, isAmbientOn: Bool) {
            self.isLocked = isLocked
            self.isGhost = isGhost
            self.isAmbientOn = isAmbientOn
        }

        public var isGranted: Bool { !isLocked && !isGhost && isAmbientOn }
    }

    public static let keptFor: TimeInterval = 31 * 24 * 60 * 60
    private static let limit = 4_000
    /// A song that was skipped sooner was not listened to.
    public static let songWorthAStamp: TimeInterval = 30

    public private(set) var day = YapWatchDay()

    private struct Song: Codable, Equatable, Sendable {
        var card: YapSongStampCard
        var isStamped: Bool
    }

    /// What goes on right now. Not saved: after Yap was closed nobody knows whether it still did.
    private var body: YapWatchBody?
    private var callBegan: Call?
    private var song: Song?

    private struct Call: Equatable, Sendable {
        let date: Date
        let direction: YapWatchCall.Direction
    }

    private enum CodingKeys: String, CodingKey { case day }

    public init() {}

    public var currentBody: YapWatchBody? { body }

    // MARK: Taking it down

    /// Said when it changes, and now and then in between.
    public mutating func note(body next: YapWatchBody, at date: Date) {
        if let last = day.spans.indices.last, body != nil {
            // It went on until now. A clock that was set back changes nothing that was.
            day.spans[last].end = max(day.spans[last].end, date)
            if body == next { return }
        }
        // None begins before the last one ended, whatever the clock says.
        let start = max(date, day.spans.last?.end ?? date)
        body = next
        day.spans.append(YapWatchSpan(body: next, start: start, end: start))
        trim(at: date)
    }

    /// The watch is out of reach, or nothing may be taken down any more. What went on is over as far as is known.
    public mutating func pause(at date: Date) {
        if let last = day.spans.indices.last, body != nil { day.spans[last].end = max(day.spans[last].end, date) }
        body = nil
        callBegan = nil
        song = nil
    }

    /// It rings, or was answered. The first of the two counts: iOS takes the microphone when it rings.
    public mutating func callBegan(_ direction: YapWatchCall.Direction, at date: Date) {
        if callBegan == nil { callBegan = Call(date: date, direction: direction) }
    }

    /// Nobody answered it.
    public mutating func callMissed() { callBegan = nil }

    public mutating func callEnded(at date: Date) {
        guard let began = callBegan else { return }
        callBegan = nil
        guard date > began.date else { return }
        day.calls.append(YapWatchCall(direction: began.direction, start: began.date, end: date))
        trim(at: date)
    }

    /// A run that is over, and how long it was without its pauses.
    public mutating func ran(seconds: TimeInterval, until date: Date) {
        guard seconds > 0, seconds < 24 * 60 * 60 else { return }
        day.runs.append(DateInterval(start: date.addingTimeInterval(-seconds), end: date))
        trim(at: date)
    }

    /// The wearer is up.
    public mutating func woke(at date: Date, snoozes: Int) {
        day.wakes.append(YapWatchWake(date: date, snoozes: snoozes))
        trim(at: date)
    }

    /// The watch is still there and has said nothing new, so what went on goes on.
    public mutating func touch(at date: Date) {
        guard body != nil, let last = day.spans.indices.last, date.timeIntervalSince(day.spans[last].end) > 300 else { return }
        day.spans[last].end = date
    }

    /// `seconds` of talk are over in which notifications came and were left alone.
    public mutating func undivided(seconds: TimeInterval, until date: Date) {
        guard seconds > 0, seconds < 24 * 60 * 60 else { return }
        day.undivided.append(DateInterval(start: date.addingTimeInterval(-seconds), end: date))
        trim(at: date)
    }

    public mutating func turnedTo(at date: Date) {
        // Many times an hour, and one says as much as ten.
        if let last = day.turnedTo.last, abs(date.timeIntervalSince(last)) < 60 { return }
        day.turnedTo.append(date)
        trim(at: date)
    }

    /// What the watch says is playing on this iPhone. Nobody was asked what song it is, on this iPhone or elsewhere.
    ///
    /// - Returns: when to call `settle`, so that a song that is only played on is stamped too.
    @discardableResult
    public mutating func playing(title: String, artist: String, album: String?, at date: Date) -> Date? {
        guard let card = YapSongStampCard(title: title, artist: artist, album: album, stampedAt: date) else {
            stopped(at: date)
            return nil
        }
        if song?.card.songKey == card.songKey { return nil }
        stopped(at: date)
        song = Song(card: card, isStamped: false)
        return date.addingTimeInterval(Self.songWorthAStamp)
    }

    public mutating func stopped(at date: Date) {
        settle(at: date)
        song = nil
    }

    /// Stamps the song that plays, once it has played for long enough and was not stamped a moment ago.
    public mutating func settle(at date: Date) {
        guard let playing = song, !playing.isStamped, date.timeIntervalSince(playing.card.stampedAt) >= Self.songWorthAStamp else { return }
        song?.isStamped = true
        let isRepeat = day.songs.contains {
            $0.songKey == playing.card.songKey && abs(playing.card.stampedAt.timeIntervalSince($0.stampedAt)) < YapMusicStampCoordinator.duplicateWindow
        }
        guard !isRepeat else { return }
        day.songs.append(playing.card)
        trim(at: date)
    }

    // MARK: Letting go of it

    /// Forgets everything from `cutoff` on: the wearer struck it, or somebody nearby was in Ghost Mode.
    public mutating func forget(since cutoff: Date) {
        day.spans = day.spans.compactMap { span in
            guard span.start < cutoff else { return nil }
            return YapWatchSpan(body: span.body, start: span.start, end: min(span.end, cutoff))
        }
        day.calls.removeAll { $0.end > cutoff }
        day.runs.removeAll { $0.end > cutoff }
        day.wakes.removeAll { $0.date >= cutoff }
        day.undivided.removeAll { $0.end > cutoff }
        day.turnedTo.removeAll { $0 >= cutoff }
        day.songs.removeAll { $0.stampedAt >= cutoff }
        (body, callBegan, song) = (nil, nil, nil)
    }

    private mutating func trim(at now: Date) {
        let old = now.addingTimeInterval(-Self.keptFor)
        func kept<T>(_ all: [T], _ date: (T) -> Date) -> [T] { Array(all.filter { date($0) > old }.suffix(Self.limit)) }
        day.spans = kept(day.spans, \.end)
        day.calls = kept(day.calls, \.end)
        day.runs = kept(day.runs, \.end)
        day.wakes = kept(day.wakes, \.date)
        day.undivided = kept(day.undivided, \.end)
        day.turnedTo = kept(day.turnedTo) { $0 }
        day.songs = kept(day.songs, \.stampedAt)
    }
}

/// The ledger on disk: in the app's own container, where neither the keyboard nor a widget can look, and in no backup.
public struct YapWatchLedgerFile: Sendable {
    private let url: URL

    public init(folder: URL) { url = folder.appendingPathComponent("watch-days.json") }

    public func load() -> YapWatchLedger {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(YapWatchLedger.self, from: $0) } ?? YapWatchLedger()
    }

    @discardableResult
    public func save(_ ledger: YapWatchLedger) -> Bool {
        guard !ledger.day.isEmpty else { return remove() }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var options: Data.WritingOptions = [.atomic]
            #if os(iOS)
            // Written with the iPhone in a pocket, and read by nobody before it was unlocked once.
            options.insert(.completeFileProtectionUntilFirstUserAuthentication)
            #endif
            try JSONEncoder().encode(ledger).write(to: url, options: options)
            var file = url, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? file.setResourceValues(values)
            return true
        } catch { return false }
    }

    @discardableResult
    public func remove() -> Bool {
        do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {} catch { return false }
        return true
    }
}
