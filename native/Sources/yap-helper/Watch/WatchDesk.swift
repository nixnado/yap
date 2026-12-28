import Combine
import Foundation

/// Where what the wearer says into the watch goes on this Mac: among the dictations.
struct WatchNotebook {
    /// The user keeps their dictations at all. Without that there is no place for one, and the watch does not record.
    var isOpen: () -> Bool = { false }
    /// 16 kHz in, words out, on this Mac.
    var read: ([Float]) async -> String? = { _ in nil }
    var file: URL = Paths.history
    var changed: () -> Void = {}

    static let delivery = "watch"

    func keep(_ words: String, said: DateInterval) {
        let text = Formatter.format(words)
        guard isOpen(), !text.isEmpty else { return }
        History.append(text: text, raw: words, audioSeconds: said.duration, transcribeMs: nil, delivery: Self.delivery, at: said.start, to: file)
        changed()
    }

    /// Of the last ones: a strike from longer ago is of a day that this Mac had no watch.
    func strike(from start: Date, to end: Date) {
        let struck = History.entries(limit: 200, from: file).filter { entry in
            guard entry.delivery == Self.delivery, entry.syncId == nil, let said = entry.date else { return false }
            // Saved with the second it began in.
            return said <= end && said.addingTimeInterval((entry.audioSeconds ?? 0) + 1) >= start
        }
        struck.forEach { History.delete($0, at: file) }
        if !struck.isEmpty { changed() }
    }
}

/// Rotating privacy-safe telemetry log for Pebble Watch on macOS (`~/Library/Logs/yap/watch.log`).
/// Records only numeric/enum BLE, battery, and audio performance counters — never transcripts, keys, or names.
final class MacWatchTelemetryLog: @unchecked Sendable {
    let url: URL
    private let rotatedURL: URL
    private let lock = NSLock()
    private static let maxBytes = 2 * 1024 * 1024

    init(url: URL = Paths.watchLog) {
        self.url = url
        self.rotatedURL = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".1")
    }

    func append(event: String, fields: [String: String], at date: Date = Date()) {
        guard !TestDataGuard.refusesToTouch(url) else { return }
        // Also guard real Logs/yap under XCTest.
        if TestDataGuard.isRunningUnderXCTest, url.path.contains("/Library/Logs/yap/") { return }
        let entry = AloWatchLogEntry(at: date, event: event, fields: fields)
        let line = entry.formattedLine + "\n"
        lock.withLock {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: url.path),
               let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size >= Self.maxBytes / 2
            {
                try? fm.removeItem(at: rotatedURL)
                try? fm.moveItem(at: url, to: rotatedURL)
            }
            let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
            guard fd >= 0 else { return }
            defer { close(fd) }
            let bytes = Array(line.utf8)
            _ = bytes.withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count) }
        }
    }
}

/// The user's Pebble on the Mac. The iPhone has it while it is near; when the iPhone is away this Mac finds the watch by
/// itself, with the key the iPhone gave it. It locks when the watch locks, and forgets what the wearer strikes. What they
/// say into it is one of their dictations, and if they let it, it listens for an Ambient that has no microphone here. It
/// keeps nothing else of what the watch says about them: that is for the iPhone's journal.
///
/// The code under it is the iPhone's (`AloWatchManager`), and a test compares the two.
@MainActor
final class WatchDesk {
    let manager: AloWatchManager
    let telemetryLog: MacWatchTelemetryLog
    private let ambient: AmbientRecordingController
    private let meeting: MeetingController
    private let isGhostNear: () -> Bool
    let jots = AloJots()
    private let notebook: WatchNotebook
    /// Goes up with every Ghost Mode, and with the screen's lock. Privacy Mute counts for itself.
    private var turn = 0
    /// The wearer talks into the watch: a dictation, and no part of what Ambient hears.
    private(set) var isJotting = false { didSet { if isJotting != oldValue { onJotting(isJotting) } } }
    var onJotting: (Bool) -> Void = { _ in }
    /// Supplies Mac + synced iPhone Ambient moments, meetings, and notes to push onto Pebble Timeline.
    var timelineProvider: () -> [PebbleTimelinePin] = { [] }
    /// Since when this Mac has no microphone. It loses one for a moment whenever another takes its place, and the watch
    /// clicks each time it begins to listen.
    private var deafSince: Date?
    var deafFor: TimeInterval = 3
    /// What the watch hears by itself: since when, and how far it is.
    private var hearing: (since: Date, until: Date)?
    /// Its sound comes in bursts. What was said before this may still be on its way, and was struck.
    private var struckUntil = Date.distantPast
    private var observations: Set<AnyCancellable> = []

