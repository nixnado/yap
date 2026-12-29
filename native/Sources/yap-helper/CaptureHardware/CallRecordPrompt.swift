import AppKit
import Foundation

/// Which call apps somebody is on a call in, for the offer to record it. No CoreAudio in it.
///
/// Stricter than `AudioCaptureProfileResolver`, which would rather take a sound for a call than lose
/// one: here a mistake is a question nobody needed.
enum CallSpotter {
    /// The first bundle identifier of each app that is on a call, in the order of `callApps`.
    ///
    /// The microphone is always needed: Zoom chimes with nobody in a call. An app that does much
    /// besides calling has to play as well: a voice message or a spoken search only listens.
    static func calls(
        in processes: [AudioProcess], excluded: [String],
        ownPID: pid_t = getpid(), ownBundleIDs: Set<String> = CallAudioGuard.ownBundleIDs
    ) -> [String] {
        let leftOut = AudioCaptureProfileResolver.withServices(excluded)
        let others = processes.filter { $0.pid != ownPID && !$0.isOne(of: ownBundleIDs) && !$0.isOne(of: leftOut) }
        return AudioCaptureProfileResolver.callApps.compactMap { app in
            let mine = others.filter { $0.isOne(of: app.bundleIDs) }
            guard mine.contains(where: \.hasMicrophone) else { return nil }
            guard !app.needsMicrophone || mine.contains(where: \.isPlaying) else { return nil }
            return app.bundleIDs[0]
        }
    }

    /// Which call apps have the microphone, and which play, whatever is left out of recordings: that
    /// ends nobody's call.
    static func using(_ use: KeyPath<AudioProcess, Bool>, in processes: [AudioProcess]) -> [String] {
        let active = processes.filter { $0[keyPath: use] }
        return AudioCaptureProfileResolver.callApps.filter { app in active.contains { $0.isOne(of: app.bundleIDs) } }
            .map { $0.bundleIDs[0] }
    }
}

/// What one look at the call apps found.
struct CallSighting: Equatable {
    /// On a call.
    var calls: [String] = []
    var withMicrophone: [String] = []
    /// Said to play. A browser is for a long time after a call, without a sound.
    var playing: [String] = []
}

/// When to offer to record a call, and when to take the offer back. Once for each call.
struct CallOfferPlanner {
    struct Step: Equatable {
        /// The app to offer to record, in place of any offer that is showing.
        var offer: String?
        var withdraws = false
        /// Look again after this many seconds.
        var lookAgain: TimeInterval?
    }

    /// A call has to last this long to be offered: a microphone test is over by then.
    static let settling: TimeInterval = 3
    /// Gone for less than this is the same call: it changed microphones, or lost its connection.
    static let ending: TimeInterval = 15

    private struct Call {
        var began: TimeInterval
        /// Since the first look that did not find it. A look that comes late does not end a call.
        var goneSince: TimeInterval?
        /// Offered, or recorded. Not offered again.
        var isSettled = false
        /// Settled only because something was being recorded, and never offered.
        var wasPassedOver = false

        mutating func passOver() {
            guard !isSettled else { return }
            isSettled = true
            wasPassedOver = true
        }
    }

    private var known: [String: Call] = [:]
    private(set) var showing: String?

    /// - Parameter mayOffer: false while alo is off or locked. A call that goes on is offered afterwards.
    mutating func consider(_ calls: [String], isRecording: Bool, mayOffer: Bool, at now: TimeInterval) -> Step {
        for app in known.keys where !calls.contains(app) && known[app]?.goneSince == nil { known[app]?.goneSince = now }
        // One that was never offered starts over as soon as it is gone.
        known = known.filter { _, call in
            guard let gone = call.goneSince else { return true }
            return call.isSettled && now - gone < Self.ending
        }
        for app in calls {
            known[app, default: Call(began: now)].goneSince = nil
            if isRecording { known[app]?.passOver() }
        }

        var step = Step()
        if let app = showing, isRecording || !mayOffer || hasEnded(app, at: now) {
            showing = nil
            step.withdraws = true
        }
        let waiting = calls.filter { known[$0]?.isSettled == false }
        if mayOffer, !waiting.isEmpty {
            let ready = waiting.filter { now - (known[$0]?.began ?? now) >= Self.settling }
            // Of several, the one that was joined last.
            if let app = ready.max(by: { (known[$0]?.began ?? 0) < (known[$1]?.began ?? 0) }) {
                for app in ready { known[app]?.isSettled = true }
                showing = app
                step.offer = app
                step.withdraws = false
            }
        }

        var deadlines: [TimeInterval] = []
        if mayOffer { deadlines += calls.compactMap { known[$0] }.filter { !$0.isSettled }.map { $0.began + Self.settling } }
        if let gone = showing.flatMap({ known[$0]?.goneSince }) { deadlines.append(gone + Self.settling) }
        step.lookAgain = deadlines.min().map { max(0.1, $0 - now) }
        return step
    }

