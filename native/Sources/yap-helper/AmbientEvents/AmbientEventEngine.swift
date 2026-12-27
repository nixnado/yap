import Foundation

/// What may be done with what is heard, asked anew every time and once more before anything goes out.
public struct AmbientEventPrivacy: Equatable, Sendable {
    /// Privacy Lock is on, or there is no telling.
    public var isLocked: Bool
    /// Ghost Mode, a nearby person who muted themselves, or Privacy Mute.
    public var isPaused: Bool

    public init(isLocked: Bool, isPaused: Bool) {
        self.isLocked = isLocked
        self.isPaused = isPaused
    }

    public static let closed = AmbientEventPrivacy(isLocked: true, isPaused: true)
}

/// One thing that happened, with no more in it than may leave.
public struct AmbientEventFiring: Equatable, Sendable {
    public enum Stage: String, Codable, Sendable {
        /// A maybe, for the user's eyes only.
        case tentative
        case confirmed
        /// The maybe was none: take it back.
        case withdrawn
    }

    public var id: String
    public var ruleID: String
    public var kind: AmbientEventRule.Kind
    public var stage: Stage
    public var actions: [AmbientEventRule.Action]
    public var heardAt: Date
    public var title: String
    public var body: String
    /// How sure the sound or the voice was.
    public var confidence: Double?
    /// The rule as it was written. Nil under Privacy Lock.
    public var source: String?
    /// Only with `privacy.includeText`, and never under Privacy Lock.
    public var speaker: String?
    public var term: String?
    public var text: String?
    public var sessionID: String?
    /// For marking the place, on this device. Not in what goes out.
    public var segmentID: String?

    /// What a hook or an agent gets.
    public var payload: [String: String] {
        var out = [
            "event": "ambient.event", "eventId": id, "ruleId": ruleID, "kind": kind.rawValue, "stage": stage.rawValue,
            "at": Self.time(heardAt),
        ]
        out["rule"] = source
        out["speaker"] = speaker
        out["word"] = term
        out["text"] = text
        out["sessionId"] = sessionID
        out["confidence"] = confidence.map { String(format: "%.2f", $0) }
        return out
    }