    /// Nil in a test, and where using Bluetooth would have macOS end Yap, as with `GhostService.makeTransport`.
    static func makeRadio() -> AloWatchRadio? {
        guard !TestDataGuard.isRunningUnderXCTest, Bundle.main.object(forInfoDictionaryKey: GhostBluetooth.usageKey) != nil else { return nil }
        let radio = AloWatchBluetooth()
        guard getppid() == 1 || radio.wasAsked else { return nil }
        return radio
    }

    init(
        radio: AloWatchRadio, ambient: AmbientRecordingController, meeting: MeetingController, ghost: GhostService?, gate: PeoplePrivacyGate,
        notebook: WatchNotebook = WatchNotebook(), keys: AloWatchKeyStore = AloWatchKeyStore(), folder: URL = Paths.support.appendingPathComponent("watch", isDirectory: true)
    ) {
        self.ambient = ambient
        self.meeting = meeting
        self.notebook = notebook
        self.telemetryLog = MacWatchTelemetryLog()
        isGhostNear = { [weak ghost] in ghost?.isPausedNearby ?? false }
        // Privacy Mute is this Mac's Privacy Lock. Asked of the recorder itself, on any thread.
        manager = AloWatchManager(
            radio: radio, role: .guest, keys: keys, feed: AloReleaseFeed(isLocked: { ambient.isPrivacyMutedOrAboutToBe }), folder: folder)
        manager.host.isLocked = { [weak gate] in ambient.isPrivacyMutedOrAboutToBe || gate?.isScreenLocked ?? true }
        manager.host.isGhost = { [weak ghost] in ghost.map { $0.isOn || $0.isPausedNearby } ?? true }
        manager.host.isGhostOn = { [weak ghost] in ghost?.isOn ?? false }
        manager.host.setGhost = { [weak ghost] in ghost?.set($0) }
        manager.host.lock = { ambient.setPrivacyMuted(true) }
        manager.host.strike = { [weak self] in self?.strike(from: $0, to: $1) ?? false }
        manager.host.needsEars = { [weak self] in self?.needsEars ?? false }
        manager.host.state = { [weak self] in self.map { $0.needsEars && $0.manager.mayListen } == true ? .ambient : [] }
        manager.host.takesJots = { [weak self] in self?.notebook.isOpen() ?? false }
        manager.host.audio = { [weak self] in self?.take($0) }
        manager.host.onLog = { [telemetryLog] event, fields in
            telemetryLog.append(event: event, fields: fields)
        }
        manager.host.linked = { [weak self] isLinked in
            if isLinked { self?.refreshTimelinePinsNow() }
        }
        manager.onTimelineSettingsChanged = { [weak self] in
            self?.refreshTimelinePinsNow()
        }
        jots.mayKeep = { [weak self] in self.map { !$0.manager.host.isLocked() && !$0.manager.host.isGhost() } ?? false }
        jots.turn = { [weak self] in self.map { $0.turn + $0.ambient.privacyMuteCount } ?? 0 }
        jots.read = { [weak self] in await self?.notebook.read($0) }
        jots.keep = { [weak self] in self?.notebook.keep($0, said: $1) }
        jots.lost = { [weak self] in self?.manager.tellNothingWasKept() }
        gate.watch { [weak self] _ in self?.lockChanged() }
        if let ghost {
            // Told of a published value before it is there.
            ghost.$state.map { _ in () }.merge(with: ghost.$isPausedNearby.map { _ in () }).dropFirst(2).receive(on: DispatchQueue.main)
                .sink { [weak self] in self?.ghostChanged() }.store(in: &observations)
        }
        manager.start()
        lockChanged()
    }

    /// Privacy Mute or the lock of the screen, or whether this Mac hears anything by itself, is another now.
    func lockChanged() {
        if manager.host.isLocked() {
            turn += 1
            jots.drop()
        }
        let isDeaf = ambient.snapshot.isWithoutMicrophone
        if isDeaf != (deafSince != nil) {
            deafSince = isDeaf ? Date() : nil
            if isDeaf {
                Task { [weak self, deafFor] in
                    try? await Task.sleep(for: .seconds(deafFor + 0.01))
                    self?.manager.stateChanged()
                }
            }
        }
        manager.refreshLock()
        manager.stateChanged()
        if !manager.host.isLocked(), !manager.host.isGhost() {
            refreshTimelinePinsNow()
        }
    }

    /// Rebuilds candidate Pebble Timeline pins from this Mac's Ambient moments, meetings, and voice notes.
    func refreshTimelinePinsNow() {
        guard !manager.host.isLocked(), !manager.host.isGhost() else { return }
        let pins = timelineProvider()
        manager.setTimelinePins(pins, syncNow: true)
    }

