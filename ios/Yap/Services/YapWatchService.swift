import Combine
import Foundation
import UIKit
import YapCore
import YapWatch

/// The user's Pebble in the app: what it hears of this iPhone, and what of it goes into the journal.
///
/// Pairing, sessions and installing are `AloWatchManager`'s. What is made of what the watch says is decided in YapCore
/// (`YapWatchLedger`, `YapWristPresence`). This gives them the store, the clock and the motion of the iPhone, and holds
/// all of it to Privacy Lock and Ghost Mode, asked anew each time. Nothing here is logged: the diagnostic log goes to a
/// paired Mac.
@MainActor
final class YapWatchService: ObservableObject {
    let manager: AloWatchManager
    /// What the watch said of the last weeks, for the timeline. Whoever shows it asks for the lock.
    @Published private(set) var days = YapWatchDay()
    /// Transient non-private banner state for watch voice-note capture/save feedback.
    enum WatchNoteBanner: Equatable {
        case recording
        case transcribing
        case saved
        case empty
    }
    @Published private(set) var watchNoteBanner: WatchNoteBanner?

    private unowned let app: YapAppModel
    private let file: YapWatchLedgerFile
    private var ledger: YapWatchLedger { didSet { if ledger.day != oldValue.day { daysChanged() } } }
    private var presence = YapWristPresence() { didSet { if presence != oldValue { presenceChanged(from: oldValue) } } }
    private var stillness = YapStillness()
    private let poseID = UUID()
    private var isReadingMotion = false
    /// Asked for on the watch: by the wearer's palm, or by the watch, which does not say why.
    private var pause: (until: Date, isByWatch: Bool)?
    /// What the wearer says into the watch, until it is among their dictations.
    private let jots = AloJots()
    private var bannerClear: Task<Void, Never>?
    /// Goes up with every Privacy Lock and Ghost Mode.
    private var turn = 0
    private var background: YapBackgroundHold?
    private var transferBackgroundHold: YapBackgroundHold?
    private var transferProgress: YapBackgroundProgress?
    private var transferFinish: CheckedContinuation<Bool, Never>?
    private var transferActive = false

    private var pauseEnds: Task<Void, Never>?
    private var presenceDue: Task<Void, Never>?
    private var songDue: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var ring: Task<Void, Never>?
    private var timelineRefresh: Task<Void, Never>?
    private var courier: Task<Void, Never>?
    /// What each Mac was last given, by the token of its pairing.
    private var given: [String: (parcel: Data, at: Date)] = [:]
    private var observations: Set<AnyCancellable> = []

    init(app: YapAppModel) {
        self.app = app
        let store = app.store
        // The app's own container: no extension has any use for it.
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YapWatch", isDirectory: true)
        let role: AloWatchManager.Role = UIDevice.current.userInterfaceIdiom == .pad ? .guest : .phone
        manager = AloWatchManager(
            radio: AloWatchBluetooth(), role: role, folder: folder,
            isLockedOnDisk: { store.loadPrivacyLockEnabled() || store.isPrivacyLockOnOrUnknown })
        file = YapWatchLedgerFile(folder: folder)
        ledger = file.load()
        days = ledger.day
        manager.host = host()
        manager.onTimelineSettingsChanged = { [weak self] in
            self?.scheduleTimelineRefresh(immediate: true)
        }
        setUpJots()
        follow()
        manager.start()
    }