    /// Long enough gone for its offer to go as well.
    private func hasEnded(_ app: String, at now: TimeInterval) -> Bool {
        guard let call = known[app] else { return true }
        return call.goneSince.map { now - $0 >= Self.settling } ?? false
    }

    /// A recording has begun, or something was locked, between two looks.
    mutating func interrupted(isRecording: Bool) -> Step {
        if isRecording { for app in known.keys { known[app]?.passOver() } }
        return Step(withdraws: answered())
    }

    /// The recording of `app`'s call ended with it. A call joined meanwhile is one to ask about, and so
    /// is this one if it was not over after all.
    mutating func recordingEnded(of app: String) {
        known[app] = nil
        for (other, call) in known where call.wasPassedOver {
            known[other]?.isSettled = false
            known[other]?.wasPassedOver = false
        }
    }

    /// The offer was taken, declined or left alone. False when there was none.
    @discardableResult
    mutating func answered() -> Bool {
        defer { showing = nil }
        return showing != nil
    }
}

/// A recording that was started from the offer, and the call it is of. It ends with the call.
struct RecordedCall: Equatable {
    enum Step: Equatable {
        case goesOn
        /// Looks over. Not yet long enough to say so.
        case gone
        /// Say that the recording is about to stop.
        case ending
        case ended
    }

    /// Longer than it takes to change microphones.
    static let asking: TimeInterval = 3
    static let ending: TimeInterval = 10
    /// How often to look while the call is gone: that somebody is heard again is told by nobody.
    static let interval: TimeInterval = 1

    let app: String
    let meeting: String
    private var goneSince: TimeInterval?

    init(app: String, meeting: String) {
        self.app = app
        self.meeting = meeting
    }

    /// The microphone alone is enough. Without it, an app that let go of it while muted is told from one
    /// whose call is over by the others being heard.
    mutating func look(_ sighting: CallSighting, isHeard: Bool, at now: TimeInterval) -> Step {
        guard !sighting.withMicrophone.contains(app), !(isHeard && sighting.playing.contains(app)) else {
            goneSince = nil
            return .goesOn
        }
        let since = goneSince ?? now
        goneSince = since
        if now - since >= Self.ending { return .ended }
        return now - since >= Self.asking ? .ending : .gone
    }
}

/// Offers to record a call, and ends that recording when the call ends. It never records by itself,
/// and never ends a recording that was started in another way. Main thread.
final class CallRecordPrompter {
    struct Environment {
        var isRecording: () -> Bool
        /// The meeting being recorded.
        var meeting: () -> String?
        /// Neither switched off nor locked.
        var mayOffer: () -> Bool
        var startRecording: () -> Void
        /// The call that was being recorded has ended.
        var stopRecording: () -> Void
        /// Says that the recording is about to stop, and asks whether to keep it.
        var askToEnd: (_ app: String) -> Void
        /// Whether the Mac's sound had anything in it just now. True when that is not known.
        var isHeard: () -> Bool
        /// Whether to look for the end of a call as well.
        var follow: (Bool) -> Void
        var show: (_ app: String) -> Void
        var hide: () -> Void
        var lookAgain: (_ seconds: TimeInterval) -> Void
        var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    }

    private let environment: Environment
    private var planner = CallOfferPlanner()
    private var recorded: RecordedCall? {
        didSet { if (recorded == nil) != (oldValue == nil) { environment.follow(recorded != nil) } }
    }

    /// The panel says that the recording is about to stop.
    private var asksToEnd = false

    init(_ environment: Environment) { self.environment = environment }

    func saw(_ sighting: CallSighting) {
        endWithTheCall(sighting)
        follow(planner.consider(
            sighting.calls, isRecording: environment.isRecording(), mayOffer: environment.mayOffer(), at: environment.now()))
    }

    private func endWithTheCall(_ sighting: CallSighting) {
        forgetAnotherRecording()
        guard let step = recorded?.look(sighting, isHeard: environment.isHeard(), at: environment.now()) else { return }
        switch step {
        case .goesOn: stopAsking()
        case .gone: environment.lookAgain(RecordedCall.interval)
        case .ending:
            // Locked, it stops without a word.
            if !asksToEnd, environment.mayOffer(), let app = recorded?.app {
                asksToEnd = true
                environment.askToEnd(app)
            }
            environment.lookAgain(RecordedCall.interval)
        case .ended: end()
        }
    }

