import Combine
import Foundation
import WatchConnectivity
import WatchKit

/// Watch-side `WCSession` bridge to the companion iPhone `alo` app.
///
/// - Fail-closed Privacy Lock: starts locked until the iPhone confirms unlocked state, and scrubs all
///   in-memory moments, Catch-Up summaries, and Makima answers the instant lock engages.
/// - Offline resilient: Mark and Strike commands fall back to `transferUserInfo`; voice recordings
///   use `transferFile`, so they survive disconnects and deliver automatically when iPhone is back in range.
@MainActor
final class WatchSessionManager: NSObject, ObservableObject {
    @Published private(set) var state: YapAppleWatchWire.State = .lockedDefault
    @Published private(set) var isReachable = false
    @Published private(set) var isActivated = false
    @Published private(set) var pendingTransfers = 0
    @Published private(set) var toastMessage: String?
    @Published private(set) var isWaitingForCatchUp = false
    @Published private(set) var isWaitingForMakima = false

    let recorder = WatchAudioRecorder()
    let sensors = WatchSensorMonitor()

    private var toastClearTask: Task<Void, Never>?
    private var outstandingFileURLs: [URL] = []

    override init() {
        super.init()
        recorder.onRecordingCompleted = { [weak self] url, mode, startedAt, duration in
            self?.handleCompletedRecording(url: url, mode: mode, startedAt: startedAt, duration: duration)
        }
        sensors.onContextChanged = { [weak self] motion, battery in
            self?.sendSensorContext(motion: motion, battery: battery)
        }
        activate()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func requestFreshState() {
        send(.requestState, offlineQueue: false, feedbackOnQueue: nil)
    }

    func markMoment() {
        guard !state.isPrivacyLocked else {
            showToast("Unlock alo on iPhone first", haptic: .failure)
            return
        }
        send(
            .mark(timestamp: Date().timeIntervalSince1970),
            offlineQueue: true,
            feedbackOnQueue: "Mark queued for iPhone"
        )
        WKInterfaceDevice.current().play(.success)
    }

    func strikeLast(seconds: TimeInterval = 30) {
        send(
            .strikeThat(seconds: seconds, timestamp: Date().timeIntervalSince1970),
            offlineQueue: true,
            feedbackOnQueue: "Strike \(Int(seconds))s queued"
        )
        WKInterfaceDevice.current().play(.directionDown)
    }

    func toggleAmbient() {
        guard !state.isPrivacyLocked else {
            showToast("Unlock alo on iPhone first", haptic: .failure)
            return
        }
        send(.toggleAmbient, offlineQueue: false, feedbackOnQueue: nil)
        WKInterfaceDevice.current().play(.click)
    }

    func toggleGhost() {
        guard !state.isPrivacyLocked else {
            showToast("Unlock alo on iPhone first", haptic: .failure)
            return
        }
        if !state.isGhostModeOn {
            recorder.cancelAndDiscard()
        }
        send(.toggleGhost, offlineQueue: false, feedbackOnQueue: nil)
        WKInterfaceDevice.current().play(.click)
    }

    func engagePrivacyLock() {
        // Optimistically scrub and halt capture immediately on wrist.
        recorder.cancelAndDiscard()
        state = state.scrubbedForPrivacyLock()
        state.isPrivacyLocked = true
        state = state.scrubbedForPrivacyLock()
        sensors.updatePrivacyGate(isLocked: true, isGhost: state.isGhostModeOn)
        send(.engagePrivacyLock, offlineQueue: true, feedbackOnQueue: "Lock queued")
        showToast("alo locked", haptic: .notification)
    }

    func stopSpeaking() {
        send(.stopSpeaking, offlineQueue: false, feedbackOnQueue: nil)
        WKInterfaceDevice.current().play(.click)
    }

    func requestCatchUp(minutes: Int) {
        guard !state.isPrivacyLocked else {
            showToast("Unlock alo on iPhone first", haptic: .failure)
            return
        }
        guard isReachable else {
            showToast("Bring iPhone nearby", haptic: .failure)
            return
        }
        isWaitingForCatchUp = true
        send(.requestCatchUp(minutes: minutes), offlineQueue: false, feedbackOnQueue: nil)
        WKInterfaceDevice.current().play(.click)
    }

    func askMakima(question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !state.isPrivacyLocked else {
            showToast("Unlock alo on iPhone first", haptic: .failure)
            return
        }
        guard isReachable else {
            showToast("Bring iPhone nearby", haptic: .failure)
            return
        }
        isWaitingForMakima = true
        send(.askMakima(question: trimmed, requestID: UUID().uuidString), offlineQueue: false, feedbackOnQueue: nil)
        WKInterfaceDevice.current().play(.click)
    }

    func sendDictatedJot(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !state.isPrivacyLocked else {
            showToast("Unlock alo on iPhone first", haptic: .failure)
            return
        }
        let now = Date().timeIntervalSince1970
        send(
            .quickJotText(text: trimmed, startedAt: now, duration: 2.0),
            offlineQueue: true,
            feedbackOnQueue: "Note queued for iPhone"
        )
        WKInterfaceDevice.current().play(.success)
    }

    func startVoiceNote() {
        guard !state.isPrivacyLocked else {
            showToast("Unlock alo on iPhone first", haptic: .failure)
            return
        }
        guard !state.isGhostModeOn && !state.isGhostPaused else {
            showToast("Ghost Mode is on", haptic: .failure)
            return
        }
        recorder.start(mode: .jot)
    }

    func startVoiceMakima() {
        guard !state.isPrivacyLocked else {
            showToast("Unlock alo on iPhone first", haptic: .failure)
            return
        }
        guard !state.isGhostModeOn && !state.isGhostPaused else {
            showToast("Ghost Mode is on", haptic: .failure)
            return
        }
        recorder.start(mode: .makima)
    }

    private func sendSensorContext(motion: YapAppleWatchWire.MotionState, battery: Int?) {
        guard !state.isPrivacyLocked, !state.isGhostModeOn, !state.isGhostPaused, isReachable else { return }
        send(
            .sensorContext(motion: motion, batteryPercent: battery, timestamp: Date().timeIntervalSince1970),
            offlineQueue: false,
            feedbackOnQueue: nil
        )
    }

    private func handleCompletedRecording(
        url: URL,
        mode: WatchAudioRecorder.Mode,
        startedAt: Date,
        duration: TimeInterval
    ) {
        guard !state.isPrivacyLocked, !state.isGhostModeOn, !state.isGhostPaused else {
            try? FileManager.default.removeItem(at: url)
            showToast("Discarded (Privacy active)", haptic: .failure)
            return
        }
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else {
            try? FileManager.default.removeItem(at: url)
            showToast("iPhone session not ready", haptic: .failure)
            return
        }

        let kind: YapAppleWatchWire.AudioTransferKind = (mode == .jot) ? .jot : .makima
        let metadata: [String: Any] = [
            YapAppleWatchWire.transferKindKey: kind.rawValue,
            YapAppleWatchWire.transferStartedAtKey: startedAt.timeIntervalSince1970,
            YapAppleWatchWire.transferDurationKey: duration,
            YapAppleWatchWire.transferRequestIDKey: UUID().uuidString
        ]
        WCSession.default.transferFile(url, metadata: metadata)
        outstandingFileURLs.append(url)
        refreshPendingTransferCount()

        if mode == .makima {
            isWaitingForMakima = true
            showToast("Sent to Makima…", haptic: .success)
        } else {
            showToast(isReachable ? "Sending voice note…" : "Queued for iPhone", haptic: .success)
        }
    }

    private func send(
        _ command: YapAppleWatchWire.Command,
        offlineQueue: Bool,
        feedbackOnQueue: String?
    ) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        guard let payload = YapAppleWatchWire.commandDictionary(command) else { return }

        if session.isReachable {
            session.sendMessage(
                payload,
                replyHandler: { [weak self] replyDict in
                    Task { @MainActor [weak self] in
                        self?.applyReply(replyDict)
                    }
                },
                errorHandler: { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isWaitingForCatchUp = false
                        self.isWaitingForMakima = false
                        if offlineQueue {
                            session.transferUserInfo(payload)
                            self.refreshPendingTransferCount()
                            if let feedbackOnQueue {
                                self.showToast(feedbackOnQueue, haptic: .click)
                            }
                        } else if case .requestState = command {
                            // Silent refresh failure
                        } else {
                            self.showToast("iPhone didn't respond", haptic: .failure)
                        }
                    }
                }
            )
        } else if offlineQueue {
            session.transferUserInfo(payload)
            refreshPendingTransferCount()
            if let feedbackOnQueue {
                showToast(feedbackOnQueue, haptic: .click)
            }
        } else if case .requestState = command {
            // Will pick up latest applicationContext automatically.
        } else {
            showToast("iPhone out of reach", haptic: .failure)
        }
    }

    private func applyReply(_ replyDict: [String: Any]) {
        guard let reply = YapAppleWatchWire.decodeReply(from: replyDict) else { return }
        if let newState = reply.state {
            applyState(newState)
        }
        if let feedback = reply.feedback, !feedback.isEmpty {
            showToast(feedback, haptic: reply.ok ? .success : .failure)
        }
    }

    private func applyState(_ incoming: YapAppleWatchWire.State) {
        let safe = incoming.scrubbedForPrivacyLock()
        let prevCatchUp = state.latestCatchUp?.generatedAt
        let prevMakima = state.latestMakimaReply?.generatedAt

        state = safe

        if safe.isPrivacyLocked || safe.isGhostModeOn || safe.isGhostPaused {
            recorder.cancelAndDiscard()
            isWaitingForCatchUp = false
            isWaitingForMakima = false
        }
        if safe.latestCatchUp?.generatedAt != prevCatchUp {
            isWaitingForCatchUp = false
        }
        if !safe.isMakimaThinking && safe.latestMakimaReply?.generatedAt != prevMakima {
            isWaitingForMakima = false
            WKInterfaceDevice.current().play(.notification)
        } else if !safe.isMakimaThinking {
            isWaitingForMakima = false
        }
        sensors.updatePrivacyGate(isLocked: safe.isPrivacyLocked, isGhost: safe.isGhostModeOn || safe.isGhostPaused)
    }

    private func refreshPendingTransferCount() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else {
            pendingTransfers = 0
            return
        }
        pendingTransfers = WCSession.default.outstandingFileTransfers.count
            + WCSession.default.outstandingUserInfoTransfers.count
    }

    private func showToast(_ message: String, haptic: WKHapticType?) {
        toastClearTask?.cancel()
        toastMessage = message
        if let haptic {
            WKInterfaceDevice.current().play(haptic)
        }
        toastClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled, let self, self.toastMessage == message else { return }
            self.toastMessage = nil
        }
    }
}

extension WatchSessionManager: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let reachable = session.isReachable
        let context = session.receivedApplicationContext
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isActivated = (activationState == .activated)
            self.isReachable = reachable
            if let decoded = YapAppleWatchWire.decodeState(from: context) {
                self.applyState(decoded)
            }
            self.refreshPendingTransferCount()
            if reachable {
                self.requestFreshState()
            }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isReachable = reachable
            self.refreshPendingTransferCount()
            if reachable {
                self.requestFreshState()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let decoded = YapAppleWatchWire.decodeState(from: applicationContext) else { return }
        Task { @MainActor [weak self] in
            self?.applyState(decoded)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let decoded = YapAppleWatchWire.decodeState(from: message) {
            Task { @MainActor [weak self] in
                self?.applyState(decoded)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let url = fileTransfer.file.fileURL
        let hadError = (error != nil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? FileManager.default.removeItem(at: url)
            self.outstandingFileURLs.removeAll { $0 == url }
            self.refreshPendingTransferCount()
            if hadError {
                self.isWaitingForMakima = false
                self.showToast("Transfer failed", haptic: .failure)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        Task { @MainActor [weak self] in
            self?.refreshPendingTransferCount()
        }
    }
}
