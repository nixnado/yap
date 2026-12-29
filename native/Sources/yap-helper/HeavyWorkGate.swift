import Foundation

/// Keeps the two things that each take gigabytes from being in memory together when nobody is waiting
/// for either: a transcript being finished (`ambient-finalize`, `meeting-finalize`) and a language or
/// image model started for a title, action items or a cover.
///
/// Transcripts go first. Dictation never asks here, and neither does anything the user is waiting for.
final class HeavyWorkGate: @unchecked Sendable {
    static let shared = HeavyWorkGate()

    private let condition = NSCondition()
    private var finalizers = 0
    private var models = 0

    var isFinalizing: Bool {
        condition.lock()
        defer { condition.unlock() }
        return finalizers > 0
    }

    // MARK: - Transcripts

    /// From here on no model is begun. Then waits, at most `seconds`, for one that is at work. Blocks its
    /// thread. Every call is followed by one of `endFinalizing`, whatever this returns.
    @discardableResult
    func beginFinalizing(waitingForModels seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(max(0, seconds))
        condition.lock()
        defer { condition.unlock() }
        finalizers += 1
        while models > 0 {
            guard Date() < deadline, condition.wait(until: deadline) else { return models == 0 }
        }
        return true
    }

    func endFinalizing() {
        condition.lock()
        finalizers = max(0, finalizers - 1)
        condition.broadcast()
        condition.unlock()
    }

    // MARK: - Models

    /// Takes a place for a model as soon as no transcript is being finished. False, and no place, after
    /// `seconds` or once the caller is cancelled. A place is given back with `endModel`.
    func beginModel(waitingAtMost seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(max(0, seconds))
        while true {
            if Task.isCancelled { return false }
            if takeModelPlace() { return true }
            guard Date() < deadline else { return false }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// A place whatever else is going on, for work that must not be left out.
    func beginModelRegardless() {
        condition.lock()
        models += 1
        condition.unlock()
    }

    func endModel() {
        condition.lock()
        models = max(0, models - 1)
        condition.broadcast()
        condition.unlock()
    }

    private func takeModelPlace() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard finalizers == 0 else { return false }
        models += 1
        return true
    }
}