    /// Stop was clicked, or the call is over.
    func end() {
        forgetAnotherRecording()
        guard let app = recorded?.app else { return }
        letGo()
        environment.stopRecording()
        planner.recordingEnded(of: app)
    }

    /// From here on it is stopped by hand.
    func keepRecording() { letGo() }

    private func letGo() {
        stopAsking()
        recorded = nil
    }

    private func stopAsking() {
        guard asksToEnd else { return }
        asksToEnd = false
        environment.hide()
    }

    /// Stopped by hand. One that was started since is whoever's who started it.
    private func forgetAnotherRecording() {
        if let recorded, recorded.meeting != environment.meeting() { letGo() }
    }

    /// A recording began or ended, or something was locked or switched off.
    func conditionsChanged() {
        forgetAnotherRecording()
        if !environment.mayOffer() { stopAsking() }
        let isRecording = environment.isRecording()
        guard isRecording || !environment.mayOffer() else { return }
        follow(planner.interrupted(isRecording: isRecording))
    }

    /// Record was clicked. Asked again here: a lock can come between the offer and the click.
    func record() {
        guard let app = planner.showing, planner.answered() else { return }
        environment.hide()
        guard environment.mayOffer(), !environment.isRecording() else { return }
        environment.startRecording()
        recorded = environment.meeting().map { RecordedCall(app: app, meeting: $0) }
    }

    func dismiss() {
        if planner.answered() { environment.hide() }
    }

    /// Switched off: nothing is remembered.
    func reset() {
        dismiss()
        letGo()
        planner = CallOfferPlanner()
    }

    private func follow(_ step: CallOfferPlanner.Step) {
        if step.withdraws { environment.hide() }
        if let app = step.offer { environment.show(app) }
        if let seconds = step.lookAgain { environment.lookAgain(seconds) }
    }
}

/// Looks at who is on a call, as it changes. Only who uses the microphone is read, never what is said.
final class CallWatcher: @unchecked Sendable {
    /// For an app that was already playing when it took a microphone other than the default one,
    /// which CoreAudio tells nobody.
    private static let interval: TimeInterval = 10

    private let queue = DispatchQueue(label: "com.yap-dictate.call-watcher", qos: .utility)
    /// On the main thread.
    private let saw: (CallSighting) -> Void
    // On `queue`.
    private var listeners: CallAudioListeners?
    private var timer: DispatchSourceTimer?
    private var last: [String] = []
    private var follows = false

    init(saw: @escaping (CallSighting) -> Void) { self.saw = saw }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            listeners = CallAudioListeners(queue: queue) { [weak self] in self?.changed() }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .seconds(3))
            timer.setEventHandler { [weak self] in self?.look() }
            self.timer = timer
            timer.resume()
            changed()
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            listeners?.follow([])
            listeners = nil
            last = []
            follows = false
        }
    }

    /// A call that is being recorded is looked for also once nobody has the microphone.
    func follow(_ on: Bool) { queue.async { [self] in follows = on } }

    /// Tells what it sees also when that is nothing, as it was before.
    func look(after seconds: TimeInterval) {
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.look(isAsked: true) }
    }

    private func changed() {
        // Listened to first and read second, so that nobody comes unseen in between.
        listeners?.follow(CallAudioListeners.callProperties())
        look()
    }

    private func look(isAsked: Bool = false) {
        guard timer != nil, let users = CallAudioGuard.currentMicrophoneUsers() else { return }
        var sighting = CallSighting()
        // Whose each process is takes longer to find out, and nobody has the microphone most of the day.
        if follows || users.contains(where: { Self.mayMatter($0) }) {
            guard let processes = CallAudioGuard.audioProcesses() else { return }
            sighting.calls = CallSpotter.calls(in: processes, excluded: AudioCapturePolicy.shared.rules.excluded)
            sighting.withMicrophone = CallSpotter.using(\.hasMicrophone, in: processes)
            sighting.playing = CallSpotter.using(\.isPlaying, in: processes)
        }
        guard isAsked || follows || !sighting.calls.isEmpty || !last.isEmpty else { return }
        last = sighting.calls
        DispatchQueue.main.async { [saw] in saw(sighting) }
    }

    /// One without a bundle identifier may still be inside of an app.
    private static func mayMatter(_ user: CallAudioGuard.MicrophoneUser) -> Bool {
        user.pid != getpid()
            && (user.bundleID.isEmpty
                || CallAudioGuard.mayBeOnACall(user, ownPID: getpid(), ownBundleIDs: CallAudioGuard.ownBundleIDs))
    }
}
