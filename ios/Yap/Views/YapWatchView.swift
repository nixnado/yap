import SwiftUI
import UniformTypeIdentifiers
import YapCore
import YapWatch

/// Settings → Watch: the user's Pebble. Pairing it, `alo os`, its microphone and its watchfaces. Nothing about the wearer.
struct YapWatchView: View {
    @EnvironmentObject private var model: YapAppModel
    @ObservedObject var watch: AloWatchManager
    @State private var isAddingApp = false
    @State private var isForgetting = false

    /// What the app says and what is saved: either one hides the page.
    private var isLocked: Bool { watch.isLocked || model.settings.privacyLockEnabled }

    var body: some View {
        Group {
            if isLocked {
                ContentUnavailableView {
                    Label("Watch Locked", systemImage: "lock")
                } description: { Text("Turn off Privacy Lock to see your watch. It’s locked too.") }
                .accessibilityIdentifier("watch_locked")
            } else {
                Form {
                    if let pairing = watch.pairing { pair(pairing) } else if watch.hasWatch {
                        status
                        system
                        if watch.canListen { listening }
                        if watch.link == .connected || watch.link == .noAloOS || !watch.apps.isEmpty { faces }
                        forget
                    } else { start }
                }
            }
        }
        .yapSettingsPage()
        .navigationTitle("Watch")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { watch.refreshLock() }
        .onChange(of: isLocked) { _, locked in if locked { (isAddingApp, isForgetting) = (false, false) } }
        .onDisappear { if watch.pairing != nil { watch.cancelPairing() } }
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
        Section {
            VStack(spacing: 14) {
                YapSoftSymbol(name: "watch.analog", size: 64)
                Text("Pair Your Pebble").font(.yap(20, .bold, relativeTo: .title3, limit: 1.4))
                Text("Record and mark moments from your wrist. Ambient stops listening when you walk away from this iPhone.")
                    .font(.yap(15, relativeTo: .subheadline, limit: 2)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("Pair Watch") { watch.beginPairing() }
                    .buttonStyle(YapCardActionStyle(isAccent: true))
                    .accessibilityIdentifier("watch_pair")
            }
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: { Text("Pebble Round 2 and Pebble Time 2. The Pebble app isn’t needed.") }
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
                waiting(obstacle ?? "Looking for watches nearby…", isBusy: obstacle == nil)
            case .connecting: waiting("Connecting…")
            case .code(let code):
                VStack(spacing: 10) {
                    Text("\(code.prefix(3)) \(code.suffix(3))")
                        .font(.yap(40, .semibold, relativeTo: .largeTitle, limit: 1.3)).monospacedDigit()
                        .accessibilityLabel(code.map(String.init).joined(separator: " "))
                        .accessibilityIdentifier("watch_code")
                    Text("Same number on your watch? Tap the watch.")
                        .font(.yap(15, relativeTo: .subheadline, limit: 2)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 14)
            case .failed(let problem):
                YapPeopleProblem(text: YapWatchCopy.pairing(problem))
                Button("Try Again") { watch.beginPairing() }.frame(minHeight: 44).accessibilityIdentifier("watch_pair_again")
            }
            Button("Cancel", role: .cancel) { watch.cancelPairing() }.frame(minHeight: 44).accessibilityIdentifier("watch_pair_cancel")
        } footer: {
            if case .looking = pairing { Text("Not there? If another phone has it, forget the watch there first.") }
        }
    }

    private var obstacle: String? {
        switch watch.link {
        case .bluetoothOff: return "Turn on Bluetooth to find your watch."
        case .bluetoothDenied: return "Allow Bluetooth in Settings to find your watch."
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
                Text(watch.board?.kind.name ?? "Pebble")
                if let board = watch.board { Text(board.name).font(.footnote).foregroundStyle(.secondary) }
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("watch_status")
            if watch.link == .notRecognized {
                Button("Pair Again") { watch.beginPairing() }.frame(minHeight: 44)
            }
        } footer: { if let obstacle { Text(obstacle) } }
    }

    // MARK: alo os

    private var system: some View {
        Section {
            LabeledContent("alo os", value: watch.version?.description ?? "Not installed").frame(minHeight: 44)
            switch watch.update {
            case .checking: waiting("Looking for alo os…")
            case .downloading(let version): waiting("Downloading \(version.description)…")
            case .sending(let version, let part):
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: part)
                    Text("Sending \(version.description) · \(Int(part * 100))%").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("watch_progress")
                Button("Stop", role: .destructive) { watch.cancelUpdate() }.frame(minHeight: 44)
            case .restarting: waiting("Your watch is starting again…")
            case .upToDate, .done:
                Label("Up to date", systemImage: "checkmark").foregroundStyle(.secondary).frame(minHeight: 44)
            case .idle, .failed:
                if case .failed(let problem) = watch.update { YapPeopleProblem(text: YapWatchCopy.update(problem)) }
                Button(watch.version == nil ? "Install alo os" : "Update alo os") { watch.installOS() }
                    .frame(minHeight: 44)
                    .disabled(!watch.canInstall)
                    .accessibilityIdentifier("watch_install")
            }
        } footer: {
            if watch.update.isRunning {
                Text("Keep your watch near this iPhone. If you stop, nothing on it has changed.")
            } else if watch.version == nil {
                Text("PebbleOS, with recording, marks and Privacy Lock from your wrist. It takes a few minutes. Close the Pebble app first if you have it.")
            }
        }
    }

    // MARK: Its microphone

    private var listening: some View {
        Section {
            Toggle("Listen With the Watch", isOn: Binding { watch.mayListen } set: { watch.setMayListen($0) })
                .frame(minHeight: 44)
                .accessibilityIdentifier("watch_listen")
        } footer: {
            Text("When you walk away from this iPhone, Ambient goes on through your watch. A red dot on it shows when it may listen.")
        }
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
            Button("Forget This Watch", role: .destructive) { isForgetting = true }
                .frame(minHeight: 44)
                .disabled(watch.update.isRunning)
                .accessibilityIdentifier("watch_forget")
                .confirmationDialog("Forget this watch?", isPresented: $isForgetting, titleVisibility: .visible) {
                    Button("Forget", role: .destructive) { watch.forget() }
                } message: { Text("Your Macs forget it too. What’s on the watch stays there.") }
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
            case .nothingThere: return "There’s no alo os for this watch yet."
            case .offline: return "Couldn’t download it. Check your connection and try again."
            case .notSigned: return "This alo os isn’t signed by its makers, so nothing was sent to the watch."
            case .wrongFile: return "The download was damaged, so nothing was sent to the watch."
            }
        }
    }

    static func install(_ failure: AloInstallFailure) -> String {
        switch failure {
        case .locked: return "Privacy Lock is on, so it stopped. The watch hasn’t changed."
        case .unknownWatch: return "The exact model can’t be confirmed, so nothing is installed on it."
        case .notYet(let board): return "alo os isn’t ready for this model yet (\(board.name))."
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
        failure == .lost ? "The watch went out of reach. Try again." : install(failure)
    }
}
