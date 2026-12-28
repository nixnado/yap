import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Pebble Watch in Settings ▸ iPhone & Nearby. Stateless input client: streams voice and marks, stores nothing on the wrist.
struct WatchSettingsSection: View {
    let desk: WatchDesk?

    var body: some View {
        Section {
            if let desk {
                WatchRows(desk: desk, watch: desk.manager, logURL: desk.telemetryLog.url)
            } else {
                LabeledContent("Pebble Watch") { Text("Open this app from the Applications folder to use it").foregroundStyle(.secondary) }
            }
        } header: { Text("Pebble Watch") }
    }
}

private enum MacPebbleSubtab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case timeline = "Timeline"
    case faces = "Faces & Apps"
    case prefs = "Watch Settings"

    var id: String { rawValue }
}

private struct WatchRows: View {
    let desk: WatchDesk
    @ObservedObject var watch: AloWatchManager
    let logURL: URL
    @State private var subtab: MacPebbleSubtab = .overview
    @State private var isAddingApp = false
    @State private var isForgetting = false
    @State private var isClearingTimeline = false
    @State private var isResettingPrefs = false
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
        .onAppear {
            watch.setInspectingTelemetry(!watch.isLocked)
            if !watch.isLocked { desk.refreshTimelinePinsNow() }
        }
        .onDisappear { watch.setInspectingTelemetry(false) }
        .onChange(of: watch.isLocked) { _, locked in
            watch.setInspectingTelemetry(!locked)
            if locked {
                subtab = .overview
                (isRenaming, showDiagnostics, isClearingTimeline, isResettingPrefs) = (false, false, false, false)
            } else {
                desk.refreshTimelinePinsNow()
            }
        }
        .alert("Rename Pebble Watch", isPresented: $isRenaming) {
            TextField(watch.board?.kind.name ?? "Pebble Watch", text: $draftName)
            Button("Save") { watch.setName(draftName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave blank to use the default model name.")
        }

        Picker("Pebble Section", selection: $subtab) {
            ForEach(MacPebbleSubtab.allCases) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.vertical, 2)

        switch subtab {
        case .overview:
            overviewRows(t)
        case .timeline:
            timelineRows
        case .faces:
            facesRows
        case .prefs:
            prefsRows
        }
    }

    @ViewBuilder private func overviewRows(_ t: AloWatchTelemetry) -> some View {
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
            HStack(spacing: 8) {
                Button("Buzz Watch") { watch.buzzWatch() }
                    .buttonStyle(MatteButtonStyle())
                    .disabled(!watch.isConnected)
                Button(watch.lastPingLatencyMs.map { "Ping (\($0) ms)" } ?? "Ping Watch") { watch.pingWatch() }
                    .buttonStyle(MatteButtonStyle())
                    .disabled(!watch.isConnected)
                Button("Sync Clock") { watch.syncClockNow() }
                    .buttonStyle(MatteButtonStyle())
                    .disabled(!watch.isConnected)
            }
        } label: {
            Text("Quick Actions")
            if watch.isRecordingVoiceNote {
                Text("Streaming voice note from watch…")
            } else if watch.isListening {
                Text("Listening for Ambient on your wrist")
            } else if let activity = watch.lastActivity {
                Text("Last signal: \(activity.label) · \(activity.at.formatted(date: .omitted, time: .shortened))")
            } else {
                Text(watch.isConnected ? "Connected directly to this Mac." : "Bring watch nearby or use iPhone.")
            }
        }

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

        if watch.version != nil {
            Toggle(isOn: Binding { watch.allowVoiceNotes } set: { watch.setAllowVoiceNotes($0) }) {
                Text("Voice notes from watch")
                Text("Accept dictations streamed from alo Record, the alo watchface, or Quick Launch.")
            }
            Toggle(isOn: Binding { watch.allowMarks } set: { watch.setAllowMarks($0) }) {
                Text("Timeline marks")
                Text("Bookmark moments from alo Mark or swipe up on the watchface.")
            }
            Toggle(isOn: Binding { watch.allowStrikes } set: { watch.setAllowStrikes($0) }) {
                Text("Swipe-down strike")
                Text("Let a swipe down on the watchface forget the last minute on this Mac.")
            }
            Toggle(isOn: Binding { watch.showDayRing } set: { watch.setShowDayRing($0) }) {
                Text("Today activity ring")
                Text("Draw today’s speaking rhythm on the alo watchface (timing only, zero words).")
            }
        }
        if watch.canListen {
            Toggle(isOn: Binding { watch.mayListen } set: { watch.setMayListen($0) }) {
                Text("Listen with the watch")
                Text("While this Mac has no microphone, Ambient uses the one in your watch. A red dot on it shows when it may listen.")
            }
        }
        LabeledContent {
            Button("Forget…") { isForgetting = true }.buttonStyle(MatteButtonStyle()).disabled(watch.update.isRunning)
        } label: { Text("Forget this watch") }
            .confirmationDialog("Forget this watch?", isPresented: $isForgetting) {
                Button("Forget", role: .destructive) { watch.forget() }
            } message: { Text("Your iPhone forgets it too. What’s on the watch stays there.") }
    }

