import Foundation

// Reading a dictation while its speaker pauses.
//
// Most dictations end with a short quiet before the key comes up. The recording is whole by
// then, so it can be read during that quiet, and the words are there when the user lets go.
//
// The text of such a read is only good while nothing has been said since. Everything here
// errs on that side: any sound after the read began throws it away, and the whole recording
// is read when the dictation is stopped, as it always was.

/// The numbers behind reading in a pause.
public enum YapPauseReadPolicy {
    /// This much quiet starts a read. A dictation that is let go after as much quiet closes at
    /// once (`YapReleaseTailPolicy`), so what is read is what would be read then.
    public static let quiet: TimeInterval = YapReleaseTailPolicy.quiet
    /// Nothing is read before this much has been said.
    public static let minimumSpeech: TimeInterval = 0.35
    /// Longer recordings are read when they are stopped. Up to here Parakeet takes the audio
    /// in one window, so a read costs the same each time.
    public static let maximumAudio: TimeInterval = 15
    /// A noise in a pause (a breath, a tap) makes a read worthless, and the quiet after it is
    /// read again. This many times, until somebody speaks.
    public static let maximumReadsPerPause = 3

    /// After a read has begun, sound is anything this many times louder than the pause was…
    static let soundMargin = 2.0
    /// …and louder than this (about -56 dBFS). Far below what counts as speech elsewhere, so a
    /// word that is barely breathed is heard too.
    static let minimumSoundLevel = 0.0015
}

/// What reading in a pause knows, and every rule about it. No audio, no tasks and no clock of
/// its own: the same calls always end the same way.
public struct YapPauseReadState: Sendable {
    /// One read of the first `sampleCount` samples of a capture.
    public struct Ticket: Equatable, Sendable {
        public let id: Int
        public let captureGenerationID: Int
        public let sampleCount: Int
    }

    public struct CachedResult: Equatable, Sendable {
        public let sampleCount: Int
        public let text: String
        public let completedAt: Date
    }

    public enum MissReason: String, Equatable, Sendable {
        /// Nothing was read: there was no pause, or the read was not allowed.
        case noRead = "no_read"
        case speechResumed = "speech_resumed"
        case privacyLocked = "privacy_locked"
        /// It is about another recording, or there is audio nobody listened to.
        case otherCapture = "other_capture"
        /// The read was not made, failed, or heard nothing where there was speech.
        case failed
        case timedOut = "timed_out"
        case cancelled
    }

    public enum StopDecision: Equatable, Sendable {
        case use(CachedResult)
        case join(Ticket)
        case readAll(MissReason)
    }

    public private(set) var captureGenerationID: Int?
    /// How much of the recording the latest read covers.
    public private(set) var audioSampleCountAtStart: Int?
    /// Something was heard after that.
    public private(set) var speechActiveAfterWatermark = false
    public private(set) var inFlight: Ticket?
    public private(set) var cachedResult: CachedResult?

    private static let sampleRate = YapAudioPreRollRingBuffer.sampleRate
    /// 20 ms.
    private static let frameLength = 320
    private static let quietFrames = Int((YapPauseReadPolicy.quiet * sampleRate / Double(frameLength)).rounded(.up))
    /// Less than this of a frame says nothing about how loud it is.
    private static let shortestJudgedFrame = 64

    private var gate = YapAdaptiveNoiseGate()
    private var energy = 0.0
    private var framed = 0
    private var position = 0
    private var speechFrames = 0
    /// The levels of the latest quiet frames, newest last. Emptied by every sound.
    private var quietLevels: [Double] = []
    /// How loud the pause was when it was last read. `nil` while somebody speaks.
    private var pauseLevel: Double?
    /// This quiet has been offered for reading.
    private var isOffered = false
    private var readsInPause = 0
    private var lastTicket = 0

    public init() {}

    /// A new recording. Everything about the one before is gone.
    public mutating func begin(captureGenerationID: Int) {
        end()
        self.captureGenerationID = captureGenerationID
    }

    /// Takes in what was added to the recording. Returns how much of it to read when a pause
    /// has just begun: once for each pause, however long it lasts.
    public mutating func ingest(_ samples: [Float], captureGenerationID: Int) -> Int? {
        guard self.captureGenerationID == captureGenerationID else { return nil }
        for sample in samples {
            energy += Double(sample) * Double(sample)
            framed += 1
            position += 1
            if framed == Self.frameLength {
                judgeFrame(rms: (energy / Double(framed)).squareRoot())
                energy = 0
                framed = 0
            }
        }
        // Looked at after the whole buffer: a word that began at its end is not read past.
        let spoken = Double(speechFrames * Self.frameLength) / Self.sampleRate
        guard !isOffered, quietLevels.count >= Self.quietFrames, spoken > YapPauseReadPolicy.minimumSpeech,
              Double(position) / Self.sampleRate <= YapPauseReadPolicy.maximumAudio,
              readsInPause < YapPauseReadPolicy.maximumReadsPerPause else { return nil }
        isOffered = true
        readsInPause += 1
        // Near its quietest: the end of the word before may still be ringing in the rest.
        pauseLevel = quietLevels.sorted()[1]
        audioSampleCountAtStart = position
        speechActiveAfterWatermark = false
        return position
    }

