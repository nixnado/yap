import AVFoundation
import Combine
import Foundation
import WatchConnectivity
import YapCore
import YapMesh

/// iPhone companion service for `alo` on Apple Watch (`YapAppleWatch`).
///
/// Privacy Lock & Ghost Mode invariants:
/// - Fail-closed: always re-reads `app.isPrivacyLockOnOrUnknown || app.store.loadPrivacyLockEnabled()`.
/// - Whenever locked, pushes a scrubbed empty `YapAppleWatchWire.State`, blocks all capture/read commands
///   (only allowing `requestState`, `engagePrivacyLock`, `strikeThat`, and `stopSpeaking`), and deletes
///   any incoming `.m4a` watch audio immediately without transcribing.
/// - Never logs transcripts, personal notes, or secrets.
@MainActor
final class YapAppleWatchService: NSObject, ObservableObject {
    @Published private(set) var isPaired = false
    @Published private(set) var isWatchAppInstalled = false
    @Published private(set) var isReachable = false
    @Published private(set) var lastMotionState: YapAppleWatchWire.MotionState = .unknown
    @Published private(set) var lastBatteryPercent: Int?

    private unowned let app: YapAppModel
    private var observations: Set<AnyCancellable> = []
    private var latestCatchUp: YapAppleWatchWire.CatchUpPayload?
    private var latestMakimaReply: YapAppleWatchWire.MakimaReplyPayload?
    private var pendingMakimaQuestion: (id: Data, question: String)?
    private var isMakimaThinking = false
    private var pushDebounceTask: Task<Void, Never>?
    private var makimaWatchTask: Task<Void, Never>?
    private var catchUpTask: Task<Void, Never>?
    private var audioTask: Task<Void, Never>?
    private var backgroundHold: YapBackgroundHold?

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    init(app: YapAppModel) {
        self.app = app
        super.init()
        activateSession()
        observeAppState()
    }

    private func activateSession() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    private func observeAppState() {
        Publishers.MergeMany(
            app.$isAmbientListening.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$activeMeeting.map { $0 != nil }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$watchHold.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$isAmbientFlipPaused.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$isGhostPaused.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.ghost.$state.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.speechService.$isSpeakingCatchUp.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.speechService.$isAmbientCapturing.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$turns.map(\.count).removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$bookmarks.map(\.count).removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            self?.scheduleStatePush()
        }
        .store(in: &observations)
    }

    // MARK: - Lifecycle & Privacy

    private var isLockedFailClosed: Bool {
        app.isPrivacyLockOnOrUnknown || app.store.loadPrivacyLockEnabled()
    }

    private var isGhostActive: Bool {
        app.ghost.isOn || app.isGhostPaused || app.store.ghostModeIfKnown() != false
    }

    func lockChanged() {
        if isLockedFailClosed {
            latestCatchUp = nil
            latestMakimaReply = nil
            pendingMakimaQuestion = nil
            isMakimaThinking = false
            makimaWatchTask?.cancel()
            makimaWatchTask = nil
            catchUpTask?.cancel()
            catchUpTask = nil
            audioTask?.cancel()
            audioTask = nil
            backgroundHold = nil
        }
        pushStateNow(liveIfReachable: true)
    }

    func appCameForward() {
        refreshSessionFlags()
        pushStateNow(liveIfReachable: false)
    }

    func takeBack(since cutoff: Date) {
        if let catchUp = latestCatchUp, Date(timeIntervalSince1970: catchUp.generatedAt) >= cutoff {
            latestCatchUp = nil
        }
        if let reply = latestMakimaReply, Date(timeIntervalSince1970: reply.generatedAt) >= cutoff {
            latestMakimaReply = nil
        }
        scheduleStatePush()
    }

    // MARK: - State Snapshot

