import AVFoundation
import Combine
import CryptoKit
import Foundation
import YapCore

/// Ambient Events in the app: "tell me when Pooja talks about chocolates". What is a match, what may
/// be said of it and what an approval is worth is in YapCore (`AmbientEvents`), where it is tested.
/// This hands over what is heard, and posts what comes of it.
///
/// Everything happens on this iPhone. While Yap is in the background iOS may hold its model back:
/// then what would have been a "yes" comes as a "maybe".
@MainActor
final class YapAmbientEventService: ObservableObject {
    static let shared = YapAmbientEventService()

    /// What an iPhone can do about it. It has no hooks and nobody waits on it.
    static let actions: [AmbientEventRule.Action] = [.notify, .liveActivityBanner, .bookmarkMoment]

    @Published private(set) var content = AmbientEventStoreContent()
    @Published private(set) var compiler = AmbientEventRuleCompiler()
    @Published var problem: String?

    private let gate = Gate()
    private let store: AmbientEventRuleStore
    private weak var app: YapAppModel?
    private var recorder: YapVoiceBoostRecorder?
    /// Told whenever it changes whether the microphone is worth reading live for this (`hearLive`).
    var onLiveWordsWanted: (Bool) -> Void = { _ in } { didSet { onLiveWordsWanted(isWantingLiveWords) } }
    private var isWantingLiveWords = false
    private var subscriptions = Set<AnyCancellable>()
    /// One after the other, in the order it was said.
    private var last: Task<Void, Never>?
    private lazy var engine = AmbientEventEngine(
        judge: AmbientEventJudgeChain([YapAmbientEventAppleModel()]), privacy: { [gate] in gate.privacy },
        isStillApproved: { [store] rule in
            let content = store.load()
            return content.approvals[rule.id] == .approved && content.rules.contains(rule)
        },
        deliver: { firing in Task { @MainActor in YapAmbientEventService.shared.perform(firing) } })

    private init() {
        // The app's own container: no extension has a use for it.
        let folder = URL.applicationSupportDirectory.appendingPathComponent("YapAmbientEvents", isDirectory: true)
        store = AmbientEventRuleStore(url: folder.appendingPathComponent("events.json"), keys: Keys())
    }

    /// The lock and Ghost Mode, for any thread. Both are read from where they are saved each time.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var isGhostNearby = false
        private var epoch = 0

        func setGhostNearby(_ isNearby: Bool) { lock.withLock { isGhostNearby = isNearby } }
        /// What is being looked at comes to nothing.
        func close() { lock.withLock { epoch += 1 } }

        func pass() -> @Sendable () -> Bool {
            let started = lock.withLock { epoch }
            return { [self] in lock.withLock { epoch == started } }
        }

