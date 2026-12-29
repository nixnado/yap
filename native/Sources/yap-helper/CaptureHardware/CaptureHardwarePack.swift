import AppKit
import Foundation

/// Pack 2, Capture Hardware: slides caught from a window during a meeting, pedals and controllers,
/// whom a recording hears, and the offer to record a call.
///
/// Main thread, like every pack, which is what makes the `Sendable` claim hold: what is told on another
/// thread is handed over to the main one before anything here is touched.
final class CaptureHardwarePack: MacSystemPack, @unchecked Sendable {
    private let slides = SlideCatcher.shared
    private let triggers = HardwareTriggers.shared
    private let callPanel = CallRecordPanel()
    private var callPrompter: CallRecordPrompter?
    private var callWatcher: CallWatcher?
    private var offersCalls = false
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    func install(_ actions: MacSystemActions, config: Config) {
        slides.environment = SlideEnvironment(
            pass: actions.privacyPass,
            meeting: { MeetingCaptureSignal.shared.live },
            seconds: { MeetingCaptureSignal.shared.seconds },
            excludedApps: { AudioCapturePolicy.shared.rules.excluded },
            isScreenAsleep: { Self.isScreenAsleep },
            read: { try ScanText.recognize($0).joined(separator: "\n") },
            notify: { title, detail in actions.notify("rectangle.on.rectangle", title, detail) })
        if #available(macOS 15.2, *) { slides.source = SystemSlideSource() }
        MeetingCaptureSignal.shared.listen { [weak self] in
            // Later in any case: the meeting is in the middle of starting.
            DispatchQueue.main.async { self?.callPrompter?.conditionsChanged() }
            // On the main thread, where a meeting is paused and stopped, the capture has ended on return.
            if Thread.isMainThread { return SlideCatcher.shared.conditionsChanged() }
            DispatchQueue.main.async { SlideCatcher.shared.conditionsChanged() }
        }
        triggers.start(actions)
        watchCalls(actions)
        apply(config)

        let workspace = NSWorkspace.shared.notificationCenter
        watch(workspace, NSWorkspace.screensDidSleepNotification) { $0.nobodyIsHere(.screenAsleep) }
        watch(workspace, NSWorkspace.willSleepNotification) { $0.nobodyIsHere(.screenAsleep) }
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.nobodyIsHere(.locked) }
        watch(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")) { $0.nobodyIsHere(.locked) }
        // A recording whose sealing was cut short before its slides were.
        DispatchQueue.global(qos: .utility).async {
            let swept = AmbientLocalAttachmentStore.sweepSealedSlides()
            guard let message = Self.message(swept) else { return }
            DispatchQueue.main.async { actions.notify("exclamationmark.triangle.fill", message.title, message.detail) }
        }
    }

    private static var isScreenAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    private func watchCalls(_ actions: MacSystemActions) {
        let prompter = CallRecordPrompter(.init(
            isRecording: actions.isRecordingMeeting,
            meeting: { MeetingCaptureSignal.shared.live?.id },
            mayOffer: { [weak self] in self?.offersCalls == true && !Self.isScreenAsleep && actions.meetingGate().mayStart },
            mayAsk: { !Self.isScreenAsleep && !actions.meetingGate().isLocked },
            // Asks `meetingGate` once more, right before it records.
            startRecording: { _ = actions.startMeeting() },
            stopRecording: {
                // Before it stops: that one had nothing in it is the better thing to be told.
                actions.notify("stop.circle.fill", "Recording stopped", "Your call ended")
                actions.stopMeeting()
            },
            askToEnd: { [weak self] app in
                self?.callPanel.show(
                    app, .ending, onNo: { self?.callPrompter?.keepRecording() }, onYes: { self?.callPrompter?.stopNow() })
            },
            // A recording that is paused hears nobody, whoever speaks.
            isHeard: { MeetingCaptureSignal.shared.live?.isPaused == true || MeetingCaptureSignal.shared.quietSeconds.map { $0 < 2 } ?? true },
            follow: { [weak self] in self?.callWatcher?.follow($0) },
            show: { [weak self] offer in
                self?.callPanel.show(
                    offer.app, .record, onNo: { self?.callPrompter?.dismiss() }, onYes: { self?.callPrompter?.record(offer) })
            },
            hide: { [weak self] in self?.callPanel.hide() },
            lookAgain: { [weak self] in self?.callWatcher?.look(after: $0) }))
        callPrompter = prompter
        // What was on its way when it was switched off is not looked at.
        callWatcher = CallWatcher { [weak self] sighting in
            guard let self, self.offersCalls else { return }
            self.callPrompter?.saw(sighting)
        }
    }

    private func offerCalls(_ on: Bool) {
        guard offersCalls != on else { return }
        offersCalls = on
        if on {
            callWatcher?.start()
        } else {
            callWatcher?.stop()
            callPrompter?.reset()
        }
    }

    /// What to say of slides that could not be sealed. Nothing when all were.
    static func message(_ swept: AmbientLocalAttachmentStore.SlideSweep) -> (title: String, detail: String)? {
        if swept.readable > 0 {
            return ("A locked recording has readable slides", "alo could neither encrypt nor delete \(swept.readable) of them")
        }
        if swept.isUnread {
            return ("Slides of locked recordings were not checked", "alo could not read its attachments folder")
        }
        if swept.unplaced > 0 {
            return ("A locked recording may have readable slides", "alo can’t tell whose \(swept.unplaced) of its attachments are")
        }
        guard swept.removed > 0 else { return nil }
        return ("Slides of a locked recording were deleted", "alo could not encrypt \(swept.removed) of them")
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ then: @escaping (CaptureHardwarePack) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            if let self { then(self) }
        }
        observers.append((center, token))
    }

    private func nobodyIsHere(_ end: SlideCatcher.End) {
        slides.stop(end)
        triggers.letGo()
        callPrompter?.dismiss()
    }

    func configChanged(from old: Config, to new: Config) { apply(new) }

    private func apply(_ config: Config) {
        let hardware = config.system.captureHardware
        AudioCapturePolicy.shared.set(AudioCaptureRules(
            excluded: config.ambientExcludedApps, callsAlone: hardware.recordsCallsAlone,
            muted: hardware.mutedWhileRecording))
        triggers.apply(hardware, isPaused: config.paused)
        offerCalls(hardware.offersToRecordCalls)
        callPrompter?.conditionsChanged()
        slides.conditionsChanged()
    }

    func privacyClosed() {
        slides.stop(.locked)
        callPrompter?.dismiss()
    }

    func shutdown() {
        slides.stop(.asked)
        slides.source = nil
        MeetingCaptureSignal.shared.listen(nil)
        triggers.shutdown()
        offerCalls(false)
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
    }
}