    func buildState(statusNote: String? = nil) -> YapAppleWatchWire.State {
        let locked = isLockedFailClosed
        let ghostOn = app.ghost.isOn
        let ghostPaused = app.isGhostPaused
        let now = Date()

        if locked {
            return YapAppleWatchWire.State(
                isPrivacyLocked: true,
                isGhostModeOn: ghostOn,
                isGhostPaused: ghostPaused,
                isAmbientListening: false,
                isAmbientPaused: false,
                isMeetingRecording: false,
                isSpeakingCatchUp: false,
                todayMomentsCount: 0,
                todayMarksCount: 0,
                recentMoments: [],
                latestCatchUp: nil,
                latestMakimaReply: nil,
                isMakimaThinking: false,
                aloDisplayName: nil,
                statusNote: nil,
                updatedAt: now.timeIntervalSince1970
            )
        }

        let startOfDay = Calendar.current.startOfDay(for: now)
        let todayTurns = app.turns.filter { $0.timestamp >= startOfDay && $0.duplicateOfTurnID == nil }
        let todayBookmarks = app.bookmarks.filter { $0.timestamp >= startOfDay }

        let recent: [YapAppleWatchWire.MomentPreview] = todayTurns
            .sorted { $0.timestamp > $1.timestamp }
            .prefix(8)
            .map { turn in
                let isMarked = todayBookmarks.contains { abs($0.timestamp.timeIntervalSince(turn.timestamp)) <= 15 }
                let trimmed = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let snippet = trimmed.count > 140 ? String(trimmed.prefix(137)) + "…" : trimmed
                let speaker = turn.speaker.trimmingCharacters(in: .whitespacesAndNewlines)
                return YapAppleWatchWire.MomentPreview(
                    id: turn.id.uuidString,
                    timeLabel: Self.timeFormatter.string(from: turn.timestamp),
                    speaker: speaker.isEmpty ? nil : speaker,
                    snippet: snippet,
                    isMarked: isMarked
                )
            }

        let displayName = app.yapper.snapshot.card?.name

        return YapAppleWatchWire.State(
            isPrivacyLocked: false,
            isGhostModeOn: ghostOn,
            isGhostPaused: ghostPaused,
            isAmbientListening: app.isAmbientListening,
            isAmbientPaused: app.isAmbientPaused,
            isMeetingRecording: app.activeMeeting != nil,
            isSpeakingCatchUp: app.speechService.isSpeakingCatchUp,
            todayMomentsCount: todayTurns.count,
            todayMarksCount: todayBookmarks.count,
            recentMoments: recent,
            latestCatchUp: latestCatchUp,
            latestMakimaReply: latestMakimaReply,
            isMakimaThinking: isMakimaThinking,
            aloDisplayName: displayName,
            statusNote: statusNote,
            updatedAt: now.timeIntervalSince1970
        )
    }

