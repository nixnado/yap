import Foundation

/// Reads the live window for Ambient: with the recognizer live meetings are previewed with, in a process
/// of its own and off the Neural Engine, which belongs to dictation.
///
/// It takes about 200 MB, so it only runs while people talk: the first words after a quiet spell start it,
/// and it goes once nobody has spoken for `idleSeconds`. Those first words are kept until it has loaded, so
/// a call is told of a few seconds later then, and not lost.
final class AmbientLiveReader: @unchecked Sendable {
    /// As long as a conversation may pause before it is over (`AmbientSliceConfig.episodeGapSeconds`).
    static let idleSeconds: TimeInterval = 240

    private let worker = MeetingPreviewWorkerClient()
    private let queue = DispatchQueue(label: "yap.ambient.live-reader", qos: .userInitiated)
    private let lock = NSLock()
    private var lastUse = Date.distantPast
    private var isWarm = false

    /// Whether there is a model to read with. The worker would download one, and nobody asked for that.
    static var isAvailable: Bool {
        ModelID.fluidMini.isCached || ModelID.fluidPro.isCached || ModelID.v2.isCached
    }

    /// The words, on a queue of its own. Nil when there are none, or it was called off.
    func read(_ probe: LiveSpeechProbe, completion: @escaping @Sendable (String?) -> Void) {
        lock.withLock {
            isWarm = true
            lastUse = Date()
        }
        queue.async { [worker] in completion(worker.transcribeInMemory(samples16k: Self.padded(probe.samples))) }
    }

    /// A word right at the beginning is misheard: "Hey Raj" comes out as "K. Raj".
    static func padded(_ samples: [Float]) -> [Float] {
        [Float](repeating: 0, count: 4_800) + samples
    }

    /// Dictation, or Yap speaking: the GPU is theirs at once, whatever is being read.
    func setInterrupted(_ isInterrupted: Bool) { worker.setInterrupted(isInterrupted) }

    func endIfIdle(now: Date = Date()) {
        guard lock.withLock({ Self.isIdle(isWarm: isWarm, lastUse: lastUse, now: now) }) else { return }
        end()
    }

    static func isIdle(isWarm: Bool, lastUse: Date, now: Date) -> Bool {
        isWarm && now.timeIntervalSince(lastUse) > idleSeconds
    }

    /// While somebody goes on talking every word is in two windows a second apart, so reading twice a
    /// second only read it four times. The first words after a pause are still read at once, and so is a
    /// pause: that is when somebody was called.
    static let secondsBetweenReads: TimeInterval = 1

    /// What `LiveSpeechScan.finish` is told a reading took. It waits three times as long before the next.
    static func pace(_ probe: LiveSpeechProbe, took seconds: TimeInterval) -> TimeInterval {
        probe.endsInSpeech ? max(seconds, secondsBetweenReads / 3) : seconds
    }

    func end() {
        guard lock.withLock({
            defer { isWarm = false }
            return isWarm
        }) else { return }
        worker.endNow()
        // One that is only being started has not been told yet.
        queue.async { [weak self, worker] in
            guard let self, !self.lock.withLock({ self.isWarm }) else { return }
            worker.endNow()
        }
    }

    deinit { worker.endNow() }
}