    // MARK: Pebble Timeline (Mac + iPhone Ambient Mode)

    @ViewBuilder private var timelineRows: some View {
        let s = watch.timelineSettings
        let macCount = watch.timelinePins.filter { $0.source == .macAmbient }.count
        let phoneCount = watch.timelinePins.filter { $0.source == .iphoneAmbient }.count

        Toggle(isOn: timelineBinding(\.isEnabled)) {
            Text("Push Ambient & Activity to Pebble Timeline")
            Text("See Mac & iPhone Ambient moments, meetings, and voice notes in your watch’s native Timeline app (Up = Past, Down = Future).")
        }

        LabeledContent {
            HStack(spacing: 8) {
                if watch.timelineStatus.isSyncing {
                    ProgressView().controlSize(.small)
                }
                Button("Sync Now") {
                    desk.refreshTimelinePinsNow()
                    watch.syncTimelineNow()
                }
                .buttonStyle(MatteButtonStyle(prominent: true))
                .disabled(!watch.isConnected || watch.timelineStatus.isSyncing || !s.isEnabled)

                Button("Test Pin") {
                    watch.sendTestTimelinePin()
                }
                .buttonStyle(MatteButtonStyle())
                .disabled(!watch.isConnected || watch.timelineStatus.isSyncing)

                Button("Clear Pins") {
                    isClearingTimeline = true
                }
                .buttonStyle(MatteButtonStyle())
                .disabled(!watch.isConnected || watch.timelineStatus.isSyncing)
            }
        } label: {
            Text("Timeline Sync Status")
            if let problem = watch.timelineStatus.lastProblem {
                Text(problem).foregroundStyle(.red)
            } else if let lastSync = watch.timelineStatus.lastSyncedAt {
                Text("\(watch.timelineStatus.syncedCount) on watch · \(macCount) Mac · \(phoneCount) iPhone · Synced \(lastSync.formatted(date: .omitted, time: .shortened))")
            } else {
                Text("\(watch.timelinePins.count) queued (\(macCount) Mac · \(phoneCount) iPhone). Encrypted vault items & Ghost Mode are never pushed.")
            }
        }
        .confirmationDialog("Clear alo Timeline pins from your watch?", isPresented: $isClearingTimeline) {
            Button("Clear Watch Timeline", role: .destructive) { watch.clearWatchTimeline() }
        } message: {
            Text("Removes alo pins from your Pebble Timeline. Your journal on this Mac and iPhone is untouched.")
        }

        if s.isEnabled {
            Toggle(isOn: timelineBinding(\.includeMacAmbient)) {
                Text("Mac Ambient Mode")
                Text("Ambient sessions captured on this Mac (excludes encrypted vault sessions).")
            }
            Toggle(isOn: timelineBinding(\.includePhoneAmbient)) {
                Text("iPhone Ambient Mode")
                Text("Synced iPhone Ambient sessions and conversations.")
            }
            Toggle(isOn: timelineBinding(\.includeMeetings)) {
                Text("Meetings & Calls")
                Text("Manual meetings and calls with duration and summaries.")
            }
            Toggle(isOn: timelineBinding(\.includeVoiceNotes)) {
                Text("Voice Notes & Dictations")
                Text("Watch and quick voice jots.")
            }
            Toggle(isOn: timelineBinding(\.includeMarks)) {
                Text("Marked Moments")
                Text("Bookmarked highlights.")
            }
            Toggle(isOn: timelineBinding(\.includeActivitySummaries)) {
                Text("Daily Activity Recaps")
                Text("Morning/evening rhythm summary cards.")
            }

            Toggle(isOn: timelineBinding(\.titlesOnly)) {
                Text("Titles & Times Only (Discreet)")
                Text("Hides transcript summaries on your wrist — shows only titles and timestamps.")
            }

            Picker("Lookback Window", selection: timelineBinding(\.windowHours)) {
                Text("24 Hours").tag(24)
                Text("48 Hours").tag(48)
                Text("5 Days").tag(120)
            }

            Picker("Max Pins on Watch", selection: timelineBinding(\.maxPins)) {
                Text("20 Pins").tag(20)
                Text("40 Pins").tag(40)
                Text("60 Pins").tag(60)
            }

            if watch.timelinePins.isEmpty {
                LabeledContent("On Your Timeline") {
                    Text("No recent moments in this window yet").foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Upcoming & Recent Watch Pins (\(watch.timelinePins.count))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(Array(watch.timelinePins.prefix(10))) { pin in
                        HStack(alignment: .top, spacing: 8) {
                            Text(pin.source.shortLabel)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pin.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                if !pin.subtitle.isEmpty {
                                    Text(pin.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            Text(pin.timestamp.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: Watchfaces & Apps Locker

    @ViewBuilder private var facesRows: some View {
        if watch.apps.isEmpty {
            LabeledContent("Installed Watchfaces & Apps") {
                Text("None added via alo yet").foregroundStyle(.secondary)
            }
        } else {
            ForEach(watch.apps) { app in
                LabeledContent {
                    HStack(spacing: 6) {
                        Button(watch.activeWatchfaceID == app.id ? "Active" : (app.isWatchface ? "Set Active" : "Open")) {
                            watch.launchApp(app.id)
                        }
                        .buttonStyle(MatteButtonStyle(prominent: watch.activeWatchfaceID == app.id))
                        .disabled(!watch.isConnected || watch.appWork != nil)

                        Button("Remove") { watch.remove(app: app.id) }
                            .buttonStyle(MatteButtonStyle())
                            .disabled(watch.appWork != nil || !watch.canInstall)
                    }
                } label: {
                    Text(app.name)
                    Text(app.isWatchface ? "Watchface" : "Watchapp")
                }
            }
        }

        if watch.canInstall {
            LabeledContent {
                if case .adding(let part) = watch.appWork {
                    ProgressView(value: part).frame(width: 120)
                } else {
                    Button("Add .pbw…") { isAddingApp = true }
                        .buttonStyle(MatteButtonStyle())
                        .disabled(watch.appWork != nil || watch.update.isRunning)
                }
            } label: {
                Text("Install Watchface or App")
                if case .failed(let failure) = watch.appWork {
                    Text(WatchCopy.install(failure)).foregroundStyle(.red)
                } else {
                    Text("A .pbw file, from any Pebble store or your own.")
                }
            }
            .fileImporter(isPresented: $isAddingApp, allowedContentTypes: [UTType(filenameExtension: "pbw") ?? .data]) { result in
                guard case .success(let url) = result, let file = try? FileHandle(forReadingFrom: url) else { return }
                defer { try? file.close() }
                if let data = try? file.read(upToCount: PebbleAppBundle.maxBytes + 1) { watch.add(app: data) }
            }
        } else {
            LabeledContent("Install Watchfaces") {
                Text("Pair directly on Mac or install via your iPhone").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Official PebbleOS Watch Settings (BlobDB WatchPrefs & HealthParams)

    @ViewBuilder private var prefsRows: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if watch.isSyncingPrefs {
                    ProgressView().controlSize(.small)
                }
                Button("Push All to Watch") { watch.syncAllWatchPrefs() }
                    .buttonStyle(MatteButtonStyle(prominent: true))
                    .disabled(!watch.isConnected || watch.isSyncingPrefs)
                Button("Reset Defaults") { isResettingPrefs = true }
                    .buttonStyle(MatteButtonStyle())
            }
        } label: {
            Text("PebbleOS Settings Sync")
            if let problem = watch.lastPrefsSyncProblem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text(watch.isConnected ? "Changes push immediately to your Pebble via BlobDB." : "Changes save locally and push automatically when your watch connects.")
            }
        }
        .confirmationDialog("Reset PebbleOS watch settings to defaults?", isPresented: $isResettingPrefs) {
            Button("Reset to Defaults", role: .destructive) { watch.resetWatchPrefsToDefaults() }
        } message: {
            Text("Restores display, quiet time, vibration, quick launch, and unit settings to PebbleOS defaults.")
        }

        DisclosureGroup("Display & Backlight") {
            Toggle("Backlight", isOn: prefBinding(\.backlightEnabled))
            Toggle("Motion-Activated Backlight", isOn: prefBinding(\.backlightMotion))
            Toggle("Ambient Light Sensor", isOn: prefBinding(\.ambientLightSensor))
            Picker("Backlight Preset", selection: prefBinding(\.backlightPreset)) {
                ForEach(PebbleBacklightPreset.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Brightness", selection: prefBinding(\.backlightIntensity)) {
                ForEach(PebbleBacklightIntensity.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Backlight Timeout", selection: prefBinding(\.backlightTimeoutMs)) {
                Text("3 seconds").tag(UInt32(3_000))
                Text("5 seconds").tag(UInt32(5_000))
                Text("8 seconds").tag(UInt32(8_000))
                Text("15 seconds").tag(UInt32(15_000))
            }
            Picker("Touch Wake", selection: prefBinding(\.backlightTouchWake)) {
                ForEach(PebbleBacklightTouchWake.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Dark Mode", selection: prefBinding(\.darkMode)) {
                ForEach(PebbleDarkMode.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("System Text Size", selection: prefBinding(\.systemTextSize)) {
                ForEach(PebbleTextSize.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Notification Text Size", selection: prefBinding(\.notificationTextSize)) {
                ForEach(PebbleNotificationTextSize.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Accent Color", selection: prefBinding(\.accentColor)) {
                ForEach(PebbleAccentColor.allCases) { Text($0.displayName).tag($0) }
            }
            Toggle("Left-Handed Orientation", isOn: prefBinding(\.leftHandedMode))
            Toggle("Standby Mode", isOn: prefBinding(\.standbyMode))
            Toggle("Touchscreen Enabled", isOn: prefBinding(\.touchEnabled))
            Toggle("Timeline Quick View", isOn: prefBinding(\.timelineQuickViewEnabled))
        }

        DisclosureGroup("Quiet Time & Schedules") {
            Toggle("Quiet Time Now", isOn: prefBinding(\.quietTimeManual))
            Toggle("Calendar-Aware Quiet Time", isOn: prefBinding(\.quietTimeCalendarAware))
            Picker("Interruptions", selection: prefBinding(\.quietTimeInterruptions)) {
                ForEach(PebbleQuietInterruptions.allCases) { Text($0.displayName).tag($0) }
            }
            Toggle("Show Notifications Quietly", isOn: prefBinding(\.quietTimeShowNotifications))
            Toggle("Motion Backlight in Quiet Time", isOn: prefBinding(\.quietTimeMotionBacklight))
            Toggle("Notification Backlight in Quiet Time", isOn: prefBinding(\.quietTimeNotificationBacklight))
            Toggle("Auto-Dismiss Notifications in Quiet Time", isOn: prefBinding(\.quietTimeAutoDismiss))
            Toggle("Weekday Schedule (\(watch.watchPrefs.quietTimeWeekdaySchedule.formattedRange))", isOn: prefBinding(\.quietTimeWeekdayEnabled))
            Toggle("Weekend Schedule (\(watch.watchPrefs.quietTimeWeekendSchedule.formattedRange))", isOn: prefBinding(\.quietTimeWeekendEnabled))
        }

        DisclosureGroup("Vibration & Sound") {
            Picker("Vibration Strength", selection: prefBinding(\.vibeIntensity)) {
                ForEach(PebbleVibeIntensity.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Notification Vibration", selection: prefBinding(\.vibeNotifications)) {
                ForEach(PebbleVibePattern.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Incoming Call Vibration", selection: prefBinding(\.vibeCalls)) {
                ForEach(PebbleVibePattern.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Alarm Vibration", selection: prefBinding(\.vibeAlarms)) {
                ForEach(PebbleVibePattern.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Hourly Chime", selection: prefBinding(\.vibeHourly)) {
                ForEach(PebbleVibePattern.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Bluetooth Disconnect Alert", selection: prefBinding(\.vibeOnDisconnect)) {
                ForEach(PebbleVibePattern.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Menu Scroll Vibration", selection: prefBinding(\.menuScrollVibe)) {
                ForEach(PebbleMenuScrollVibe.allCases) { Text($0.displayName).tag($0) }
            }
            Toggle("Mute Watch Speaker", isOn: prefBinding(\.speakerMuted))
            Toggle("Mute Speaker in Quiet Time", isOn: prefBinding(\.quietTimeMuteSpeaker))
        }

        DisclosureGroup("Notifications & Media") {
            Toggle("Backlight on Notification", isOn: prefBinding(\.notifBacklight))
            Toggle("Notification Vibe Delay", isOn: prefBinding(\.notifVibeDelay))
            Toggle("Respect Phone Silence", isOn: prefBinding(\.respectPhoneSilence))
            Toggle("Sync Notification Dismissal", isOn: prefBinding(\.notifDismissalSync))
            Picker("Notification Timeout", selection: prefBinding(\.notifTimeoutMs)) {
                Text("30 seconds").tag(UInt32(30_000))
                Text("1 minute").tag(UInt32(60_000))
                Text("3 minutes").tag(UInt32(180_000))
                Text("5 minutes").tag(UInt32(300_000))
            }
            Picker("Notification Grouping", selection: prefBinding(\.notifGrouping)) {
                ForEach(PebbleNotificationGrouping.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Status Bar Style", selection: prefBinding(\.notifStatusBar)) {
                ForEach(PebbleNotificationStatusBar.allCases) { Text($0.displayName).tag($0) }
            }
            Toggle("Music Volume Controls", isOn: prefBinding(\.musicShowVolumeControls))
            Toggle("Music Progress Bar", isOn: prefBinding(\.musicShowProgressBar))
            Toggle("Music Album Art", isOn: prefBinding(\.musicShowAlbumArt))
        }

        DisclosureGroup("Quick Launch Buttons") {
            ForEach(PebbleQuickLaunchSlot.allCases) { slot in
                quickLaunchPicker(slot)
            }
        }

        DisclosureGroup("Clock & Units") {
            Toggle("24-Hour Clock", isOn: prefBinding(\.clock24h))
            Toggle("Imperial Units (Miles / Feet)", isOn: prefBinding(\.imperialUnits))
            Picker("Temperature Units", selection: prefBinding(\.temperatureUnits)) {
                ForEach(PebbleTemperatureUnits.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Wind Speed Units", selection: prefBinding(\.windUnits)) {
                ForEach(PebbleWindUnits.allCases) { Text($0.displayName).tag($0) }
            }
            LabeledContent("Watch Clock") {
                Button("Sync Clock Now") { watch.syncClockNow() }
                    .buttonStyle(MatteButtonStyle())
                    .disabled(!watch.isConnected)
            }
        }
    }

    private func quickLaunchPicker(_ slot: PebbleQuickLaunchSlot) -> some View {
        let selection = Binding<UUID?>(
            get: {
                let b = watch.watchPrefs.binding(for: slot)
                return b.enabled ? b.uuid : nil
            },
            set: { uuid in
                watch.updateWatchPrefs { prefs in
                    if let uuid {
                        prefs.setBinding(PebbleQuickLaunchBinding(enabled: true, uuid: uuid), for: slot)
                    } else {
                        prefs.setBinding(PebbleQuickLaunchBinding(enabled: false, uuid: nil), for: slot)
                    }
                }
            }
        )
        return Picker(slot.displayName, selection: selection) {
            Text("Disabled").tag(UUID?.none)
            ForEach(PebbleSystemApp.allCases) { sysApp in
                Text(sysApp.displayName).tag(UUID?.some(sysApp.uuid))
            }
            ForEach(watch.apps) { app in
                Text(app.name).tag(UUID?.some(app.id))
            }
        }
    }

    private func prefBinding<V: Equatable>(_ keyPath: WritableKeyPath<PebbleWatchPrefs, V>) -> Binding<V> {
        Binding(
            get: { watch.watchPrefs[keyPath: keyPath] },
            set: { newValue in
                watch.updateWatchPrefs { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func timelineBinding<V: Equatable>(_ keyPath: WritableKeyPath<PebbleTimelineSettings, V>) -> Binding<V> {
        Binding(
            get: { watch.timelineSettings[keyPath: keyPath] },
            set: { newValue in
                watch.updateTimelineSettings { $0[keyPath: keyPath] = newValue }
                desk.refreshTimelinePinsNow()
            }
        )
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