        var privacy: AmbientEventPrivacy {
            let store = YapSharedStore.shared
            return AmbientEventPrivacy(
                isLocked: store.loadPrivacyLockEnabled() || store.isPrivacyLockOnOrUnknown,
                isPaused: lock.withLock { isGhostNearby } || store.ghostModeIfKnown() != false)
        }
    }

    /// This iPhone's own key, in its Keychain.
    private struct Keys: AmbientEventKeyProviding {
        func ambientEventKey() throws -> SymmetricKey {
            let keychain = YapperKeychain(service: "com.yap-dictate.ambient-events"), account = "seal"
            if let saved = try keychain.secret(account) { return SymmetricKey(data: saved) }
            let key = SymmetricKey(size: .bits256)
            try keychain.save(key.withUnsafeBytes { Data($0) }, account)
            return key
        }
    }

    func attach(to app: YapAppModel) {
        self.app = app
        subscriptions.removeAll()
        app.$settings.map(\.privacyLockEnabled).removeDuplicates().dropFirst()
            .sink { [gate] _ in gate.close() }
            .store(in: &subscriptions)
        app.$isGhostPaused.removeDuplicates()
            .sink { [gate] isPaused in
                gate.setGhostNearby(isPaused)
                gate.close()
            }
            .store(in: &subscriptions)
        // A voice that was learned or forgotten.
        app.people.$contents.map { _ in () }.dropFirst().debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.reload() }
            .store(in: &subscriptions)
        try? store.removeOld()
        reload()
    }

    func reload() {
        let content = store.load()
        if self.content != content { self.content = content }
        let voices = app?.people.knownVoices ?? []
        engine.update(AmbientEventMatcher(
            rules: content.active, voiceprints: Dictionary(voices.map { ($0.id, $0.centroid) }) { first, _ in first }, templates: content.templates))
        if isWantingLiveWords != engine.listensForLiveWords {
            isWantingLiveWords.toggle()
            onLiveWordsWanted(isWantingLiveWords)
        }
        let own = app?.yapper.snapshot.card?.name ?? "", first = own.split(separator: " ").first.map(String.init) ?? own
        let compiler = AmbientEventRuleCompiler(
            people: voices.map { .init(voiceprintId: $0.id, name: $0.displayName, isSelf: YapSpeakerPalette.isYou($0.displayName)) },
            ownNames: first == own ? [own] : [first, own], speakerCosine: Double(YapVoiceprintMatchPolicy.strict.threshold))
        self.compiler = compiler
    }

    // MARK: - What Is Heard

    /// One turn, as it is written down.
    func hear(_ turn: YapTranscriptTurn, voiceprint: YapVoiceprint?) {
        guard engine.hasRules else { return }
        hear(AmbientEventWindow(
            // How long it took to say is not written down with it.
            text: turn.text, heardAt: turn.timestamp, duration: Double(turn.text.split(separator: " ").count) * 0.4, voiceprint: voiceprint?.engine == .neural ? voiceprint?.vector : nil,
            isSelf: YapSpeakerPalette.isYou(turn.speaker), headphones: Self.headphonesAreOn(), sessionID: turn.sessionId?.uuidString,
            segmentID: turn.id.uuidString))
    }

    /// A few seconds, read while somebody still talks. Its turn comes later, and fires nothing twice.
    func hearLive(_ text: String, from start: Date, lasting seconds: Double) {
        guard engine.hasRules, !text.isEmpty else { return }
        hear(AmbientEventWindow(text: text, heardAt: start, duration: seconds, isLive: true, headphones: Self.headphonesAreOn()))
    }

    /// The audio of an utterance, or of a sound with nobody talking. Only looked at with a rule for it.
    func hear(samples: [Float], at start: Date) {
        guard engine.listensForSounds, YapSoundEventDetector.shared.isAvailable else { return }
        let headphones = Self.headphonesAreOn(), pass = gate.pass(), engine = engine
        follow {
            for offset in YapSoundEventRules.windowOffsets(sampleCount: samples.count) {
                let window = Array(samples[offset..<min(samples.count, offset + YapSoundEventRules.windowSamples)])
                guard pass(), AmbientSoundTemplateMatcher.isAudible(window), let features = YapSoundEventDetector.shared.features(samples16k: window)
                else { continue }
                await engine.heard(
                    AmbientEventWindow(
                        heardAt: start.addingTimeInterval(Double(offset) / Double(YapSoundEventRules.sampleRate)),
                        duration: Double(window.count) / Double(YapSoundEventRules.sampleRate), sound: features,
                        headphones: headphones),
                    isWanted: pass)
            }
        }
    }

    private func hear(_ window: AmbientEventWindow) {
        let pass = gate.pass(), engine = engine
        follow { await engine.heard(window, isWanted: pass) }
    }

    private func follow(_ work: @escaping @Sendable () async -> Void) {
        let before = last
        last = Task.detached(priority: .utility) {
            await before?.value
            await work()
        }
    }

    /// What was said since then is not to be kept, and nothing is to come of it.
    func dropPending() { gate.close() }

    private static func headphonesAreOn() -> Bool? {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard !outputs.isEmpty else { return nil }
        let worn: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        return outputs.contains { worn.contains($0.portType) }
    }

    // MARK: - When One Fires

    private func perform(_ firing: AmbientEventFiring) {
        // Which kind, never what.
        yapLog(.app, "ambient_event", ["kind": firing.kind.rawValue, "stage": firing.stage.rawValue])
        let notifier = YapLocalNotifier.shared, id = "yap.ambient.event.\(firing.id)"
        guard firing.stage != .withdrawn else { return notifier.withdrawEvent(id: id) }
        if firing.actions.contains(.bookmarkMoment), firing.stage == .confirmed, let turn = firing.segmentID.flatMap(UUID.init) {
            app?.markTurn(turn)
        }
        let isLoud = !Set(firing.actions).isSubset(of: [.bookmarkMoment, .liveActivityBanner])
        guard isLoud || firing.actions.contains(.liveActivityBanner) else { return }
        // Under Privacy Lock the text says nothing already. Asked once more, since the lock may be new.
        guard firing.source == nil || !gate.privacy.isLocked else { return }
        notifier.postEvent(id: id, title: firing.title, body: firing.body, isQuiet: !isLoud)
    }

    // MARK: - The Page

    @discardableResult
    func save(_ rule: AmbientEventRule, template: AmbientSoundTemplate? = nil) -> Bool {
        let isSaved = change { try $0.saveApproved(rule, template: template) }
        if isSaved { Task { await YapLocalNotifier.shared.requestPermission() } }
        return isSaved
    }

    func approve(_ rule: AmbientEventRule) {
        if change({ try $0.approve(rule) }) { Task { await YapLocalNotifier.shared.requestPermission() } }
    }

    func reject(_ rule: AmbientEventRule) { change { try $0.reject(id: rule.id) } }
    func remove(_ rule: AmbientEventRule) { change { try $0.remove(id: rule.id) } }

    @discardableResult
    private func change(_ body: (AmbientEventRuleStore) throws -> Any) -> Bool {
        problem = nil
        defer { reload() }
        do {
            _ = try body(store)
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    // MARK: - Recording a Sound

    static let clipSeconds = 3.5

    /// A few seconds from the microphone, in memory and nowhere else.
    func record() async -> Result<[Float], AmbientEventStoreError> {
        guard !gate.privacy.isLocked else { return .failure(.init("Turn off Privacy Lock to record a sound.")) }
        #if targetEnvironment(simulator)
        // There is no microphone here: a chime of two notes, never quite the same.
        try? await Task.sleep(for: .seconds(1))
        return .success((0..<48_000).map { index in
            let time = Float(index) / 16_000, second = max(0, time - 0.5)
            let notes = sin(2 * .pi * 880 * time) * exp(-3 * time) + (time > 0.5 ? sin(2 * .pi * 660 * second) * exp(-3 * second) : 0)
            return 0.3 * notes + Float.random(in: -0.004...0.004)
        })
        #else
        guard recorder == nil, let speech = app?.speechService, !YapVisualCaptureService.shared.isMicrophoneInUse else {
            return .failure(.init("Yap is using the microphone. Stop Ambient Listening or the recording first."))
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            return .failure(.init("Allow the microphone for Yap in iOS Settings."))
        }
        let recorder = YapVoiceBoostRecorder(speech: speech)
        self.recorder = recorder
        defer { self.recorder = nil }
        guard !Task.isCancelled, await recorder.start() else {
            recorder.cancel()
            return .failure(.init("The microphone couldn’t be started. Try again."))
        }
        let end = Date().addingTimeInterval(Self.clipSeconds)
        while Date() < end {
            try? await Task.sleep(for: .milliseconds(100))
            // Gone to the back, locked, or a dictation wants the microphone.
            guard !Task.isCancelled, !gate.privacy.isLocked, !YapVisualCaptureService.shared.isMicrophoneInUse else {
                recorder.cancel()
                return .failure(.init("Stopped. Nothing was kept."))
            }
        }
        return .success(recorder.finish())
        #endif
    }

    nonisolated static func enroll(_ clips: [[Float]]) async -> Result<AmbientSoundEnrollment, AmbientEventStoreError> {
        await Task.detached(priority: .userInitiated) {
            do {
                return .success(try AmbientSoundTemplateMatcher.enroll(clips: clips) { YapSoundEventDetector.shared.features(samples16k: $0) })
            } catch { return .failure(.init(error.localizedDescription)) }
        }.value
    }
}