    private func host() -> AloWatchHost {
        var host = AloWatchHost()
        host.isLocked = { [weak app] in app?.isPrivacyLockOnOrUnknown ?? true }
        host.isGhost = { [weak self] in self?.isGhost ?? true }
        host.isGhostOn = { [weak app] in app?.ghost.isOn ?? false }
        host.state = { [weak self] in self?.state ?? [] }
        host.lock = { [weak app] in app?.setPrivacyLockEnabled(true) }
        host.setGhost = { [weak app] in app?.ghost.set($0) }
        host.mark = { [weak app] in app?.markFromWatch(at: $0.date, isLate: $0.isLate) ?? false }
        host.strike = { [weak self] in self?.strike(from: $0, to: $1) ?? false }
        host.stopAnswer = { [weak app] in app?.speechService.stopReadAloud() }
        host.pause = { [weak self] in self?.pauseAsked($0) }
        host.context = { [weak self] in self?.take($1, at: $0) }
        host.needsEars = { [weak self] in self?.needsEars ?? false }
        host.takesJots = { [weak self] in self != nil }
        host.audio = { [weak self] in self?.take($0) }
        host.linked = { [weak self] in self?.linked($0) }
        // In the background iOS gives a few seconds for each word of the watch, unless Ambient Listening keeps Yap going.
        host.staysAwake = { [weak app] in
            UIApplication.shared.applicationState != .background || app?.speechService.isAmbientCapturing == true
        }
        host.strength = { [weak self] in self?.heard(at: $0) }
        host.keyChanged = { [weak self] in self?.syncKey(always: true) }
        host.snapshotChanged = { [weak self] in self?.syncKey(always: false) }
        host.onLog = { event, fields in
            // Privacy-safe structured telemetry (numeric/enum BLE, power & audio stats only — never transcripts or keys).
            YapDiagnosticLog.shared.log(.watch, event, fields: fields)
        }
        return host
    }

