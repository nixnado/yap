import Foundation

// One live reading of the room, for everybody who wants it.
//
// The last 2.4 seconds of the microphone are kept in memory, and read again about twice a second
// while somebody is talking. Each reading is one `YapLiveSpeechWindowEvent` on the bus. Name
// callouts are the first to listen; whatever else wants to know what is being said right now
// subscribes to the same events, and the audio is still only read once.
//
// The iPhone and the Mac have the same file, but for the prefix and `public`.

// MARK: - The Event

/// What was made out in one window of live audio. In memory only: nobody who gets one keeps its audio.
public struct YapLiveSpeechWindowEvent: Equatable, Sendable {
    public var text: String
    /// The audio that was read, mono.
    public var audioSamples: [Float]
    public var sampleRate: Double
    /// When the first of it was said.
    public var timestamp: Date
    /// How much of it was speech.
    public var speechDuration: TimeInterval
    /// Where it ends on the clock of whoever records, in seconds. Finished utterances and slices
    /// have a place on the same clock, which tells whether they are the same words.
    public var streamEnd: TimeInterval
    /// Somebody was already talking where it begins: its first word may be the rest of one.
    public var startsInSpeech: Bool
    /// Somebody is still talking where it ends: its last word may be the start of one.
    public var endsInSpeech: Bool

    public init(
        text: String, audioSamples: [Float], sampleRate: Double = 16_000, timestamp: Date,
        speechDuration: TimeInterval, streamEnd: TimeInterval, startsInSpeech: Bool = false, endsInSpeech: Bool = false
    ) {
        self.text = text
        self.audioSamples = audioSamples
        self.sampleRate = sampleRate
        self.timestamp = timestamp
        self.speechDuration = speechDuration
        self.streamEnd = streamEnd
        self.startsInSpeech = startsInSpeech
        self.endsInSpeech = endsInSpeech
    }

    public var duration: TimeInterval { Double(audioSamples.count) / sampleRate }
    public var endedAt: Date { timestamp.addingTimeInterval(duration) }
    public var streamSpan: ClosedRange<TimeInterval> { (streamEnd - duration)...streamEnd }
}

// MARK: - The Bus

/// Hands every event to everybody who subscribed, in the order they did, on the thread it is published on.
public final class YapLivePerceptionBus: @unchecked Sendable {
    public struct Subscription: Hashable, Sendable {
        fileprivate let id = UUID()
    }

    private let lock = NSLock()
    private var handlers: [(subscription: Subscription, handle: @Sendable (YapLiveSpeechWindowEvent) -> Void)] = []

    public init() {}

    /// With nobody listening nothing is kept and nothing is read.
    public var hasSubscribers: Bool { lock.withLock { !handlers.isEmpty } }

    public func subscribe(_ handle: @escaping @Sendable (YapLiveSpeechWindowEvent) -> Void) -> Subscription {
        let subscription = Subscription()
        lock.withLock { handlers.append((subscription, handle)) }
        return subscription
    }

    public func unsubscribe(_ subscription: Subscription) {
        lock.withLock { handlers.removeAll { $0.subscription == subscription } }
    }

    public func publish(_ event: YapLiveSpeechWindowEvent) {
        // Not under the lock: whoever hears it may subscribe or unsubscribe.
        for handler in lock.withLock({ handlers }) { handler.handle(event) }
    }
}

// MARK: - The Window

public struct YapLiveSpeechWindowConfig: Equatable, Sendable {
    public var sampleRate: Double = 16_000
    /// How much audio is kept, and read at a time.
    public var windowDuration: TimeInterval = 2.4
    /// How often it is read while somebody goes on talking.
    public var probeInterval: TimeInterval = 0.45
    /// Quiet this long after speech has it read at once: a short callout is over by then.
    public var pauseToProbe: TimeInterval = 0.2
    /// Less speech than this in the window is not read. "Raj!" is longer, a click is not.
    public var minimumSpeech: TimeInterval = 0.25

    public init() {}

    var windowSamples: Int { max(1, Int((sampleRate * windowDuration).rounded())) }
    func samples(in duration: TimeInterval) -> Int { max(1, Int((sampleRate * duration).rounded())) }
}

/// One window of audio that is to be read now.
public struct YapLiveSpeechProbe: Equatable, Sendable {
    public var samples: [Float]
    public var sampleRate: Double
    public var timestamp: Date
    public var speechDuration: TimeInterval
    public var streamEnd: TimeInterval
    public var startsInSpeech: Bool
    public var endsInSpeech: Bool
    fileprivate(set) var id = 0
    fileprivate(set) var generation = 0
}

/// The last moments of the microphone, and when they are worth reading. Never holds more than
/// `windowDuration`, and asks for nothing in silence.
public struct YapLiveSpeechWindow: Sendable {
    public let config: YapLiveSpeechWindowConfig

