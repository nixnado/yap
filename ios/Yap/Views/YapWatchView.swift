import SwiftUI
import UniformTypeIdentifiers
import YapCore
import YapWatch

/// Settings → Pebble Watch: pairs the watch as a stateless input client, switches between stock PebbleOS and `pebbalo os`,
/// and manages wrist capture and watchfaces. Nothing about the wearer is stored or shown while locked.
struct YapWatchView: View {
    @EnvironmentObject private var model: YapAppModel
    @ObservedObject var watch: AloWatchManager
    @State private var isAddingApp = false
    @State private var isForgetting = false
    @State private var isRenaming = false
    @State private var draftName = ""
    @State private var showSwitchBackInfo = false

    /// Fail closed: re-read app lock state and manager lock state so unreadable settings stay locked.
    private var isLocked: Bool { watch.isLocked || model.isPrivacyLockOnOrUnknown }

    private var batteryReady: Bool {
        guard let battery = watch.battery else { return true }
        return battery >= 50
    }

    var body: some View {
        Group {
            if isLocked {
                ContentUnavailableView {
                    Label("Pebble Watch Locked", systemImage: "lock")
                } description: { Text("Turn off Privacy Lock to see your Pebble Watch. It’s locked too.") }
                .accessibilityIdentifier("watch_locked")
            } else {
                Form {
                    if let pairing = watch.pairing { pair(pairing) } else if watch.hasWatch {
                        status
                        liveActivitySection
                        if watch.version != nil { controlsSection }
                        system
                        if watch.version != nil { controlsGuide }
                        if watch.link == .connected || watch.link == .noAloOS || !watch.apps.isEmpty { faces }
                        forget
                    } else { start }
                }
            }
        }
        .yapSettingsPage()
        .yapScreenAwake(.init(isRecording: !isLocked && (watch.update.isRunning || watch.appWork?.isRunning == true)))
        .navigationTitle("Pebble Watch")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { watch.refreshLock() }
        .onChange(of: isLocked) { _, locked in
            if locked { (isAddingApp, isForgetting, isRenaming, showSwitchBackInfo) = (false, false, false, false) }
        }
        .onDisappear { if watch.pairing != nil { watch.cancelPairing() } }
        .alert("Rename Pebble Watch", isPresented: $isRenaming) {
            TextField(watch.board?.kind.name ?? "Pebble Watch", text: $draftName)
            Button("Save") { watch.setName(draftName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave blank to use the default model name.")
        }
        .fileImporter(isPresented: $isAddingApp, allowedContentTypes: [UTType(filenameExtension: "pbw") ?? .data, .data]) { result in
            guard case .success(let url) = result, let data = Self.read(url) else { return }
            watch.add(app: data)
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

    // MARK: The watch

    private var status: some View {
        Section {
            LabeledContent {
                Text(YapWatchCopy.link(watch.link, battery: watch.battery)).multilineTextAlignment(.trailing)
            } label: {
                Text(watch.displayName)
                if let board = watch.board {
                    Text(watch.name != nil ? "\(board.kind.name) · \(board.name)" : board.name)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("watch_status")

            Button {
                draftName = watch.name ?? ""
                isRenaming = true
            } label: {
                LabeledContent("Name", value: watch.displayName)
                    .foregroundStyle(YapTheme.textPrimary)
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("watch_rename")

            LabeledContent("Role", value: "Input client · no data stored")
                .frame(minHeight: 44)

            if watch.link == .notRecognized {
                Button("Pair Again") { watch.beginPairing() }.frame(minHeight: 44)
            }
        } footer: { if let obstacle { Text(obstacle) } }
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

    // MARK: Wrist quick guide

    private var controlsGuide: some View {
        Section {
            guideRow("Watch Launcher → alo", detail: "Built-in PebbleOS system app: Record, Mark Moment, Off the Record, Ghost Mode, Privacy Lock, and link status in one place")
            guideRow("Quick Launch (Recommended)", detail: "On the watch: Settings → Quick Launch → bind Up or Down hold to alo Record or alo Mark for 1-hand capture")
            guideRow("alo Watchface", detail: "Wake screen, tap to record/stop, swipe up to mark, swipe down to strike")
            guideRow("Cover With Palm", detail: "While recording: stops immediately. During Ambient: cover ~0.5 s to pause 15 min")
        } header: {
            Text("Use on Your Wrist")
        } footer: {
            Text("A thin red border with a subtle white dot wraps the watch edge while recording — press any button or cover with your palm to stop. Haptics: tick = marked · click = mic open · thud = paused · double-tick = nothing kept.")
        }
    }

    private func guideRow(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.medium))
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    // MARK: Watchfaces

    private var faces: some View {
        Section {
            ForEach(watch.apps) { app in
                LabeledContent {
                    if watch.appWork == .removing(app.id) { ProgressView() } else if !app.isWatchface { Text("App") }
                } label: { Text(app.name) }
                .frame(minHeight: 44)
                .swipeActions {
                    Button("Remove", role: .destructive) { watch.remove(app: app.id) }.disabled(watch.appWork != nil)
                }
            }
            if case .adding(let part) = watch.appWork {
                ProgressView(value: part) { Text("Adding…").font(.footnote).foregroundStyle(.secondary) }.padding(.vertical, 6)
            } else {
                if case .failed(let failure) = watch.appWork { YapPeopleProblem(text: YapWatchCopy.app(failure)) }
                Button("Add a Watchface…") {
                    watch.dismissProblem()
                    isAddingApp = true
                }
                .frame(minHeight: 44)
                .disabled(watch.appWork != nil || watch.update.isRunning || !watch.canInstall)
                .accessibilityIdentifier("watch_add_face")
            }
        } header: { Text("Watchfaces") } footer: { Text("A .pbw file, from any Pebble store or your own.") }
    }

    private var forget: some View {
        Section {
            Button("Forget This Pebble Watch", role: .destructive) { isForgetting = true }
                .frame(minHeight: 44)
                .disabled(watch.update.isRunning)
                .accessibilityIdentifier("watch_forget")
                .confirmationDialog("Forget this Pebble Watch?", isPresented: $isForgetting, titleVisibility: .visible) {
                    Button("Forget", role: .destructive) { watch.forget() }
                } message: { Text("Your Macs forget it too. Nothing on your watch is erased.") }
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
