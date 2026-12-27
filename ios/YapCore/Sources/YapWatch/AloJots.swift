import Foundation

/// What the wearer says into the watch, from the first word until it is written down. In memory only, and as sound for no
/// longer than it takes to read it. The red bar is on the watch all the while, and only the wearer can begin one.
///
/// Whatever speaks against it at any point on the way has all of it go: Privacy Lock, Ghost Mode, or a strike of any part.
@MainActor
public final class AloJots {
    /// What a touch by mistake leaves.
    static let shortest: TimeInterval = 0.5
    /// The wearer can throw one away with a flick of the wrist for five seconds after it. It is written down after that,
    /// and so is on no other device by then either.
    var settles: TimeInterval = 6

    /// Asked before it is read, and again before it is written down.
    public var mayKeep: () -> Bool = { false }
    /// Goes up each time Privacy Lock or Ghost Mode comes on, so that one that is off again by then is not missed.
    public var turn: () -> Int = { 0 }
    /// 16 kHz in, words out, on this device. Nil or empty without any.
    public var read: ([Float]) async -> String? = { _ in nil }
    public var keep: (String, DateInterval) -> Void = { _, _ in }
    /// Nothing was made out in one, so there is nothing to keep. Whoever said it thinks otherwise.
    public var lost: () -> Void = {}
    /// All of them are dealt with, one way or the other.
    public var done: () -> Void = {}

    private struct Jot {
        let number: UInt16
        var startedAt: Date
        let turn: Int
        var samples: [Float] = []

        var said: DateInterval { DateInterval(start: startedAt, duration: Double(samples.count) / AloRecording.sampleRate) }
    }

    private var open: Jot?
    private var reading: [UUID: (said: DateInterval, work: Task<Void, Never>)] = [:]

    public init() {}

    public var isReading: Bool { !reading.isEmpty }

    public func began(_ recording: AloRecording) { open = Jot(number: recording.number, startedAt: recording.startedAt, turn: turn()) }

    public func heard(_ samples: [Float]) {
        guard let turn = open?.turn, turn == self.turn(), mayKeep() else { return open = nil }
        open?.samples += samples
    }

    public func ended(isKept: Bool) {
        guard let jot = open else { return }
        open = nil
        guard isKept, jot.turn == turn(), mayKeep(), jot.said.duration >= Self.shortest else { return }
        let id = UUID(), settled = Date().addingTimeInterval(settles)
        reading[id] = (jot.said, Task { [weak self] in
            let words = await self?.read(jot.samples)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !words.isEmpty { try? await Task.sleep(for: .seconds(max(0, settled.timeIntervalSinceNow))) }
            // Gone from here when it was struck meanwhile.
            guard let self, self.reading.removeValue(forKey: id) != nil else { return }
            if jot.turn == self.turn(), self.mayKeep() { if words.isEmpty { self.lost() } else { self.keep(words, jot.said) } }
            if self.reading.isEmpty { self.done() }
        })
    }

    /// Forgets what was said from `start` to `end`. One that began before and went on into it goes as a whole. What is
    /// said into the watch after that still counts.
    public func strike(from start: Date, to end: Date) {
        if let said = open?.said, said.start <= end, said.end >= start {
            open?.samples = []
            open?.startedAt = said.end
        }
        for (id, jot) in reading where jot.said.start <= end && jot.said.end >= start {
            jot.work.cancel()
            reading[id] = nil
        }
        if reading.isEmpty { done() }
    }

    public func drop() {
        open = nil
        reading.values.forEach { $0.work.cancel() }
        reading = [:]
        done()
    }
}
