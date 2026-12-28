import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Pebble Watch in Settings ▸ iPhone & Nearby. Stateless input client: streams voice and marks, stores nothing on the wrist.
struct WatchSettingsSection: View {
    let desk: WatchDesk?

    var body: some View {
        Section {
            if let desk { WatchRows(watch: desk.manager, logURL: desk.telemetryLog.url) } else {
                LabeledContent("Pebble Watch") { Text("Open this app from the Applications folder to use it").foregroundStyle(.secondary) }
            }
        } header: { Text("Pebble Watch") }
    }
}

private struct WatchRows: View {
    @ObservedObject var watch: AloWatchManager
    let logURL: URL
    @State private var isAddingApp = false
    @State private var isForgetting = false
    @State private var isRenaming = false
    @State private var draftName = ""
    @State private var showDiagnostics = false
    @State private var copiedLogs = false

    var body: some View {
        if watch.isLocked {
            LabeledContent("Pebble Watch") { Text("Hidden while Privacy Mute is on").foregroundStyle(.secondary) }
        } else if let pairing = watch.pairing { pair(pairing) } else if watch.hasWatch { known } else {
            LabeledContent {
                Button("Pair Pebble Watch…") { watch.beginPairing() }.buttonStyle(MatteButtonStyle())
            } label: {
                Text("Pebble Watch")
                Text("Acts as a stateless input client — streams voice notes and marks, stores nothing on the watch. Pair on your iPhone and it appears here automatically, or pair here if you don’t use an iPhone.")
            }
        }
    }

    // MARK: Pairing

    @ViewBuilder private func pair(_ pairing: AloWatchManager.Pairing) -> some View {
        switch pairing {
        case .looking(let found):
            ForEach(found) { sighting in
                LabeledContent(sighting.name) { Button("Pair") { watch.pair(with: sighting) }.buttonStyle(MatteButtonStyle(prominent: true)) }
            }
            waiting(obstacle ?? "Looking for watches nearby…")
        case .connecting: waiting("Connecting…")
        case .code(let code):
            LabeledContent {
                HStack(spacing: 12) {
                    Text("\(code.prefix(3)) \(code.suffix(3))").font(.system(size: 22, weight: .semibold)).monospacedDigit()
                    cancel
                }
            } label: {
                Text("Same number on your watch?")
                Text("Tap the watch.")
            }
        case .failed(let problem):
            LabeledContent {
                HStack {
                    Button("Try Again") { watch.beginPairing() }.buttonStyle(MatteButtonStyle())
                    cancel
                }
            } label: {
                Text("Not paired")
                Text(WatchCopy.pairing(problem))
            }
        }
    }

    private var cancel: some View { Button("Cancel") { watch.cancelPairing() }.buttonStyle(MatteButtonStyle()) }

