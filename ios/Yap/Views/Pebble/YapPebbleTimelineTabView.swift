import SwiftUI
import YapCore
import YapWatch

/// Pebble Companion → Timeline tab: pushes Phone + Mac Ambient Mode moments, meetings, marks, voice notes,
/// and daily activity recaps directly into the watch's native Pebble Timeline app.
struct YapPebbleTimelineTabView: View {
    @EnvironmentObject private var model: YapAppModel
    @ObservedObject var watch: AloWatchManager

    @State private var inspectedPin: PebbleTimelinePin?
    @State private var isConfirmingClear = false

    private var isLocked: Bool { watch.isLocked || model.isPrivacyLockOnOrUnknown }

    private var settings: PebbleTimelineSettings { watch.timelineSettings }

    private var phoneAmbientCount: Int {
        watch.timelinePins.filter { $0.source == .iphoneAmbient }.count
    }

    private var macAmbientCount: Int {
        watch.timelinePins.filter { $0.source == .macAmbient }.count
    }

    private var groupedPins: [(title: String, pins: [PebbleTimelinePin])] {
        let cal = Calendar.current
        var today: [PebbleTimelinePin] = []
        var yesterday: [PebbleTimelinePin] = []
        var earlier: [PebbleTimelinePin] = []
        for pin in watch.timelinePins {
            if cal.isDateInToday(pin.timestamp) {
                today.append(pin)
            } else if cal.isDateInYesterday(pin.timestamp) {
                yesterday.append(pin)
            } else {
                earlier.append(pin)
            }
        }
        var result: [(String, [PebbleTimelinePin])] = []
        if !today.isEmpty { result.append(("Today", today)) }
        if !yesterday.isEmpty { result.append(("Yesterday", yesterday)) }
        if !earlier.isEmpty { result.append(("Earlier", earlier)) }
        return result
    }

    var body: some View {
        Form {
            heroSection
            sourcesSection
            privacyWindowSection
            livePinsSection
        }
        .yapSettingsPage()
        .contentMargins(.bottom, 96, for: .scrollContent)
        .onAppear {
            if !isLocked { model.watch.refreshTimelinePinsNow() }
        }
        .sheet(item: $inspectedPin) { pin in
            YapPebblePinPreviewSheet(pin: pin)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Status & Quick Sync Hero

    private var heroSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(YapTheme.accent.opacity(0.14))
                            .frame(width: 44, height: 44)
                        Image(systemName: "calendar.day.timeline.left")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(YapTheme.accent)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Pebble Timeline")
                            .font(.headline)
                            .foregroundStyle(YapTheme.textPrimary)
                        if watch.timelineStatus.isSyncing {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("Syncing pins to watch…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } else if let syncedAt = watch.timelineStatus.lastSyncedAt {
                            Text("\(watch.timelineStatus.syncedCount) pins on watch · Synced \(syncedAt.formatted(date: .omitted, time: .shortened))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("\(watch.timelinePins.count) ready · Press Up on your watch face to scroll past moments")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }

                // Phone + Mac source summary pills
                HStack(spacing: 8) {
                    sourcePill(icon: "iphone", label: "iPhone Ambient", count: phoneAmbientCount, tint: YapTheme.accent)
                    sourcePill(icon: "laptopcomputer", label: "Mac Ambient", count: macAmbientCount, tint: .teal)
                }

                if let problem = watch.timelineStatus.lastProblem {
                    YapPeopleProblem(text: problem)
                }

                HStack(spacing: 10) {
                    Button {
                        YapHaptics.light()
                        model.watch.refreshTimelinePinsNow()
                        watch.syncTimelineNow()
                    } label: {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(YapTheme.accent)
                    .disabled(watch.timelineStatus.isSyncing || !watch.canInstall)
                    .accessibilityIdentifier("pebble_timeline_sync_now")

                    Button {
                        YapHaptics.light()
                        watch.sendTestTimelinePin()
                    } label: {
                        Label("Test Pin", systemImage: "pin.fill")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.bordered)
                    .disabled(watch.timelineStatus.isSyncing || !watch.canInstall)
                    .accessibilityIdentifier("pebble_timeline_test_pin")
                }
            }
            .padding(.vertical, 4)

            Toggle(isOn: Binding(
                get: { settings.isEnabled },
                set: { enabled in
                    watch.updateTimelineSettings { $0.isEnabled = enabled }
                    if !enabled { watch.clearWatchTimeline() }
                }
            )) {
                Text("Push Ambient & Activity to Timeline")
                Text("Shows your iPhone and Mac moments right in the watch’s built-in Timeline app.")
            }
            .accessibilityIdentifier("pebble_timeline_enabled")
        } footer: {
            Text("Press Up on your watch face for Past Timeline (recent Ambient moments & meetings) or Down for Future Timeline.")
        }
    }

    private func sourcePill(icon: String, label: String, count: Int, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(YapTheme.textPrimary)
                .lineLimit(1)
            Text("\(count)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(tint.opacity(0.11), in: Capsule())
    }

    // MARK: - Sources

    private var sourcesSection: some View {
        Section {
            Toggle(isOn: binding(\.includePhoneAmbient)) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("iPhone Ambient Mode")
                        Text("Spoken moments, open loops, and decisions heard on this iPhone")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "iphone").foregroundStyle(YapTheme.accent) }
            }

            Toggle(isOn: binding(\.includeMacAmbient)) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mac Ambient Mode")
                        Text("Ambient moments and highlights synced from your paired Mac")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "laptopcomputer").foregroundStyle(.teal) }
            }