    private func follow() {
        app.$isAmbientListening.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] isOn in
            self?.ambientChanged(isOn)
        }.store(in: &observations)
        // Whatever the watch is told of this iPhone. A turn later, when it is so.
        Publishers.MergeMany(
            app.$activeMeeting.map { $0 != nil }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$watchHold.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$isAmbientFlipPaused.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.$isGhostPaused.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.ghost.$state.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.speechService.$isSpeakingCatchUp.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            // A call takes the microphone, and gives it back.
            app.speechService.$isEngineHot.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            app.speechService.$isAmbientCapturing.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        ).receive(on: DispatchQueue.main).sink { [weak self] in self?.stateChanged() }.store(in: &observations)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.manager.sleepMayCome() }.store(in: &observations)
        // A published value is not there yet when it is told of.
        manager.$isListening.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.hold() }
            .store(in: &observations)
        manager.$mayListen.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.hold() }
            .store(in: &observations)
        manager.$update.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.syncTransferKeepAlive() }
            .store(in: &observations)
        manager.$appWork.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.syncTransferKeepAlive() }
            .store(in: &observations)
        let center = NotificationCenter.default
        center.publisher(for: .NSSystemTimeZoneDidChange).merge(with: center.publisher(for: .NSSystemClockDidChange))
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.manager.timeChanged() }.store(in: &observations)
        // Unlocked: whoever did that is its owner.
        center.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.ownerIsHere() }.store(in: &observations)
        app.library.$ambient.map { snapshot in snapshot.days.first?.episodes.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) } ?? [] }
            .removeDuplicates().debounce(for: .seconds(60), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.drawRing() }.store(in: &observations)

        // Rebuild Pebble Timeline pins whenever iPhone Ambient, Mac Vibes/Ambient, Meetings, Marks, or Voice Notes update.
        Publishers.MergeMany(
            app.library.$ambient.map { _ in () }.eraseToAnyPublisher(),
            app.vibes.$snapshot.map { _ in () }.eraseToAnyPublisher(),
            app.$meetings.map { _ in () }.eraseToAnyPublisher(),
            app.$bookmarks.map { _ in () }.eraseToAnyPublisher(),
            app.$history.map { _ in () }.eraseToAnyPublisher()
        )
        .debounce(for: .seconds(5), scheduler: DispatchQueue.main)
        .sink { [weak self] in self?.scheduleTimelineRefresh(immediate: false) }
        .store(in: &observations)
    }

    // MARK: - Privacy

    /// Privacy Lock was switched. The watch locks and opens with this iPhone.
    func lockChanged() {
        if app.isPrivacyLockOnOrUnknown { dropJots() }
        if app.isPrivacyLockOnOrUnknown { finishTransferKeepAlive(success: false) }
        if app.isPrivacyLockOnOrUnknown { timelineRefresh?.cancel() }
        manager.refreshLock()
        guard app.isPrivacyLockOnOrUnknown else {
            drawRing()
            scheduleTimelineRefresh(immediate: false)
            return
        }
        ledger.pause(at: Date())
    }

    /// Ghost Mode, here or of somebody nearby. When it cannot be read that there is none, there is.
    private var isGhost: Bool { app.ghost.isOn || app.isGhostPaused || app.store.ghostModeIfKnown() != false }

    /// That, or a pause that the wearer asked for: nothing about the wearer is taken down either. What they say into the
    /// watch themselves is.
    private var mayTakeNothingIn: Bool { isGhost || pause.map { !$0.isByWatch } == true }

    private var admission: YapWatchLedger.Admission {
        .init(isLocked: app.isPrivacyLockOnOrUnknown, isGhost: mayTakeNothingIn, isAmbientOn: app.isAmbientListening)
    }

    private var state: AloPhoneState {
        var state: AloPhoneState = []
        if app.isAmbientListening { state.insert(.ambient) }
        if app.isAmbientListening, app.isAmbientPaused { state.insert(.paused) }
        if app.activeMeeting != nil { state.insert(.meeting) }
        if app.speechService.isSpeakingCatchUp { state.insert(.answering) }
        return state
    }

    private func stateChanged() {
        // What went on is over as far as may be known, and is not filled in later. While Ambient Listening is paused the
        // watch says nothing either.
        if !admission.isGranted || app.isAmbientPaused { ledger.pause(at: Date()) }
        if isGhost {
            dropJots()
            app.speechService.forgetWatch()
        }
        hold()
    }

    /// Somebody nearby is in Ghost Mode: what the watch said since goes too, and what was said into it.
    func takeBack(since cutoff: Date) {
        ledger.forget(since: cutoff)
        jots.strike(from: cutoff, to: .distantFuture)
        app.forgetJots(from: cutoff, to: .distantFuture)
    }

    /// Everything the timeline keeps was deleted.
    func forgetDays() {
        ledger = YapWatchLedger()
        saving?.cancel()
        file.remove()
    }

    private func strike(from start: Date, to end: Date) -> Bool {
        app.strike(from: start, to: end)
        jots.strike(from: start, to: end)
        app.forgetJots(from: start, to: end)
        // By the minute. What came after a strike from hours ago stays.
        if Date().timeIntervalSince(end) < 120 { ledger.forget(since: start) }
        YapHaptics.light()
        return true
    }

    // MARK: - What the watch says

    private func take(_ all: [AloContext], at date: Date) {
        guard admission.isGranted else { return }
        for one in all {
            switch one {
            case .body(let body):
                let body = YapWatchBody(body)
                ledger.note(body: body, at: date)
                presence.note(body: body, at: Date())
            case .playing(let title, let artist, let album):
                if let due = ledger.playing(title: title, artist: artist, album: album.isEmpty ? nil : album, at: date) { settleSong(at: due) }
            case .silence: ledger.stopped(at: date)
            case .undivided(let seconds): ledger.undivided(seconds: seconds, until: date)
            case .alarm(let count): ledger.woke(at: date, snoozes: count - 1)
            case .ran(let seconds): ledger.ran(seconds: seconds, until: date)
            case .call(let call, let isOutgoing):
                switch call {
                case .ringing, .answered: ledger.callBegan(isOutgoing ? .outgoing : .incoming, at: date)
                case .ended, .gone: ledger.callEnded(at: date)
                case .missed: ledger.callMissed()
                }
            }
        }
    }

    /// How strong the watch is heard, every few seconds.
    private func heard(at strength: Double) {
        presence.note(strength: strength, at: Date())
        if admission.isGranted, !app.isAmbientPaused { ledger.touch(at: Date()) }
    }

    private func settleSong(at due: Date) {
        songDue?.cancel()
        songDue = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow) + 0.1))
            guard !Task.isCancelled, let self, self.admission.isGranted else { return }
            self.ledger.settle(at: Date())
        }
    }

    private func daysChanged() {
        days = ledger.day
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.file.save(self.ledger)
        }
    }

    // MARK: - What the watch records

    /// The wearer left this iPhone, and nothing else keeps it from listening: the watch may, if they let it. While this
    /// iPhone hears them itself, or a meeting is recorded here, everything would be written down twice.
    private var needsEars: Bool {
        app.isAmbientListening && app.speechService.isAmbientCapturing && app.activeMeeting == nil && presence.isAway && pause == nil && !app.isAmbientHeldHere
    }

    private func take(_ event: AloAudioEvent) {
        switch event {
        case .began(let recording):
            guard recording.kind == .jot else { return app.speechService.watchBegan(at: recording.startedAt) }
            app.speechService.setJotting(true)
            jots.began(recording)
            showBanner(.recording, clearAfter: nil)
        case .heard(let recording, let samples):
            if recording.kind == .jot { jots.heard(samples) } else { app.speechService.watchHeard(samples) }
        case .ended(let recording, let isKept):
            guard recording.kind == .jot else { return app.speechService.watchEnded(isKept: isKept) }
            app.speechService.setJotting(false)
            jots.ended(isKept: isKept)
            if jots.isReading {
                showBanner(.transcribing, clearAfter: nil)
                // This iPhone may be asleep in a pocket, and reading takes a moment.
                if background == nil { background = YapBackgroundHold(name: "Yap watch recording") }
            } else if watchNoteBanner == .recording {
                showBanner(isKept ? .empty : nil, clearAfter: isKept ? 4 : nil)
            }
        }
    }

    private func setUpJots() {
        jots.mayKeep = { [weak self] in self.map { !$0.app.isPrivacyLockOnOrUnknown && !$0.isGhost } ?? false }
        jots.turn = { [weak self] in self?.turn ?? 0 }
        jots.read = { [weak self] samples in
            guard let app = self?.app else { return nil }
            return await app.speechService.readJot(samples, preferred: app.settings.speechEngine)
        }
        jots.keep = { [weak self] words, said in
            self?.app.keepJot(words, said: said)
            self?.showBanner(.saved, clearAfter: 5)
        }
        jots.lost = { [weak self] in
            self?.manager.tellNothingWasKept()
            self?.showBanner(.empty, clearAfter: 4)
        }
        jots.done = { [weak self] in
            self?.background = nil
            if self?.watchNoteBanner == .transcribing {
                self?.showBanner(nil, clearAfter: nil)
            }
        }
    }

    private func showBanner(_ next: WatchNoteBanner?, clearAfter seconds: TimeInterval?) {
        bannerClear?.cancel()
        bannerClear = nil
        guard !app.isPrivacyLockOnOrUnknown else {
            watchNoteBanner = nil
            return
        }
        watchNoteBanner = next
        if let seconds, next != nil {
            bannerClear = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, let self, self.watchNoteBanner == next else { return }
                self.watchNoteBanner = nil
            }
        }
    }

    func dismissWatchNoteBanner() {
        showBanner(nil, clearAfter: nil)
    }

    private func dropJots() {
        turn += 1
        jots.drop()
        showBanner(nil, clearAfter: nil)
    }

    // MARK: - Pauses

    private func pauseAsked(_ request: AloPauseRequest) {
        guard app.isAmbientListening, !app.isPrivacyLockOnOrUnknown else { return }
        // The watch takes back its own reason, and nobody else's.
        guard request.minutes > 0 else {
            if pause?.isByWatch == true { setPause(nil) }
            return
        }
        // The wearer's own counts for more than the watch's.
        guard !request.isByWatch || pause?.isByWatch != false else { return }
        setPause((Date().addingTimeInterval(Double(min(request.minutes, 240)) * 60), request.isByWatch))
    }

    private func setPause(_ next: (until: Date, isByWatch: Bool)?) {
        pause = next
        pauseEnds?.cancel()
        if let next {
            if !next.isByWatch { ledger.pause(at: Date()) }
            pauseEnds = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, next.until.timeIntervalSinceNow)))
                if !Task.isCancelled { self?.setPause(nil) }
            }
        }
        hold()
    }

    /// Whether Ambient Listening is to stand still, and what the timeline says of it. A pause that the watch asked for by
    /// itself is "Paused" and no more: it does not say why, and nobody is to guess.
    ///
    /// While the watch listens in place of this iPhone, Ambient Listening goes on. Only when it says so itself, though:
    /// until then nobody hears anything, and the timeline has a gap.
    private func hold() {
        let reason: YapRecordingPauseReason? = pause != nil ? .user : presence.isAway ? .awayFromPhone : nil
        let mayListen = needsEars && manager.mayListen
        app.setWatchHold(app.isAmbientListening ? reason : nil, watchMayListen: mayListen, isHeard: mayListen && manager.isListening)
        manager.stateChanged()
    }

    // MARK: - Where the wearer is

    private func ambientChanged(_ isOn: Bool) {
        if !isOn { ledger.pause(at: Date()) }
        setPause(nil)
        presence.restart()
        readMotion()
        manager.stateChanged()
    }

    private func linked(_ isLinked: Bool) {
        let now = Date()
        if isLinked {
            presence.connected(at: now)
            scheduleTimelineRefresh(immediate: true)
        } else {
            presence.disconnected(at: now)
            ledger.pause(at: now)
        }
        readMotion()
    }

    private func presenceChanged(from old: YapWristPresence) {
        readMotion()
        presenceDue?.cancel()
        if let due = presence.nextDeadline {
            presenceDue = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow) + 0.05))
                if !Task.isCancelled { self?.presence.tick(at: Date()) }
            }
        }
        guard old.isAway != presence.isAway, app.isAmbientListening else { return }
        hold()
        // They were gone before anybody could tell. What was said here meanwhile was said by others.
        if presence.isAway, app.activeMeeting == nil, let left = presence.leftAt { app.strike(from: left, to: Date()) }
    }

    private func ownerIsHere() {
        presence.ownerIsHere(at: Date())
        guard admission.isGranted else { return }
        ledger.turnedTo(at: Date())
    }

    /// Only while there is a watch on somebody's wrist whose owner could walk away from this iPhone.
    private func readMotion() {
        let isWanted = app.isAmbientListening && presence.isArmed && !presence.isAway
        guard isWanted != isReadingMotion else { return }
        isReadingMotion = isWanted
        stillness = YapStillness()
        if isWanted {
            YapScreenAwakeCoordinator.shared.watchPose(poseID, .stillness) { [weak self] reading in
                guard let self else { return }
                let gravity = reading.gravity
                self.presence.note(phone: self.stillness.note(x: gravity.x, y: gravity.y, z: gravity.z, uptime: reading.uptime), at: Date())
            }
        } else {
            YapScreenAwakeCoordinator.shared.stopWatchingPose(poseID)
            presence.note(phone: .unknown, at: Date())
        }
    }

    func appCameForward() {
        ownerIsHere()
        manager.refreshLock()
        manager.stateChanged()
        syncTransferKeepAlive()
        drawRing()
        scheduleTimelineRefresh(immediate: false)
    }

    // MARK: - Pebble Timeline (Phone + Mac Ambient & Activity)

    /// Refreshes the unified Phone + Mac Ambient Mode pins and pushes changes to the watch's native Pebble Timeline.
    func refreshTimelinePinsNow() {
        scheduleTimelineRefresh(immediate: true)
    }

    private func scheduleTimelineRefresh(immediate: Bool) {
        timelineRefresh?.cancel()
        guard manager.hasWatch, !app.isPrivacyLockOnOrUnknown, !isGhost else { return }
        if immediate {
            pushTimelinePins(syncNow: true)
        } else {
            timelineRefresh = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                self.pushTimelinePins(syncNow: true)
            }
        }
    }

    private func pushTimelinePins(syncNow: Bool) {
        guard !app.isPrivacyLockOnOrUnknown, !isGhost else { return }
        let pins = buildPhoneAndMacTimelinePins()
        manager.setTimelinePins(pins, syncNow: syncNow)
    }

    /// Combines iPhone Ambient episodes, synced Mac Ambient moments & meetings, iPhone meetings,
    /// marked moments, voice notes, and daily activity recaps into Pebble Timeline pins.
    private func buildPhoneAndMacTimelinePins() -> [PebbleTimelinePin] {
        guard !app.isPrivacyLockOnOrUnknown, !isGhost else { return [] }
        let now = Date()
        let cutoff = now.addingTimeInterval(-Double(max(24, manager.timelineSettings.windowHours)) * 3600)
        var pins: [PebbleTimelinePin] = []
        let macName = app.sync.primaryMac?.macName ?? "Mac"

        // 1. iPhone Ambient Mode episodes (spoken moments)
        var iphoneAmbientTodayCount = 0
        var iphoneAmbientTodayMins = 0
        let todayKey = YapVibesDates.dayKey(for: now, calendar: .current)

        for day in app.library.ambient.days {
            for episode in day.episodes where episode.start >= cutoff {
                let mins = UInt16(max(1, min(720, Int((episode.durationSeconds / 60).rounded()))))
                if day.key == todayKey {
                    iphoneAmbientTodayCount += 1
                    iphoneAmbientTodayMins += Int(mins)
                }
                let headline = episode.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                var headings: [String] = []
                var paragraphs: [String] = []
                if !episode.openLoops.isEmpty {
                    headings.append("Open Loops")
                    paragraphs.append(episode.openLoops.prefix(3).map { "• " + $0 }.joined(separator: "\n"))
                }
                if !episode.decisions.isEmpty {
                    headings.append("Decisions")
                    paragraphs.append(episode.decisions.prefix(3).map { "• " + $0 }.joined(separator: "\n"))
                }
                let namedSpeakers = episode.speakers.filter { !$0.isEmpty }
                if !namedSpeakers.isEmpty {
                    headings.append("Speakers")
                    paragraphs.append(namedSpeakers.prefix(5).joined(separator: ", "))
                }
                let bodyText = episode.preview.isEmpty ? (episode.turns.first?.text ?? "") : episode.preview
                pins.append(PebbleTimelinePin(
                    sourceKey: "iphone-ambient:\(episode.id)",
                    source: .iphoneAmbient,
                    deviceLabel: "iPhone",
                    timestamp: episode.start,
                    durationMinutes: mins,
                    title: headline.isEmpty ? "Ambient Moment" : headline,
                    subtitle: episode.metaLine.isEmpty ? "Ambient · iPhone" : "iPhone · \(episode.metaLine)",
                    body: bodyText,
                    headings: headings,
                    paragraphs: paragraphs
                ))
            }
        }

        // 2. Mac Ambient Mode moments & Mac Meetings (already synced from Mac via E2EE PhoneSync)
        var macAmbientTodayCount = 0
        var macAmbientTodayMins = 0
        for item in app.vibes.snapshot.meetings {
            guard !item.isLocked, let created = item.createdDate, created >= cutoff else { continue }
            let mins = UInt16(max(1, min(720, Int((item.durationSeconds / 60).rounded()))))
            if item.isAmbient, item.date == todayKey {
                macAmbientTodayCount += 1
                macAmbientTodayMins += Int(mins)
            }
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            var headings: [String] = []
            var paragraphs: [String] = []
            if !item.highlights.isEmpty {
                headings.append("Highlights")
                paragraphs.append(item.highlights.prefix(3).map { "• " + $0 }.joined(separator: "\n"))
            }
            if let mood = item.dominantMoodLabel, !mood.isEmpty {
                headings.append("Vibe")
                paragraphs.append(mood)
            }
            let bodyText = (item.summary?.isEmpty == false ? item.summary : item.caption) ?? ""
            pins.append(PebbleTimelinePin(
                sourceKey: item.isAmbient ? "mac-ambient:\(item.id)" : "mac-meeting:\(item.id)",
                source: item.isAmbient ? .macAmbient : .meeting,
                deviceLabel: macName,
                timestamp: created,
                durationMinutes: mins,
                title: title.isEmpty ? (item.isAmbient ? "Mac Ambient Moment" : "Mac Meeting") : title,
                subtitle: item.isAmbient ? "Ambient · \(macName)" : "Meeting · \(macName)",
                body: bodyText,
                headings: headings,
                paragraphs: paragraphs,
                isCalendarLayout: !item.isAmbient
            ))
        }

        // 3. iPhone Meetings
        for meeting in app.meetings where meeting.startedAt >= cutoff {
            let end = meeting.endedAt ?? now
            let mins = UInt16(max(1, min(720, Int((max(60, end.timeIntervalSince(meeting.startedAt)) / 60).rounded()))))
            let title = meeting.title.trimmingCharacters(in: .whitespacesAndNewlines)
            var headings: [String] = []
            var paragraphs: [String] = []
            if !meeting.participants.isEmpty {
                headings.append("People")
                paragraphs.append(meeting.participants.prefix(6).joined(separator: ", "))
            }
            pins.append(PebbleTimelinePin(
                sourceKey: "iphone-meeting:\(meeting.id.uuidString)",
                source: .meeting,
                deviceLabel: "iPhone",
                timestamp: meeting.startedAt,
                durationMinutes: mins,
                title: title.isEmpty ? "Meeting" : title,
                subtitle: "Meeting · iPhone",
                body: meeting.notes,
                headings: headings,
                paragraphs: paragraphs,
                isCalendarLayout: true
            ))
        }

        // 4. Marked Moments
        for mark in app.bookmarks where mark.timestamp >= cutoff {
            pins.append(PebbleTimelinePin(
                sourceKey: "mark:\(mark.id.uuidString)",
                source: .mark,
                deviceLabel: "iPhone",
                timestamp: mark.timestamp,
                durationMinutes: 1,
                title: "Marked Moment",
                subtitle: mark.source == .ambient ? "Marked · Ambient" : "Marked · Meeting",
                body: "Saved moment in alo timeline."
            ))
        }

        // 5. Recent Voice Notes / Jots (including wrist dictations)
        for item in app.history.prefix(25) where item.createdAt >= cutoff {
            let text = item.formattedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let previewTitle = String(text.prefix(56))
            let device = item.source == .watch ? "Watch" : "iPhone"
            pins.append(PebbleTimelinePin(
                sourceKey: "note:\(item.id.uuidString)",
                source: .voiceNote,
                deviceLabel: device,
                timestamp: item.createdAt,
                durationMinutes: UInt16(max(1, Int((item.durationSeconds / 60).rounded()))),
                title: previewTitle,
                subtitle: "Voice Note · \(device)",
                body: text
            ))
        }

        // 6. Daily Ambient Activity Summary (Phone + Mac combined)
        let totalMoments = iphoneAmbientTodayCount + macAmbientTodayCount
        if totalMoments > 0 {
            let totalMins = iphoneAmbientTodayMins + macAmbientTodayMins
            var parts: [String] = []
            if iphoneAmbientTodayCount > 0 { parts.append("iPhone: \(iphoneAmbientTodayCount) (\(iphoneAmbientTodayMins)m)") }
            if macAmbientTodayCount > 0 { parts.append("\(macName): \(macAmbientTodayCount) (\(macAmbientTodayMins)m)") }
            pins.append(PebbleTimelinePin(
                sourceKey: "activity-day:\(todayKey)",
                source: .activity,
                deviceLabel: "Phone & Mac",
                timestamp: now,
                durationMinutes: 1,
                title: "Today · \(totalMoments) Ambient \(totalMoments == 1 ? "Moment" : "Moments")",
                subtitle: "\(totalMins)m total · Phone & Mac",
                body: parts.joined(separator: " · "),
                headings: ["Breakdown"],
                paragraphs: [parts.joined(separator: "\n")]
            ))
        }

        return pins
    }

    // MARK: - Background keep-alive for watch transfers

    /// Keeps firmware and watchface transfers alive when the iPhone sleeps or backgrounds, using
    /// `BGContinuedProcessingTask` (iOS 26+) plus a `UIApplication` background hold safety net.
    private func syncTransferKeepAlive() {
        let isRunning = !app.isPrivacyLockOnOrUnknown && (manager.update.isRunning || manager.appWork?.isRunning == true)
        guard isRunning else {
            let succeeded: Bool
            switch (manager.update, manager.appWork) {
            case (.done, _), (.upToDate, _): succeeded = !app.isPrivacyLockOnOrUnknown
            case (.idle, nil): succeeded = !app.isPrivacyLockOnOrUnknown
            default: succeeded = false
            }
            finishTransferKeepAlive(success: succeeded)
            return
        }

        let (fraction, subtitle) = transferStatus()
        if transferBackgroundHold == nil {
            transferBackgroundHold = YapBackgroundHold(name: "Yap watch update")
        }
        transferProgress?.report(fraction, message: subtitle)
        guard !transferActive else { return }
        transferActive = true

        Task { @MainActor [weak self] in
            _ = await YapBackgroundTaskManager.shared.run(
                .watchUpdate,
                title: "Updating Pebble Watch",
                subtitle: subtitle
            ) { [weak self] progress in
                guard let self, self.transferActive, !self.app.isPrivacyLockOnOrUnknown else { return false }
                self.transferProgress = progress
                let current = self.transferStatus()
                progress.report(current.fraction, message: current.subtitle)
                return await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        if !self.transferActive || self.app.isPrivacyLockOnOrUnknown {
                            continuation.resume(returning: false)
                        } else {
                            self.transferFinish = continuation
                        }
                    }
                } onCancel: {
                    Task { @MainActor [weak self] in
                        self?.cancelTransferFromSystem()
                    }
                }
            }
        }
    }

    private func transferStatus() -> (fraction: Double, subtitle: String) {
        switch manager.update {
        case .checking:
            return (0.02, "Checking for pebbalo os…")
        case .downloading(let version):
            return (0.10, "Downloading pebbalo os \(version.description)…")
        case .sending(let version, let part):
            let clamped = min(1, max(0, part))
            return (0.15 + clamped * 0.80, "Sending pebbalo os \(version.description) · \(Int(clamped * 100))%")
        case .restarting(let version):
            return (0.97, "Restarting into pebbalo os \(version.description)…")
        case .idle, .upToDate, .done, .failed:
            switch manager.appWork {
            case .adding(let part):
                let clamped = min(1, max(0, part))
                return (max(0.05, clamped * 0.95), "Sending watchface · \(Int(clamped * 100))%")
            case .removing:
                return (0.50, "Removing watchface…")
            case .failed, nil:
                return (0.01, "Preparing watch transfer…")
            }
        }
    }

    private func cancelTransferFromSystem() {
        manager.cancelUpdate()
        finishTransferKeepAlive(success: false)
    }

    private func finishTransferKeepAlive(success: Bool) {
        let wasActive = transferActive
        transferActive = false
        transferProgress = nil
        if let continuation = transferFinish {
            transferFinish = nil
            continuation.resume(returning: success)
        } else if wasActive {
            YapBackgroundTaskManager.shared.cancel(.watchUpdate)
        }
        transferBackgroundHold?.end()
        transferBackgroundHold = nil
    }

    // MARK: - The ring of the day

    /// When something was said today, as more and less. No word of it.
    private func drawRing() {
        ring?.cancel()
        guard manager.hasWatch else { return }
        guard admission.isLocked == false, !mayTakeNothingIn else { return manager.setDay(nil) }
        let now = Date(), calendar = Calendar.current, today = YapVibesDates.dayKey(for: now, calendar: calendar)
        let spoken = app.library.ambient.days.first { $0.key == today }?.episodes.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) } ?? []
        manager.setDay(AloEnsoDay(spoken, on: now, calendar: calendar))
        // The watch lets go of one that is an hour old.
        ring = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30 * 60))
            if !Task.isCancelled { self?.drawRing() }
        }
    }

    // MARK: - The key, for the user's Macs

    /// Gives the paired Macs the key of the watch, and takes a newer one from them. Once this iPhone is away they find
    /// the watch by themselves.
    func syncKey(always: Bool = false) {
        guard !app.isPrivacyLockOnOrUnknown, let parcel = try? manager.keyStore.parcel() else { return }
        let now = Date(), wantsWatch = manager.hasWatch && !manager.isConnected
        let macs = app.sync.pairedMacs.filter { mac in
            guard !mac.token.isEmpty, YapperHandoffClient.canHandOff(to: mac) else { return false }
            guard !always, !wantsWatch, let last = given[mac.token] else { return true }
            return last.parcel != parcel || now.timeIntervalSince(last.at) > 30 * 60
        }
        guard !macs.isEmpty, courier == nil || always else { return }
        courier?.cancel()
        let client = YapSealedParcelClient(isPrivacyLocked: { [store = app.store] in store.loadPrivacyLockEnabled() || store.isPrivacyLockOnOrUnknown })
        courier = Task { [weak self] in
            defer { if !Task.isCancelled { self?.courier = nil } }
            for mac in macs {
                guard let theirs = try? await client.exchange(parcel, with: mac, wantsWatch: wantsWatch), !Task.isCancelled, let self,
                      !self.app.isPrivacyLockOnOrUnknown else { continue }
                self.given[mac.token] = (parcel, now)
                if (try? self.manager.keyStore.take(parcel: theirs)) == true { self.manager.keyArrived() }
            }
        }
    }
}

private extension YapWatchBody {
    init(_ body: AloBody) {
        switch body {
        // One that does not know is not known to be on anybody.
        case .unknown: self = .offWrist
        case .still: self = .still
        case .onFeet: self = .onFeet
        case .walking: self = .walking
        case .inTransit: self = .inTransit
        case .asleep: self = .asleep
        case .offWrist: self = .offWrist
        case .onCharger: self = .onCharger
        }
    }
}
