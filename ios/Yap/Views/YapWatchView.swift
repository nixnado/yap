import SwiftUI
import UniformTypeIdentifiers
import YapCore
import YapWatch

/// Settings → Pebble Watch: pairs the watch as a stateless input client, switches between stock PebbleOS and `pebbalo os`,
/// and manages wrist capture and watchfaces. Nothing about the wearer is stored or shown while locked.
struct YapWatchView: View {
    @EnvironmentObject private var model: YapAppModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var watch: AloWatchManager
    @State private var selectedTab: YapPebbleTab = .watch
    @State private var isAddingApp = false
    @State private var isForgetting = false
    @State private var isRenaming = false
    @State private var draftName = ""
    @State private var showSwitchBackInfo = false
    @State private var showDetailedTelemetry = false
    @State private var showLogsSheet = false
    @State private var copiedLogs = false

    /// Fail closed: re-read app lock state and manager lock state so unreadable settings stay locked.
    private var isLocked: Bool { watch.isLocked || model.isPrivacyLockOnOrUnknown }

    private var showCompanionTabs: Bool {
        !isLocked && watch.hasWatch && watch.pairing == nil
    }

    private var navigationTitleText: String {
        guard showCompanionTabs else { return "Pebble Watch" }
        switch selectedTab {
        case .watch: return watch.displayName
        case .faces: return "Watchfaces & Apps"
        case .timeline: return "Pebble Timeline"
        case .buttons: return "Buttons & Controls"
        case .settings: return "Pebble Settings"
        }
    }