    private var ring: [Float]
    private var writePosition = 0
    private var filled = 0
    /// What the ring holds, oldest first: how many samples, and whether they are speech.
    private var runs: [(count: Int, isSpeech: Bool)] = []
    private var speechInWindow = 0
    private var speechSinceProbe = 0
    private var samplesSinceProbe = 0
    /// The last word of the last reading may have been half of one, so it is read once more.
    private var isUnsettled = false
    /// `probeInterval`, or longer where a reading takes long.
    fileprivate var interval: TimeInterval
    private var quiet = Int.max / 2
    /// What comes next does not follow on what is here.
    private var isInterrupted = false
    /// What is here began in the middle of something: it was emptied while audio went on coming in.
    private var beganCut = false
    private var endedAt = Date.distantPast
    private var streamEnd: TimeInterval = 0

    public init(config: YapLiveSpeechWindowConfig = YapLiveSpeechWindowConfig()) {
        self.config = config
        interval = config.probeInterval
        ring = [Float](repeating: 0, count: config.windowSamples)
    }

    public var bufferedSampleCount: Int { filled }

    /// - Parameters:
    ///   - isSpeech: what the recording's own voice detector says of these samples.
    ///   - endedAt: when the last of them was said.
    ///   - streamEnd: the same on the recording's own clock.
    public mutating func append(_ samples: [Float], isSpeech: Bool, endingAt endedAt: Date, streamEnd: TimeInterval) {
        guard !samples.isEmpty else { return }
        if isInterrupted { clear(isCut: false) }
        self.endedAt = endedAt
        self.streamEnd = streamEnd

        let kept = samples.suffix(ring.count)
        for sample in kept {
            ring[writePosition] = sample
            writePosition = writePosition + 1 == ring.count ? 0 : writePosition + 1
        }
        filled = min(ring.count, filled + kept.count)
        runs.append((kept.count, isSpeech))
        if isSpeech { speechInWindow += kept.count }
        trimRuns()

        if isSpeech {
            // A new stretch of speech: its first reading waits until there is something to read.
            if quiet >= config.samples(in: config.pauseToProbe) { samplesSinceProbe = 0 }
            speechSinceProbe += samples.count
            quiet = 0
        } else {
            quiet = min(Int.max / 2, quiet + samples.count)
        }
        samplesSinceProbe = min(Int.max / 2, samplesSinceProbe + samples.count)
    }

    /// The microphone skipped something, or went away. What is here can still be read once.
    public mutating func noteGap() {
        isInterrupted = true
    }

    /// - Parameter isCut: audio goes on coming in, and may be in the middle of a word.
    public mutating func clear(isCut: Bool) {
        // Not only forgotten: nothing of it stays behind in memory.
        ring.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
        writePosition = 0
        filled = 0
        runs.removeAll(keepingCapacity: true)
        speechInWindow = 0
        speechSinceProbe = 0
        samplesSinceProbe = 0
        isUnsettled = false
        quiet = Int.max / 2
        isInterrupted = false
        beganCut = isCut
    }

    /// Something new was said, and it is time to read it.
    public var isDue: Bool {
        guard speechInWindow >= config.samples(in: config.minimumSpeech) else { return false }
        return isTalking
            ? speechSinceProbe > 0 && samplesSinceProbe >= config.samples(in: interval)
            : speechSinceProbe > 0 || isUnsettled
    }

    fileprivate var isTalking: Bool {
        !isInterrupted && quiet < config.samples(in: config.pauseToProbe)
    }

    /// The window as it is now, when it is due. The same words are asked for again only once more is said.
    public mutating func takeProbe() -> YapLiveSpeechProbe? {
        guard isDue else { return nil }
        speechSinceProbe = 0
        samplesSinceProbe = 0
        isUnsettled = isTalking
        let start = filled == ring.count ? writePosition : 0
        let samples = Array(ring[start..<filled]) + Array(ring[0..<start])
        return YapLiveSpeechProbe(
            samples: samples,
            sampleRate: config.sampleRate,
            timestamp: endedAt.addingTimeInterval(-Double(filled) / config.sampleRate),
            speechDuration: Double(speechInWindow) / config.sampleRate,
            streamEnd: streamEnd,
            startsInSpeech: runs.first?.isSpeech == true && (beganCut || filled == ring.count),
            endsInSpeech: isTalking
        )
    }

    private mutating func trimRuns() {
        var extra = runs.reduce(0) { $0 + $1.count } - ring.count
        while extra > 0, let first = runs.first {
            let gone = min(extra, first.count)
            if first.isSpeech { speechInWindow -= gone }
            if gone == first.count { runs.removeFirst() } else { runs[0].count -= gone }
            extra -= gone
            // Whatever it began with has gone by.
            if beganCut, gone == first.count { beganCut = false }
        }
    }
}

