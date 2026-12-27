import Foundation

/// Reads the live window for Ambient: with the recognizer live meetings are previewed with, in a process
/// of its own and off the Neural Engine, which belongs to dictation.
///
/// Kept running while Ambient listens: it takes seconds to load, and somebody who calls does not wait. It
/// uses about 180 MB and no processor time in a quiet room, so on battery it goes after a while.
final class AmbientLiveReader: @unchecked Sendable {
    static let idleSecondsOnBattery: TimeInterval = 600

    private let worker = MeetingPreviewWorkerClient()
    private let queue = DispatchQueue(label: "yap.ambient.live-reader", qos: .userInitiated)
    private let lock = NSLock()
    private var lastUse = Date.distantPast
    private var isWarm = false

    /// Whether there is a model to read with. The worker would download one, and nobody asked for that.
    static var isAvailable: Bool {
        ModelID.fluidMini.isCached || ModelID.fluidPro.isCached || ModelID.v2.isCached
    }

    func prewarm(now: Date = Date()) {
        lock.withLock {
            guard !isWarm else { return }
            isWarm = true
            lastUse = now
            queue.async { [worker] in worker.prewarm() }
        }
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

    func endIfIdle(onACPower: Bool, now: Date = Date()) {
        guard !onACPower, lock.withLock({ isWarm && now.timeIntervalSince(lastUse) > Self.idleSecondsOnBattery }) else { return }
        end()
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