    /// One line of JSON, without the line break.
    public var jsonLine: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(payload)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    private static func time(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

/// Runs the rules over what is heard: words, voice and sound first (`AmbientEventMatcher`), then the
/// question for the model, then whatever the rule does. Nothing in here is written down or logged.
public final class AmbientEventEngine: @unchecked Sendable {
    public typealias Deliver = @Sendable (AmbientEventFiring) -> Void

    /// After a "no", the model is left alone this long about the same rule.
    static let restAfterNo: TimeInterval = 10

    private let privacy: @Sendable () -> AmbientEventPrivacy
    private let judge: any AmbientEventJudge
    private let isStillApproved: @Sendable (AmbientEventRule) -> Bool
    private let deliver: Deliver
    private let clock: @Sendable () -> Date

    private let lock = NSLock()
    private var matcher = AmbientEventMatcher(rules: [])
    /// By rule: the stretch that set it off last.
    private var lastHeard: [String: ClosedRange<Date>] = [:]
    /// By rule, and apart for what is read live: a "no" about half a sentence says nothing of the whole.
    private var restingUntil: [String: Date] = [:]
    private static func rest(_ rule: AmbientEventRule, _ window: AmbientEventWindow) -> String { rule.id + (window.isLive ? "~" : "") }
    private var streak = AmbientSoundStreak()

    /// - Parameters:
    ///   - isStillApproved: asked right before a rule does anything, of what is saved.
    ///   - deliver: does what the rule says. Any thread.
    public init(
        judge: any AmbientEventJudge, privacy: @escaping @Sendable () -> AmbientEventPrivacy,
        isStillApproved: @escaping @Sendable (AmbientEventRule) -> Bool = { _ in true }, clock: @escaping @Sendable () -> Date = { Date() },
        deliver: @escaping Deliver
    ) {
        self.judge = judge
        self.privacy = privacy
        self.isStillApproved = isStillApproved
        self.clock = clock
        self.deliver = deliver
    }

    public func update(_ matcher: AmbientEventMatcher) {
        lock.withLock {
            self.matcher = matcher
            let known = Set(matcher.rules.map(\.id))
            lastHeard = lastHeard.filter { known.contains($0.key) }
            restingUntil = restingUntil.filter { known.contains($0.key.replacingOccurrences(of: "~", with: "")) }
        }
    }

    public var hasRules: Bool { lock.withLock { !matcher.isEmpty } }
    /// Whether it is worth running CED-Tiny at all.
    public var listensForSounds: Bool { lock.withLock { matcher.listensForSounds } }
    public var listensForLiveWords: Bool { lock.withLock { matcher.listensForLiveWords } }
    public var needsClips: Bool { lock.withLock { matcher.needsClips } }

    /// - Parameter isWanted: false once what was heard was forgotten. Asked again after the model.
    @discardableResult
    public func heard(_ window: AmbientEventWindow, isWanted: @escaping @Sendable () -> Bool = { true }) async -> [AmbientEventFiring] {
        guard hasRules else { return [] }
        let state = privacy()
        guard !state.isPaused, isWanted() else { return [] }
        var fired: [AmbientEventFiring] = []
        for match in take(window, isLocked: state.isLocked || window.isSealed) {
            if let firing = await settle(match, window, isWanted: isWanted) { fired.append(firing) }
        }
        return fired
    }

    /// The rules it met, each taken so that nobody else fires it for the same words.
    private func take(_ window: AmbientEventWindow, isLocked: Bool) -> [AmbientEventMatch] {
        let now = clock()
        return lock.withLock {
            let matches = matcher.matches(window, now: now) { rule in
                if let rest = restingUntil[Self.rest(rule, window)], rest > now { return true }
                guard let last = lastHeard[rule.id] else { return false }
                let apart = max(window.heardAt.timeIntervalSince(last.upperBound), last.lowerBound.timeIntervalSince(window.endedAt))
                return apart < rule.cooldownSeconds || apart < 0.05
            }
            return matches.filter { match in
                guard Self.isAllowed(match.rule, isLocked: isLocked), streak.heard(match.rule, at: window.heardAt) else { return false }
                lastHeard[match.rule.id] = window.heardAt...window.endedAt
                return true
            }
        }
    }

    /// Under Privacy Lock, what somebody talks about and who it is are nobody's business.
    private static func isAllowed(_ rule: AmbientEventRule, isLocked: Bool) -> Bool {
        !isLocked || (rule.kind != .topic && rule.speaker == nil)
    }

    private func settle(
        _ match: AmbientEventMatch, _ window: AmbientEventWindow, isWanted: @Sendable () -> Bool
    ) async -> AmbientEventFiring? {
        let rule = match.rule, id = "evt_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16)
        guard let verify = rule.verify else { return send(match, window, id, .confirmed, rule.actions, isWanted) }

        var hasBanner = false
        if rule.actions.contains(.liveActivityBanner) {
            hasBanner = send(match, window, id, .tentative, [.liveActivityBanner], isWanted) != nil
        }
        func takeBack() -> AmbientEventFiring? {
            guard hasBanner else { return nil }
            let gone = Self.firing(match, window, id, .withdrawn, [.liveActivityBanner], isLocked: true, now: clock())
            deliver(gone)
            return gone
        }
        // What was said is not read out to a model with the lock on.
        let state = privacy()
        let question = AmbientEventQuestion(question: verify.question, text: window.text, clip: rule.kind == .sound ? window.clip ?? [] : nil)
        let verdict = state.isLocked || state.isPaused || window.isSealed ? .unavailable : await judge.verdict(on: question)
        /// The same talk may get there yet.
        func release() {
            lock.withLock {
                if lastHeard[rule.id] == window.heardAt...window.endedAt { lastHeard[rule.id] = nil }
                restingUntil[Self.rest(rule, window)] = clock().addingTimeInterval(Self.restAfterNo)
            }
        }
        switch verdict {
        case .yes:
            return send(match, window, id, .confirmed, rule.actions, isWanted) ?? takeBack()
        case .no:
            release()
            return takeBack()
        case .refused where window.isLive, .unavailable where window.isLive:
            release()
            return takeBack()
        case .refused, .unavailable:
            guard verify.onRefusal == .tentative else { return takeBack() }
            let shown = rule.actions.filter { $0 == .notify || $0 == .liveActivityBanner }
            guard !shown.isEmpty else { return nil }
            return send(match, window, id, .tentative, shown, isWanted) ?? takeBack()
        }
    }

    /// The last look before anything leaves: the lock, the pause, a Forget and the approval may all
    /// have changed while the model was thinking.
    private func send(
        _ match: AmbientEventMatch, _ window: AmbientEventWindow, _ id: String, _ stage: AmbientEventFiring.Stage,
        _ actions: [AmbientEventRule.Action], _ isWanted: @Sendable () -> Bool
    ) -> AmbientEventFiring? {
        guard isWanted(), !match.rule.isExpired(at: clock()), isStillApproved(match.rule) else { return nil }
        let state = privacy(), isLocked = state.isLocked || window.isSealed
        guard !state.isPaused, Self.isAllowed(match.rule, isLocked: isLocked) else { return nil }
        let firing = Self.firing(match, window, id, stage, actions, isLocked: isLocked, now: clock())
        deliver(firing)
        return firing
    }

    private static func firing(
        _ match: AmbientEventMatch, _ window: AmbientEventWindow, _ id: String, _ stage: AmbientEventFiring.Stage,
        _ actions: [AmbientEventRule.Action], isLocked: Bool, now: Date
    ) -> AmbientEventFiring {
        let rule = match.rule, isOpen = rule.privacy.includeText && !isLocked
        let title: String, body: String
        if isLocked {
            title = "Yap Ambient"
            body = rule.kind == .sound ? "A sound you asked for was heard." : "A name you asked for was heard."
        } else {
            title = rule.source
            let maybe = stage == .tentative ? "Maybe. " : ""
            body = maybe + (isOpen && !window.text.isEmpty ? "“\(quote(window.text))”" : heard(window.heardAt, now))
        }
        return AmbientEventFiring(
            id: id, ruleID: rule.id, kind: rule.kind, stage: stage, actions: actions, heardAt: window.heardAt, title: title, body: body,
            confidence: match.soundScore ?? match.speakerCosine, source: isLocked ? nil : rule.source,
            speaker: isOpen ? rule.speaker?.name : nil, term: isOpen ? match.term : nil,
            text: isOpen && !window.text.isEmpty ? window.text : nil, sessionID: isLocked ? nil : window.sessionID,
            segmentID: isLocked ? nil : window.segmentID)
    }

    /// A finished transcript can come minutes after the words.
    private static func heard(_ date: Date, _ now: Date) -> String {
        now.timeIntervalSince(date) < 90 ? "Heard just now." : "Heard at \(date.formatted(date: .omitted, time: .shortened))."
    }

    private static func quote(_ text: String) -> String {
        guard text.count > 110 else { return text }
        let cut = text.prefix(110)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }
}