    private func waiting(_ text: String) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                if obstacle == nil { ProgressView().controlSize(.small) }
                cancel
            }
        } label: { Text(text) }
    }

    private var obstacle: String? {
        switch watch.link {
        case .bluetoothOff: return "Turn on Bluetooth to find your watch."
        case .bluetoothDenied: return "Allow Bluetooth in System Settings to find your watch."
        default: return nil
        }
    }

    // MARK: The watch

    @ViewBuilder private var known: some View {
        let t = watch.telemetry
        LabeledContent {
            HStack(spacing: 8) {
                Text(WatchCopy.link(watch.link, battery: watch.battery, telemetry: t))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button("Rename…") {
                    draftName = watch.name ?? ""
                    isRenaming = true
                }.buttonStyle(MatteButtonStyle())
            }
        } label: {
            Text(watch.displayName)
            if let board = watch.board {
                let modelText = watch.name != nil ? "\(board.kind.name) · \(board.name)" : board.name
                let syncNote = t.isFromPeerSnapshot && t.peerUpdatedAt != nil
                    ? " · Synced \(t.peerUpdatedAt!.formatted(date: .omitted, time: .shortened))"
                    : ""
                Text("\(modelText) · Stateless input client\(syncNote)")
            } else {
                Text("Stateless input client · 0 B stored on watch")
            }
        }
        .onAppear { watch.setInspectingTelemetry(!watch.isLocked) }
        .onDisappear { watch.setInspectingTelemetry(false) }
        .onChange(of: watch.isLocked) { _, locked in
            watch.setInspectingTelemetry(!locked)
            if locked { (isRenaming, showDiagnostics) = (false, false) }
        }
        .alert("Rename Pebble Watch", isPresented: $isRenaming) {
            TextField(watch.board?.kind.name ?? "Pebble Watch", text: $draftName)
            Button("Save") { watch.setName(draftName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave blank to use the default model name.")
        }

        // Detailed Watch Resources & Telemetry (synced from iPhone or live over Mac BLE)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                macResourceTile(
                    title: "Battery",
                    value: watch.battery.map { "\($0)%" + (t.isCharging ? " ⚡" : "") } ?? "—",
                    detail: t.bodyLabel == "—" ? (watch.isConnected ? "Active" : (t.isConnectedOnPeer ? "On iPhone" : "Standby")) : t.bodyLabel
                )
                macResourceTile(
                    title: "BLE Signal",
                    value: t.rssi.map { "\($0) dBm" } ?? "—",
                    detail: t.writeLimitBytes > 0 ? "\(t.signalQualityLabel) · MTU \(t.writeLimitBytes) B" : t.signalQualityLabel
                )
                macResourceTile(
                    title: "Audio & Radio",
                    value: t.audioFramesReceived > 0 ? "\(t.audioFramesReceived) frm" : "\(t.packetsSent + t.packetsReceived) pkt",
                    detail: t.audioFramesReceived > 0
                        ? "\(Self.formatBytes(t.audioBytesReceived)) · \(String(format: "%.1f", t.audioDropRatePercent))% drop"
                        : "TX \(t.packetsSent) / RX \(t.packetsReceived)"
                )
                macResourceTile(
                    title: "Flash & Storage",
                    value: t.slotLabel ?? "Dual-slot",
                    detail: "\(t.installedAppsCount) apps · \(Self.formatBytes(t.installedAppsBytes)) · 0 B data"
                )
            }

            DisclosureGroup("Detailed Hardware & Watch Logs", isExpanded: $showDiagnostics) {
                VStack(alignment: .leading, spacing: 4) {
                    macDiagLine("Board", watch.board.map { "\($0.kind.name) (\($0.name))" } ?? "Unknown")
                    macDiagLine("Firmware", t.firmwareTag ?? watch.version.map { "pebbalo os \($0.description)" } ?? "PebbleOS")
                    if let commit = t.firmwareCommit, !commit.isEmpty { macDiagLine("Commit", commit) }
                    macDiagLine("Protocol", t.protocolVersion.map { "AES-GCM E2EE v\($0)" } ?? "AES-GCM E2EE")
                    macDiagLine("BLE MTU / RSSI", "\(t.writeLimitBytes > 0 ? "\(t.writeLimitBytes) B" : "—") · \(t.rssi.map { "\($0) dBm (\($0 >= -72 ? "strong" : "moderate"))" } ?? "—")")
                    macDiagLine("Packets TX/RX/Err", "\(t.packetsSent) / \(t.packetsReceived) / \(t.controlErrors)")
                    macDiagLine("Audio Stream", "\(t.audioFramesReceived) frm · \(t.audioFramesDropped) drops · \(Self.formatBytes(t.audioBytesReceived))")
                    macDiagLine("On-Wrist Storage", "0 B (stateless client)")
                    HStack(spacing: 8) {
                        Button(copiedLogs ? "Copied Logs" : "Copy Watch Logs") {
                            let dump = watch.exportLogsText()
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(dump.isEmpty ? "No watch log events yet." : dump, forType: .string)
                            copiedLogs = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copiedLogs = false
                            }
                        }.buttonStyle(MatteButtonStyle())
                        Button("Reveal Log Folder") {
                            let dir = logURL.deletingLastPathComponent()
                            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            if FileManager.default.fileExists(atPath: logURL.path) {
                                NSWorkspace.shared.activateFileViewerSelecting([logURL])
                            } else {
                                NSWorkspace.shared.open(dir)
                            }
                        }.buttonStyle(MatteButtonStyle())
                        Spacer()
                        Text("\(watch.recentLogs.count) events · watch.log + iphone.log")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
                .padding(.top, 4)
            }
            .font(.system(size: 12))
        }
        .padding(.vertical, 4)
        LabeledContent {
            HStack(spacing: 10) {
                system
                if watch.canInstall { installing }
            }
        } label: {
            Text("Watch OS (pebbalo os)")
            if case .failed(let problem) = watch.update {
                Text(WatchCopy.update(problem))
            } else if !watch.canInstall {
                Text("Your iPhone switches between stock PebbleOS and pebbalo os, and adds watchfaces.")
            } else {
                Text("Dual-slot safe: keeps watchfaces & data intact. Open alo Record or alo Mark from your watch menu, or use the alo watchface.")
            }
        }
        if watch.isConnected {
            LabeledContent {
                Button("Buzz Watch") { watch.buzzWatch() }.buttonStyle(MatteButtonStyle())
            } label: {
                Text("Live Activity")
                if watch.isRecordingVoiceNote {
                    Text("Streaming voice note from watch…")
                } else if watch.isListening {
                    Text("Listening for Ambient on your wrist")
                } else if let activity = watch.lastActivity {
                    Text("Last signal: \(activity.label) · \(activity.at.formatted(date: .omitted, time: .shortened))")
                } else {
                    Text("Ready for voice notes & marks. Tap Buzz Watch to confirm the link.")
                }
            }
        }
        if watch.version != nil {
            Toggle(isOn: Binding { watch.allowVoiceNotes } set: { watch.setAllowVoiceNotes($0) }) {
                Text("Voice notes from watch")
                Text("Accept dictations streamed from alo Record, the alo watchface, or Quick Launch.")
            }
            Toggle(isOn: Binding { watch.allowStrikes } set: { watch.setAllowStrikes($0) }) {
                Text("Swipe-down strike")
                Text("Let a swipe down on the watchface forget the last minute on this Mac.")
            }
        }
        if watch.canListen {
            Toggle(isOn: Binding { watch.mayListen } set: { watch.setMayListen($0) }) {
                Text("Listen with the watch")
                Text("While this Mac has no microphone, Ambient uses the one in your watch. A red dot on it shows when it may listen.")
            }
        }
        if watch.canInstall { faces }
        LabeledContent {
            Button("Forget…") { isForgetting = true }.buttonStyle(MatteButtonStyle()).disabled(watch.update.isRunning)
        } label: { Text("Forget this watch") }
            .confirmationDialog("Forget this watch?", isPresented: $isForgetting) {
                Button("Forget", role: .destructive) { watch.forget() }
            } message: { Text("Your iPhone forgets it too. What’s on the watch stays there.") }
    }

    @ViewBuilder private var system: some View {
        switch watch.update {
        case .sending(_, let part): ProgressView(value: part).frame(width: 120)
        case .checking, .downloading, .restarting: ProgressView().controlSize(.small)
        default: Text(watch.version?.description ?? "Not installed").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var installing: some View {
        switch watch.update {
        case .sending: Button("Stop") { watch.cancelUpdate() }.buttonStyle(MatteButtonStyle())
        case .checking, .downloading, .restarting: EmptyView()
        case .upToDate, .done:
            HStack(spacing: 8) {
                Image(systemName: "checkmark").foregroundStyle(.secondary).accessibilityLabel("Up to date")
                Button("Check for Updates") { watch.installOS() }.buttonStyle(MatteButtonStyle())
            }
        case .idle, .failed: Button(watch.version == nil ? "Switch to pebbalo os" : "Check for Updates") { watch.installOS() }.buttonStyle(MatteButtonStyle())
        }
    }

    @ViewBuilder private var faces: some View {
        ForEach(watch.apps) { app in
            LabeledContent(app.name) {
                Button("Remove") { watch.remove(app: app.id) }.buttonStyle(MatteButtonStyle()).disabled(watch.appWork != nil)
            }
        }
        LabeledContent {
            if case .adding(let part) = watch.appWork { ProgressView(value: part).frame(width: 120) } else {
                Button("Add…") { isAddingApp = true }.buttonStyle(MatteButtonStyle()).disabled(watch.appWork != nil || watch.update.isRunning)
            }
        } label: {
            Text("Watchfaces")
            if case .failed(let failure) = watch.appWork { Text(WatchCopy.install(failure)) } else { Text("A .pbw file, from any Pebble store or your own.") }
        }
        .fileImporter(isPresented: $isAddingApp, allowedContentTypes: [UTType(filenameExtension: "pbw") ?? .data]) { result in
            guard case .success(let url) = result, let file = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? file.close() }
            if let data = try? file.read(upToCount: PebbleAppBundle.maxBytes + 1) { watch.add(app: data) }
        }
    }

    private func macResourceTile(title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func macDiagLine(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private static func formatBytes(_ bytes: Int) -> String {
        if bytes <= 0 { return "0 B" }
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.2f MB", kb / 1024.0)
    }
}

/// The words of the section, short and plain.
enum WatchCopy {
    static func link(_ link: AloWatchManager.Link, battery: Int?, telemetry: AloWatchTelemetry = AloWatchTelemetry()) -> String {
        switch link {
        case .none, .away:
            if telemetry.isFromPeerSnapshot, telemetry.isConnectedOnPeer {
                return battery.map { "Connected on iPhone · \($0)%" } ?? "Connected on iPhone"
            }
            return battery.map { "With your iPhone · \($0)%" } ?? "With your iPhone, or away"
        case .bluetoothOff: return "Bluetooth is off"
        case .bluetoothDenied: return "Bluetooth not allowed"
        case .connecting: return "Connecting…"
        case .connected: return battery.map { "Connected · \($0)%" } ?? "Connected"
        case .notRecognized: return "Not paired"
        case .needsAppUpdate: return "Update this app"
        case .noAloOS: return "Connected · PebbleOS"
        }
    }

    static func pairing(_ problem: AloWatchManager.Pairing.Problem) -> String {
        switch problem {
        case .declined: return "It was declined on the watch."
        case .timeout: return "Nobody tapped the watch in time."
        case .locked: return "It’s locked, here or on the watch."
        case .alreadyPaired: return "The watch is paired with somebody. On it, choose Settings → alo → Forget alo."
        case .mismatch: return "The numbers didn’t match. Nothing was paired."
        case .ownedElsewhere: return "The watch has a phone. Pair it there, and it shows up here by itself."
        case .failed: return "The connection was lost. Keep the watch close and try again."
        }
    }

    static func update(_ problem: AloWatchManager.UpdateProblem) -> String {
        switch problem {
        case .install(let failure): return install(failure)
        case .ownedElsewhere: return "Your iPhone updates it and adds watchfaces."
        case .notStarted: return "The watch came back as it was. Try again."
        case .download(let failure):
            switch failure {
            case .locked: return install(.locked)
            case .nothingThere: return "There’s no pebbalo os for this watch yet."
            case .offline: return "Couldn’t download it. Check your connection and try again."
            case .notSigned: return "This pebbalo os isn’t signed by its makers, so nothing was sent to the watch."
            case .wrongFile: return "The download was damaged, so nothing was sent to the watch."
            }
        }
    }

    static func install(_ failure: AloInstallFailure) -> String {
        switch failure {
        case .locked: return "Privacy Mute is on, so it stopped. The watch hasn’t changed."
        case .unknownWatch: return "The exact model can’t be confirmed, so nothing is installed on it."
        case .notYet(let board): return "pebbalo os isn’t ready for this model yet (\(board.name))."
        case .wrongBoard: return "That file is for another watch. Nothing was sent."
        case .inRecovery: return "The watch is in recovery. Install PebbleOS from the Pebble app first."
        case .oneSlot: return "This watch has no room for a second system."
        case .refused: return "The watch said no. Charge it and try again."
        case .lowBattery: return "Charge the watch to 50% first."
        case .crowded: return "Another app is using the watch. Close it and try again."
        case .lost: return "The watch went out of reach. Try again."
        case .badFile: return "That file can’t be read."
        case .notForThisWatch: return "That watchface isn’t made for this watch."
        case .cancelled: return "Stopped."
        }
    }
}