    private func scheduleStatePush() {
        pushDebounceTask?.cancel()
        pushDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.pushStateNow(liveIfReachable: true)
        }
    }

    private func pushStateNow(liveIfReachable: Bool, statusNote: String? = nil) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        refreshSessionFlags()
        guard session.isPaired, session.isWatchAppInstalled else { return }

        let state = buildState(statusNote: statusNote).scrubbedForPrivacyLock()
        guard let payload = YapAppleWatchWire.stateContextDictionary(state) else { return }
        try? session.updateApplicationContext(payload)
        if liveIfReachable && session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    private func refreshSessionFlags() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        isPaired = session.isPaired
        isWatchAppInstalled = session.isWatchAppInstalled
        isReachable = session.isReachable
    }

    // MARK: - Command Handling

    private func handleCommand(_ command: YapAppleWatchWire.Command, isOfflineDelivery: Bool) -> YapAppleWatchWire.Reply {
        let locked = isLockedFailClosed
        if locked && !command.allowedWhilePrivacyLocked {
            pushStateNow(liveIfReachable: false)
            return YapAppleWatchWire.Reply(
                ok: false,
                feedback: "Privacy Lock is on",
                state: buildState()
            )
        }

        switch command {
        case .requestState:
            return YapAppleWatchWire.Reply(ok: true, feedback: nil, state: buildState())

        case .engagePrivacyLock:
            app.setPrivacyLockEnabled(true)
            return YapAppleWatchWire.Reply(ok: true, feedback: "alo locked", state: buildState())

        case .stopSpeaking:
            app.speechService.stopReadAloud()
            return YapAppleWatchWire.Reply(ok: true, feedback: "Stopped speaking", state: buildState())

        case .strikeThat(let seconds, let timestamp):
            let clamped = max(5, min(seconds, 600))
            let end = Date(timeIntervalSince1970: timestamp)
            let start = end.addingTimeInterval(-clamped)
            app.strike(from: start, to: end)
            app.forgetJots(from: start, to: end)
            takeBack(since: start)
            YapHaptics.light()
            return YapAppleWatchWire.Reply(ok: true, feedback: "Struck last \(Int(clamped))s", state: buildState())

        case .mark(let timestamp):
            let at = Date(timeIntervalSince1970: timestamp)
            let ok = app.markFromWatch(at: at, isLate: isOfflineDelivery)
            if ok { YapHaptics.light() }
            return YapAppleWatchWire.Reply(
                ok: ok,
                feedback: ok ? "Moment marked" : "Could not mark",
                state: buildState()
            )

        case .toggleAmbient:
            app.toggleAmbientListening()
            let nowListening = app.isAmbientListening
            return YapAppleWatchWire.Reply(
                ok: true,
                feedback: nowListening ? "Listening started" : "Listening paused",
                state: buildState()
            )

        case .toggleGhost:
            let next = !app.ghost.isOn
            app.ghost.set(next)
            return YapAppleWatchWire.Reply(
                ok: true,
                feedback: next ? "Ghost Mode on" : "Ghost Mode off",
                state: buildState()
            )

        case .requestCatchUp(let minutes):
            runCatchUpForWatch(minutes: minutes)
            return YapAppleWatchWire.Reply(
                ok: true,
                feedback: "Summarizing \(minutes)m…",
                state: buildState()
            )

        case .askMakima(let question, _):
            askMakimaFromWatch(question: question)
            return YapAppleWatchWire.Reply(
                ok: true,
                feedback: "Asking Makima…",
                state: buildState()
            )

        case .quickJotText(let text, let startedAt, let duration):
            guard !isGhostActive else {
                return YapAppleWatchWire.Reply(ok: false, feedback: "Ghost Mode is on", state: buildState())
            }
            let start = Date(timeIntervalSince1970: startedAt)
            let interval = DateInterval(start: start, duration: max(0.5, duration))
            app.keepJot(text, said: interval)
            return YapAppleWatchWire.Reply(ok: true, feedback: "Note saved", state: buildState())

        case .sensorContext(let motion, let batteryPercent, _):
            guard !isGhostActive else {
                return YapAppleWatchWire.Reply(ok: true, feedback: nil, state: nil)
            }
            lastMotionState = motion
            if let batteryPercent { lastBatteryPercent = batteryPercent }
            YapDiagnosticLog.shared.log(.watch, "apple_watch.sensor", fields: [
                "motion": motion.rawValue,
                "battery": batteryPercent.map(String.init) ?? "unknown"
            ])
            return YapAppleWatchWire.Reply(ok: true, feedback: nil, state: nil)
        }
    }

    // MARK: - Catch-Up & Makima Execution

    private func runCatchUpForWatch(minutes: Int) {
        catchUpTask?.cancel()
        let window: YapCatchUpWindow
        if minutes <= 5 {
            window = .fiveMinutes
        } else if minutes <= 10 {
            window = .tenMinutes
        } else {
            window = .fifteenMinutes
        }

        let turnsSnapshot = app.turns
        catchUpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard !self.isLockedFailClosed else { return }
            let summary = await self.app.recapEngine.summarizeAsync(
                turns: turnsSnapshot,
                window: window,
                privacyLockEnabled: false
            )
            guard !Task.isCancelled, !self.isLockedFailClosed else { return }
            if summary.isEmpty {
                self.latestCatchUp = YapAppleWatchWire.CatchUpPayload(
                    windowMinutes: window.minutes,
                    headline: "Quiet \(window.shortLabel)",
                    bullets: ["Nothing spoken in the last \(window.displayTitle)."],
                    generatedAt: Date().timeIntervalSince1970
                )
            } else {
                self.latestCatchUp = YapAppleWatchWire.CatchUpPayload(
                    windowMinutes: window.minutes,
                    headline: summary.headline,
                    bullets: Array(summary.bullets.prefix(4)),
                    generatedAt: summary.generatedAt.timeIntervalSince1970
                )
            }
            self.pushStateNow(liveIfReachable: true)
        }
    }

    private func askMakimaFromWatch(question: String) {
        guard !isLockedFailClosed else { return }
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        app.chats.makima.chat.open()
        guard let questionID = app.chats.makima.chat.ask(trimmed) else { return }

        pendingMakimaQuestion = (id: questionID, question: trimmed)
        isMakimaThinking = true
        pushStateNow(liveIfReachable: true)

        makimaWatchTask?.cancel()
        makimaWatchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let chat = self.app.chats.makima.chat
            let deadline = Date().addingTimeInterval(45)
            while !Task.isCancelled && Date() < deadline {
                if self.isLockedFailClosed {
                    self.isMakimaThinking = false
                    self.pushStateNow(liveIfReachable: true)
                    return
                }
                let result = chat.replyTurn(for: questionID)
                if let turn = result.turn, !result.isStreaming {
                    let answerText = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.latestMakimaReply = YapAppleWatchWire.MakimaReplyPayload(
                        question: trimmed,
                        answer: answerText.isEmpty ? "No matching moments found." : String(answerText.prefix(520)),
                        by: turn.by,
                        generatedAt: Date().timeIntervalSince1970
                    )
                    self.isMakimaThinking = false
                    self.pendingMakimaQuestion = nil
                    self.pushStateNow(liveIfReachable: true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard !Task.isCancelled else { return }
            let fallback = chat.replyTurn(for: questionID).turn?.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let fallback, !fallback.isEmpty, !self.isLockedFailClosed {
                self.latestMakimaReply = YapAppleWatchWire.MakimaReplyPayload(
                    question: trimmed,
                    answer: String(fallback.prefix(520)),
                    by: nil,
                    generatedAt: Date().timeIntervalSince1970
                )
            }
            self.isMakimaThinking = false
            self.pendingMakimaQuestion = nil
            self.pushStateNow(liveIfReachable: true)
        }
    }

    // MARK: - Audio File Transfer Processing (16 kHz Parakeet / Local ASR)

    private func handleIncomingAudioFile(at tempCopyURL: URL, metadata: [String: Any]) {
        // Re-check fail-closed privacy & ghost gates before touching audio.
        guard !isLockedFailClosed, !isGhostActive else {
            try? FileManager.default.removeItem(at: tempCopyURL)
            pushStateNow(liveIfReachable: true)
            return
        }

        let kindRaw = (metadata[YapAppleWatchWire.transferKindKey] as? String) ?? YapAppleWatchWire.AudioTransferKind.jot.rawValue
        let kind = YapAppleWatchWire.AudioTransferKind(rawValue: kindRaw) ?? .jot
        let startedAtTS = (metadata[YapAppleWatchWire.transferStartedAtKey] as? TimeInterval) ?? Date().timeIntervalSince1970
        let duration = max(0.5, (metadata[YapAppleWatchWire.transferDurationKey] as? TimeInterval) ?? 2.0)

        backgroundHold = YapBackgroundHold(name: "alo Apple Watch voice note")
        let preferredEngine = app.settings.speechEngine

        audioTask = Task { @MainActor [weak self] in
            defer {
                try? FileManager.default.removeItem(at: tempCopyURL)
            }
            guard let self else { return }
            defer { self.backgroundHold = nil }

            guard !self.isLockedFailClosed, !self.isGhostActive else { return }

            let samples: [Float] = await Task.detached(priority: .userInitiated) {
                Self.decodeAudioTo16kMono(url: tempCopyURL)
            }.value

            guard !Task.isCancelled, !self.isLockedFailClosed, !self.isGhostActive, !samples.isEmpty else {
                self.pushStateNow(liveIfReachable: true)
                return
            }

            let transcribed = await self.app.speechService.readJot(samples, preferred: preferredEngine)
            guard !Task.isCancelled, !self.isLockedFailClosed, !self.isGhostActive else { return }

            guard let words = transcribed?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else {
                self.isMakimaThinking = false
                self.pushStateNow(liveIfReachable: true, statusNote: "Nothing heard")
                return
            }

            switch kind {
            case .jot:
                let interval = DateInterval(start: Date(timeIntervalSince1970: startedAtTS), duration: duration)
                self.app.keepJot(words, said: interval)
                self.pushStateNow(liveIfReachable: true, statusNote: "Voice note saved")
            case .makima:
                self.askMakimaFromWatch(question: words)
            }
        }
    }

    private nonisolated static func decodeAudioTo16kMono(url: URL) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let inputFormat = file.processingFormat
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else { return [] }

        let inputFrames = AVAudioFrameCount(file.length)
        guard inputFrames > 0, let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: inputFrames) else {
            return []
        }
        do {
            try file.read(into: inputBuffer)
        } catch {
            return []
        }

        if inputFormat.sampleRate == 16_000,
           inputFormat.channelCount == 1,
           inputFormat.commonFormat == .pcmFormatFloat32,
           let channelData = inputBuffer.floatChannelData?[0] {
            return Array(UnsafeBufferPointer(start: channelData, count: Int(inputBuffer.frameLength)))
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else { return [] }
        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(inputBuffer.frameLength) * ratio) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            return []
        }

        var error: NSError?
        var provided = false
        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .endOfStream
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        guard status != .error, error == nil, let channelData = outputBuffer.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channelData, count: Int(outputBuffer.frameLength)))
    }
}