    private var batteryReady: Bool {
        guard let battery = watch.battery else { return true }
        return battery >= 50
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if isLocked {
                    ContentUnavailableView {
                        Label("Pebble Watch Locked", systemImage: "lock")
                    } description: { Text("Turn off Privacy Lock to see your Pebble Watch. It’s locked too.") }
                    .accessibilityIdentifier("watch_locked")
                } else if let pairing = watch.pairing {
                    Form { pair(pairing) }
                } else if watch.hasWatch {
                    companionTabContent
                } else {
                    Form { start }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showCompanionTabs {
                YapPebbleFloatingBar(
                    selected: $selectedTab,
                    timelineCount: watch.timelinePins.count
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .yapSettingsPage()
        .toolbar(.hidden, for: .tabBar)
        .yapScreenAwake(.init(isRecording: !isLocked && (watch.update.isRunning || watch.appWork?.isRunning == true)))
        .navigationTitle(navigationTitleText)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            watch.refreshLock()
            watch.setInspectingTelemetry(!isLocked)
            if !isLocked { model.watch.refreshTimelinePinsNow() }
        }
        .onChange(of: isLocked) { _, locked in
            watch.setInspectingTelemetry(!locked)
            if locked {
                selectedTab = .watch
                (isAddingApp, isForgetting, isRenaming, showSwitchBackInfo) = (false, false, false, false)
                (showDetailedTelemetry, showLogsSheet) = (false, false)
            } else {
                model.watch.refreshTimelinePinsNow()
            }
        }
        // The page does not disappear when the iPhone is locked, and nobody looks at it then.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { watch.setInspectingTelemetry(false) } else if phase == .active { watch.setInspectingTelemetry(!isLocked) }
        }
        .onChange(of: watch.hasWatch) { _, hasWatch in
            if !hasWatch { selectedTab = .watch }
        }
        .onDisappear {
            watch.setInspectingTelemetry(false)
            if watch.pairing != nil { watch.cancelPairing() }
        }
        .sheet(isPresented: $showLogsSheet) { watchLogsSheet }
        .alert("Rename Pebble Watch", isPresented: $isRenaming) {
            TextField(watch.board?.kind.name ?? "Pebble Watch", text: $draftName)
            Button("Save") { watch.setName(draftName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave blank to use the default model name.")
        }
        .confirmationDialog("Forget this Pebble Watch?", isPresented: $isForgetting, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { watch.forget() }
        } message: {
            Text("Your Macs forget it too. Nothing on your watch is erased.")
        }
        .fileImporter(isPresented: $isAddingApp, allowedContentTypes: [UTType(filenameExtension: "pbw") ?? .data, .data]) { result in
            guard case .success(let url) = result, let data = Self.read(url) else { return }
            watch.add(app: data)
        }
    }

    @ViewBuilder
    private var companionTabContent: some View {
        switch selectedTab {
        case .watch:
            Form {
                status
                quickActionsSection
                timelineBridgeSummarySection
                resourcesSection
                liveActivitySection
                if watch.version != nil { controlsSection }
                system
            }
            .contentMargins(.bottom, 96, for: .scrollContent)
        case .faces:
            YapPebbleLockerTabView(watch: watch, isAddingApp: $isAddingApp)
        case .timeline:
            YapPebbleTimelineTabView(watch: watch)
        case .buttons:
            YapPebbleButtonsTabView(watch: watch)
        case .settings:
            YapPebbleSettingsHubView(watch: watch, isForgetting: $isForgetting)
        }
    }

    // MARK: Quick Actions & Timeline Bridge Summary

    private var quickActionsSection: some View {
        Section {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                quickActionTile(
                    icon: "iphone.radiowaves.left.and.right",
                    tint: YapTheme.accent,
                    title: "Buzz Watch",
                    subtitle: watch.isConnected ? "Vibrate wrist" : "Watch nearby needed",
                    disabled: !watch.isConnected
                ) {
                    YapHaptics.light()
                    watch.buzzWatch()
                }

                quickActionTile(
                    icon: "waveform.path.ecg",
                    tint: .green,
                    title: "Ping Watch",
                    subtitle: watch.lastPingLatencyMs.map { "\($0) ms round-trip" } ?? "Test Pebble link",
                    disabled: !watch.isConnected
                ) {
                    YapHaptics.light()
                    watch.pingWatch()
                }

                quickActionTile(
                    icon: watch.watchPrefs.quietTimeManual ? "moon.fill" : "moon",
                    tint: watch.watchPrefs.quietTimeManual ? .indigo : .secondary,
                    title: "Quiet Time",
                    subtitle: watch.watchPrefs.quietTimeManual ? "On · Muted" : "Off · Alerts on",
                    disabled: false
                ) {
                    YapHaptics.light()
                    watch.updateWatchPrefs { $0.quietTimeManual.toggle() }
                }

                quickActionTile(
                    icon: "calendar.day.timeline.left",
                    tint: YapTheme.accent,
                    title: "Sync Timeline",
                    subtitle: watch.timelineStatus.isSyncing ? "Syncing…" : "\(watch.timelinePins.count) pins ready",
                    disabled: !watch.isConnected || watch.timelineStatus.isSyncing
                ) {
                    YapHaptics.light()
                    model.watch.refreshTimelinePinsNow()
                    watch.syncTimelineNow()
                }
            }
            .padding(.vertical, 2)
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        } header: {
            Text("Quick Controls")
        }
    }

    private func quickActionTile(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(disabled ? Color.secondary.opacity(0.6) : tint)
                    .frame(width: 30, height: 30)
                    .background((disabled ? Color.secondary : tint).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.yap(13, .semibold, relativeTo: .footnote, limit: 1.4))
                        .foregroundStyle(disabled ? YapTheme.textSecondary : YapTheme.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.yap(11, relativeTo: .caption2, limit: 1.4).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private var timelineBridgeSummarySection: some View {
        let phoneCount = watch.timelinePins.filter { $0.source == .iphoneAmbient }.count
        let macCount = watch.timelinePins.filter { $0.source == .macAmbient }.count
        return Section {
            Button {
                YapHaptics.light()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    selectedTab = .timeline
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "calendar.day.timeline.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(YapTheme.accent)
                        .frame(width: 36, height: 36)
                        .background(YapTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Ambient on Pebble Timeline")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(YapTheme.textPrimary)
                        if watch.timelineSettings.isEnabled {
                            Text("\(phoneCount) iPhone · \(macCount) Mac · \(watch.timelineStatus.syncedCount) on watch")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Off — tap to turn on Phone & Mac timeline pins")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("watch_open_timeline_tab")
        }
    }

    private static func read(_ url: URL) -> Data? {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        // One more than there may be, so that what is too long is refused and not cut.
        return try? file.read(upToCount: PebbleAppBundle.maxBytes + 1)
    }

    // MARK: No watch yet

    private var start: some View {
        Group {
            Section {
                VStack(spacing: 14) {
                    YapSoftSymbol(name: "watch.analog", size: 64)
                    Text("Add Your Pebble Watch").font(.yap(20, .bold, relativeTo: .title3, limit: 1.4))
                    Text("Your watch acts as a private input client — it streams voice notes and marks straight to this iPhone or your Mac and stores nothing on your wrist.")
                        .font(.yap(15, relativeTo: .subheadline, limit: 2)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    Button("Pair Pebble Watch") { watch.beginPairing() }
                        .buttonStyle(YapCardActionStyle(isAccent: true))
                        .accessibilityIdentifier("watch_pair")
                }
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                Text("Supports Pebble Round 2 and Pebble Time 2. Close the Pebble app before pairing so Bluetooth is free.")
            }

            Section {
                NavigationLink(value: YapSettingsRoute.pebble) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Stay on Stock PebbleOS (App-Only)")
                            .foregroundStyle(YapTheme.textPrimary)
                        Text("Install the alo app & alo Ink watchface via the Pebble app without switching your watch OS.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("watch_pebble_app_only")
            } header: {
                Text("Other Setup")
            }
        }
    }

    // MARK: Pairing

    @ViewBuilder private func pair(_ pairing: AloWatchManager.Pairing) -> some View {
        Section {
            switch pairing {
            case .looking(let found):
                ForEach(found) { sighting in
                    Button { watch.pair(with: sighting) } label: {
                        HStack {
                            Text(sighting.name).foregroundStyle(YapTheme.textPrimary)
                            Spacer()
                            if sighting.isLinked { Text("Connected").foregroundStyle(.secondary) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                }
                waiting(obstacle ?? "Looking for Pebble watches nearby…", isBusy: obstacle == nil)
            case .connecting: waiting("Connecting to your Pebble Watch…")
            case .code(let code):
                VStack(spacing: 10) {
                    Text("\(code.prefix(3)) \(code.suffix(3))")
                        .font(.yap(40, .semibold, relativeTo: .largeTitle, limit: 1.3)).monospacedDigit()
                        .accessibilityLabel(code.map(String.init).joined(separator: " "))
                        .accessibilityIdentifier("watch_code")
                    Text("Same number on your watch? Tap the watch or press Select.")
                        .font(.yap(15, relativeTo: .subheadline, limit: 2)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 14)
            case .failed(let problem):
                YapPeopleProblem(text: YapWatchCopy.pairing(problem))
                Button("Try Again") { watch.beginPairing() }.frame(minHeight: 44).accessibilityIdentifier("watch_pair_again")
            }
            Button("Cancel", role: .cancel) { watch.cancelPairing() }.frame(minHeight: 44).accessibilityIdentifier("watch_pair_cancel")
        } footer: {
            if case .looking = pairing {
                Text("Keep your watch close. If it doesn’t appear, close the Pebble app or forget the watch on any other phone first.")
            }
        }
    }

    private var obstacle: String? {
        switch watch.link {
        case .bluetoothOff: return "Turn on Bluetooth to find your Pebble Watch."
        case .bluetoothDenied: return "Allow Bluetooth in Settings to find your Pebble Watch."
        default: return nil
        }
    }

    private func waiting(_ text: String, isBusy: Bool = true) -> some View {
        HStack(spacing: 10) {
            if isBusy { ProgressView() }
            Text(text).foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    // MARK: The watch (Hero Card)

    private var status: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    watchHardwareGlyph

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(watch.displayName)
                                .font(.yap(20, .bold, relativeTo: .title3, limit: 1.4))
                                .foregroundStyle(YapTheme.textPrimary)
                                .lineLimit(1)
                            Button {
                                draftName = watch.name ?? ""
                                isRenaming = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(6)
                                    .background(Color.secondary.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Rename watch")
                            .accessibilityIdentifier("watch_rename")
                        }

                        if let board = watch.board {
                            Text("\(board.kind.name) · \(board.name)")
                                .font(.yap(12, relativeTo: .caption1, limit: 1.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(liveStateColor)
                                    .frame(width: 7, height: 7)
                                Text(YapWatchCopy.link(watch.link, battery: watch.battery))
                                    .font(.yap(12, .semibold, relativeTo: .caption1, limit: 1.5).monospacedDigit())
                                    .foregroundStyle(YapTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(liveStateColor.opacity(0.14), in: Capsule())
                            .accessibilityIdentifier("watch_status")

                            Text(watch.version.map { "pebbalo os \($0.description)" } ?? "PebbleOS")
                                .font(.yap(11, .medium, relativeTo: .caption2, limit: 1.4).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                    Spacer(minLength: 0)
                }

                Divider()

                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Stateless input client · 0 B stored on wrist")
                        .font(.yap(12, relativeTo: .caption1, limit: 1.6))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if watch.isConnected {
                        Button {
                            YapHaptics.light()
                            watch.refreshWatchStatus()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .background(Color.secondary.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Refresh watch telemetry")
                    }
                }
            }
            .padding(.vertical, 6)

            if watch.link == .notRecognized {
                Button("Pair Again") { watch.beginPairing() }.frame(minHeight: 44)
            }
        } footer: { if let obstacle { Text(obstacle) } }
    }

    /// Minimal hardware silhouette matching the watch's physical bezel (Round 2 vs Time 2) with live battery ring.
    private var watchHardwareGlyph: some View {
        let isRound = (watch.board?.kind ?? .round2) == .round2
        let pct = Double(max(0, min(100, watch.battery ?? 0))) / 100.0
        let ringColor: Color = {
            if watch.telemetry.isCharging { return .green }
            if let b = watch.battery {
                if b <= 15 { return .red }
                if b <= 30 { return YapTheme.warning }
                return .green
            }
            return .secondary.opacity(0.4)
        }()
        return ZStack {
            if isRound {
                Circle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 62, height: 62)
                Circle()
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 3.5)
                    .frame(width: 56, height: 56)
                if watch.battery != nil {
                    Circle()
                        .trim(from: 0, to: pct)
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 56, height: 56)
                }
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 58, height: 64)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 3.5)
                    .frame(width: 52, height: 58)
                if watch.battery != nil {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .trim(from: 0, to: pct)
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .frame(width: 52, height: 58)
                }
            }

            VStack(spacing: 1) {
                if let battery = watch.battery {
                    HStack(spacing: 1) {
                        if watch.telemetry.isCharging {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.green)
                        }
                        Text("\(battery)%")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(YapTheme.textPrimary)
                    }
                } else {
                    Image(systemName: "watch.analog")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Text(watch.isConnected ? "LIVE" : (watch.link == .connecting ? "SYNC" : "IDLE"))
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(watch.isConnected ? .green : .secondary)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Watch Resources & Telemetry

    private var resourcesSection: some View {
        let t = watch.telemetry
        return Section {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                resourceTile(
                    icon: t.isCharging ? "battery.100.bolt" : "battery.75",
                    tint: batteryTint,
                    title: "Battery & Power",
                    value: watch.battery.map { "\($0)%" } ?? "—",
                    subtitle: powerSubtitle(t)
                )

                resourceTile(
                    icon: "antenna.radiowaves.left.and.right",
                    tint: signalTint(t.rssi),
                    title: "BLE Signal",
                    value: t.rssi.map { "\($0) dBm" } ?? (watch.isConnected ? "Measuring…" : "Offline"),
                    subtitle: bleSubtitle(t)
                )

                resourceTile(
                    icon: "waveform",
                    tint: YapTheme.accent,
                    title: "Audio & Radio",
                    value: t.audioFramesReceived > 0 ? "\(t.audioFramesReceived) frm" : "\(t.packetsSent + t.packetsReceived) pkt",
                    subtitle: audioSubtitle(t)
                )

                resourceTile(
                    icon: "internaldrive",
                    tint: .secondary,
                    title: "Flash & Storage",
                    value: t.slotLabel ?? "Dual-slot",
                    subtitle: storageSubtitle(t)
                )
            }
            .padding(.vertical, 4)
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

            DisclosureGroup("Detailed Hardware & Radio Diagnostics", isExpanded: $showDetailedTelemetry) {
                diagnosticRow("Hardware Board", watch.board.map { "\($0.kind.name) · \($0.name)" } ?? "Unknown")
                diagnosticRow("Firmware Build", t.firmwareTag ?? watch.version.map { "pebbalo os \($0.description)" } ?? "PebbleOS")
                if let commit = t.firmwareCommit, !commit.isEmpty {
                    diagnosticRow("Firmware Commit", commit)
                }
                diagnosticRow("Active Flash Slot", t.slotLabel ?? "Dual-slot A/B")
                diagnosticRow("Link Encryption", watch.isConnected ? "AES-GCM E2EE (v\(t.protocolVersion ?? 1))" : "Sealed on reconnect")
                diagnosticRow("BLE Write MTU", t.writeLimitBytes > 0 ? "\(t.writeLimitBytes) bytes" : "—")
                diagnosticRow("BLE RSSI", t.rssi.map { "\($0) dBm · \(t.signalQualityLabel)" } ?? "—")
                diagnosticRow("Wrist Posture", t.bodyLabel)
                diagnosticRow("Session Uptime", uptimeText(t.connectedSince))
                diagnosticRow("Control Packets", "TX \(t.packetsSent) · RX \(t.packetsReceived) · Err \(t.controlErrors)")
                diagnosticRow("Audio Codec", "Speex 16 kHz · 20 ms frames")
                diagnosticRow("Audio Stream", "\(t.audioFramesReceived) frm · \(t.audioFramesDropped) drops (\(String(format: "%.1f", t.audioDropRatePercent))%)")
                diagnosticRow("Audio Payload", formatBytes(t.audioBytesReceived))
                diagnosticRow("Installed Watchfaces", "\(watch.apps.count) · \(formatBytes(t.installedAppsBytes))")
                diagnosticRow("On-Wrist Storage", "0 B (stateless client)")
                diagnosticRow("Reconnects", "\(t.reconnectCount)")
            }
            .font(.yap(14, .medium, relativeTo: .subheadline, limit: 1.6))

            Button {
                showLogsSheet = true
            } label: {
                LabeledContent {
                    HStack(spacing: 6) {
                        Text("\(watch.recentLogs.count) events")
                            .font(.yap(13, relativeTo: .footnote, limit: 1.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                } label: {
                    Label("Watch Optimization Logs", systemImage: "doc.text.magnifyingglass")
                        .foregroundStyle(YapTheme.textPrimary)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("watch_logs_button")
        } header: {
            Text("Watch Resources")
        } footer: {
            Text("Captures BLE signal, MTU, battery, packet, and Speex audio frame telemetry (never transcripts or keys) to optimize reliability over time. Logs also sync to your paired Mac.")
        }
        .accessibilityIdentifier("watch_resources")
    }

    private func resourceTile(icon: String, tint: Color, title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.yap(11, .medium, relativeTo: .caption2, limit: 1.4))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.yap(17, .bold, relativeTo: .headline, limit: 1.4).monospacedDigit())
                .foregroundStyle(YapTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.yap(11, relativeTo: .caption2, limit: 1.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func diagnosticRow(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .font(.yap(12, relativeTo: .caption1, limit: 1.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private var batteryTint: Color {
        if watch.telemetry.isCharging { return .green }
        guard let b = watch.battery else { return .secondary }
        if b <= 15 { return .red }
        if b <= 30 { return YapTheme.warning }
        return .green
    }

    private func signalTint(_ rssi: Int?) -> Color {
        guard let rssi else { return .secondary }
        if rssi >= -72 { return .green }
        if rssi >= -84 { return YapTheme.warning }
        return .red
    }

    private func powerSubtitle(_ t: AloWatchTelemetry) -> String {
        if t.isCharging { return "Charging" }
        if watch.isRecordingVoiceNote { return "Mic active · Jot" }
        if watch.isListening { return "Mic active · Ambient" }
        return t.bodyLabel == "—" ? (watch.isConnected ? "Active" : "Standby") : t.bodyLabel
    }

    private func bleSubtitle(_ t: AloWatchTelemetry) -> String {
        let mtu = t.writeLimitBytes > 0 ? "MTU \(t.writeLimitBytes) B" : "BLE"
        return t.rssi != nil ? "\(t.signalQualityLabel) · \(mtu)" : mtu
    }

    private func audioSubtitle(_ t: AloWatchTelemetry) -> String {
        if t.audioFramesReceived > 0 {
            return "\(formatBytes(t.audioBytesReceived)) · \(String(format: "%.1f", t.audioDropRatePercent))% drop"
        }
        return "Speex 16 kHz · TX \(t.packetsSent)/RX \(t.packetsReceived)"
    }

    private func storageSubtitle(_ t: AloWatchTelemetry) -> String {
        "\(watch.apps.count) apps · \(formatBytes(t.installedAppsBytes)) · 0 B data"
    }

    private func uptimeText(_ since: Date?) -> String {
        guard let since, watch.isConnected else { return "—" }
        let sec = max(0, Int(Date().timeIntervalSince(since)))
        if sec < 60 { return "\(sec)s" }
        if sec < 3600 { return "\(sec / 60)m \(sec % 60)s" }
        return "\(sec / 3600)h \((sec % 3600) / 60)m"
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes <= 0 { return "0 B" }
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.2f MB", kb / 1024.0)
    }

    // MARK: Watch Optimization Logs Sheet

    private var watchLogsSheet: some View {
        NavigationStack {
            Group {
                if watch.recentLogs.isEmpty {
                    ContentUnavailableView {
                        Label("No Watch Logs Yet", systemImage: "doc.text")
                    } description: {
                        Text("Connect your Pebble Watch or tap Refresh to begin recording BLE, battery, and audio optimization telemetry.")
                    }
                } else {
                    List {
                        Section {
                            ForEach(watch.recentLogs.reversed()) { entry in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(entry.event)
                                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(YapTheme.textPrimary)
                                        Spacer()
                                        Text(entry.at.formatted(date: .omitted, time: .standard))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    if !entry.fields.isEmpty {
                                        Text(entry.fields.keys.sorted().compactMap { k in entry.fields[k].map { "\(k)=\($0)" } }.joined(separator: "  "))
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        } header: {
                            Text("Latest \(watch.recentLogs.count) Events (No Transcripts)")
                        }
                    }
                }
            }
            .navigationTitle("Watch Telemetry Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { showLogsSheet = false }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !watch.recentLogs.isEmpty {
                        ShareLink(item: watch.exportLogsText()) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Export watch logs")

                        Button {
                            UIPasteboard.general.string = watch.exportLogsText()
                            copiedLogs = true
                            YapHaptics.light()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedLogs = false
                            }
                        } label: {
                            Image(systemName: copiedLogs ? "checkmark" : "doc.on.doc")
                        }
                        .accessibilityLabel("Copy watch logs")

                        Button(role: .destructive) {
                            watch.clearLogs()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Clear watch logs")
                    }
                }
            }
        }
    }

    // MARK: Live Activity & Connection Test

    private var liveActivitySection: some View {
        Section {
            LabeledContent("Now") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(liveStateColor)
                        .frame(width: 8, height: 8)
                    Text(liveStateText)
                        .multilineTextAlignment(.trailing)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("watch_live_now")

            if let activity = watch.lastActivity {
                LabeledContent("Last Signal") {
                    Text("\(activity.label) · \(activity.at.formatted(date: .omitted, time: .shortened))")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("watch_last_signal")
            }

            if watch.isConnected {
                Button {
                    watch.buzzWatch()
                } label: {
                    Label("Buzz Watch (Test Link)", systemImage: "iphone.radiowaves.left.and.right")
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("watch_buzz_test")
            }
        } header: {
            Text("Live Activity")
        } footer: {
            Text("Tap Buzz Watch to vibrate your wrist, or open the built-in alo app on your watch — every live signal appears here immediately.")
        }
    }

    private var liveStateText: String {
        if watch.update.isRunning { return "Updating pebbalo os…" }
        if watch.isRecordingVoiceNote { return "Streaming voice note…" }
        if watch.isListening { return "Listening for Ambient" }
        switch watch.link {
        case .connected: return "Ready for voice & marks"
        case .noAloOS: return "On Stock PebbleOS"
        case .connecting: return "Connecting…"
        case .away, .none: return "Watch out of reach"
        case .notRecognized: return "Needs pairing"
        case .bluetoothOff: return "Bluetooth off"
        case .bluetoothDenied: return "Bluetooth not allowed"
        case .needsAppUpdate: return "Update alo app"
        }
    }

    private var liveStateColor: Color {
        if watch.isRecordingVoiceNote || watch.isListening { return YapTheme.accent }
        if watch.link == .connected { return .green }
        if watch.link == .connecting || watch.update.isRunning { return YapTheme.warning }
        return .secondary
    }

    // MARK: Watch Controls (Feature Toggles)

    private var controlsSection: some View {
        Section {
            Toggle(isOn: Binding { watch.allowVoiceNotes } set: { watch.setAllowVoiceNotes($0) }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Voice Notes from Watch")
                    Text("Stream dictations from alo Record, the alo watchface, or Quick Launch.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("watch_toggle_voice_notes")

            Toggle(isOn: Binding { watch.allowMarks } set: { watch.setAllowMarks($0) }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Timeline Marks")
                    Text("Bookmark moments from alo Mark or swipe up on the watchface.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("watch_toggle_marks")

            Toggle(isOn: Binding { watch.allowStrikes } set: { watch.setAllowStrikes($0) }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Swipe-Down Strike")
                    Text("Erase the last minute from Ambient by swiping down on the watchface.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("watch_toggle_strikes")

            Toggle(isOn: Binding { watch.showDayRing } set: { watch.setShowDayRing($0) }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Today Activity Ring")
                    Text("Draw today’s speaking rhythm on the alo watchface (timing only, zero words).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("watch_toggle_day_ring")

            if watch.canListen {
                Toggle(isOn: Binding { watch.mayListen } set: { watch.setMayListen($0) }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Listen With the Watch (Ambient)")
                        Text("When you walk away from this iPhone, Ambient uses your watch mic. A red dot shows whenever it may listen.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("watch_listen")
            }
        } header: {
            Text("Watch Features")
        } footer: {
            Text("Everything stays local & encrypted. Privacy Lock and Ghost Mode always override every switch above.")
        }
    }

    // MARK: Watch OS switcher (pebbalo os ↔ PebbleOS)

    private var system: some View {
        Section {
            LabeledContent("Watch OS", value: watch.version.map { "pebbalo os \($0.description)" } ?? "Stock PebbleOS")
                .frame(minHeight: 44)

            if !watch.update.isRunning {
                preflightChecklist
            }

            switch watch.update {
            case .checking: waiting("Checking for pebbalo os…")
            case .downloading(let version): waiting("Downloading pebbalo os \(version.description)…")
            case .sending(let version, let part):
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: part)
                    Text("Sending pebbalo os \(version.description) · \(Int(part * 100))%")
                        .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("watch_progress")
                Button("Stop", role: .destructive) { watch.cancelUpdate() }.frame(minHeight: 44)
            case .restarting: waiting("Your Pebble Watch is restarting…")
            case .upToDate(let version):
                Label("pebbalo os \(version.description) is up to date", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                Button("Check for Updates") { watch.installOS() }
                    .frame(minHeight: 44)
                    .disabled(!watch.canInstall)
                    .accessibilityIdentifier("watch_install")
            case .done(let version):
                Label("Updated to pebbalo os \(version.description)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                Button("Check for Updates") { watch.installOS() }
                    .frame(minHeight: 44)
                    .disabled(!watch.canInstall)
                    .accessibilityIdentifier("watch_install")
            case .idle, .failed:
                if case .failed(let problem) = watch.update { YapPeopleProblem(text: YapWatchCopy.update(problem)) }
                Button(watch.version == nil ? "Switch to pebbalo os" : "Check for Updates") { watch.installOS() }
                    .frame(minHeight: 44)
                    .disabled(!watch.canInstall)
                    .accessibilityIdentifier("watch_install")
            }

            if !watch.update.isRunning && !watch.canInstall {
                Text("Bring your Pebble Watch nearby to check for updates.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            DisclosureGroup("Switch Back to Stock PebbleOS", isExpanded: $showSwitchBackInfo) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("pebbalo os installs into your watch’s second system slot and never wipes your watchfaces, apps, or data.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("To return to stock PebbleOS anytime, open the Pebble app and install its PebbleOS update (or hold Back + Up + Select on the watch for recovery).")
                        .font(.footnote).foregroundStyle(.secondary)
                    NavigationLink("Use Pebble App-Only Mode Instead", value: YapSettingsRoute.pebble)
                        .font(.footnote)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Watch OS")
        } footer: {
            if watch.update.isRunning {
                Text("Keep your watch near this iPhone. The transfer continues in the background if your iPhone locks. If you stop, nothing on your watch changes.")
            } else if watch.version == nil {
                Text("Switching to pebbalo os keeps all your watchfaces and data intact, adds direct voice streaming and Privacy Lock, and takes a few minutes.")
            }
        }
    }

    private var preflightChecklist: some View {
        VStack(alignment: .leading, spacing: 6) {
            preflightRow(
                ok: watch.board != nil,
                text: watch.board.map { "\($0.kind.name) (\($0.name)) confirmed" } ?? "Connect watch to confirm board"
            )
            preflightRow(
                ok: batteryReady,
                text: watch.battery.map { $0 >= 50 ? "Battery \($0)% — ready to install" : "Battery \($0)% — charge to 50% first" } ?? "Battery ≥ 50% required to install"
            )
            preflightRow(ok: true, text: "Dual-slot safe — keeps watchfaces & data intact")
            preflightRow(ok: true, text: "Signed official pebbalo os release verified on-device")
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func preflightRow(ok: Bool, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? Color.secondary : YapTheme.warning)
                .font(.footnote)
            Text(text)
                .font(.footnote)
                .foregroundStyle(ok ? Color.secondary : YapTheme.warning)
        }
    }

}

/// The words of the page, short and plain.
enum YapWatchCopy {
    static func link(_ link: AloWatchManager.Link, battery: Int?) -> String {
        switch link {
        case .none, .away: return "Not nearby"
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
        case .locked: return "Privacy Lock is on, here or on the watch."
        case .alreadyPaired: return "The watch is paired with somebody. On it, choose Settings → alo → Forget alo."
        case .mismatch: return "The numbers didn’t match. Nothing was paired."
        case .ownedElsewhere: return "The watch is paired with another phone. Forget it there first."
        case .failed: return "The connection was lost. Keep the watch close and try again."
        }
    }

    static func update(_ problem: AloWatchManager.UpdateProblem) -> String {
        switch problem {
        case .install(let failure): return install(failure)
        case .ownedElsewhere: return "Only the phone this watch is paired with can do that."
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
        case .locked: return "Privacy Lock is on, so it stopped. The watch hasn’t changed."
        case .unknownWatch: return "The exact model can’t be confirmed, so nothing is installed on it."
        case .notYet(let board): return "pebbalo os isn’t ready for this model yet (\(board.name))."
        case .wrongBoard: return "That file is for another watch. Nothing was sent."
        case .inRecovery: return "The watch is in recovery. Install PebbleOS from the Pebble app first."
        case .oneSlot: return "This watch has no room for a second system."
        case .refused: return "The watch said no. Charge it and try again."
        case .lowBattery: return "Charge the watch to 50% first."
        case .crowded: return "The Pebble app is using the watch. Close it and try again."
        case .lost: return "The watch went out of reach. Try again, and it goes on from there."
        case .badFile: return "That file can’t be read."
        case .notForThisWatch: return "That watchface isn’t made for this watch."
        case .cancelled: return "Stopped."
        }
    }

    static func app(_ failure: AloInstallFailure) -> String {
        switch failure {
        case .badFile: return "That isn’t a watchface file."
        case .notForThisWatch: return "That watchface isn’t made for this watch."
        default: return install(failure)
        }
    }
}
