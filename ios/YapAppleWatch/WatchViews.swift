import SwiftUI
import WatchKit

private enum AloWatchPalette {
    static let cobalt = Color(red: 0.12, green: 0.43, blue: 1.0)
    static let indigo = Color(red: 0.24, green: 0.16, blue: 0.84)
    static let coral = Color(red: 1.0, green: 0.42, blue: 0.40)
    static let emerald = Color(red: 0.18, green: 0.82, blue: 0.56)
    static let amber = Color(red: 1.0, green: 0.68, blue: 0.24)

    static let signatureGradient = LinearGradient(
        colors: [cobalt, indigo, coral],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let recordGradient = LinearGradient(
        colors: [cobalt, indigo],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let recordingActiveGradient = LinearGradient(
        colors: [coral, Color(red: 0.88, green: 0.18, blue: 0.26)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

struct AloWatchRootView: View {
    @ObservedObject var session: WatchSessionManager
    @ObservedObject var recorder: WatchAudioRecorder
    @ObservedObject var sensors: WatchSensorMonitor
    @State private var selectedPage = 0

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedPage) {
                CaptureHomePage(session: session, recorder: recorder)
                    .tag(0)
                MakimaCatchUpPage(session: session, recorder: recorder)
                    .tag(1)
                TodayMomentsPage(session: session)
                    .tag(2)
                PrivacySensorsPage(session: session, sensors: sensors)
                    .tag(3)
            }
            .tabViewStyle(.verticalPage)

            if let toast = session.toastMessage {
                Text(toast)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(Capsule().stroke(AloWatchPalette.cobalt.opacity(0.6), lineWidth: 1))
                    )
                    .padding(.top, 2)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: session.toastMessage)
        .onAppear {
            session.requestFreshState()
            sensors.refreshBattery()
        }
    }
}

// MARK: - Page 1: Capture Home

private struct CaptureHomePage: View {
    @ObservedObject var session: WatchSessionManager
    @ObservedObject var recorder: WatchAudioRecorder

    private var state: YapAppleWatchWire.State { session.state }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                headerRow

                if recorder.isRecording {
                    activeRecordingCard
                } else {
                    primaryCaptureButton
                    quickActionRow
                    if state.isSpeakingCatchUp {
                        Button {
                            session.stopSpeaking()
                        } label: {
                            Label("Stop Catch-Up", systemImage: "speaker.slash.fill")
                                .font(.caption2.weight(.semibold))
                        }
                        .tint(AloWatchPalette.amber)
                    }
                    strikeButton
                }

                if let err = recorder.lastError {
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(AloWatchPalette.coral)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 10)
        }
        .containerBackground(for: .tabView) {
            ZStack {
                Color.black
                RadialGradient(
                    colors: [
                        (state.isPrivacyLocked ? AloWatchPalette.amber : AloWatchPalette.cobalt).opacity(0.28),
                        .clear
                    ],
                    center: .top,
                    startRadius: 8,
                    endRadius: 120
                )
            }
        }
    }

    private var headerRow: some View {
        HStack {
            Text("alo")
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundStyle(AloWatchPalette.signatureGradient)
            Spacer()
            statusPill
        }
    }

    private var statusPill: some View {
        let info = statusMeta
        return HStack(spacing: 4) {
            Circle()
                .fill(info.color)
                .frame(width: 6, height: 6)
            Text(info.title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(info.color.opacity(0.22)))
    }

    private var statusMeta: (title: String, color: Color) {
        if state.isPrivacyLocked { return ("Locked", AloWatchPalette.amber) }
        if state.isGhostModeOn || state.isGhostPaused { return ("Ghost", .purple) }
        if state.isMeetingRecording { return ("Meeting", AloWatchPalette.coral) }
        if state.isAmbientListening && !state.isAmbientPaused { return ("Listening", AloWatchPalette.emerald) }
        if state.isAmbientListening && state.isAmbientPaused { return ("Paused", AloWatchPalette.amber) }
        return (session.isReachable ? "Ready" : "Offline", AloWatchPalette.cobalt)
    }

    @ViewBuilder
    private var primaryCaptureButton: some View {
        let disabled = state.isPrivacyLocked || state.isGhostModeOn || state.isGhostPaused
        let button = Button {
            session.startVoiceNote()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: disabled ? "lock.fill" : "waveform.badge.mic")
                    .font(.system(size: 24, weight: .semibold))
                Text(disabled ? (state.isPrivacyLocked ? "Privacy Locked" : "Ghost Mode On") : "Voice Note")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(disabled ? AnyShapeStyle(Color.white.opacity(0.12)) : AnyShapeStyle(AloWatchPalette.recordGradient))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(disabled ? Color.white.opacity(0.14) : AloWatchPalette.coral.opacity(0.45), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)

        if #available(watchOS 11.0, *), !disabled {
            button.handGestureShortcut(.primaryAction)
        } else {
            button
        }
    }