    /// The voice activity model heard a voice in audio that begins at `startSample`.
    public mutating func noteVoice(startSample: Int, captureGenerationID: Int) {
        guard self.captureGenerationID == captureGenerationID,
              let audioSampleCountAtStart, startSample >= audioSampleCountAtStart else { return }
        heardSound()
    }

    /// The pause offered at `sampleCount` is being read. `nil` when it is over already, or is
    /// being read.
    public mutating func start(sampleCount: Int, captureGenerationID: Int) -> Ticket? {
        guard self.captureGenerationID == captureGenerationID, audioSampleCountAtStart == sampleCount,
              !speechActiveAfterWatermark, inFlight == nil, cachedResult == nil else { return nil }
        lastTicket += 1
        let ticket = Ticket(id: lastTicket, captureGenerationID: captureGenerationID, sampleCount: sampleCount)
        inFlight = ticket
        return ticket
    }

    /// A read is done. Returns whether its text was kept: not when something was said meanwhile,
    /// and not when it has no words, which a recording with speech in it should have.
    @discardableResult
    public mutating func complete(_ ticket: Ticket, text: String?, at date: Date) -> Bool {
        guard inFlight == ticket else { return false }
        inFlight = nil
        guard !speechActiveAfterWatermark, let text, text.contains(where: { !$0.isWhitespace }) else { return false }
        cachedResult = CachedResult(sampleCount: ticket.sampleCount, text: text, completedAt: date)
        return true
    }

    /// The dictation is stopped with `sampleCount` samples in it.
    public mutating func stop(sampleCount: Int, captureGenerationID: Int) -> StopDecision {
        guard self.captureGenerationID == captureGenerationID, sampleCount == position else {
            return .readAll(.otherCapture)
        }
        // The last few milliseconds may not have filled a frame.
        if framed >= Self.shortestJudgedFrame {
            judgeFrame(rms: (energy / Double(framed)).squareRoot())
            energy = 0
            framed = 0
        }
        guard audioSampleCountAtStart != nil else { return .readAll(.noRead) }
        guard !speechActiveAfterWatermark else { return .readAll(.speechResumed) }
        if let cachedResult { return .use(cachedResult) }
        if let inFlight { return .join(inFlight) }
        return .readAll(.failed)
    }

    /// Forgets what was read. The recording goes on, and so does listening for its next pause.
    public mutating func purge() {
        inFlight = nil
        cachedResult = nil
        audioSampleCountAtStart = nil
        speechActiveAfterWatermark = false
    }

    /// The recording is over or thrown away.
    public mutating func end() {
        let ticket = lastTicket
        self = YapPauseReadState()
        lastTicket = ticket
    }

    // MARK: Listening

    private mutating func judgeFrame(rms: Double) {
        // A bad sample says nothing about quiet.
        let rms = rms.isFinite ? rms : 1
        let isLoud = rms > gate.threshold
        if gate.ingest(rms: rms, duration: Double(Self.frameLength) / Self.sampleRate) {
            speechFrames += 1
            pauseLevel = nil
            readsInPause = 0
        }
        let isAudible = pauseLevel.map {
            rms > max(YapPauseReadPolicy.minimumSoundLevel, $0 * YapPauseReadPolicy.soundMargin)
        } ?? false
        if isLoud || isAudible {
            heardSound()
        } else {
            quietLevels.append(rms)
            if quietLevels.count > Self.quietFrames { quietLevels.removeFirst() }
        }
    }

    private mutating func heardSound() {
        quietLevels.removeAll(keepingCapacity: true)
        isOffered = false
        guard audioSampleCountAtStart != nil else { return }
        speechActiveAfterWatermark = true
        inFlight = nil
        cachedResult = nil
    }
}

