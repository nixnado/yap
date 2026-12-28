import CryptoKit
import XCTest
@testable import yap_helper

/// The watch on the Mac: the same code as on the iPhone, the key that comes from there, and what this Mac may not do.
final class WatchDeskTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testBothSidesHoldTheSameCode() throws {
        let mine = repository.appendingPathComponent("native/Sources/yap-helper/Watch"), core = repository.appendingPathComponent("ios/YapCore")
        guard FileManager.default.fileExists(atPath: core.path) else { throw XCTSkip("no iOS sources here") }
        func names(_ folder: URL) throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) }
        // What the iPhone's journal makes of the watch is the iPhone's alone.
        let theirs = core.appendingPathComponent("Sources/YapWatch"), shared = try names(theirs).subtracting(["Journal"])
        XCTAssertEqual(
            try names(mine).subtracting(["WatchDesk.swift", "WatchSettingsSection.swift"]),
            shared.union(["AloWatchBluetooth.swift", "YapSealedParcel.swift"]))
        var pairs = shared.map { (mine.appendingPathComponent($0), theirs.appendingPathComponent($0)) }
        pairs.append((mine.appendingPathComponent("AloWatchBluetooth.swift"), repository.appendingPathComponent("ios/Yap/Services/AloWatchBluetooth.swift")))
        pairs.append((mine.appendingPathComponent("YapSealedParcel.swift"), core.appendingPathComponent("Sources/YapCore/Watch/YapSealedParcel.swift")))
        for name in ["PebbleProtocolTests.swift", "AloSessionTests.swift", "AloWatchManagerTests.swift", "AloAudioTests.swift"] {
            pairs.append((URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(name), core.appendingPathComponent("Tests/YapCoreTests/\(name)")))
        }
        // Speex, down to its license.
        let speex = [repository.appendingPathComponent("native/Sources/CSpeexDecoder"), core.appendingPathComponent("Sources/CSpeexDecoder")]
        let files = try speex.map { folder in
            Set(try XCTUnwrap(FileManager.default.enumerator(atPath: folder.path)).compactMap { $0 as? String }.filter { !folder.appendingPathComponent($0).hasDirectoryPath })
        }
        XCTAssertEqual(files[0], files[1])
        XCTAssertGreaterThan(files[0].count, 40)
        for name in files[0] {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: speex[0].appendingPathComponent(name).path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            pairs.append((speex[0].appendingPathComponent(name), speex[1].appendingPathComponent(name)))
        }
        for (one, other) in pairs { XCTAssertTrue(try Data(contentsOf: one) == Data(contentsOf: other), one.lastPathComponent) }
    }

    func testOneFileKnowsBluetoothAndNothingIsLogged() throws {
        let mine = repository.appendingPathComponent("native/Sources/yap-helper/Watch")
        for name in try FileManager.default.contentsOfDirectory(atPath: mine.path) {
            let source = try String(contentsOf: mine.appendingPathComponent(name), encoding: .utf8)
            XCTAssertEqual(source.contains("import CoreBluetooth"), name == "AloWatchBluetooth.swift", name)
            for word in ["Log.info(", "Log.error(", "print(", "NSLog(", "os_log(", "Logger("] { XCTAssertFalse(source.contains(word), "\(name): \(word)") }
        }
    }

    // MARK: - The desk

    @MainActor private func until(_ what: String, _ isSo: () -> Bool, line: UInt = #line) async {
        let end = Date().addingTimeInterval(10)
        while !isSo(), Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isSo(), what, line: line)
    }

    /// The watch and this Mac, with the key that came from the iPhone.
    @MainActor private func desk(
        _ watch: FakeWatch, _ ambient: AmbientRecordingController, _ gate: PeoplePrivacyGate, ghost: GhostService? = nil, notebook: WatchNotebook = WatchNotebook()
    ) throws -> WatchDesk {
        let key = try XCTUnwrap(AloWatchKey(Data(0...31))), keys = AloWatchKeyStore(secrets: YapperMemorySecrets())
        try keys.keep(AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)))
        watch.alo = FakeAlo(key: key)
        (watch.version, watch.hasOwner) = (AloOSVersion(0, 2, 0), true)
        let desk = WatchDesk(
            radio: watch, ambient: ambient, meeting: MeetingController(), ghost: ghost, gate: gate, notebook: notebook, keys: keys,
            folder: folder.appendingPathComponent("watch"))
        desk.jots.settles = 0
        return desk
    }

    @MainActor private func ambient() -> AmbientRecordingController {
        AmbientRecordingController(
            hardwareEnabled: false, finalizeQueue: .global(qos: .userInitiated),
            storage: AmbientRecordingController.Storage(
                meetingsRoot: folder, cuesURL: folder.appendingPathComponent("cues.json"), loopsURL: folder.appendingPathComponent("loops.json"),
                agentContextURL: folder.appendingPathComponent("recent.md")))
    }

    @MainActor func testAMacThatMayNotShowAnythingShowsNothingOfTheWatch() async throws {
        let watch = FakeWatch(), ambient = ambient(), gate = PeoplePrivacyGate(isScreenLocked: false, observing: false)
        let desk = try desk(watch, ambient, gate)
        await until("a session") { desk.manager.link == .connected }
        XCTAssertEqual(desk.manager.version, AloOSVersion(0, 2, 0))
        XCTAssertTrue(desk.manager.host.isGhost(), "without a Ghost Mode to ask, nothing is taken in")
        ambient.setPrivacyMuted(true)
        desk.manager.refreshLock()
        XCTAssertTrue(desk.manager.isLocked)
        XCTAssertNil(desk.manager.version)
        XCTAssertNil(desk.manager.board)
        // A Mac in another room says nothing to the wearer's wrist.
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(watch.alo?.isLocked, false)
    }

    @MainActor func testLockingTheWatchMutesThisMacAndItsMarksAreLeftForTheIPhone() async throws {
        let watch = FakeWatch(), ambient = ambient(), gate = PeoplePrivacyGate(isScreenLocked: false, observing: false)
        let desk = try desk(watch, ambient, gate)
        await until("a session") { desk.manager.link == .connected }
        watch.say { $0.seal(Data([0x26]) + FakeAlo.event(1, at: Date(), source: 2, extra: 6)) }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(watch.acknowledged, [])
        XCTAssertFalse(ambient.isPrivacyMutedOrAboutToBe)
        watch.lock()
        await until("muted") { ambient.isPrivacyMutedOrAboutToBe }
        await until("and closed") { desk.manager.isLocked }
    }

    // MARK: - What it hears

    /// A Mac with Ghost Mode to ask, dictations to keep, and an Ambient that is on and has no microphone.
    @MainActor private final class Room {
        let watch = FakeWatch(), gate = PeoplePrivacyGate(isScreenLocked: false, observing: false), radio = GhostFakeTransport()
        let ambient: AmbientRecordingController, ghost: GhostService, history: URL
        var isKeeping = true, words: String? = "buy two lemons"

        init(_ ambient: AmbientRecordingController, _ folder: URL) {
            (self.ambient, history) = (ambient, folder.appendingPathComponent("history.jsonl"))
            ghost = GhostService(
                ambient: ambient, meeting: MeetingController(), transport: radio, tokenHashes: { [] }, file: folder.appendingPathComponent("ghost.json"))
        }

        var notebook: WatchNotebook {
            WatchNotebook(isOpen: { [unowned self] in self.isKeeping }, read: { [unowned self] _ in self.words }, file: history)
        }

        var entries: [HistoryEntry] { History.entries(from: history) }

        /// The same voice over and over, three frames a packet.
        func talk(_ seconds: Double, of number: UInt16, from first: Int = 0) {
            for first in stride(from: first, to: first + Int(seconds * 50), by: 3) {
                let packet = AloAudioTests.packet(number, first: first, (0..<3).map { AloAudioTests.frames[(first + $0) % 60] })
                if let frame = watch.alo?.seal(sound: packet) { watch.onEvent?(.value(.audio, frame)) }
            }
        }
    }

    @MainActor private func room() throws -> (Room, WatchDesk) {
        let ambient = ambient()
        var config = Config()
        (config.ambientEnabled, config.paused, config.ambientRoomAlerts, config.ambientAgentContext) = (true, false, false, false)
        (config.ambientExtractOpenLoops, config.meetingEmotionHeatmap, config.ambientDeferOnBatteryThermal) = (false, false, false)
        ambient.applyConfig(config)
        let room = Room(ambient, folder), desk = try desk(room.watch, ambient, room.gate, ghost: room.ghost, notebook: room.notebook)
        // As in the app, whenever Ambient has something new to say of itself.
        desk.deafFor = 0
        ambient.onSnapshotChange = { [weak desk] _ in DispatchQueue.main.async { MainActor.assumeIsolated { desk?.lockChanged() } } }
        desk.lockChanged()
        return (room, desk)
    }

    @MainActor func testWhatIsSaidIntoTheWatchIsADictationOfThisMac() async throws {
        let (room, desk) = try room(), began = Date().addingTimeInterval(-3)
        await until("a session") { desk.manager.link == .connected }
        room.watch.record(at: began)
        var jotting: [Bool] = []
        desk.onJotting = { jotting.append($0) }
        room.talk(3, of: 7)
        await until("under way") { desk.isJotting }
        room.watch.stopRecording()
        await until("kept") { room.entries.count == 1 }
        XCTAssertEqual(jotting.last, false, "and Ambient goes on after it")
        let entry = try XCTUnwrap(room.entries.first)
        XCTAssertEqual(entry.delivery, "watch")
        XCTAssertEqual(entry.text, Formatter.format("buy two lemons"))
        XCTAssertEqual(entry.audioSeconds, 3)
        XCTAssertNil(entry.transcribeMs)
        XCTAssertEqual(try XCTUnwrap(entry.date).timeIntervalSince(began), 0, accuracy: 1.1, "with the time it was said")
        // Another one, which the wearer has forgotten with the minute it was in. The one that was typed here stays.
        History.append(text: "typed", raw: nil, audioSeconds: 1, transcribeMs: 5, delivery: "pasted", to: room.history)
        XCTAssertTrue(desk.manager.host.strike(began.addingTimeInterval(-1), Date()))
        XCTAssertEqual(room.entries.map(\.text), ["typed"])
        XCTAssertEqual(room.entries.first?.transcribeMs, 5)
        room.words = nil
        room.watch.record(9)
        room.talk(3, of: 9)
        room.watch.stopRecording(9)
        await until("told that nothing was made out") { room.watch.commands.contains(0x29) }
        // Whoever keeps no dictations has none from the watch either, and it does not record.
        room.isKeeping = false
        room.watch.record(8)
        await until("stopped") { room.watch.commands.contains(0x2B) }
    }

    @MainActor func testNothingIsTakenFromTheWatchUnderAMuteOrInGhostMode() async throws {
        for change in ["muted", "screen locked", "muted and open again", "ghost"] {
            let (room, desk) = try room()
            await until("a session") { desk.manager.link == .connected }
            desk.jots.settles = 0.3
            room.watch.record()
            room.talk(3, of: 7)
            room.watch.stopRecording()
            await until("read") { desk.jots.isReading }
            switch change {
            case "screen locked":
                room.gate.setScreenLocked(true)
                XCTAssertTrue(desk.manager.isLocked)
            case "ghost": room.ghost.set(true)
            default:
                room.ambient.setPrivacyMuted(true)
                if change == "muted" { desk.lockChanged() } else { room.ambient.setPrivacyMuted(false) }
            }
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(room.entries, [], change)
            XCTAssertFalse(desk.jots.isReading, change)
        }
    }

    @MainActor func testTheWatchListensForAnAmbientWithoutAMicrophone() async throws {
        let (room, desk) = try room(), heard = PhoneSyncLiveFlag(false)
        room.ambient.sliceTranscriberOverride = { _, slice in
            heard.set(slice.primarySamples.contains { abs($0) > 0.1 })
            var doc = MeetingTranscriptDocument(
                id: "slice", title: "", createdAt: ISO8601DateFormatter().string(from: Date()), captureMode: .singleMic,
                segments: [MeetingSegment(speakerId: "A", speakerLabel: "Speaker 1", start: 0.5, end: 3, text: "the kitchen sink on Thursday")])
            doc.isAmbient = true
            return doc
        }
        // Nobody could come by in this test, so nothing waits to see whether somebody does.
        room.ambient.setGhostWatched(false)
        await until("on, and deaf") { room.ambient.snapshot.isWithoutMicrophone }
        await until("a session") { desk.manager.link == .connected }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(room.watch.state, 0, "a Mac says nothing of itself without a reason")
        desk.manager.setMayListen(true)
        await until("it may") { room.watch.state == 17 }
        room.watch.record(kind: 1)
        room.talk(9, of: 7)
        room.watch.stopRecording(reason: 8)
        await until("a conversation") { room.ambient.snapshot.lastSealedSessionId != nil }
        XCTAssertTrue(room.ambient.waitUntilQuiescentForTesting())
        XCTAssertTrue(heard.isOn)
        let session = try XCTUnwrap(room.ambient.snapshot.lastSealedSessionId), dir = folder.appendingPathComponent(session)
        XCTAssertEqual(MeetingStore.loadTranscript(in: dir)?.segments.map(\.text), ["the kitchen sink on Thursday"])

        // The next one goes with a mute, all of it, and the watch hears of that at once.
        room.watch.record(8, kind: 1)
        room.talk(9, of: 8)
        try await Task.sleep(for: .milliseconds(50))
        room.ambient.setPrivacyMuted(true)
        desk.lockChanged()
        await until("not any more") { room.watch.state == 0 }
        room.talk(3, of: 8, from: 450)
        XCTAssertTrue(room.ambient.waitUntilQuiescentForTesting())
        XCTAssertEqual(MeetingStore.loadTranscript(in: dir)?.segments.count, 1)
        let others = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent("\($0)/transcript.json").path) }
        XCTAssertLessThanOrEqual(others.count, 1)
    }

    @MainActor func testAMacWithAMeetingOrGhostModeDoesNotAskTheWatchToListen() async throws {
        let (room, desk) = try room()
        await until("on, and deaf") { room.ambient.snapshot.isWithoutMicrophone }
        await until("a session") { desk.manager.link == .connected }
        desk.manager.setMayListen(true)
        await until("it may") { room.watch.state == 17 }
        room.ghost.set(true)
        await until("Ghost Mode") { room.watch.state.map { $0 & 16 == 0 } ?? false }
        room.ghost.set(false)
        await until("off") { room.watch.state == 17 }
        room.ambient.setPausedForManualMeeting(true)
        XCTAssertFalse(room.ambient.snapshot.isWithoutMicrophone)
        desk.lockChanged()
        await until("a meeting") { room.watch.state == 0 }
    }

    // MARK: - The key, from the iPhone

    private final class Rig: @unchecked Sendable {
        let isLocked = PhoneSyncLiveFlag(false), phoneKey = YapSealedParcel.PrivateKey(), secrets = YapperMemorySecrets()
        let keys: AloWatchKeyStore, engine: PhoneSyncEngine, token: String
        let news = PhoneSyncLiveFlag(false), wanted = PhoneSyncLiveFlag(false)

        /// `lasting`: paired over v2, which is how each has the other's key.
        init(_ folder: URL, lasting: Bool = true, hasWatch: Bool = true) throws {
            let store = AloWatchKeyStore(secrets: secrets), isLocked = isLocked, news = news, wanted = wanted
            keys = store
            var host = PhoneSyncEngine.Host(readConfig: { Config() }, applyConfig: { _ in })
            host.historyURL = folder.appendingPathComponent("history.jsonl")
            host.now = { Date(timeIntervalSince1970: 1_800_000_000) }
            if hasWatch { host.watchKey = WatchKeyHost(keys: { store }, isLocked: { isLocked.isOn }, onKey: { news.set(true) }, onWanted: { wanted.set(true) }) }
            engine = PhoneSyncEngine(
                host: host, devices: PhoneSyncDeviceStore(url: folder.appendingPathComponent("devices.json")), stateURL: folder.appendingPathComponent("state.json"),
                diagnosticLog: PhoneSyncDiagnosticLog(url: folder.appendingPathComponent("iphone.log")),
                telemetry: PhoneResourceTelemetryStore(root: folder.appendingPathComponent("telemetry")))
            token = try engine.devices.pair(
                deviceId: "IPHONE-1", deviceName: "Raj’s iPhone", sealedOnly: lasting, publicKey: lasting ? phoneKey.publicKey.rawRepresentation : nil)
        }

        private let connection = PhoneSyncConnectionInfo(localHost: "192.168.1.20", port: 48391)

        func clear(_ body: Data) async -> PhoneSyncHTTPResponse {
            await engine.respond(
                to: PhoneSyncHTTPRequest(method: "POST", path: YapSealedParcel.path, headers: ["authorization": "Bearer \(token)"], body: body), connection: connection)
        }

        /// As the iPhone's transport sends it: sealed with the pairing's key.
        func sealed(_ body: Data) async throws -> (status: Int, body: Data) {
            let keys = PhoneSyncE2EE.Keys(token: token)
            let header = PhoneSyncE2EE.Header(
                direction: .toMac, keys: keys, instance: engine.sealedWindow.instance, sequence: 1, timestamp: 1_800_000_000_000)
            var context = PhoneSyncE2EE.Context(method: "POST", target: YapSealedParcel.path)
            let envelope = try PhoneSyncE2EE.seal(.init(body: body), header: header, context: context, keys: keys)
            context.requestSalt = header.salt
            let response = await engine.respond(
                to: PhoneSyncHTTPRequest(
                    method: "POST", path: YapSealedParcel.path, headers: ["authorization": PhoneSyncE2EE.Header.authorization(envelope.header)], body: envelope.body),
                connection: connection)
            let opened = try PhoneSyncE2EE.open(PhoneSyncE2EE.envelope(inAnswer: response.body), direction: .toPhone, context: context, keys: keys)
            return (opened.frame.status, opened.frame.body)
        }

        func exchange(_ parcel: Data, from key: YapSealedParcel.PrivateKey? = nil, wantsWatch: Bool? = nil) async throws -> (status: Int, theirs: Data?) {
            let nonce = YapperID.randomBytes(16), mac = try engine.identity.key().publicKey.rawRepresentation
            let request = YapSealedParcel.Request(
                nonce: nonce, envelope: try YapSealedParcel.seal(parcel, .toMac, from: key ?? phoneKey, to: mac, nonce: nonce), wantsWatch: wantsWatch)
            let (status, body) = try await sealed(JSONEncoder().encode(request))
            let answer = try? JSONDecoder().decode(YapSealedParcel.Answer.self, from: body)
            return (status, try answer.map { try YapSealedParcel.open($0.envelope, .toPhone, with: phoneKey, from: mac, nonce: nonce) })
        }
    }

    private func record(_ byte: UInt8?, _ time: Double) -> AloWatchRecord {
        AloWatchRecord(key: byte.flatMap { AloWatchKey(Data(repeating: $0, count: 32)) }, changedAt: Date(timeIntervalSince1970: time))
    }

    func testTheKeyComesFromTheIPhoneAndTheLaterOneStays() async throws {
        let rig = try Rig(folder)
        let first = try await rig.exchange(record(1, 100).data)
        XCTAssertEqual(first.status, 200)
        XCTAssertEqual(try rig.keys.record(), record(1, 100))
        XCTAssertTrue(rig.news.isOn)
        // An older one changes nothing, and comes back as the newer.
        let second = try await rig.exchange(record(2, 50).data)
        XCTAssertEqual(try AloWatchRecord(data: XCTUnwrap(second.theirs)), record(1, 100))
        XCTAssertEqual(try rig.keys.record(), record(1, 100))
        // Nothing from an iPhone that has none yet, which gets this Mac's.
        let third = try await rig.exchange(Data())
        XCTAssertEqual(try AloWatchRecord(data: XCTUnwrap(third.theirs)), record(1, 100))
        // Forgotten on the iPhone is forgotten here.
        _ = try await rig.exchange(record(nil, 200).data)
        XCTAssertNil(try XCTUnwrap(rig.keys.record()).key)
        XCTAssertFalse(rig.wanted.isOn)
        _ = try await rig.exchange(Data(), wantsWatch: true)
        XCTAssertTrue(rig.wanted.isOn)
    }

    func testTheKeyGoesNowhereElse() async throws {
        let rig = try Rig(folder), good = try record(1, 100).data
        try rig.keys.keep(record(7, 10))
        // In the clear, over the same pairing.
        let nonce = Data(count: 16), mac = try rig.engine.identity.key().publicKey.rawRepresentation
        let body = try JSONEncoder().encode(YapSealedParcel.Request(
            nonce: nonce, envelope: YapSealedParcel.seal(good, .toMac, from: rig.phoneKey, to: mac, nonce: nonce)))
        let clear = await rig.clear(body)
        XCTAssertNotEqual(clear.status, 200)
        // With the pairing's token, and not the iPhone's own key.
        let stranger = try await rig.exchange(good, from: YapSealedParcel.PrivateKey())
        XCTAssertEqual(stranger.status, 403)
        XCTAssertNil(stranger.theirs)
        rig.isLocked.set(true)
        let locked = try await rig.exchange(good)
        XCTAssertEqual(locked.status, 403)
        XCTAssertNil(locked.theirs)
        rig.isLocked.set(false)
        let nonsense = try await rig.exchange(Data("{}".utf8))
        XCTAssertEqual(nonsense.status, 500)
        XCTAssertEqual(try rig.keys.record(), record(7, 10), "and nothing of it was kept")
        XCTAssertFalse(rig.news.isOn)
        let old = try Rig(folder.appendingPathComponent("old"), lasting: false)
        let refused = await old.clear(body)
        XCTAssertEqual(refused.status, 403, "a pairing from before each had the other's key")
        let none = try await Rig(folder.appendingPathComponent("none"), hasWatch: false).exchange(good)
        XCTAssertEqual(none.status, 404)
    }

    func testAnAnswerIsToItsOwnRequestAndNoOther() throws {
        let phone = YapSealedParcel.PrivateKey(), mac = YapSealedParcel.PrivateKey(), nonce = YapperID.randomBytes(16), parcel = Data("key".utf8)
        let sealed = try YapSealedParcel.seal(parcel, .toMac, from: phone, to: mac.publicKey.rawRepresentation, nonce: nonce)
        XCTAssertEqual(try YapSealedParcel.open(sealed, .toMac, with: mac, from: phone.publicKey.rawRepresentation, nonce: nonce), parcel)
        XCTAssertThrowsError(try YapSealedParcel.open(sealed, .toMac, with: mac, from: phone.publicKey.rawRepresentation, nonce: YapperID.randomBytes(16)))
        XCTAssertThrowsError(try YapSealedParcel.open(sealed, .toPhone, with: mac, from: phone.publicKey.rawRepresentation, nonce: nonce))
        XCTAssertThrowsError(try YapSealedParcel.open(sealed, .toMac, with: mac, from: mac.publicKey.rawRepresentation, nonce: nonce))
        XCTAssertThrowsError(try YapSealedParcel.open(sealed, .toMac, with: phone, from: phone.publicKey.rawRepresentation, nonce: nonce))
    }

    @MainActor func testWatchDeskBuildTimelinePinsIncludesPhoneAndMacAmbientAndSkipsEncryptedVault() {
        let now = Date()
        let iso = ISO8601DateFormatter()
        let tenMinsAgo = iso.string(from: now.addingTimeInterval(-600))
        let twentyMinsAgo = iso.string(from: now.addingTimeInterval(-1200))

        func session(id: String, title: String, isAmbient: Bool, isEncrypted: Bool = false, at: String) -> MeetingSessionRecord {
            MeetingSessionRecord(
                id: id, title: title, createdAt: at, status: .completed,
                captureMode: .singleMic, languageMode: .auto, durationSeconds: 900,
                speakerCount: 2, wordCount: 120, asrEngine: "parakeet", diarizerEngine: "none",
                previewText: "Preview for \(title)", directoryPath: "/tmp/\(id)",
                speakerNames: ["Maya"], soundLabels: ["Speech"],
                isAmbient: isAmbient, isEncrypted: isEncrypted
            )
        }

        let sessions = [
            session(id: "mac-amb-1", title: "Coffee Chat", isAmbient: true, at: tenMinsAgo),
            session(id: "iphone-amb-2", title: "Walk Notes", isAmbient: true, at: twentyMinsAgo),
            session(id: "mac-vault-3", title: "Secret Vault Session", isAmbient: true, isEncrypted: true, at: tenMinsAgo),
            session(id: "meet-4", title: "Weekly Sync", isAmbient: false, at: twentyMinsAgo),
        ]

        let pins = WatchDesk.buildTimelinePins(
            sessions: sessions, history: [], deviceName: "MacBook Pro", windowHours: 48, now: now
        )

        XCTAssertTrue(pins.contains { $0.source == .macAmbient && $0.title == "Coffee Chat" })
        XCTAssertTrue(pins.contains { $0.source == .iphoneAmbient && $0.title == "Walk Notes" })
        XCTAssertTrue(pins.contains { $0.source == .meeting && $0.title == "Weekly Sync" && $0.isCalendarLayout })
        XCTAssertTrue(pins.contains { $0.source == .activity })
        XCTAssertFalse(pins.contains { $0.title == "Secret Vault Session" }, "Encrypted Ambient Vault sessions must never be pushed to watch Timeline")
    }
}
