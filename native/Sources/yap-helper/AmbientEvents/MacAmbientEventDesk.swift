import Foundation
import UserNotifications

/// Ambient Events in the Mac app: what the sheet shows, and what happens when a rule fires. Does
/// nothing before `start`, so that a preview or a test never reads the user's rules.
@MainActor
final class MacAmbientEventDesk: ObservableObject {
    /// What the app does for a rule. Main thread.
    struct Doing {
        var banner: (AmbientEventFiring) -> Void = { _ in }
        var whisper: (AmbientEventFiring) -> Void = { _ in }
        var bookmark: (AmbientEventFiring) -> Void = { _ in }
        var hook: (AmbientEventFiring) -> Void = { _ in }
        /// Records a few seconds from the microphone: 16 kHz, or why it could not.
        var record: (@escaping (Result<[Float], AmbientEventStoreError>) -> Void) -> Void = { $0(.failure(.init("Not available."))) }
        var stopRecording: () -> Void = {}
    }

    @Published private(set) var content = AmbientEventStoreContent()
    @Published private(set) var compiler = AmbientEventRuleCompiler()
    @Published var problem: String?
    /// Privacy Lock or the Ambient Vault is on.
    @Published private(set) var isLocked = false

    private(set) var runtime: MacAmbientEventRuntime?
    private let hub: MacAmbientEventHub
    private var store: AmbientEventRuleStore?
    private var doing = Doing()

    nonisolated init(hub: MacAmbientEventHub = MacAmbientEventHub()) { self.hub = hub }

    @discardableResult
    func start(
        store: AmbientEventRuleStore = AmbientEventRuleStore(url: Paths.ambientEvents, keys: MacAmbientEventKeys()),
        judge: any AmbientEventJudge, privacy: @escaping @Sendable () -> AmbientEventPrivacy, doing: Doing,
        onLiveWordsWanted: @escaping @Sendable (Bool) -> Void = { _ in }
    ) -> MacAmbientEventRuntime {
        self.store = store
        self.doing = doing
        hub.start()
        let runtime = MacAmbientEventRuntime(
            store: store, judge: judge, privacy: privacy,
            onContent: { [weak self] content in DispatchQueue.main.async { MainActor.assumeIsolated { self?.show(content) } } },
            deliver: { [weak self] firing in DispatchQueue.main.async { MainActor.assumeIsolated { self?.perform(firing) } } })
        runtime.onLiveWordsWanted = onLiveWordsWanted
        self.runtime = runtime
        DispatchQueue.global(qos: .utility).async {
            try? store.removeOld()
            runtime.start()
        }
        return runtime
    }

    func stop() { hub.stop() }

    private func show(_ new: AmbientEventStoreContent) { if content != new { content = new } }

    // MARK: - When One Fires

    private func perform(_ firing: AmbientEventFiring) {
        // Which kind, never what.
        Log.info("ambient event: \(firing.kind.rawValue) \(firing.stage.rawValue)")
        guard firing.stage != .withdrawn else { return Self.withdraw(firing) }
        for action in firing.actions {
            // The engine sees to it. Here it is seen to again: nothing unconfirmed leaves Yap.
            if action.isExternal, firing.stage != .confirmed { continue }
            switch action {
            case .notify: Self.notify(firing)
            case .liveActivityBanner: doing.banner(firing)
            case .airpodsWhisper: doing.whisper(firing)
            case .bookmarkMoment: doing.bookmark(firing)
            case .hook: doing.hook(firing)
            case .agentWake: hub.publish(firing)
            }
        }
    }

    private static let prefix = "yap.ambient-event."
    private static var isApp: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    private static func notify(_ firing: AmbientEventFiring) {
        guard isApp else { return }
        let content = UNMutableNotificationContent()
        content.title = firing.title
        content.body = firing.body
        content.sound = .default
        content.threadIdentifier = prefix + firing.ruleID
        let request = UNNotificationRequest(identifier: prefix + firing.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        // Not allowed, it goes nowhere.
        UNUserNotificationCenter.current().add(request)
    }

    private static func withdraw(_ firing: AmbientEventFiring) {
        guard isApp else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [prefix + firing.id])
    }

    // MARK: - The Sheet

    /// Reads who is known by voice. Off the main thread: it is a file of its own.
    func opened() {
        problem = nil
        guard store != nil else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let compiler = MacAmbientEventPeople.compiler(), isLocked = JournalCLI.isPrivacyLocked()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.compiler = compiler
                    self.isLocked = isLocked
                }
            }
        }
    }

    /// The user is in Yap and says so: that is the approval.
    @discardableResult
    func save(_ rule: AmbientEventRule, template: AmbientSoundTemplate? = nil) -> Bool {
        change { try $0.saveApproved(rule, template: template) }
    }

    func approve(_ rule: AmbientEventRule) { change { try $0.approve(rule) } }
    func reject(_ rule: AmbientEventRule) { change { try $0.reject(id: rule.id) } }
    func remove(_ rule: AmbientEventRule) { change { try $0.remove(id: rule.id) } }

    @discardableResult
    private func change(_ body: (AmbientEventRuleStore) throws -> Any) -> Bool {
        guard let store else { return false }
        problem = nil
        do {
            _ = try body(store)
            runtime?.reload()
            return true
        } catch {
            problem = error.localizedDescription
            runtime?.reload()
            return false
        }
    }

    // MARK: - Recording a Sound

    func record(_ done: @escaping (Result<[Float], AmbientEventStoreError>) -> Void) { doing.record(done) }
    func stopRecording() { doing.stopRecording() }

    nonisolated static func enroll(_ clips: [[Float]]) async -> Result<AmbientSoundEnrollment, AmbientEventStoreError> {
        await Task.detached(priority: .userInitiated) {
            defer { MacAmbientEventRuntime.detector.unload() }
            do {
                return .success(try AmbientSoundTemplateMatcher.enroll(clips: clips) { MacAmbientEventRuntime.detector.features(samples16k: $0) })
            } catch { return .failure(.init(error.localizedDescription)) }
        }.value
    }

    /// For previews and tests.
    func setPreview(_ content: AmbientEventStoreContent, compiler: AmbientEventRuleCompiler = AmbientEventRuleCompiler()) {
        self.content = content
        self.compiler = compiler
    }
}
