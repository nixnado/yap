import SwiftUI
import UniformTypeIdentifiers
import YapCore
import YapWatch

// MARK: - Pebble Companion Tabs & Floating Glass Bar

enum YapPebbleTab: String, CaseIterable, Identifiable {
    case watch
    case faces
    case timeline
    case buttons
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .watch: return "Watch"
        case .faces: return "Faces"
        case .timeline: return "Timeline"
        case .buttons: return "Buttons"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .watch: return "watch.analog"
        case .faces: return "clock.badge.checkmark"
        case .timeline: return "calendar.day.timeline.left"
        case .buttons: return "button.horizontal.top.press"
        case .settings: return "slider.horizontal.3"
        }
    }
}

/// Bottom floating glass pill tab bar turning Pebble Watch into its own self-contained companion app inside alo.
struct YapPebbleFloatingBar: View {
    @Binding var selected: YapPebbleTab
    let timelineCount: Int
    @Namespace private var pillNamespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(YapPebbleTab.allCases) { tab in
                let isSelected = selected == tab
                Button {
                    guard selected != tab else { return }
                    YapHaptics.light()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        selected = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 16, weight: isSelected ? .semibold : .medium))
                            if tab == .timeline, timelineCount > 0, !isSelected {
                                Circle()
                                    .fill(YapTheme.accent)
                                    .frame(width: 6, height: 6)
                                    .offset(x: 4, y: -2)
                            }
                        }
                        Text(tab.title)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? YapTheme.accent : YapTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(YapTheme.accent.opacity(0.14))
                                .matchedGeometryEffect(id: "pebbleTabPill", in: pillNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pebble_tab_\(tab.rawValue)")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .modifier(PebbleBarGlass())
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}

private struct PebbleBarGlass: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5) }
    }
}

// MARK: - Faces & Apps Locker Tab

struct YapPebbleLockerTabView: View {
    @ObservedObject var watch: AloWatchManager
    @Binding var isAddingApp: Bool

    private var watchfaces: [PebbleShelfItem] { watch.apps.filter(\.isWatchface) }
    private var watchapps: [PebbleShelfItem] { watch.apps.filter { !$0.isWatchface } }