    /// Converts local Mac (and synced) `MeetingSessionRecord` + `HistoryEntry` items into Pebble Timeline pins.
    /// Fail-closed: skips any encrypted Ambient Vault session.
    static func buildTimelinePins(
        sessions: [MeetingSessionRecord],
        history: [HistoryEntry],
        deviceName: String,
        windowHours: Int,
        now: Date = Date()
    ) -> [PebbleTimelinePin] {
        let cutoff = now.addingTimeInterval(-Double(max(24, windowHours)) * 3600)
        var pins: [PebbleTimelinePin] = []
        let calendar = Calendar.current
        var macAmbientToday = 0
        var macAmbientMins = 0

        for record in sessions {
            guard !record.isEncrypted, let created = record.createdDate, created >= cutoff else { continue }
            let mins = UInt16(max(1, min(720, Int((record.durationSeconds / 60).rounded()))))
            let isIPhoneSynced = record.id.hasPrefix("iphone-")
            let source: PebbleTimelineSource = record.isAmbient
                ? (isIPhoneSynced ? .iphoneAmbient : .macAmbient)
                : .meeting
            let label = isIPhoneSynced ? "iPhone" : deviceName
            if record.isAmbient, !isIPhoneSynced, calendar.isDate(created, inSameDayAs: now) {
                macAmbientToday += 1
                macAmbientMins += Int(mins)
            }
            var headings: [String] = []
            var paragraphs: [String] = []
            let speakers = record.speakerNames.filter { !$0.isEmpty }
            if !speakers.isEmpty {
                headings.append("Speakers")
                paragraphs.append(speakers.prefix(5).joined(separator: ", "))
            }
            if !record.soundLabels.isEmpty {
                headings.append("Environment")
                paragraphs.append(record.soundLabels.prefix(4).joined(separator: ", "))
            }
            let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
            pins.append(PebbleTimelinePin(
                sourceKey: record.isAmbient ? "mac-ambient:\(record.id)" : "mac-meeting:\(record.id)",
                source: source,
                deviceLabel: label,
                timestamp: created,
                durationMinutes: mins,
                title: title.isEmpty ? (record.isAmbient ? "Ambient Moment" : "Meeting") : title,
                subtitle: record.isAmbient ? "Ambient · \(label)" : "Meeting · \(label)",
                body: record.previewText,
                headings: headings,
                paragraphs: paragraphs,
                isCalendarLayout: !record.isAmbient
            ))
        }

        for entry in history.prefix(25) {
            guard let date = entry.date, date >= cutoff else { continue }
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let isWatch = entry.delivery == WatchNotebook.delivery
            pins.append(PebbleTimelinePin(
                sourceKey: "mac-note:\(entry.id)",
                source: .voiceNote,
                deviceLabel: isWatch ? "Watch" : deviceName,
                timestamp: date,
                durationMinutes: UInt16(max(1, Int(((entry.audioSeconds ?? 0) / 60).rounded()))),
                title: String(text.prefix(56)),
                subtitle: isWatch ? "Voice Note · Watch" : "Voice Note · \(deviceName)",
                body: text
            ))
        }

        if macAmbientToday > 0 {
            let dayFormatter = DateFormatter()
            dayFormatter.dateFormat = "yyyy-MM-dd"
            let dayKey = dayFormatter.string(from: now)
            pins.append(PebbleTimelinePin(
                sourceKey: "activity-day-mac:\(dayKey)",
                source: .activity,
                deviceLabel: deviceName,
                timestamp: now,
                durationMinutes: 1,
                title: "Today · \(macAmbientToday) Mac Ambient \(macAmbientToday == 1 ? "Moment" : "Moments")",
                subtitle: "\(macAmbientMins)m · \(deviceName)",
                body: "\(macAmbientToday) ambient \(macAmbientToday == 1 ? "moment" : "moments") captured on \(deviceName) today."
            ))
        }

        return pins
    }

    private func ghostChanged() {
        if manager.host.isGhost() {
            turn += 1
            jots.drop()
            // Whoever is out now was there a moment ago already.
            if isGhostNear() { notebook.strike(from: Date().addingTimeInterval(-GhostWindowEngine.reach), to: .distantFuture) }
        }
        manager.stateChanged()
    }

    // MARK: - What the watch records

    /// Ambient is on and this Mac has no microphone. With one it hears the room itself, and everything would be there twice.
    private var needsEars: Bool {
        ambient.snapshot.isWithoutMicrophone && !meeting.isRecording && deafSince.map { Date().timeIntervalSince($0) >= deafFor } == true
    }