    private var activeRecordingCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(AloWatchPalette.coral)
                    .frame(width: 8, height: 8)
                Text(recorder.activeMode == .makima ? "Asking Makima" : "Voice Note")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(formatDuration(recorder.elapsedSeconds))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(AloWatchPalette.coral)
            }

            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(recorder.meterBars.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(AloWatchPalette.signatureGradient)
                        .frame(width: 4, height: max(6, CGFloat(level) * 34))
                }
            }
            .frame(height: 36)
            .animation(.linear(duration: 0.08), value: recorder.meterBars)

            HStack(spacing: 8) {
                Button {
                    recorder.cancelAndDiscard()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .tint(.gray)

                stopDeliverButton
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(AloWatchPalette.coral.opacity(0.55), lineWidth: 1.2)
                )
        )
    }

    @ViewBuilder
    private var stopDeliverButton: some View {
        let button = Button {
            recorder.stopAndDeliver()
        } label: {
            Label("Send", systemImage: "arrow.up.circle.fill")
                .font(.caption.weight(.bold))
                .frame(maxWidth: .infinity)
        }
        .tint(AloWatchPalette.coral)

        if #available(watchOS 11.0, *) {
            button.handGestureShortcut(.primaryAction)
        } else {
            button
        }
    }

    private var quickActionRow: some View {
        HStack(spacing: 8) {
            Button {
                session.markMoment()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AloWatchPalette.coral)
                    Text("Mark")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.11)))
            }
            .buttonStyle(.plain)
            .disabled(state.isPrivacyLocked)

            Button {
                session.toggleAmbient()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: state.isAmbientListening ? "ear.fill" : "ear")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(state.isAmbientListening ? AloWatchPalette.emerald : AloWatchPalette.cobalt)
                    Text(state.isAmbientListening ? "Pause" : "Listen")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.11)))
            }
            .buttonStyle(.plain)
            .disabled(state.isPrivacyLocked || !session.isReachable)
        }
    }

    private var strikeButton: some View {
        Button {
            session.strikeLast(seconds: 30)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .foregroundStyle(AloWatchPalette.coral)
                Text("Strike Last 30s")
                    .font(.caption2.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Page 2: Makima & Catch-Up

private struct MakimaCatchUpPage: View {
    @ObservedObject var session: WatchSessionManager
    @ObservedObject var recorder: WatchAudioRecorder
    @State private var dictatedQuestion = ""

    private var state: YapAppleWatchWire.State { session.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Makima", systemImage: "sparkles")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(AloWatchPalette.signatureGradient)
                    Spacer()
                    if session.isWaitingForMakima || state.isMakimaThinking {
                        ProgressView()
                            .frame(width: 16, height: 16)
                    }
                }

                if state.isPrivacyLocked {
                    PrivacyLockedCard()
                } else {
                    if recorder.isRecording && recorder.activeMode == .makima {
                        Button {
                            recorder.stopAndDeliver()
                        } label: {
                            Label("Send Question", systemImage: "arrow.up.circle.fill")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .tint(AloWatchPalette.coral)
                    } else {
                        Button {
                            session.startVoiceMakima()
                        } label: {
                            Label("Ask by Voice", systemImage: "mic.fill")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .tint(AloWatchPalette.cobalt)
                        .disabled(state.isGhostModeOn || state.isGhostPaused || recorder.isRecording)
                    }

                    TextField("Dictate question…", text: $dictatedQuestion)
                        .font(.caption2)
                        .onSubmit {
                            let q = dictatedQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !q.isEmpty else { return }
                            dictatedQuestion = ""
                            session.askMakima(question: q)
                        }

                    if let reply = state.latestMakimaReply {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(reply.question)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Text(reply.answer)
                                .font(.caption2)
                                .foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            if let by = reply.by, !by.isEmpty {
                                Text("via \(by)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(AloWatchPalette.cobalt)
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.09)))
                    }

                    Divider().opacity(0.25)

                    HStack {
                        Text("Catch-Up")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if session.isWaitingForCatchUp {
                            ProgressView()
                                .frame(width: 14, height: 14)
                        }
                    }

                    HStack(spacing: 6) {
                        Button("5m") { session.requestCatchUp(minutes: 5) }
                            .font(.caption2.weight(.semibold))
                            .tint(AloWatchPalette.cobalt)
                        Button("15m") { session.requestCatchUp(minutes: 15) }
                            .font(.caption2.weight(.semibold))
                            .tint(AloWatchPalette.indigo)
                    }
                    .disabled(!session.isReachable)

                    if let catchUp = state.latestCatchUp {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(catchUp.windowMinutes)m · \(catchUp.headline)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AloWatchPalette.coral)
                            ForEach(catchUp.bullets.prefix(4), id: \.self) { bullet in
                                Text("• \(bullet)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
        }
        .containerBackground(for: .tabView) {
            LinearGradient(
                colors: [AloWatchPalette.indigo.opacity(0.32), .black],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - Page 3: Today's Moments

private struct TodayMomentsPage: View {
    @ObservedObject var session: WatchSessionManager

    private var state: YapAppleWatchWire.State { session.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Today")
                        .font(.headline.weight(.bold))
                    Spacer()
                    if !state.isPrivacyLocked {
                        Text("\(state.todayMomentsCount) · ★\(state.todayMarksCount)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AloWatchPalette.coral)
                    }
                }

                if state.isPrivacyLocked {
                    PrivacyLockedCard()
                } else if state.recentMoments.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "waveform")
                            .font(.title3)
                            .foregroundStyle(AloWatchPalette.cobalt)
                        Text("No moments yet today")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                } else {
                    ForEach(state.recentMoments) { moment in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                Text(moment.timeLabel)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(AloWatchPalette.cobalt)
                                if let speaker = moment.speaker, !speaker.isEmpty {
                                    Text(speaker)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if moment.isMarked {
                                    Image(systemName: "bookmark.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(AloWatchPalette.coral)
                                }
                            }
                            Text(moment.snippet)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(3)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                }

                Button {
                    session.requestFreshState()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.caption2.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .tint(AloWatchPalette.cobalt)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
        }
        .containerBackground(for: .tabView) {
            LinearGradient(
                colors: [AloWatchPalette.cobalt.opacity(0.24), .black],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - Page 4: Privacy & Sensors

private struct PrivacySensorsPage: View {
    @ObservedObject var session: WatchSessionManager
    @ObservedObject var sensors: WatchSensorMonitor

    private var state: YapAppleWatchWire.State { session.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Privacy & Watch")
                    .font(.headline.weight(.bold))

                Button {
                    session.toggleGhost()
                } label: {
                    HStack {
                        Label("Ghost Mode", systemImage: "eye.slash.fill")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(state.isGhostModeOn ? "ON" : "OFF")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(state.isGhostModeOn ? .purple : .secondary)
                    }
                }
                .tint(state.isGhostModeOn ? .purple : Color.white.opacity(0.16))
                .disabled(state.isPrivacyLocked || !session.isReachable)

                Button(role: .destructive) {
                    session.engagePrivacyLock()
                } label: {
                    Label(state.isPrivacyLocked ? "alo Locked" : "Lock alo Now", systemImage: "lock.shield.fill")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
                .tint(AloWatchPalette.coral)

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Label(sensors.motionState.label, systemImage: sensors.motionState.symbolName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AloWatchPalette.emerald)
                        Spacer()
                        if let battery = sensors.batteryPercent {
                            Text("\(battery)%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        Label(
                            session.isReachable ? "iPhone Connected" : "iPhone Nearby Wait",
                            systemImage: session.isReachable ? "iphone.radiowaves.left.and.right" : "iphone.slash"
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(session.isReachable ? AloWatchPalette.cobalt : .secondary)
                    }

                    if session.pendingTransfers > 0 {
                        Text("\(session.pendingTransfers) queued for iPhone")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AloWatchPalette.amber)
                    }

                    if let name = state.aloDisplayName, !state.isPrivacyLocked {
                        Text("alo ID · \(name)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
        }
        .containerBackground(for: .tabView) {
            LinearGradient(
                colors: [AloWatchPalette.coral.opacity(0.22), .black],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

private struct PrivacyLockedCard: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(AloWatchPalette.amber)
            Text("Privacy Lock On")
                .font(.caption.weight(.bold))
            Text("Unlock alo on iPhone to view moments or ask Makima.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
    }
}