    var body: some View {
        Form {
            if case .adding(let part) = watch.appWork {
                Section {
                    ProgressView(value: part) {
                        Text("Installing on watch… \(Int(part * 100))%")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            } else if case .failed(let failure) = watch.appWork {
                Section {
                    YapPeopleProblem(text: YapWatchCopy.app(failure))
                }
            }

            Section {
                if watchfaces.isEmpty {
                    Text("No custom watchfaces installed yet. Install alo Ink below or import any .pbw watchface.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(watchfaces) { face in
                        lockerRow(face, isFace: true)
                    }
                    .onMove { source, destination in
                        var reordered = watchfaces
                        reordered.move(fromOffsets: source, toOffset: destination)
                        watch.reorderApps((reordered + watchapps).map(\.id))
                    }
                }
            } header: {
                Text("Watchfaces")
            } footer: {
                Text("Tap a watchface to activate it immediately on your watch.")
            }

            Section {
                if watchapps.isEmpty {
                    Text("No custom watchapps installed yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(watchapps) { app in
                        lockerRow(app, isFace: false)
                    }
                    .onMove { source, destination in
                        var reordered = watchapps
                        reordered.move(fromOffsets: source, toOffset: destination)
                        watch.reorderApps((watchfaces + reordered).map(\.id))
                    }
                }
            } header: {
                Text("Watchapps")
            } footer: {
                Text("Tap Launch to open an app directly on your watch.")
            }

            Section {
                bundledRow(
                    title: "alo Ink Watchface",
                    detail: "Paints today’s ambient activity ring on your wrist",
                    resource: "alo-ink-watchface",
                    symbol: "circle.dashed"
                )
                bundledRow(
                    title: "alo Watchapp",
                    detail: "Record voice notes, mark moments, and view alo status",
                    resource: "alo-pebble",
                    symbol: "waveform.circle"
                )
                Button {
                    watch.dismissProblem()
                    isAddingApp = true
                } label: {
                    Label("Import .pbw File…", systemImage: "plus.circle.fill")
                }
                .disabled(watch.appWork != nil || watch.update.isRunning || !watch.canInstall)
                .accessibilityIdentifier("pebble_import_pbw")
            } header: {
                Text("Install on Watch")
            } footer: {
                Text("Works with any Pebble .pbw watchface or watchapp from Rebble, Core Devices, or your own builds.")
            }

            Section {
                NavigationLink("Use Stock PebbleOS App-Only Setup", value: YapSettingsRoute.pebble)
            } footer: {
                Text("Share .pbw files into the official Pebble app if you prefer to let it own the Bluetooth session.")
            }
        }
        .yapSettingsPage()
        .contentMargins(.bottom, 96, for: .scrollContent)
    }

    private func lockerRow(_ item: PebbleShelfItem, isFace: Bool) -> some View {
        let isActive = isFace && watch.activeWatchfaceID == item.id
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill((isActive ? YapTheme.accent : Color.secondary).opacity(0.14))
                    .frame(width: 36, height: 36)
                Image(systemName: isFace ? "clock.fill" : "app.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isActive ? YapTheme.accent : .secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(YapTheme.textPrimary)
                if !item.maker.isEmpty {
                    Text(item.maker)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            if watch.appWork == .removing(item.id) {
                ProgressView()
            } else if isActive {
                Text("Active")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(YapTheme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(YapTheme.accent.opacity(0.14), in: Capsule())
            } else {
                Button(isFace ? "Set Active" : "Launch") {
                    YapHaptics.light()
                    watch.launchApp(item.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!watch.canInstall || watch.appWork != nil)
            }
        }
        .padding(.vertical, 2)
        .swipeActions {
            Button("Remove", role: .destructive) { watch.remove(app: item.id) }
                .disabled(watch.appWork != nil)
        }
    }

    private func bundledRow(title: String, detail: String, resource: String, symbol: String) -> some View {
        let url = Bundle.main.url(forResource: resource, withExtension: "pbw")
        return Button {
            guard let url, let data = try? Data(contentsOf: url) else { return }
            YapHaptics.light()
            watch.dismissProblem()
            watch.add(app: data)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(YapTheme.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(YapTheme.textPrimary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Install")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(YapTheme.accent)
            }
            .padding(.vertical, 2)
        }
        .disabled(url == nil || watch.appWork != nil || watch.update.isRunning || !watch.canInstall)
    }
}

// MARK: - Buttons & Quick Launch Tab

struct YapPebbleButtonsTabView: View {
    @ObservedObject var watch: AloWatchManager

    private struct QuickLaunchOption: Identifiable, Hashable {
        let id: String
        let title: String
        let uuid: UUID?
    }

    private var options: [QuickLaunchOption] {
        var list: [QuickLaunchOption] = [QuickLaunchOption(id: "none", title: "Off", uuid: nil)]
        for app in watch.apps where !app.isWatchface {
            list.append(QuickLaunchOption(id: app.id.uuidString, title: app.name, uuid: app.id))
        }
        for sys in PebbleSystemApp.allCases {
            list.append(QuickLaunchOption(id: sys.uuid.uuidString, title: sys.displayName, uuid: sys.uuid))
        }
        return list
    }

    var body: some View {
        Form {
            Section {
                ForEach([PebbleQuickLaunchSlot.holdUp, .holdSelect, .holdDown, .holdBack]) { slot in
                    quickLaunchPicker(for: slot)
                }
            } header: {
                Text("Long-Press Quick Launch")
            } footer: {
                Text("Hold a button from your watchface to jump straight into an app or toggle Quiet Time.")
            }

            Section {
                ForEach([PebbleQuickLaunchSlot.tapUp, .tapDown]) { slot in
                    quickLaunchPicker(for: slot)
                }
            } header: {
                Text("Single-Click Shortcuts")
            } footer: {
                Text("Tip: Map Tap Up to Timeline Past and Tap Down to Timeline Future to scroll your Phone & Mac Ambient Mode moments with one click.")
            }

            Section {
                ForEach([PebbleQuickLaunchSlot.comboBackUp, .comboUpDown]) { slot in
                    quickLaunchPicker(for: slot)
                }
            } header: {
                Text("Button Combos")
            }

            Section {
                guideRow("Watch Launcher → alo", detail: "Record voice notes, mark moments, toggle Ghost Mode, or engage Privacy Lock.")
                guideRow("alo Watchface", detail: "Wake screen, tap to record/stop, swipe up to mark, swipe down to strike the last minute.")
                guideRow("Cover With Palm", detail: "While recording: stops immediately. During Ambient: cover ~0.5 s to pause 15 min.")
            } header: {
                Text("Wrist Gestures & Haptics")
            } footer: {
                Text("Haptics: tick = marked · click = mic open · thud = paused · double-tick = nothing kept.")
            }
        }
        .yapSettingsPage()
        .contentMargins(.bottom, 96, for: .scrollContent)
    }

    private func quickLaunchPicker(for slot: PebbleQuickLaunchSlot) -> some View {
        let current = watch.watchPrefs.binding(for: slot)
        let currentID = current.enabled ? (current.uuid?.uuidString ?? "none") : "none"
        return Picker(slot.displayName, selection: Binding(
            get: { currentID },
            set: { newID in
                let match = options.first { $0.id == newID }
                let binding = PebbleQuickLaunchBinding(enabled: match?.uuid != nil, uuid: match?.uuid)
                watch.updateWatchPrefs { $0.setBinding(binding, for: slot) }
            }
        )) {
            ForEach(options) { opt in
                Text(opt.title).tag(opt.id)
            }
        }
    }

    private func guideRow(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.medium))
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Official Pebble Settings Hub + Sub-Pages

struct YapPebbleSettingsHubView: View {
    @ObservedObject var watch: AloWatchManager
    @Binding var isForgetting: Bool
    @State private var isConfirmingReset = false

    var body: some View {
        Form {
            if watch.isSyncingPrefs {
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Syncing settings to Pebble…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let problem = watch.lastPrefsSyncProblem {
                Section {
                    YapPeopleProblem(text: problem)
                }
            }

            Section {
                NavigationLink {
                    YapPebbleDisplaySettingsPage(watch: watch)
                } label: {
                    settingsRow(
                        icon: "sun.max.fill",
                        tint: .orange,
                        title: "Display & Backlight",
                        summary: "\(watch.watchPrefs.backlightPreset.displayName) · \(watch.watchPrefs.systemTextSize.displayName) text"
                    )
                }

                NavigationLink {
                    YapPebbleQuietTimeSettingsPage(watch: watch)
                } label: {
                    settingsRow(
                        icon: "moon.fill",
                        tint: .indigo,
                        title: "Quiet Time",
                        summary: watch.watchPrefs.quietTimeManual ? "Active now" : (watch.watchPrefs.quietTimeWeekdayEnabled ? "Scheduled" : "Off")
                    )
                }

                NavigationLink {
                    YapPebbleVibrationSettingsPage(watch: watch)
                } label: {
                    settingsRow(
                        icon: "iphone.radiowaves.left.and.right",
                        tint: .pink,
                        title: "Vibration & Sound",
                        summary: "\(watch.watchPrefs.vibeIntensity.displayName) · \(watch.watchPrefs.vibeNotifications.displayName)"
                    )
                }

                NavigationLink {
                    YapPebbleNotificationsSettingsPage(watch: watch)
                } label: {
                    settingsRow(
                        icon: "bell.badge.fill",
                        tint: .red,
                        title: "Notifications & Media",
                        summary: watch.watchPrefs.respectPhoneSilence ? "Respects Focus/DND" : "All alerts"
                    )
                }

                NavigationLink {
                    YapPebbleClockUnitsSettingsPage(watch: watch)
                } label: {
                    settingsRow(
                        icon: "globe",
                        tint: YapTheme.accent,
                        title: "Clock, Units & System",
                        summary: "\(watch.watchPrefs.clock24h ? "24-hour" : "12-hour") · \(watch.watchPrefs.imperialUnits ? "Imperial" : "Metric")"
                    )
                }
            } header: {
                Text("Watch Preferences")
            } footer: {
                Text("Changes sync straight to your watch over PebbleOS BlobDB whenever nearby.")
            }

            Section {
                Button {
                    YapHaptics.light()
                    watch.syncAllWatchPrefs()
                } label: {
                    Label("Push All Settings to Watch", systemImage: "arrow.up.circle")
                }
                .disabled(watch.isSyncingPrefs || !watch.canInstall)

                Button {
                    YapHaptics.light()
                    watch.syncClockNow()
                } label: {
                    Label("Sync Clock & Time Zone Now", systemImage: "clock.arrow.2.circlepath")
                }
                .disabled(!watch.canInstall)

                Button("Reset Watch Preferences to Defaults") {
                    isConfirmingReset = true
                }
                .confirmationDialog("Reset Pebble preferences?", isPresented: $isConfirmingReset, titleVisibility: .visible) {
                    Button("Reset to Defaults", role: .destructive) { watch.resetWatchPrefsToDefaults() }
                } message: {
                    Text("Restores display, Quiet Time, vibration, notification, and Quick Launch settings to PebbleOS defaults.")
                }
            } header: {
                Text("Sync & Defaults")
            }

            Section {
                Button("Forget This Pebble Watch", role: .destructive) { isForgetting = true }
                    .disabled(watch.update.isRunning)
            }
        }
        .yapSettingsPage()
        .contentMargins(.bottom, 96, for: .scrollContent)
    }

    private func settingsRow(icon: String, tint: Color, title: String, summary: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.opacity(0.16))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(YapTheme.textPrimary)
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Sub-Page 1: Display & Backlight

struct YapPebbleDisplaySettingsPage: View {
    @ObservedObject var watch: AloWatchManager

    private var p: PebbleWatchPrefs { watch.watchPrefs }

    var body: some View {
        Form {
            Section("Backlight") {
                Toggle("Backlight", isOn: bool(\.backlightEnabled))
                Toggle("Motion Enabled", isOn: bool(\.backlightMotion))
                Toggle("Ambient Light Sensor", isOn: bool(\.ambientLightSensor))

                Picker("Preset", selection: val(\.backlightPreset)) {
                    ForEach(PebbleBacklightPreset.allCases) { Text($0.displayName).tag($0) }
                }

                Picker("Intensity", selection: val(\.backlightIntensity)) {
                    ForEach(PebbleBacklightIntensity.allCases) { Text($0.displayName).tag($0) }
                }

                Picker("Timeout", selection: val(\.backlightTimeoutMs)) {
                    Text("3 seconds").tag(UInt32(3_000))
                    Text("5 seconds").tag(UInt32(5_000))
                    Text("8 seconds").tag(UInt32(8_000))
                    Text("10 seconds").tag(UInt32(10_000))
                }

                Picker("Wake on Tap", selection: val(\.backlightTouchWake)) {
                    ForEach(PebbleBacklightTouchWake.allCases) { Text($0.displayName).tag($0) }
                }
            }

            Section("Theme & Text") {
                Picker("Dark Mode", selection: val(\.darkMode)) {
                    ForEach(PebbleDarkMode.allCases) { Text($0.displayName).tag($0) }
                }
                if p.darkMode == .scheduled {
                    PebbleScheduleRow(label: "Dark Mode Hours", schedule: val(\.darkModeSchedule))
                }

                Picker("System Text Size", selection: val(\.systemTextSize)) {
                    ForEach(PebbleTextSize.allCases) { Text($0.displayName).tag($0) }
                }

                Picker("Notification Text Size", selection: val(\.notificationTextSize)) {
                    ForEach(PebbleNotificationTextSize.allCases) { Text($0.displayName).tag($0) }
                }

                Picker("Accent Color", selection: val(\.accentColor)) {
                    ForEach(PebbleAccentColor.allCases) { Text($0.displayName).tag($0) }
                }
            }

            Section("Timeline Quick View") {
                Toggle("Timeline Quick View", isOn: bool(\.timelineQuickViewEnabled))
                if p.timelineQuickViewEnabled {
                    Picker("Show Before Event", selection: val(\.timelineQuickViewMinsBefore)) {
                        Text("At start").tag(UInt16(0))
                        Text("5 minutes").tag(UInt16(5))
                        Text("10 minutes").tag(UInt16(10))
                        Text("15 minutes").tag(UInt16(15))
                        Text("30 minutes").tag(UInt16(30))
                    }
                }
            }

            Section("Navigation & Power") {
                Toggle("Touch Screen", isOn: bool(\.touchEnabled))
                Toggle("Touch Menu Navigation", isOn: bool(\.touchNavigationMenu))
                Toggle("Menu Scroll Wrap-Around", isOn: bool(\.menuScrollWrapAround))
                Toggle("Left-Handed Orientation", isOn: bool(\.leftHandedMode))
                Toggle("Standby Mode", isOn: bool(\.standbyMode))
            }
        }
        .yapSettingsPage()
        .navigationTitle("Display & Backlight")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bool(_ kp: WritableKeyPath<PebbleWatchPrefs, Bool>) -> Binding<Bool> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }

    private func val<T>(_ kp: WritableKeyPath<PebbleWatchPrefs, T>) -> Binding<T> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }
}

// MARK: - Sub-Page 2: Quiet Time

struct YapPebbleQuietTimeSettingsPage: View {
    @ObservedObject var watch: AloWatchManager

    var body: some View {
        Form {
            Section {
                Toggle("Quiet Time Now", isOn: bool(\.quietTimeManual))
                Toggle("Calendar Aware", isOn: bool(\.quietTimeCalendarAware))
            } footer: {
                Text("Mutes vibration and alerts on your wrist. You can also toggle Quiet Time anytime by holding the Back button on your watch.")
            }

            Section("Schedules") {
                Toggle("Weekday Schedule", isOn: bool(\.quietTimeWeekdayEnabled))
                if watch.watchPrefs.quietTimeWeekdayEnabled {
                    PebbleScheduleRow(label: "Weekdays", schedule: val(\.quietTimeWeekdaySchedule))
                }
                Toggle("Weekend Schedule", isOn: bool(\.quietTimeWeekendEnabled))
                if watch.watchPrefs.quietTimeWeekendEnabled {
                    PebbleScheduleRow(label: "Weekends", schedule: val(\.quietTimeWeekendSchedule))
                }
            }

            Section("During Quiet Time") {
                Picker("Interruptions", selection: val(\.quietTimeInterruptions)) {
                    ForEach(PebbleQuietInterruptions.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Show Notifications Quietly", isOn: bool(\.quietTimeShowNotifications))
                Toggle("Motion Backlight", isOn: bool(\.quietTimeMotionBacklight))
                Toggle("Notification Backlight", isOn: bool(\.quietTimeNotificationBacklight))
                Toggle("Auto-Dismiss Notifications", isOn: bool(\.quietTimeAutoDismiss))
                Toggle("Mute Speaker", isOn: bool(\.quietTimeMuteSpeaker))
            }
        }
        .yapSettingsPage()
        .navigationTitle("Quiet Time")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bool(_ kp: WritableKeyPath<PebbleWatchPrefs, Bool>) -> Binding<Bool> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }

    private func val<T>(_ kp: WritableKeyPath<PebbleWatchPrefs, T>) -> Binding<T> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }
}

// MARK: - Sub-Page 3: Vibration & Sound

struct YapPebbleVibrationSettingsPage: View {
    @ObservedObject var watch: AloWatchManager

    var body: some View {
        Form {
            Section("Intensity") {
                Picker("System Vibration", selection: val(\.vibeIntensity)) {
                    ForEach(PebbleVibeIntensity.allCases) { Text($0.displayName).tag($0) }
                }
                Button("Test Vibration on Watch") {
                    YapHaptics.light()
                    watch.buzzWatch()
                }
                .disabled(!watch.isConnected)
            }

            Section("Vibration Patterns") {
                patternPicker("Notifications", kp: \.vibeNotifications)
                patternPicker("Incoming Calls", kp: \.vibeCalls)
                patternPicker("Alarms", kp: \.vibeAlarms)
                patternPicker("Hourly Notice", kp: \.vibeHourly)
                patternPicker("On Disconnect", kp: \.vibeOnDisconnect)
            }

            Section("Feedback & Audio") {
                Picker("Menu Scrolling", selection: val(\.menuScrollVibe)) {
                    ForEach(PebbleMenuScrollVibe.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Mute Watch Speaker", isOn: bool(\.speakerMuted))
            }
        }
        .yapSettingsPage()
        .navigationTitle("Vibration & Sound")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func patternPicker(_ title: String, kp: WritableKeyPath<PebbleWatchPrefs, PebbleVibePattern>) -> some View {
        Picker(title, selection: val(kp)) {
            ForEach(PebbleVibePattern.allCases) { Text($0.displayName).tag($0) }
        }
    }

    private func bool(_ kp: WritableKeyPath<PebbleWatchPrefs, Bool>) -> Binding<Bool> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }

    private func val<T>(_ kp: WritableKeyPath<PebbleWatchPrefs, T>) -> Binding<T> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }
}

// MARK: - Sub-Page 4: Notifications & Media

struct YapPebbleNotificationsSettingsPage: View {
    @ObservedObject var watch: AloWatchManager

    var body: some View {
        Form {
            Section("Alerts") {
                Toggle("Notification Backlight", isOn: bool(\.notifBacklight))
                Toggle("Delay Notification Vibration", isOn: bool(\.notifVibeDelay))
                Toggle("Respect Phone Focus / DND", isOn: bool(\.respectPhoneSilence))
                Toggle("Sync Notification Dismissals", isOn: bool(\.notifDismissalSync))

                Picker("Screen Timeout", selection: val(\.notifTimeoutMs)) {
                    Text("30 seconds").tag(UInt32(30_000))
                    Text("1 minute").tag(UInt32(60_000))
                    Text("3 minutes").tag(UInt32(180_000))
                    Text("5 minutes").tag(UInt32(300_000))
                    Text("10 minutes").tag(UInt32(600_000))
                }

                Picker("Group by Sender", selection: val(\.notifGrouping)) {
                    ForEach(PebbleNotificationGrouping.allCases) { Text($0.displayName).tag($0) }
                }

                Picker("Status Bar Style", selection: val(\.notifStatusBar)) {
                    ForEach(PebbleNotificationStatusBar.allCases) { Text($0.displayName).tag($0) }
                }
            }

            Section("Music App Controls") {
                Toggle("Show Volume Controls", isOn: bool(\.musicShowVolumeControls))
                Toggle("Show Progress Bar", isOn: bool(\.musicShowProgressBar))
                Toggle("Show Album Art", isOn: bool(\.musicShowAlbumArt))
            }
        }
        .yapSettingsPage()
        .navigationTitle("Notifications & Media")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bool(_ kp: WritableKeyPath<PebbleWatchPrefs, Bool>) -> Binding<Bool> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }

    private func val<T>(_ kp: WritableKeyPath<PebbleWatchPrefs, T>) -> Binding<T> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }
}

// MARK: - Sub-Page 5: Clock, Units & System

struct YapPebbleClockUnitsSettingsPage: View {
    @ObservedObject var watch: AloWatchManager

    var body: some View {
        Form {
            Section("Clock") {
                Toggle("24-Hour Clock", isOn: bool(\.clock24h))
                Button("Sync Time & Time Zone Now") {
                    YapHaptics.light()
                    watch.syncClockNow()
                }
                .disabled(!watch.canInstall)
            }

            Section("Units") {
                Picker("Distance Units", selection: bool(\.imperialUnits)) {
                    Text("Metric (km)").tag(false)
                    Text("Imperial (mi)").tag(true)
                }

                Picker("Temperature", selection: val(\.temperatureUnits)) {
                    ForEach(PebbleTemperatureUnits.allCases) { Text($0.displayName).tag($0) }
                }

                Picker("Wind Speed", selection: val(\.windUnits)) {
                    ForEach(PebbleWindUnits.allCases) { Text($0.displayName).tag($0) }
                }
            }

            Section("Connection Check") {
                HStack {
                    Button("Ping Watch") {
                        YapHaptics.light()
                        watch.pingWatch()
                    }
                    .disabled(!watch.canInstall)
                    Spacer()
                    if let ms = watch.lastPingLatencyMs {
                        Text("\(ms) ms")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .yapSettingsPage()
        .navigationTitle("Clock, Units & System")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bool(_ kp: WritableKeyPath<PebbleWatchPrefs, Bool>) -> Binding<Bool> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }

    private func val<T>(_ kp: WritableKeyPath<PebbleWatchPrefs, T>) -> Binding<T> {
        Binding(get: { watch.watchPrefs[keyPath: kp] }, set: { v in watch.updateWatchPrefs { $0[keyPath: kp] = v } })
    }
}

// MARK: - Time Window Picker Row (Quiet Time & Dark Mode Schedules)

private struct PebbleScheduleRow: View {
    let label: String
    @Binding var schedule: PebbleTimeSchedule

    private var fromDate: Binding<Date> {
        Binding(
            get: { Self.date(hour: schedule.fromHour, minute: schedule.fromMinute) },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                schedule = PebbleTimeSchedule(
                    fromHour: c.hour ?? schedule.fromHour,
                    fromMinute: c.minute ?? schedule.fromMinute,
                    toHour: schedule.toHour,
                    toMinute: schedule.toMinute
                )
            }
        )
    }

    private var toDate: Binding<Date> {
        Binding(
            get: { Self.date(hour: schedule.toHour, minute: schedule.toMinute) },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                schedule = PebbleTimeSchedule(
                    fromHour: schedule.fromHour,
                    fromMinute: schedule.fromMinute,
                    toHour: c.hour ?? schedule.toHour,
                    toMinute: c.minute ?? schedule.toMinute
                )
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack {
                DatePicker("From", selection: fromDate, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                Text("to")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                DatePicker("To", selection: toDate, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                Spacer()
                Text(schedule.formattedRange)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private static func date(hour: Int, minute: Int) -> Date {
        Calendar.current.date(from: DateComponents(hour: hour, minute: minute)) ?? Date()
    }
}