// MARK: - The Scan

/// The window, what stops it, and the one reading that may be under way. Whoever has the microphone
/// feeds it, reads what `nextProbe` hands out, and gives the words to `finish`.
public struct YapLiveSpeechScan: Sendable {
    /// Why nothing is read. While any of them holds, nothing is taken in either.
    public enum Pause: String, CaseIterable, Sendable {
        /// The user is dictating, or Yap is speaking: speech recognition is theirs.
        case dictation
        /// Somebody nearby is in Ghost Mode, or may be.
        case ghost
        /// Somebody nearby has muted themselves here. One window does not tell voices apart.
        case mutedPeer
        /// Privacy Lock is on, or there is no telling.
        case privacyLock
        /// This device is playing something that the microphone can hear.
        case systemAudio
        /// Too hot, or too little battery left.
        case power
        /// Nothing is being recorded.
        case closed
        /// Nobody on the bus: nothing is kept for nobody.
        case unheard
    }

    public private(set) var pauses: Set<Pause> = []
    private var window: YapLiveSpeechWindow
    /// Goes up whenever the window is emptied: what was read before that is of no use after it.
    private var generation = 0
    private var probeCount = 0
    private var reading: Int?
    /// Said and over while something else was still being read. Without it a short callout would be out
    /// of the window by the time a slow reading is done.
    private var waiting: YapLiveSpeechProbe?

    public init(config: YapLiveSpeechWindowConfig = YapLiveSpeechWindowConfig()) {
        window = YapLiveSpeechWindow(config: config)
    }

    public var isPaused: Bool { !pauses.isEmpty }
    public var isReading: Bool { reading != nil }
    public var bufferedSampleCount: Int { window.bufferedSampleCount + (waiting?.samples.count ?? 0) }

    /// Pausing empties the window there and then, and what is being read right now comes to nothing.
    public mutating func setPauses(_ pauses: Set<Pause>) {
        let wasPaused = isPaused
        self.pauses = pauses
        if isPaused, !wasPaused { clear() }
    }

    public mutating func setPaused(_ isPaused: Bool, for reason: Pause) {
        setPauses(isPaused ? pauses.union([reason]) : pauses.subtracting([reason]))
    }

    public mutating func append(_ samples: [Float], isSpeech: Bool, endingAt endedAt: Date, streamEnd: TimeInterval) {
        guard !isPaused else { return }
        window.append(samples, isSpeech: isSpeech, endingAt: endedAt, streamEnd: streamEnd)
        keepWhatIsOver()
    }

    public mutating func noteGap() {
        window.noteGap()
        keepWhatIsOver()
    }

    private mutating func keepWhatIsOver() {
        if reading != nil, !window.isTalking, let probe = window.takeProbe() { waiting = probe }
    }

    public mutating func clear() {
        window.clear(isCut: true)
        waiting = nil
        generation += 1
    }

    /// What is to be read now. One at a time: until `finish` has been told of it there is no other.
    public mutating func nextProbe() -> YapLiveSpeechProbe? {
        guard !isPaused, reading == nil, var probe = waiting ?? window.takeProbe() else { return nil }
        waiting = nil
        probeCount += 1
        probe.id = probeCount
        probe.generation = generation
        reading = probe.id
        return probe
    }

    /// Whether what `probe` says may still be used.
    public func isCurrent(_ probe: YapLiveSpeechProbe) -> Bool {
        !isPaused && probe.generation == generation
    }

    /// Has to be told of every probe, also when nothing came of it (`text` nil).
    ///
    /// - Parameter seconds: how long the reading took. Where that is long (an iPhone in the background
    ///   reads on its CPU) the next one waits, so that reading never takes more than a third of the time.
    /// - Returns: the event for the bus; nil when there were no words, or the window was emptied meanwhile.
    public mutating func finish(
        _ probe: YapLiveSpeechProbe, text: String?, took seconds: TimeInterval = 0
    ) -> YapLiveSpeechWindowEvent? {
        if reading == probe.id { reading = nil }
        // Never so long that a word could pass between two windows.
        window.interval = min(window.config.windowDuration * 0.75, max(window.config.probeInterval, seconds * 3))
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, isCurrent(probe) else { return nil }
        return YapLiveSpeechWindowEvent(
            text: text, audioSamples: probe.samples, sampleRate: probe.sampleRate, timestamp: probe.timestamp,
            speechDuration: probe.speechDuration, streamEnd: probe.streamEnd,
            startsInSpeech: probe.startsInSpeech, endsInSpeech: probe.endsInSpeech)
    }

    /// A new recording: whatever the last one was still waiting for is not coming.
    public mutating func restart() {
        clear()
        reading = nil
    }
}