extension YapAppleWatchService: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshSessionFlags()
            self.pushStateNow(liveIfReachable: false)
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in
            self?.refreshSessionFlags()
            self?.pushStateNow(liveIfReachable: false)
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in
            self?.refreshSessionFlags()
            self?.pushStateNow(liveIfReachable: true)
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        guard let command = YapAppleWatchWire.decodeCommand(from: message) else {
            replyHandler([:])
            return
        }
        Task { @MainActor [weak self] in
            guard let self else {
                replyHandler([:])
                return
            }
            let reply = self.handleCommand(command, isOfflineDelivery: false)
            replyHandler(YapAppleWatchWire.replyDictionary(reply) ?? [:])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let command = YapAppleWatchWire.decodeCommand(from: userInfo) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = self.handleCommand(command, isOfflineDelivery: true)
            self.pushStateNow(liveIfReachable: false)
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // WatchConnectivity deletes `file.fileURL` as soon as this callback returns; copy into a
        // short-lived temporary file before hopping onto the MainActor.
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("alo-watch-in-\(UUID().uuidString).m4a")
        do {
            try FileManager.default.copyItem(at: file.fileURL, to: tempCopy)
        } catch {
            return
        }
        let metadata = file.metadata ?? [:]
        Task { @MainActor [weak self] in
            guard let self else {
                try? FileManager.default.removeItem(at: tempCopy)
                return
            }
            self.handleIncomingAudioFile(at: tempCopy, metadata: metadata)
        }
    }
}