            Toggle(isOn: binding(\.includeMeetings)) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Meetings (Phone & Mac)")
                        Text("Recorded meetings with calendar layout and participants")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "person.2.fill").foregroundStyle(.indigo) }
            }

            Toggle(isOn: binding(\.includeVoiceNotes)) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Voice Notes & Watch Jots")
                        Text("Recent voice dictations from wrist or phone")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "waveform").foregroundStyle(.orange) }
            }

            Toggle(isOn: binding(\.includeMarks)) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Marked Moments")
                        Text("Bookmarks tapped on your wrist or in alo")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "bookmark.fill").foregroundStyle(.red) }
            }

            Toggle(isOn: binding(\.includeActivitySummaries)) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Daily Activity Recap")
                        Text("Compact Phone + Mac ambient count & time digest")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "sparkles").foregroundStyle(.secondary) }
            }
        } header: {
            Text("Timeline Sources")
        }
        .disabled(!settings.isEnabled)
    }

    // MARK: - Privacy & History Window

    private var privacyWindowSection: some View {
        Section {
            Toggle(isOn: binding(\.titlesOnly)) {
                Text("Titles & Times Only")
                Text("Hides transcript snippets and highlights on the watch screen.")
            }

            Picker("Timeline Window", selection: Binding(
                get: { settings.windowHours },
                set: { hours in watch.updateTimelineSettings { $0.windowHours = hours } }
            )) {
                Text("Last 24 Hours").tag(24)
                Text("Last 48 Hours").tag(48)
                Text("Last 5 Days").tag(120)
            }

            Picker("Max Pins on Watch", selection: Binding(
                get: { settings.maxPins },
                set: { count in watch.updateTimelineSettings { $0.maxPins = count } }
            )) {
                Text("20 Pins").tag(20)
                Text("40 Pins").tag(40)
                Text("60 Pins").tag(60)
            }

            Button("Clear alo Pins from Watch", role: .destructive) {
                isConfirmingClear = true
            }
            .disabled(watch.timelineStatus.isSyncing)
            .confirmationDialog("Clear alo Timeline pins?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                Button("Clear Pins", role: .destructive) { watch.clearWatchTimeline() }
            } message: {
                Text("Removes alo pins from your Pebble Timeline. Your journal on iPhone and Mac is untouched.")
            }
        } header: {
            Text("Privacy & Window")
        } footer: {
            Text("Pins sync strictly over local Bluetooth. Turning on Privacy Lock or Ghost Mode stops syncing and clears alo pins from the watch automatically.")
        }
    }

    // MARK: - Live Watch Timeline Preview

    @ViewBuilder
    private var livePinsSection: some View {
        if groupedPins.isEmpty {
            Section("On Your Watch Timeline") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(settings.isEnabled ? "No moments in the last \(settings.windowHours) hours yet" : "Timeline sync is paused")
                        .font(.subheadline.weight(.medium))
                    Text("Once Ambient Mode on your iPhone or Mac captures moments, they appear here and push automatically to your Pebble Timeline.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
        } else {
            ForEach(groupedPins, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.pins) { pin in
                        Button {
                            inspectedPin = pin
                        } label: {
                            pinRow(pin)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func pinRow(_ pin: PebbleTimelinePin) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Circle()
                .fill(Self.color(for: pin.source))
                .frame(width: 10, height: 10)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(pin.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(YapTheme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(pin.timestamp.formatted(date: .omitted, time: .shortened))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text(pin.subtitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Self.color(for: pin.source))
                        .lineLimit(1)
                    if pin.durationMinutes > 1 {
                        Text("· \(pin.durationMinutes)m")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if !pin.body.isEmpty {
                    Text(pin.body)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private func binding(_ keyPath: WritableKeyPath<PebbleTimelineSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { value in watch.updateTimelineSettings { $0[keyPath: keyPath] = value } }
        )
    }

    static func color(for source: PebbleTimelineSource) -> Color {
        switch source {
        case .iphoneAmbient: return YapTheme.accent
        case .macAmbient: return .teal
        case .meeting: return .indigo
        case .voiceNote: return .orange
        case .mark: return .red
        case .activity: return .secondary
        }
    }
}

/// Watch-face style preview sheet showing exactly how a pin appears when opened in PebbleOS Timeline.
private struct YapPebblePinPreviewSheet: View {
    let pin: PebbleTimelinePin
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Simulated Pebble Timeline header banner
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(pin.timestamp.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.9))
                            Spacer()
                            if pin.durationMinutes > 0 {
                                Text("\(pin.durationMinutes)m")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(.white.opacity(0.22), in: Capsule())
                            }
                        }
                        Text(pin.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                        Text(pin.subtitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(YapPebbleTimelineTabView.color(for: pin.source), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if !pin.body.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("SUMMARY")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(pin.body)
                                .font(.body)
                                .foregroundStyle(YapTheme.textPrimary)
                        }
                    }

                    ForEach(Array(zip(pin.headings.indices, pin.headings)), id: \.0) { index, heading in
                        if index < pin.paragraphs.count {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(heading.uppercased())
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                Text(pin.paragraphs[index])
                                    .font(.subheadline)
                                    .foregroundStyle(YapTheme.textPrimary)
                            }
                        }
                    }

                    Divider()

                    HStack {
                        Label("Source: \(pin.deviceLabel)", systemImage: pin.source == .macAmbient ? "laptopcomputer" : "iphone")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(pin.encodeBinary().count) B")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            .navigationTitle("Watch Pin Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
