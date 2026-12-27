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
        let theirs = core.appendingPathComponent("Sources/YapWatch"), shared = try names(theirs)
        XCTAssertEqual(
            try names(mine).subtracting(["WatchDesk.swift", "WatchSettingsSection.swift"]),
            shared.union(["AloWatchBluetooth.swift", "YapSealedParcel.swift"]))
        var pairs = shared.map { (mine.appendingPathComponent($0), theirs.appendingPathComponent($0)) }
        pairs.append((mine.appendingPathComponent("AloWatchBluetooth.swift"), repository.appendingPathComponent("ios/Yap/Services/AloWatchBluetooth.swift")))
        pairs.append((mine.appendingPathComponent("YapSealedParcel.swift"), core.appendingPathComponent("Sources/YapCore/Watch/YapSealedParcel.swift")))
        for name in ["PebbleProtocolTests.swift", "AloSessionTests.swift", "AloWatchManagerTests.swift"] {
            pairs.append((URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(name), core.appendingPathComponent("Tests/YapCoreTests/\(name)")))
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
    @MainActor private func desk(_ watch: FakeWatch, _ ambient: AmbientRecordingController, _ gate: PeoplePrivacyGate) throws -> WatchDesk {
        let key = try XCTUnwrap(AloWatchKey(Data(0...31))), keys = AloWatchKeyStore(secrets: YapperMemorySecrets())
        try keys.keep(AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)))
        watch.alo = FakeAlo(key: key)
        (watch.version, watch.hasOwner) = (AloOSVersion(0, 2, 0), true)
        return WatchDesk(radio: watch, ambient: ambient, meeting: MeetingController(), ghost: nil, gate: gate, keys: keys, folder: folder)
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
}