    private func take(_ event: AloAudioEvent) {
        switch event {
        case .began(let recording):
            guard recording.kind == .jot else { return hearing = (recording.startedAt, recording.startedAt) }
            isJotting = true
            jots.began(recording)
        case .heard(let recording, let samples):
            guard recording.kind == .ambient else { return jots.heard(samples) }
            guard let said = hearing?.until else { return }
            hearing?.until = said.addingTimeInterval(Double(samples.count) / AloRecording.sampleRate)
            if said >= struckUntil { ambient.hearWatch(samples, saidAt: said) }
        case .ended(let recording, let isKept):
            guard recording.kind == .ambient else {
                isJotting = false
                return jots.ended(isKept: isKept)
            }
            if isKept { ambient.watchIsQuiet() } else if let hearing { takeBack(from: hearing.since) }
            hearing = nil
        }
    }

    private func takeBack(from start: Date) {
        ambient.dropWindow(from: start)
        // Somebody in Ghost Mode is near: they decide when it goes on.
        if !isGhostNear() { ambient.endWindow() }
    }

    /// A strike that came at once. One from while the watch was alone is dealt with by the iPhone, which gets it too.
    private func strike(from start: Date, to end: Date) -> Bool {
        // What was said into the watch here is here and nowhere else yet.
        jots.strike(from: start, to: end)
        notebook.strike(from: start, to: end)
        struckUntil = max(struckUntil, min(end, Date()))
        guard Date().timeIntervalSince(end) < 120 else { return false }
        takeBack(from: start)
        meeting.dropWindow(from: start)
        if !isGhostNear() { meeting.endWindow() }
        return true
    }
}

// MARK: - The key, from the iPhone

/// What the Mac's end of `YapSealedParcel` needs.
struct WatchKeyHost: Sendable {
    var keys: @Sendable () async -> AloWatchKeyStore?
    /// The lock as it is right now. Asked again before anything is kept, and before anything is said.
    var isLocked: @Sendable () -> Bool
    /// There is another key than before. Any thread.
    var onKey: @Sendable () -> Void = {}
    /// The iPhone is back and looks for the watch, which has room for one. Any thread.
    var onWanted: @Sendable () -> Void = {}
}

extension WatchKeyHost {
    /// - Parameter desk: asked for with every request. Sync with the iPhone is set up before there is one.
    init(desk: @escaping @MainActor @Sendable () -> WatchDesk?, isLocked: @escaping @Sendable () -> Bool) {
        self.init(
            keys: { await MainActor.run { desk()?.manager.keyStore } }, isLocked: isLocked,
            onKey: { Task { @MainActor in desk()?.manager.keyArrived() } }, onWanted: { Task { @MainActor in desk()?.manager.giveUpWatch() } })
    }
}

extension PhoneSyncEngine {
    /// Nothing but a request that came sealed, from an iPhone whose lasting key was proven when it was paired, gets past
    /// the first lines.
    func respondToWatchKey(_ request: PhoneSyncHTTPRequest) async -> PhoneSyncHTTPResponse {
        guard request.method == "POST" else { return .error(405, "Method not allowed", headers: ["Allow": "POST"]) }
        guard authenticate(request) != nil else { return .error(401, "Unauthorized", headers: ["WWW-Authenticate": "Bearer"]) }
        guard let host = host.watchKey, let keys = await host.keys() else { return .error(404, "Not found") }
        guard let device = request.openedFor, device.e2eeVersion != nil, let phoneKey = device.publicKey, let macKey = try? identity.key()
        else { return .computeError(403, "Pair this iPhone again first", code: "disabled") }
        guard request.body.count <= YapSealedParcel.maxBodyBytes, let asked = try? JSONDecoder().decode(YapSealedParcel.Request.self, from: request.body)
        else { return .computeError(400, "Invalid request", code: "invalid") }
        let locked = PhoneSyncHTTPResponse.computeError(403, "Privacy Mute is on", code: "privacy_locked")
        guard !host.isLocked() else { return locked }
        guard let parcel = try? YapSealedParcel.open(asked.envelope, .toMac, with: macKey, from: phoneKey, nonce: asked.nonce)
        else { return .computeError(403, "Not from this iPhone", code: "not_allowed") }
        // Unpaired while this was on its way.
        guard devices.devices.contains(where: { $0.tokenHash == device.tokenHash }) else { return .error(401, "Unauthorized") }
        if asked.wantsWatch == true { host.onWanted() }
        do {
            guard !host.isLocked() else { return locked }
            if try keys.take(parcel: parcel) { host.onKey() }
            let envelope = try YapSealedParcel.seal(keys.parcel(), .toPhone, from: macKey, to: phoneKey, nonce: asked.nonce)
            guard !host.isLocked() else { return locked }
            return .json(200, YapSealedParcel.Answer(envelope: envelope))
        } catch { return .computeError(500, "Could not be saved on this Mac", code: "failed") }
    }
}