/// Reads a dictation in its pauses, one read at a time, and hands the words over when it stops.
///
/// The rules are `YapPauseReadState`'s. This holds the read itself and asks after Privacy Lock:
/// before a read begins, before its text is kept and before it is given out. With the lock on,
/// or its settings unreadable, there is no text here and none comes out.
///
/// Safe to use from any thread. It never calls out with its lock held.
public final class YapSpeculativePauseRead: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The words were there.
        case hit(String)
        /// They were being read, and that read was waited for.
        case inFlightHit(String)
        /// The whole recording has to be read.
        case readAll(YapPauseReadState.MissReason)

        public var text: String? {
            switch self {
            case .hit(let text), .inFlightHit(let text): return text
            case .readAll: return nil
            }
        }

        /// For the log. Never the words.
        public var logValue: String {
            switch self {
            case .hit: return "pause_speculative_hit"
            case .inFlightHit: return "pause_speculative_inflight_hit"
            case .readAll: return "full_stop_read"
            }
        }

        public var missReason: YapPauseReadState.MissReason? {
            if case .readAll(let reason) = self { return reason }
            return nil
        }
    }

    private struct Read {
        var ticket: YapPauseReadState.Ticket
        var task: Task<Void, Never>
        /// Given once: when the read is done, or when nobody wants it any more.
        var done: YapOneAnswer<Void>
    }

    private let lock = NSLock()
    private var state = YapPauseReadState()
    private var read: Read?
    private let isPrivacyLocked: @Sendable () -> Bool

    /// - Parameter isPrivacyLocked: reads the setting as it is saved. Unreadable is locked.
    public init(isPrivacyLocked: @escaping @Sendable () -> Bool) {
        self.isPrivacyLocked = isPrivacyLocked
    }

    /// Whether the recognizer is busy with a pause.
    public var isReading: Bool {
        lock.withLock { state.inFlight != nil }
    }

    public func begin(captureGenerationID: Int) {
        change { $0.begin(captureGenerationID: captureGenerationID) }
    }

    /// See `YapPauseReadState.ingest`. A read that has just become worthless is called off here,
    /// on the thread the sound came in on.
    public func ingest(_ samples: [Float], captureGenerationID: Int) -> Int? {
        change { $0.ingest(samples, captureGenerationID: captureGenerationID) }
    }

    public func noteVoice(startSample: Int, captureGenerationID: Int) {
        change { $0.noteVoice(startSample: startSample, captureGenerationID: captureGenerationID) }
    }

    /// Reads the pause that `ingest` offered. `recognize` returns `nil` when it could not.
    /// Returns whether it was begun.
    @discardableResult
    public func start(
        sampleCount: Int,
        captureGenerationID: Int,
        recognize: @escaping @Sendable () async -> String?
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let ticket = state.start(sampleCount: sampleCount, captureGenerationID: captureGenerationID) else {
            return false
        }
        let done = YapOneAnswer<Void>()
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return done.give(()) }
            // The setting is on disk: not something to wait for on the caller's thread.
            let text = Task.isCancelled || self.isPrivacyLocked() ? nil : await recognize()
            self.complete(ticket, text: text)
            done.give(())
        }
        read = Read(ticket: ticket, task: task, done: done)
        return true
    }

    private func complete(_ ticket: YapPauseReadState.Ticket, text: String?) {
        guard !isPrivacyLocked() else { return purge() }
        lock.withLock {
            state.complete(ticket, text: text, at: Date())
            if read?.ticket == ticket { read = nil }
        }
    }

    /// The dictation is stopped with `sampleCount` samples in it: its words, if they were read in
    /// the pause before. Nothing of it is kept here afterwards.
    ///
    /// - Parameter joinDeadline: how long a read that is under way is waited for.
    public func stop(sampleCount: Int, captureGenerationID: Int, joinDeadline: TimeInterval) async -> Outcome {
        // Another dictation may have begun meanwhile. That one is left alone.
        defer { change { if $0.captureGenerationID == captureGenerationID { $0.end() } } }
        guard !isPrivacyLocked() else { return .readAll(.privacyLocked) }
        let (decision, underway) = decide(sampleCount: sampleCount, captureGenerationID: captureGenerationID)
        switch decision {
        case .use(let cached):
            return .hit(cached.text)
        case .readAll(let reason):
            return .readAll(reason)
        case .join:
            guard let underway else { return .readAll(.failed) }
            guard await yapWithDeadline(joinDeadline, { await underway.wait() }) != nil else {
                return .readAll(Task.isCancelled ? .cancelled : .timedOut)
            }
            // Asked again: the wait was long enough for the lock to come on.
            guard !isPrivacyLocked() else { return .readAll(.privacyLocked) }
            guard !Task.isCancelled else { return .readAll(.cancelled) }
            switch decide(sampleCount: sampleCount, captureGenerationID: captureGenerationID).decision {
            case .use(let cached): return .inFlightHit(cached.text)
            case .join, .readAll: return .readAll(.failed)
            }
        }
    }

    private func decide(
        sampleCount: Int, captureGenerationID: Int
    ) -> (decision: YapPauseReadState.StopDecision, underway: YapOneAnswer<Void>?) {
        lock.withLock {
            (state.stop(sampleCount: sampleCount, captureGenerationID: captureGenerationID), read?.done)
        }
    }

    /// Privacy Lock came on, Yap left the screen, or the microphone was taken away: what was read
    /// is gone before this returns, and a read under way is called off.
    public func purge() {
        change { $0.purge() }
    }

    /// The recording is over or thrown away.
    public func end() {
        change { $0.end() }
    }

    /// Changes the state, and calls off the read when it is no longer wanted.
    @discardableResult
    private func change<Result>(_ body: (inout YapPauseReadState) -> Result) -> Result {
        lock.lock()
        let result = body(&state)
        var unwanted: Read?
        if let read, state.inFlight != read.ticket {
            unwanted = read
            self.read = nil
        }
        lock.unlock()
        unwanted?.task.cancel()
        unwanted?.done.give(())
        return result
    }
}
