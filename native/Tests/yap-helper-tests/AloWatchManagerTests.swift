import CryptoKit
import XCTest
#if canImport(YapWatch)
@testable import YapCore
@testable import YapWatch
#else
@testable import yap_helper
#endif

/// The manager against a whole watch: PebbleOS with its protocol and its flash, and the alo service on top. The watch
/// here is written from the firmware's sources, and nothing of it is used by the app.
@MainActor
final class AloWatchManagerTests: XCTestCase {
    private var watch: FakeWatch!
    private var folder: URL!
    private var secrets: YapperMemorySecrets!
    /// The lock as it is saved, for any thread.
    private final class SavedLock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isOn: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private let saved = SavedLock()
    private var isLocked: Bool {
        get { saved.isOn }
        set { saved.isOn = newValue }
    }
    private var isGhost = false, isGhostOn = false
    private var state: AloPhoneState = [.ambient]
    private var contexts: [AloContext] = [], marks: [AloWatchEvent] = [], strikes: [(Date, Date)] = []
    private var takesMarks = true, lockCalls = 0, links: [Bool] = [], pauses: [AloPauseRequest] = [], keyChanges = 0
    private var downloads: [String] = []
    private var files: [String: Data] = [:]
    private let maker = Curve25519.Signing.PrivateKey()
    private var needsEars = false, takesJots = true, sounds: [AloAudioEvent] = []
    private var staysAwake = true, tune: (inout AloWatchManager.Timing) -> Void = { _ in }
    /// How far the clock of the manager is ahead.
    private final class Ahead: @unchecked Sendable { var seconds: TimeInterval = 0 }
    private let ahead = Ahead()

    override func setUp() async throws {
        watch = FakeWatch()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("alo-\(UUID().uuidString)")
        secrets = YapperMemorySecrets()
        (isLocked, isGhost, isGhostOn, state) = (false, false, false, [.ambient])
        release(.getafixDVT2)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func release(_ board: AloWatchBoard, file: Data? = nil) {
        let file = file ?? PebbleFiles.firmware(board), name = "normal_\(board.hardware)_v4.48.0-alo-os-0.2.0-dirty.pbz"
        let sums = Data("\(PebbleFiles.sha256(file).map { String(format: "%02x", $0) }.joined())  \(name)\n".utf8)
        files = [name: file, "SHA256SUMS": sums, "SHA256SUMS.sig": try! maker.signature(for: sums)]
    }

    private func manager(_ role: AloWatchManager.Role = .phone, policy: AloInstallPolicy = .standard) -> AloWatchManager {
        var timing = AloWatchManager.Timing()
        (timing.listen, timing.subscribe, timing.guestWait, timing.retry, timing.strength, timing.restart) = (0.05, 1, 0.1, 0.05, 0.05, 3)
        (timing.packets.acknowledge, timing.packets.reset) = (0.2, 0.2)
        tune(&timing)
        var host = AloWatchHost()
        host.staysAwake = { [unowned self] in self.staysAwake }
        host.isLocked = { [unowned self] in self.isLocked }
        host.isGhost = { [unowned self] in self.isGhost || self.isGhostOn }
        host.isGhostOn = { [unowned self] in self.isGhostOn }
        host.state = { [unowned self] in self.state }
        host.lock = { [unowned self] in (self.isLocked, self.lockCalls) = (true, self.lockCalls + 1) }
        host.setGhost = { [unowned self] in self.isGhostOn = $0 }
        host.mark = { [unowned self] in
            guard self.takesMarks else { return false }
            self.marks.append($0)
            return true
        }
        host.strike = { [unowned self] in
            self.strikes.append(($0, $1))
            return true
        }
        host.pause = { [unowned self] in self.pauses.append($0) }
        host.context = { [unowned self] in self.contexts += $1 }
        host.linked = { [unowned self] in self.links.append($0) }
        host.needsEars = { [unowned self] in self.needsEars }
        host.takesJots = { [unowned self] in self.takesJots }
        host.audio = { [unowned self] in self.sounds.append($0) }
        host.keyChanged = { [unowned self] in self.keyChanges += 1 }
        let feed = AloReleaseFeed(isLocked: { [saved] in saved.isOn }, key: AloReleaseKey(maker.publicKey)) { [weak self] url, limit in
            try await MainActor.run { [weak self] in
                guard let self else { throw AloReleaseFeed.Failure.offline }
                self.downloads.append(url.lastPathComponent)
                XCTAssertEqual(url.scheme, "https")
                guard let file = self.files[url.lastPathComponent] else { throw AloReleaseFeed.Failure.nothingThere }
                XCTAssertLessThanOrEqual(file.count, limit)
                return file
            }
        }
        return AloWatchManager(radio: watch, role: role, keys: AloWatchKeyStore(secrets: secrets), feed: feed, folder: folder, policy: policy, host: host, timing: timing,
            now: { [ahead] in Date().addingTimeInterval(ahead.seconds) })
    }

    private func until(_ what: String, _ seconds: Double = 5, line: UInt = #line, _ isSo: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !isSo(), Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isSo(), what, line: line)
    }

    /// Another watch, and a device that knows of none.
    private func startOver() {
        (watch, secrets) = (FakeWatch(), YapperMemorySecrets())
        try? FileManager.default.removeItem(at: folder)
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(60)) }

    /// A watch that is paired with this user already.
    private func paired(_ role: AloWatchManager.Role = .phone, newest: UInt8 = 2) async throws -> AloWatchManager {
        let key = try XCTUnwrap(AloWatchKey(Data(0...31)))
        try AloWatchKeyStore(secrets: secrets).keep(AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)))
        watch.alo = FakeAlo(key: key)
        watch.alo?.newest = newest
        watch.version = AloOSVersion(0, newest, 0)
        watch.hasOwner = true
        watch.isOurs = role == .phone
        let manager = manager(role)
        manager.start()
        await until("a session") { manager.link == .connected }
        return manager
    }

    // MARK: - From the box to the wrist

    func testAWatchAsItComesGetsAloOSAndIsPairedInOneGo() async throws {
        let manager = manager()
        manager.start()
        XCTAssertFalse(watch.isOn, "nobody is asked for Bluetooth before there is a reason")
        XCTAssertEqual(manager.link, .none)
        manager.beginPairing()
        await until("seen") { manager.pairing == .looking([AloWatchSighting(id: self.watch.id, name: "Pebble 1A2B", isLinked: false)]) }
        manager.pair(with: AloWatchSighting(id: watch.id, name: "Pebble 1A2B", isLinked: false))
        await until("there, without alo os") { manager.link == .noAloOS && manager.pairing == nil }
        XCTAssertNil(manager.version)

        manager.installOS()
        await until("a code", 10) { if case .code = manager.pairing { return true } else { return false } }
        let bundle = try AloFirmwareBundle(XCTUnwrap(files.values.first { $0.count > 1_000 }), sha256: XCTUnwrap(sum), for: .getafixDVT2)
        XCTAssertEqual(watch.flash[1], bundle.images[1]?.firmware, "the half it did not run from, byte for byte")
        XCTAssertEqual(watch.flash[3], bundle.images[1]?.resources)
        XCTAssertEqual(watch.installed, 2)
        XCTAssertEqual(downloads.filter { $0.hasSuffix(".pbz") }.count, 1)
        XCTAssertEqual(manager.update, .done(AloOSVersion(0, 2, 0)))
        XCTAssertEqual(manager.board, .getafixDVT2)
        XCTAssertEqual(manager.pairing, .code(watch.code), "the same six digits on both")
        XCTAssertNil(try AloWatchKeyStore(secrets: secrets).record(), "no key before the wearer has said yes")

        watch.tap()
        await until("a session") { manager.link == .connected }
        XCTAssertNil(manager.pairing)
        XCTAssertEqual(watch.alo?.version, 2)
        XCTAssertEqual(manager.battery, 80)
        XCTAssertEqual(keyChanges, 1)
        XCTAssertNotNil(try AloWatchKeyStore(secrets: secrets).record()?.key)
        XCTAssertNotNil(watch.time, "and it knows what time it is")
        // The key is in the Keychain, and in no file.
        let key = try XCTUnwrap(watch.alo?.key?.data)
        for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)) {
            guard let data = try? Data(contentsOf: file) else { continue }
            XCTAssertNil(data.range(of: key))
            XCTAssertNil(data.range(of: Data(key.base64EncodedString().utf8)))
        }
    }

    private var sum: Data? {
        AloRelease(sums: String(decoding: files["SHA256SUMS"] ?? Data(), as: UTF8.self), board: .getafixDVT2)?.sha256
    }

    func testTheWearerSaysNo() async throws {
        let manager = manager()
        watch.alo = FakeAlo(key: nil)
        manager.beginPairing()
        await until("seen") { if case .looking(let all) = manager.pairing { return !all.isEmpty } else { return false } }
        manager.pair(with: AloWatchSighting(id: watch.id, name: "", isLinked: true))
        await until("a code") { if case .code = manager.pairing { return true } else { return false } }
        watch.decline()
        await until("told") { manager.pairing == .failed(.declined) }
        XCTAssertNil(try AloWatchKeyStore(secrets: secrets).record())
        XCTAssertEqual(manager.link, .connecting)
    }

    // MARK: - What is never written

    func testNothingIsWrittenToAWatchThatIsNotCertainlyTheRightOne() async throws {
        for (platform, recovery, flags, expected) in [
            (UInt8(17), UInt8(17), UInt8(0x0C), AloInstallFailure.unknownWatch), (0xF2, 0xF2, 0x0C, .unknownWatch),
            (22, 22, 0x0C, .notYet(.obelixPVT2)), (21, 20, 0x0C, .unknownWatch), (21, 21, 0x05, .inRecovery), (21, 21, 0, .oneSlot),
        ] {
            watch = FakeWatch()
            (watch.platform, watch.recovery, watch.flags) = (platform, recovery, flags)
            try? FileManager.default.removeItem(at: folder)
            let manager = manager()
            manager.beginPairing()
            manager.pair(with: AloWatchSighting(id: watch.id, name: "", isLinked: true))
            await until("there") { manager.link == .noAloOS }
            manager.installOS()
            await until("refused") { !manager.update.isRunning }
            XCTAssertEqual(manager.update, .failed(.install(expected)), "\(platform)")
            XCTAssertEqual(watch.putCommands, 0, "\(platform)")
            XCTAssertFalse(watch.isUpdating)
        }
        XCTAssertFalse(downloads.contains { $0.hasSuffix(".pbz") }, "nor is anything fetched for it")
    }

    func testAFileForAnotherBoardGoesNowhere() async throws {
        // The release has the wrong file under the right name.
        let wrong = PebbleFiles.firmware(.getafixDVT)
        release(.getafixDVT2, file: wrong)
        let manager = manager()
        manager.beginPairing()
        manager.pair(with: AloWatchSighting(id: watch.id, name: "", isLinked: true))
        await until("there") { manager.link == .noAloOS }
        manager.installOS()
        await until("refused") { !manager.update.isRunning }
        XCTAssertEqual(manager.update, .failed(.download(.wrongFile)))
        XCTAssertEqual(watch.putCommands, 0)
    }

    func testAnUpToDateWatchIsLeftAlone() async throws {
        let manager = try await paired()
        manager.installOS()
        await until("looked") { manager.update == .upToDate(AloOSVersion(0, 2, 0)) }
        XCTAssertEqual(downloads, ["SHA256SUMS", "SHA256SUMS.sig"])
        XCTAssertFalse(watch.wasProtocolOpened)
    }

    /// Whoever can put files where the releases are still has not made one.
    func testAReleaseThatIsNotSignedIsNeitherFetchedNorInstalled() async throws {
        let good = files
        for change in ["no signature", "somebody else's", "of another list"] {
            startOver()
            (files, downloads) = (good, [])
            switch change {
            case "no signature": files["SHA256SUMS.sig"] = nil
            case "somebody else's": files["SHA256SUMS.sig"] = try Curve25519.Signing.PrivateKey().signature(for: XCTUnwrap(files["SHA256SUMS"]))
            default: files["SHA256SUMS"]? += Data("\n".utf8)
            }
            let manager = try await paired(newest: 1)
            manager.installOS()
            await until("refused") { !manager.update.isRunning }
            XCTAssertEqual(manager.update, .failed(.download(.notSigned)), change)
            XCTAssertFalse(downloads.contains { $0.hasSuffix(".pbz") }, change)
            XCTAssertEqual(watch.putCommands, 0, change)
            XCTAssertFalse(watch.isUpdating, change)
        }
    }

    func testALowBatteryWaits() async throws {
        let manager = try await paired(newest: 1)
        watch.alo?.battery = 49
        watch.say { $0.status() }
        await until("told") { manager.battery == 49 }
        manager.installOS()
        await until("refused") { manager.update == .failed(.install(.lowBattery)) }
        XCTAssertEqual(watch.putCommands, 0)
    }

    // MARK: - Breaking off

    func testABrokenOffUpdateGoesOnFromWhereItWas() async throws {
        let manager = try await paired(newest: 1)
        watch.dropsLinkAfterPuts = 3
        manager.installOS()
        await until("done", 15) { manager.update == .done(AloOSVersion(0, 2, 0)) }
        XCTAssertEqual(downloads.filter { $0 == "SHA256SUMS" }.count, 1, "what was newer when it was read is what is installed")
        XCTAssertEqual(watch.flash[1], PebbleFiles.image(.getafixDVT2, slot: 1, tag: "v4.48.0-alo-os-0.2.0-dirty"))
        XCTAssertEqual(watch.flash[3], PebbleFiles.resources)
        XCTAssertEqual(watch.resumedAt.first, 0)
        XCTAssertGreaterThan(watch.resumedAt.dropFirst().first ?? 0, 0, "the second time it did not begin at the beginning")
        XCTAssertEqual(downloads.filter { $0.hasSuffix(".pbz") }.count, 1)
        await until("and it is connected again") { manager.link == .connected }
        XCTAssertEqual(watch.alo?.version, 2)
    }

    func testPacketsThatAreLostAreSentAgain() async throws {
        let manager = try await paired(newest: 1)
        watch.losesEvery = 7
        manager.installOS()
        await until("done", 30) { manager.update == .done(AloOSVersion(0, 2, 0)) }
        XCTAssertEqual(watch.flash[1], PebbleFiles.image(.getafixDVT2, slot: 1, tag: "v4.48.0-alo-os-0.2.0-dirty"))
    }

    func testStoppingAnUpdateTellsTheWatch() async throws {
        let manager = try await paired(newest: 1)
        watch.answersPutsAfter = 0.05
        manager.installOS()
        await until("under way") { if case .sending(_, let part) = manager.update { return part > 0 } else { return false } }
        manager.cancelUpdate()
        await until("stopped") { manager.update == .idle }
        await until("the watch is back at its watchface") { !self.watch.isUpdating && self.watch.wasAborted }
        XCTAssertEqual(watch.installed, 0)
    }

    func testPrivacyLockStopsAnUpdate() async throws {
        let manager = try await paired(newest: 1)
        watch.answersPutsAfter = 0.05
        manager.installOS()
        await until("under way") { if case .sending(_, let part) = manager.update { return part > 0 } else { return false } }
        isLocked = true
        manager.refreshLock()
        await until("stopped") { !manager.update.isRunning }
        XCTAssertEqual(watch.installed, 0)
        XCTAssertNil(manager.board, "and the screen says nothing about the watch")
        XCTAssertNil(manager.battery)
        let puts = watch.putCommands
        manager.installOS()
        manager.beginPairing()
        manager.add(app: Data())
        await settle()
        XCTAssertEqual(watch.putCommands, puts)
        XCTAssertNil(manager.pairing)
    }

    func testAnotherAppsConversationIsNotCutOff() async throws {
        let manager = try await paired(newest: 1)
        watch.hasPebbleApp = true
        manager.installOS()
        await until("noticed") { manager.update == .failed(.install(.crowded)) }
        XCTAssertFalse(watch.wasProtocolOpened, "not a single packet was sent")
    }

    // MARK: - Watchfaces

    func testAWatchfaceIsPutOnServedAgainAndTakenOff() async throws {
        let manager = try await paired()
        let id = UUID(), file = PebbleFiles.app(id, folders: [("gabbro/", 0x78)])
        manager.add(app: file)
        await until("there") { manager.apps.map(\.id) == [id] && manager.appWork == nil }
        XCTAssertEqual(watch.apps[id]?.count, 126)
        XCTAssertEqual(watch.objects[5], PebbleFiles.program(id, folder: "gabbro/", sdk: 0x78))
        XCTAssertEqual(watch.objects[4], PebbleFiles.resources)
        XCTAssertEqual(manager.apps.first?.name, "Sumi")
        manager.remove(app: id)
        await until("gone") { manager.apps.isEmpty && manager.appWork == nil }
        XCTAssertNil(watch.apps[id])
        manager.add(app: PebbleFiles.app(UUID(), folders: [("emery/", 0x78)]))
        await until("not for this watch") { manager.appWork == .failed(.notForThisWatch) }
    }

    func testAWatchThatThisAppPairedCanAskForItsFilesAtAnyTime() async throws {
        let manager = manager()
        watch.alo = FakeAlo(key: nil)
        manager.beginPairing()
        manager.pair(with: AloWatchSighting(id: watch.id, name: "", isLinked: false))
        await until("a code") { if case .code = manager.pairing { return true } else { return false } }
        watch.tap()
        await until("a session") { manager.link == .connected }
        await until("which stays open, as nobody else has it") { self.watch.isProtocolOpen }
        let id = UUID()
        manager.add(app: PebbleFiles.app(id, folders: [("gabbro/", 0x78)]))
        await until("there") { manager.apps.count == 1 && manager.appWork == nil }
        watch.objects = [:]
        watch.open(app: id)
        await until("sent once more") { self.watch.objects[4] != nil }
        // Closed under the lock, and there again after it: nobody else sets this watch's clock.
        isLocked = true
        manager.refreshLock()
        await until("closed under the lock") { !self.watch.isProtocolOpen }
        isLocked = false
        manager.refreshLock()
        await until("open again") { self.watch.isProtocolOpen }
        // And once somebody else turns up, it is left to them.
        watch.appears()
        await until("closed") { !self.watch.isProtocolOpen }
        watch.disconnectNow()
        await until("back") { manager.link == .connected }
        await settle()
        XCTAssertFalse(watch.isProtocolOpen)
    }

    // MARK: - Privacy Lock

    func testLockingEitherLocksBothAndOnlyTheUserOpensThem() async throws {
        let manager = try await paired()
        isLocked = true
        manager.refreshLock()
        await until("the watch too") { self.watch.alo?.isLocked == true }
        XCTAssertTrue(manager.isLocked)
        XCTAssertEqual(lockCalls, 0)
        isLocked = false
        manager.refreshLock()
        await until("opened by whoever opened Yap") { self.watch.alo?.isLocked == false }
        await settle()
        XCTAssertFalse(isLocked, "and it does not bounce")

        watch.lock()
        await until("the wearer locked it") { self.isLocked && manager.isLocked }
        XCTAssertEqual(lockCalls, 1)
    }

    func testAnUnlockNeverOpensALockThatCameAfterIt() async throws {
        let manager = try await paired()
        watch.lock()
        await until("locked") { manager.isLocked }
        watch.disconnectNow()
        // The user opens Yap while the watch is away, and the wearer locks it once more meanwhile.
        watch.isNear = false
        isLocked = false
        manager.refreshLock()
        watch.alo?.lockNumber += 1
        watch.isNear = true
        watch.comeBack()
        await until("locked again, here") { self.isLocked }
        XCTAssertEqual(watch.alo?.isLocked, true)
        XCTAssertEqual(watch.unlocks, 0)
    }

    func testAnUnlockWaitsForTheWatchToComeBack() async throws {
        let manager = try await paired()
        watch.lock()
        await until("locked") { manager.isLocked }
        watch.isNear = false
        watch.disconnectNow()
        isLocked = false
        manager.refreshLock()
        watch.isNear = true
        watch.comeBack()
        await until("opened") { self.watch.alo?.isLocked == false }
        XCTAssertFalse(isLocked)
    }

    func testALockThatCannotBeReadCounts() async throws {
        // `isLocked` of the host is true whenever the saved setting cannot be read: nothing is said, but the lock.
        let manager = try await paired()
        isLocked = true
        contexts = []
        watch.say { $0.seal(Data([0x33]) + FakeWatch.clock() + [1, 1, 3]) }
        await until("the watch is locked, by the first thing it said") { self.watch.alo?.isLocked == true }
        XCTAssertEqual(contexts, [])
        XCTAssertTrue(manager.isLocked)
        XCTAssertFalse(watch.commands.suffix(from: watch.commands.firstIndex(of: 0x23) ?? 0).contains { ![0x23, 0x20].contains($0) })
    }

    // MARK: - What is taken in

    func testContextIsTakenInOnlyWhileNothingSpeaksAgainstItAndNeverLater() async throws {
        let manager = try await paired()
        func walk() { watch.say { $0.seal(Data([0x33]) + FakeWatch.clock() + [1, 1, 3]) } }
        contexts = []
        walk()
        await until("taken in") { self.contexts == [.body(.walking)] }

        let shut: [(String, () -> Void, () -> Void)] = [
            ("Ambient is off", { self.state = [] }, { self.state = [.ambient] }),
            ("Ghost Mode here", { self.isGhostOn = true }, { self.isGhostOn = false }),
            ("somebody nearby is in Ghost Mode", { self.isGhost = true }, { self.isGhost = false }),
        ]
        for (name, close, open) in shut {
            contexts = []
            close()
            for _ in 0..<3 { walk() }
            await settle()
            XCTAssertEqual(contexts, [], name)
            open()
            manager.stateChanged()
            await settle()
            XCTAssertEqual(contexts, [], "\(name): nothing is filled in afterwards")
            walk()
            await until("\(name): and on it goes") { self.contexts == [.body(.walking)] }
        }

        contexts = []
        watch.say { $0.isGhost = true; return $0.seal(Data([0x25, 1, 0, 0, 0, 0])) }
        walk()
        await settle()
        XCTAssertEqual(contexts, [], "Ghost Mode on the watch")
        XCTAssertTrue(isGhostOn, "is Ghost Mode here too")
    }

    func testGhostModeOfSomebodyNearbyIsNotTold() async throws {
        let manager = try await paired()
        watch.commands = []
        isGhost = true
        manager.stateChanged()
        await settle()
        XCTAssertFalse(watch.commands.contains(0x25))
        isGhostOn = true
        manager.stateChanged()
        await until("one's own is") { self.watch.alo?.isGhost == true }
        isGhostOn = false
        manager.stateChanged()
        await until("and so is its end") { self.watch.alo?.isGhost == false }
    }

    func testAMarkIsAcknowledgedOnceItIsKept() async throws {
        let manager = try await paired()
        func mark(_ number: UInt32) { watch.say { $0.seal(Data([0x26]) + FakeAlo.event(number, source: 2, extra: 6)) } }
        mark(1)
        await until("kept") { self.marks.count == 1 && self.watch.acknowledged == [1] }
        mark(1)
        await until("again") { self.watch.acknowledged == [1, 1] }
        XCTAssertEqual(marks.count, 1, "but not twice")
        takesMarks = false
        mark(2)
        await settle()
        XCTAssertEqual(watch.acknowledged, [1, 1], "the watch keeps what could not be kept here")
        takesMarks = true
        isLocked = true
        mark(3)
        await settle()
        XCTAssertEqual(marks.count, 1)
        XCTAssertFalse(watch.acknowledged.contains(3))
        _ = manager
    }

    func testAMinuteIsForgottenAlsoUnderTheLock() async throws {
        let manager = try await paired()
        isLocked = true
        manager.refreshLock()
        let date = Date(timeIntervalSince1970: 1_798_300_000)
        watch.say { $0.seal(Data([0x27]) + FakeAlo.event(4, at: date, extra: 0) + [60, 0]) }
        await until("struck") { self.watch.acknowledged == [4] }
        XCTAssertEqual(strikes.first?.0, date.addingTimeInterval(-60))
        XCTAssertEqual(strikes.first?.1, date)
    }

    func testAPauseIsAskedForAndOnlyConfirmedByTheState() async throws {
        let manager = try await paired()
        watch.say { $0.seal(Data([0x30, 15, 0, 3, 0])) }
        await until("asked") { self.pauses.count == 1 }
        XCTAssertEqual(pauses.first?.minutes, 15)
        XCTAssertEqual(pauses.first?.isByWatch, false)
        await until("which changes nothing yet") { self.watch.state == 1 }
        state = [.ambient, .paused]
        manager.stateChanged()
        await until("told") { self.watch.state == 9 }
        watch.say { $0.seal(Data([0x30, 60, 0, 7, 0])) }
        await until("the watch itself") { self.pauses.last?.isByWatch == true }
    }

    // MARK: - Its microphone

    private var heard: Int { sounds.reduce(0) { if case .heard(_, let samples) = $1 { return $0 + samples.count } else { return $0 } } }
    private var ends: [Bool] { sounds.compactMap { if case .ended(_, let isKept) = $0 { return isKept } else { return nil } } }

    func testWhatTheWearerSaysIsHeardWithoutAmbient() async throws {
        state = []
        let manager = try await paired(), began = Date().addingTimeInterval(-1)
        XCTAssertTrue(watch.touched.contains(.audio))
        watch.record(at: began)
        watch.talk(0..<12)
        watch.stopRecording()
        await until("over") { self.ends == [true] }
        guard case .began(let recording)? = sounds.first else { return XCTFail("nothing began") }
        XCTAssertEqual(recording.kind, .jot)
        XCTAssertEqual(recording.startedAt.timeIntervalSince(began), 0, accuracy: 0.01)
        XCTAssertEqual(heard, 12 * 320)
        XCTAssertFalse(watch.commands.contains(0x2B), "nobody stopped it")
        // Once more, with an end that is lost and a clock that is years off.
        sounds = []
        watch.record(8, at: Date(timeIntervalSince1970: 1_000))
        watch.talk(0..<3, of: 8)
        watch.record(9)
        await until("the next") { self.ends == [true] }
        guard case .began(let next)? = sounds.first else { return XCTFail("nothing began") }
        XCTAssertEqual(next.startedAt.timeIntervalSinceNow, 0, accuracy: 5)
        watch.talk(0..<3, of: 8)
        await settle()
        XCTAssertEqual(heard, 3 * 320, "and what belongs to the one before is not heard")
        withExtendedLifetime(manager) {}
    }

    func testARecordingGoesWithPrivacyLockAndGhostMode() async throws {
        for change in ["lock", "ghost", "somebody nearby", "the watch's ghost", "struck", "locked there"] {
            startOver()
            (isLocked, isGhost, isGhostOn, sounds) = (false, false, false, [])
            let manager = try await paired()
            watch.record()
            watch.talk(0..<3)
            await until("heard") { self.heard == 960 }
            switch change {
            case "lock":
                isLocked = true
                manager.refreshLock()
            case "ghost":
                isGhostOn = true
                manager.stateChanged()
            // Nothing tells the manager: the next packet asks by itself.
            case "somebody nearby": isGhost = true
            case "the watch's ghost": watch.say { $0.seal(Data([0x25, 1, 0, 0, 0, 0])) }
            case "struck": watch.stopRecording(reason: 7)
            default: watch.stopRecording(reason: 3)
            }
            watch.talk(3..<9)
            await until(change) { self.ends == [false] }
            await settle()
            XCTAssertEqual(heard, 960, change)
            if ["ghost", "somebody nearby"].contains(change) { XCTAssertTrue(watch.commands.contains(0x2B), "the red bar goes: \(change)") }
            // Nor does another one begin.
            guard change != "struck", change != "locked there" else { continue }
            sounds = []
            watch.record(8)
            watch.talk(0..<3, of: 8)
            await settle()
            XCTAssertEqual(sounds, [], change)
        }
    }

    func testARecordingWithNoPlaceToGoIsStopped() async throws {
        takesJots = false
        let manager = try await paired()
        watch.record()
        await until("stopped") { self.watch.commands.contains(0x2B) }
        takesJots = true
        watch.record(8, codec: 2)
        await until("nor one that cannot be read") { self.watch.commands.filter { $0 == 0x2B }.count == 2 }
        XCTAssertEqual(sounds, [])
        withExtendedLifetime(manager) {}
    }

    func testALinkThatIsLostKeepsWhatWasSaid() async throws {
        let manager = try await paired()
        watch.record()
        watch.talk(0..<3)
        await until("heard") { self.heard == 960 }
        watch.disconnectNow()
        await until("kept") { self.ends == [true] }
        withExtendedLifetime(manager) {}
    }

    func testTheWatchMayListenOnlyWhileEverythingIsSo() async throws {
        let manager = try await paired()
        state = [.ambient, .paused]
        needsEars = true
        manager.stateChanged()
        await until("paused") { self.watch.state == 9 }
        XCTAssertFalse(manager.mayListen, "nobody said that it may")
        manager.setMayListen(true)
        await until("Ambient goes on, on the wrist") { self.watch.state == 17 }

        // This iPhone hears for itself again.
        (needsEars, state) = (false, [.ambient])
        manager.stateChanged()
        await until("not any more") { self.watch.state == 1 }
        needsEars = true
        manager.stateChanged()
        await until("once more") { self.watch.state == 17 }

        isGhost = true
        manager.stateChanged()
        await until("somebody nearby is in Ghost Mode") { self.watch.state == 1 }
        isGhost = false
        manager.stateChanged()
        await until("no longer") { self.watch.state == 17 }

        isGhostOn = true
        manager.stateChanged()
        await until("Ghost Mode here") { self.watch.state == 1 && self.watch.alo?.isGhost == true }
        isGhostOn = false
        manager.stateChanged()
        await until("and off") { self.watch.state == 17 }

        state = []
        manager.stateChanged()
        await until("Ambient is off") { self.watch.state == 0 }
        state = [.ambient]
        manager.stateChanged()
        await until("and on") { self.watch.state == 17 }

        isLocked = true
        manager.refreshLock()
        await until("locked") { self.watch.alo?.isLocked == true }
        XCTAssertEqual(watch.state, 0, "and it was told to stop before that")
        let last = try XCTUnwrap(watch.commands.lastIndex(of: 0x22)), lock = try XCTUnwrap(watch.commands.lastIndex(of: 0x23))
        XCTAssertLessThan(last, lock)
        XCTAssertFalse(manager.mayListen, "nor does the screen say so")
        isLocked = false
        manager.refreshLock()
        await until("opened by the user, it may again") { self.watch.state == 17 }
        XCTAssertTrue(manager.mayListen)

        manager.setMayListen(false)
        await until("the user says no") { self.watch.state == 1 }
    }

    /// Nothing tells a Mac's watch of the Mac's lock but this.
    func testAMacThatLocksTakesTheMicrophoneBack() async throws {
        needsEars = true
        let manager = try await paired(.guest)
        manager.setMayListen(true)
        await until("it may") { self.watch.state == 17 }
        watch.record(kind: 1)
        watch.talk(0..<3)
        await until("heard") { self.heard == 960 }
        isLocked = true
        manager.refreshLock()
        XCTAssertEqual(ends, [false])
        await until("not any more") { self.watch.state == 0 }
        XCTAssertFalse(watch.commands.contains(0x23))
        XCTAssertFalse(manager.isListening)
    }

    func testAnOldWatchIsNeverAskedToListen() async throws {
        needsEars = true
        let manager = try await paired(newest: 1)
        manager.setMayListen(true)
        await settle()
        XCTAssertEqual(watch.state, 1)
    }

    func testWhatTheWatchHearsByItselfNeedsAllOfIt() async throws {
        let manager = try await paired()
        // It was never allowed.
        watch.record(kind: 1)
        watch.talk(0..<3)
        await settle()
        XCTAssertEqual(sounds, [])
        XCTAssertFalse(watch.commands.contains(0x2B), "which would stop only what the wearer began")
        needsEars = true
        manager.setMayListen(true)
        await until("it may") { self.watch.state == 17 }
        watch.alo?.listening = 1
        watch.say { $0.status() }
        await until("it does") { manager.isListening }
        watch.record(8, kind: 1)
        watch.talk(0..<3, of: 8)
        // A gap, as after a burst that found no room.
        watch.talk(6..<9, of: 8)
        await until("heard") { self.heard == 9 * 320 }
        watch.stopRecording(8, reason: 8)
        await until("and kept") { self.ends == [true] }
        // The wearer comes back in the middle of a sentence.
        sounds = []
        watch.record(9, kind: 1)
        watch.talk(0..<3, of: 9)
        await until("heard again") { self.heard == 960 }
        needsEars = false
        watch.talk(3..<6, of: 9)
        await until("the packet after it is not") { self.ends == [true] }
        XCTAssertEqual(heard, 960)
        watch.disconnectNow()
        await until("gone") { !manager.isListening }
    }

    func testThatItMayListenIsForOneWatchAndIsForgottenWithIt() async throws {
        needsEars = true
        let first = try await paired()
        first.setMayListen(true)
        await until("it may") { self.watch.state == 17 }
        // Another launch.
        let second = manager()
        second.start()
        XCTAssertTrue(second.mayListen)
        second.forget()
        XCTAssertFalse(second.mayListen)
        second.setMayListen(true)
        XCTAssertFalse(second.mayListen, "there is no watch")
        withExtendedLifetime(first) {}
    }

    // MARK: - The session

    func testSomebodyInBetweenCannotTalkASessionDown() async throws {
        let key = try XCTUnwrap(AloWatchKey(Data(0...31)))
        try AloWatchKeyStore(secrets: secrets).keep(AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)))
        watch.alo = FakeAlo(key: key)
        (watch.version, watch.hasOwner, watch.claimsNewest) = (AloOSVersion(0, 2, 0), true, 0)
        let manager = manager(.guest)
        manager.start()
        await until("a session") { manager.link == .connected }
        await until("of the version the watch really speaks") { self.watch.alo?.version == 2 }
        XCTAssertEqual(watch.helloVersions, [1, 2])
        XCTAssertEqual(watch.commands.first { ![0x20, 0x22].contains($0) }, nil)
        // And it is remembered: the next time nobody is believed.
        watch.disconnectNow()
        await until("a session once more") { manager.link == .connected && self.watch.alo?.isOpen == true }
        XCTAssertEqual(watch.helloVersions, [1, 2, 2])
    }

    func testNothingIsSaidInASessionThatWasTalkedDown() async throws {
        let key = try XCTUnwrap(AloWatchKey(Data(0...31)))
        var session = AloSession(key: key, version: 1), watch = FakeAlo(key: key)
        guard case .write(let hello) = session.start()[0], case .write(let proof)? = session.receive(try XCTUnwrap(watch.hear(hello))).first,
              case .opened(let status)? = session.receive(try XCTUnwrap(watch.hear(proof))).first else { return XCTFail("not open") }
        XCTAssertTrue(status.speaksNewer)
        XCTAssertNil(status.body)
    }

    func testAnOldWatchIsSpokenToInItsOwnVersion() async throws {
        _ = try await paired(newest: 1)
        XCTAssertEqual(watch.alo?.version, 1)
        XCTAssertEqual(watch.helloVersions, [1])
    }

    func testRenamingPersistsHidesWhenLockedAndClearsWhenForgotten() async throws {
        let first = try await paired()
        first.setName("  Wrist Buddy  ")
        XCTAssertEqual(first.name, "Wrist Buddy")
        XCTAssertEqual(first.displayName, "Wrist Buddy")

        // Persists across launches.
        let reloaded = manager()
        reloaded.start()
        XCTAssertEqual(reloaded.name, "Wrist Buddy")

        // Privacy Lock fails closed: hides the custom name and refuses changes.
        isLocked = true
        reloaded.refreshLock()
        XCTAssertNil(reloaded.name)
        reloaded.setName("Ignored While Locked")
        isLocked = false
        reloaded.refreshLock()
        XCTAssertEqual(reloaded.name, "Wrist Buddy")

        // Blank reverts to model default; forget clears it too.
        reloaded.setName("   ")
        XCTAssertNil(reloaded.name)
        reloaded.setName("My Pebble")
        XCTAssertEqual(reloaded.name, "My Pebble")
        reloaded.forget()
        XCTAssertNil(reloaded.name)
    }

    func testAWatchThatStartedAgainGetsANewSession() async throws {
        let manager = try await paired()
        watch.alo?.close()
        state = [.ambient, .meeting]
        manager.stateChanged()
        await until("opened again") { self.watch.alo?.isOpen == true }
        await until("and told what it missed") { self.watch.state == 3 }
    }

    func testAKeyTheWatchDoesNotKnowIsKept() async throws {
        let key = try XCTUnwrap(AloWatchKey(Data(0...31)))
        try AloWatchKeyStore(secrets: secrets).keep(AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)))
        watch.alo = FakeAlo(key: nil)
        watch.isLinkedHere = true
        let manager = manager()
        manager.start()
        await until("told") { manager.link == .notRecognized }
        // That was said in the clear, by a watch or by anybody.
        XCTAssertEqual(try AloWatchKeyStore(secrets: secrets).record()?.key, key)
        manager.beginPairing()
        await until("a code") { if case .code = manager.pairing { return true } else { return false } }
        watch.tap()
        await until("a session") { manager.link == .connected }
        XCTAssertNotEqual(try AloWatchKeyStore(secrets: secrets).record()?.key, key)
    }

    // MARK: - A Mac or an iPad

    func testAGuestTouchesNothingOfThePebbleAppsAndGivesThePhoneItsTurn() async throws {
        let manager = try await paired(.guest)
        XCTAssertEqual(watch.touched, [.info, .control, .audio], "anything else would have macOS ask to pair")
        XCTAssertFalse(manager.canInstall)
        manager.installOS()
        await until("not from here") { !manager.update.isRunning }
        XCTAssertFalse(watch.touched.contains(.protocolFromWatch))
        XCTAssertFalse(watch.touched.contains(.protocolToWatch))
        XCTAssertEqual(watch.putCommands, 0)
    }

    func testAGuestThatIsToldToWaitLetsGoAndComesBack() async throws {
        let key = try XCTUnwrap(AloWatchKey(Data(0...31)))
        try AloWatchKeyStore(secrets: secrets).keep(AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)))
        watch.alo = FakeAlo(key: key)
        (watch.version, watch.hasOwner, watch.refusesGuests) = (AloOSVersion(0, 2, 0), true, 2)
        let manager = manager(.guest)
        manager.start()
        await until("in the end") { manager.link == .connected }
        XCTAssertEqual(watch.disconnects, 2)
        XCTAssertFalse(links.contains(false), "and it was never said to be there before it was")
    }

    func testAGuestNeverTakesAWatchFromItsPhone() async throws {
        watch.hasOwner = true
        watch.alo = FakeAlo(key: nil)
        let manager = manager(.guest)
        manager.beginPairing()
        manager.pair(with: AloWatchSighting(id: watch.id, name: "", isLinked: false))
        await until("refused") { manager.pairing == .failed(.ownedElsewhere) }
        XCTAssertFalse(watch.touched.contains(.protocolFromWatch))
        XCTAssertFalse(watch.frames.contains { $0.count > 2 && $0[2] == 1 }, "it was not even asked")
    }

    /// They all look the same from afar. A colleague's has one connection, and it is not this Mac's.
    func testSomebodyElsesWatchIsLetGoOfAtOnceAndLeftAlone() async throws {
        for role in [AloWatchManager.Role.guest, .phone] {
            startOver()
            try AloWatchKeyStore(secrets: secrets).keep(
                AloWatchRecord(key: XCTUnwrap(AloWatchKey(Data(0...31))), changedAt: Date(timeIntervalSince1970: 1_000)))
            watch.alo = FakeAlo(key: AloWatchKey(Data(repeating: 9, count: 32)))
            (watch.version, watch.hasOwner) = (AloOSVersion(0, 2, 0), true)
            links = []
            let manager = manager(role)
            manager.start()
            await until("let go") { self.watch.disconnects == 1 }
            XCTAssertFalse(watch.isLinked)
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertEqual(watch.helloVersions.count, 1, "and not asked again")
            XCTAssertEqual(manager.link, .away)
            XCTAssertNil(manager.board, "what it is is nobody's business here")
            XCTAssertNil(manager.version)
            XCTAssertEqual(links, [])
            // The key that belongs to it comes from the iPhone.
            try AloWatchKeyStore(secrets: secrets).keep(
                AloWatchRecord(key: XCTUnwrap(AloWatchKey(Data(repeating: 9, count: 32))), changedAt: Date(timeIntervalSince1970: 2_000)))
            manager.keyArrived()
            await until("this user's after all") { manager.link == .connected }
            XCTAssertEqual(manager.version, AloOSVersion(0, 2, 0))
            withExtendedLifetime(manager) {}
        }
    }

    /// Without a bond of its own, the Mac cannot count on the watch having the same name tomorrow.
    func testAGuestLooksForTheServiceAndNotForAName() async throws {
        let guest = try await paired(.guest)
        await until("connected") { guest.link == .connected }
        watch.disconnectNow()
        await until("found again") { guest.link == .connected && self.watch.helloVersions.count == 2 }
        XCTAssertEqual(watch.lookedFor, [nil, nil])
        startOver()
        let phone = try await paired()
        watch.disconnectNow()
        await until("and again") { phone.link == .connected && self.watch.helloVersions.count == 2 }
        XCTAssertEqual(watch.lookedFor.last, watch.id, "the iPhone waits for its own")
    }

    func testWithoutAKeyAGuestDoesNotEvenLook() async throws {
        let manager = manager(.guest)
        manager.start()
        await settle()
        XCTAssertFalse(watch.isOn)
        // The iPhone's key arrives.
        let key = try XCTUnwrap(AloWatchKey(Data(0...31)))
        watch.alo = FakeAlo(key: key)
        watch.hasOwner = true
        let store = AloWatchKeyStore(secrets: secrets)
        XCTAssertTrue(try store.take(parcel: AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)).data))
        manager.keyArrived()
        await until("a session") { manager.link == .connected }
        XCTAssertTrue(try store.take(parcel: AloWatchRecord(key: nil, changedAt: Date(timeIntervalSince1970: 2_000)).data))
        manager.keyArrived()
        await until("forgotten") { manager.link == .none }
    }

    func testForgettingIsToldToTheWatchAndTheOtherDevices() async throws {
        let manager = try await paired()
        manager.forget()
        await until("told") { self.watch.commands.contains(0x2C) }
        XCTAssertEqual(manager.link, .none)
        XCTAssertFalse(manager.hasWatch)
        XCTAssertEqual(keyChanges, 1)
        let record = try XCTUnwrap(try AloWatchKeyStore(secrets: secrets).record())
        XCTAssertNil(record.key, "but that it was forgotten stays, for a Mac that was away")
    }

    func testFeatureTogglesAndBuzzRespectPrivacyLock() async throws {
        let manager = try await paired()
        XCTAssertTrue(manager.allowVoiceNotes)
        XCTAssertTrue(manager.allowMarks)
        XCTAssertTrue(manager.allowStrikes)
        XCTAssertTrue(manager.showDayRing)

        manager.setAllowVoiceNotes(false)
        manager.setAllowMarks(false)
        manager.setAllowStrikes(false)
        manager.setShowDayRing(false)
        XCTAssertFalse(manager.allowVoiceNotes)
        XCTAssertFalse(manager.allowMarks)
        XCTAssertFalse(manager.allowStrikes)
        XCTAssertFalse(manager.showDayRing)

        // Buzz sends a haptic packet when connected & unlocked.
        let beforeBuzz = watch.commands.count
        manager.buzzWatch()
        await until("haptic sent") { self.watch.commands.count > beforeBuzz && self.watch.commands.contains(0x29) }
        XCTAssertEqual(manager.lastActivity?.label, "Watch buzzed")

        // Under Privacy Lock, buzz and setters are ignored and live state hides.
        isLocked = true
        manager.refreshLock()
        XCTAssertNil(manager.lastActivity)
        let hapticsBeforeLock = watch.commands.filter { $0 == 0x29 }.count
        manager.buzzWatch()
        manager.setAllowVoiceNotes(true)
        await settle()
        XCTAssertEqual(watch.commands.filter { $0 == 0x29 }.count, hapticsBeforeLock)
        XCTAssertFalse(manager.allowVoiceNotes)
    }

    // MARK: - The key on several devices

    func testOfTwoKeysTheLaterOneCountsOnBothSides() throws {
        let one = try XCTUnwrap(AloWatchKey(Data(repeating: 1, count: 32))), two = try XCTUnwrap(AloWatchKey(Data(repeating: 2, count: 32)))
        func at(_ key: AloWatchKey?, _ time: Double) -> AloWatchRecord { AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: time)) }
        for (a, b, latest) in [(at(one, 1), at(two, 2), at(two, 2)), (at(one, 1), at(nil, 2), at(nil, 2)), (at(one, 5), at(nil, 5), at(nil, 5))] {
            XCTAssertEqual(AloWatchRecord.latest(a, b), latest)
            XCTAssertEqual(AloWatchRecord.latest(b, a), latest)
        }
        XCTAssertEqual(AloWatchRecord.latest(at(one, 5), at(two, 5)), AloWatchRecord.latest(at(two, 5), at(one, 5)))
        XCTAssertEqual(AloWatchRecord.latest(nil, at(one, 1)), at(one, 1))
        // By a clock that is years ahead nothing could be changed any more.
        let store = AloWatchKeyStore(secrets: YapperMemorySecrets()), now = Date(timeIntervalSince1970: 100)
        _ = try store.merge(at(one, 9_999_999_999), now: now)
        XCTAssertEqual(try store.record()?.changedAt, now)
        XCTAssertTrue(try store.merge(at(two, 101), now: Date(timeIntervalSince1970: 200)).isNews)
        XCTAssertThrowsError(try store.take(parcel: Data("{}".utf8)))
        XCTAssertEqual(try store.record()?.key, two, "and nonsense changes nothing")
    }

    func testTelemetryCapturesLiveResourceMetricsAndOptimizationLogs() async throws {
        var loggedEvents: [String] = []
        let key = try XCTUnwrap(AloWatchKey(Data(0...31)))
        try AloWatchKeyStore(secrets: secrets).keep(AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)))
        watch.alo = FakeAlo(key: key)
        watch.alo?.newest = 2
        watch.version = AloOSVersion(0, 2, 0)
        watch.hasOwner = true
        watch.isOurs = true

        var timing = AloWatchManager.Timing()
        (timing.listen, timing.subscribe, timing.guestWait, timing.retry, timing.strength, timing.restart) = (0.05, 1, 0.1, 0.05, 0.05, 3)
        (timing.packets.acknowledge, timing.packets.reset) = (0.2, 0.2)
        var host = AloWatchHost()
        host.isLocked = { [unowned self] in self.isLocked }
        host.isGhost = { [unowned self] in self.isGhost || self.isGhostOn }
        host.isGhostOn = { [unowned self] in self.isGhostOn }
        host.state = { [unowned self] in self.state }
        host.takesJots = { true }
        host.audio = { [unowned self] in self.sounds.append($0) }
        host.onLog = { event, _ in loggedEvents.append(event) }

        let manager = AloWatchManager(
            radio: watch, role: .phone, keys: AloWatchKeyStore(secrets: secrets),
            feed: AloReleaseFeed(isLocked: { [saved] in saved.isOn }, key: AloReleaseKey(maker.publicKey)) { _, _ in throw AloReleaseFeed.Failure.offline },
            folder: folder, policy: .standard, host: host, timing: timing
        )
        manager.start()
        await until("connected") { manager.link == .connected }

        XCTAssertEqual(manager.telemetry.rssi, -60)
        XCTAssertGreaterThan(manager.telemetry.writeLimitBytes, 0)
        XCTAssertEqual(manager.telemetry.protocolVersion, 2)
        XCTAssertGreaterThan(manager.telemetry.packetsReceived, 0)
        XCTAssertTrue(loggedEvents.contains("session.opened"))
        XCTAssertFalse(manager.recentLogs.isEmpty)

        // Stream voice frames and verify audio resource counters + log capture
        watch.record(9, kind: 0)
        watch.talk(0..<3, of: 9)
        watch.stopRecording(9)
        await until("audio ended") { manager.telemetry.audioSessionsCompleted >= 1 }
        XCTAssertGreaterThanOrEqual(manager.telemetry.audioFramesReceived, 3)
        XCTAssertGreaterThan(manager.telemetry.audioBytesReceived, 0)
        XCTAssertTrue(loggedEvents.contains("audio.end"))

        let exported = manager.exportLogsText()
        XCTAssertTrue(exported.contains("session.opened"))
        XCTAssertTrue(exported.contains("audio.end"))
    }

    func testSyncedSnapshotPropagatesWatchDetailsAndTelemetryToMac() async throws {
        let key = try XCTUnwrap(AloWatchKey(Data(0...31)))
        let phoneKeys = AloWatchKeyStore(secrets: secrets)
        try phoneKeys.keep(AloWatchRecord(key: key, changedAt: Date(timeIntervalSince1970: 1_000)))
        watch.alo = FakeAlo(key: key)
        watch.alo?.newest = 2
        watch.version = AloOSVersion(0, 2, 0)
        watch.hasOwner = true
        watch.isOurs = true

        var snapshotCallbacks = 0
        var timing = AloWatchManager.Timing()
        (timing.listen, timing.subscribe, timing.guestWait, timing.retry, timing.strength, timing.restart) = (0.05, 1, 0.1, 0.05, 0.05, 3)
        (timing.packets.acknowledge, timing.packets.reset) = (0.2, 0.2)
        var phoneHost = AloWatchHost()
        phoneHost.isLocked = { false }
        phoneHost.snapshotChanged = { snapshotCallbacks += 1 }
        let phone = AloWatchManager(
            radio: watch, role: .phone, keys: phoneKeys,
            feed: AloReleaseFeed(isLocked: { false }, key: AloReleaseKey(maker.publicKey)) { _, _ in throw AloReleaseFeed.Failure.offline },
            folder: folder, policy: .standard, host: phoneHost, timing: timing
        )
        phone.start()
        await until("phone connected") { phone.link == .connected }
        phone.setName("Raj's pebble")
        await until("snapshot synced to key store") {
            (try? phoneKeys.record()?.snapshot?.name) == "Raj's pebble"
        }
        XCTAssertGreaterThan(snapshotCallbacks, 0)

        let parcel = try XCTUnwrap(try phoneKeys.parcel())

        // Mac (guest) receives the E2EE watch-key parcel while watch is away from Mac BLE
        let macFolder = FileManager.default.temporaryDirectory.appendingPathComponent("alo-mac-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: macFolder) }
        let macKeys = AloWatchKeyStore(secrets: YapperMemorySecrets())
        XCTAssertTrue(try macKeys.take(parcel: parcel))

        let macRadio = FakeWatch()
        var macHost = AloWatchHost()
        macHost.isLocked = { false }
        let mac = AloWatchManager(
            radio: macRadio, role: .guest, keys: macKeys,
            feed: AloReleaseFeed(isLocked: { false }, key: AloReleaseKey(maker.publicKey)) { _, _ in throw AloReleaseFeed.Failure.offline },
            folder: macFolder, policy: .standard, host: macHost, timing: timing
        )
        mac.start()
        mac.keyArrived()

        XCTAssertEqual(mac.name, "Raj's pebble")
        XCTAssertEqual(mac.board, .getafixDVT2)
        XCTAssertEqual(mac.version, AloOSVersion(0, 2, 0))
        XCTAssertNotNil(mac.battery)
        XCTAssertTrue(mac.telemetry.isFromPeerSnapshot)
        XCTAssertTrue(mac.telemetry.isConnectedOnPeer)
        XCTAssertEqual(mac.telemetry.rssi, -60)
    }

    func testPrivacyLockWipesTelemetryAndWatchLogsFailClosed() async throws {
        let manager = try await paired()
        await until("connected") { manager.link == .connected }
        XCTAssertNotNil(manager.telemetry.rssi)
        XCTAssertFalse(manager.recentLogs.isEmpty)

        isLocked = true
        manager.refreshLock()
        XCTAssertNil(manager.telemetry.rssi)
        XCTAssertEqual(manager.telemetry.packetsReceived, 0)
        XCTAssertEqual(manager.telemetry.audioFramesReceived, 0)
        XCTAssertTrue(manager.recentLogs.isEmpty)
        XCTAssertEqual(manager.exportLogsText(), "")
    }

    func testWatchPrefsPersistAndPushDeltaViaBlobDB() async throws {
        let manager = try await paired()
        await until("connected") { manager.link == .connected }

        manager.updateWatchPrefs {
            $0.backlightEnabled = false
            $0.quietTimeManual = true
            $0.imperialUnits = true
        }

        await until("prefs pushed over BlobDB") {
            self.watch.blobWatchPrefs[Data("lightEnabled\0".utf8)] == Data([0])
                && self.watch.blobWatchPrefs[Data("dndManuallyEnabled\0".utf8)] == Data([1])
                && self.watch.blobHealthParams[Data("unitsDistance".utf8)] == Data([1])
        }

        // Persists across relaunch.
        let reloaded = self.manager()
        reloaded.start()
        XCTAssertFalse(reloaded.watchPrefs.backlightEnabled)
        XCTAssertTrue(reloaded.watchPrefs.quietTimeManual)
        XCTAssertTrue(reloaded.watchPrefs.imperialUnits)

        // Privacy Lock hides prefs and refuses mutations.
        isLocked = true
        reloaded.refreshLock()
        reloaded.updateWatchPrefs { $0.backlightEnabled = true }
        isLocked = false
        reloaded.refreshLock()
        XCTAssertFalse(reloaded.watchPrefs.backlightEnabled)
        withExtendedLifetime(manager) {}
    }

    func testTimelineSyncPushesPinsRespectsGhostModeAndWipesOnPrivacyLock() async throws {
        let manager = try await paired()
        await until("connected") { manager.link == .connected }

        let now = Date()
        let phonePin = PebbleTimelinePin(
            sourceKey: "iphone:ambient:1", source: .iphoneAmbient, deviceLabel: "iPhone",
            timestamp: now.addingTimeInterval(-600), title: "Morning Walk", body: "Talked through launch ideas."
        )
        let macPin = PebbleTimelinePin(
            sourceKey: "mac:ambient:2", source: .macAmbient, deviceLabel: "Mac",
            timestamp: now.addingTimeInterval(-300), title: "Desk Standup", body: "Shipped Pebble Timeline sync."
        )

        manager.setTimelinePins([phonePin, macPin])
        manager.syncTimelineNow()

        await until("both pins synced to watch BlobDB") {
            self.watch.blobPins[phonePin.id] != nil && self.watch.blobPins[macPin.id] != nil
                && manager.timelineStatus.syncedCount == 2
        }

        // Removing one pin deletes it from the watch BlobDB on next sync.
        manager.setTimelinePins([macPin])
        manager.syncTimelineNow()
        await until("removed pin deleted") {
            self.watch.blobPins[phonePin.id] == nil && self.watch.blobPins[macPin.id] != nil
                && manager.timelineStatus.syncedCount == 1
        }

        // Ghost Mode refuses pushing new pins.
        let ghostPin = PebbleTimelinePin(
            sourceKey: "iphone:ambient:ghost", source: .iphoneAmbient, deviceLabel: "iPhone",
            timestamp: now, title: "Should Not Push"
        )
        isGhost = true
        manager.setTimelinePins([macPin, ghostPin])
        manager.syncTimelineNow()
        await settle()
        XCTAssertNil(watch.blobPins[ghostPin.id], "Ghost Mode must never push Timeline pins")
        isGhost = false

        // Privacy Lock fails closed: hides timeline pins and wipes alo pins on the watch.
        isLocked = true
        manager.refreshLock()
        XCTAssertTrue(manager.timelinePins.isEmpty)
        await until("lock wiped alo pin from watch") { self.watch.blobPins[macPin.id] == nil }
    }

    func testPingWatchMeasuresRoundTripAndClockSyncSendsTime() async throws {
        let manager = try await paired()
        await until("connected") { manager.link == .connected }

        manager.pingWatch()
        await until("pong received") { manager.lastPingLatencyMs != nil }

        watch.time = nil
        manager.syncClockNow()
        await until("clock synced") { self.watch.time != nil }
    }

    // MARK: - What the link costs

    private func waits(_ manager: AloWatchManager) -> [String] { manager.recentLogs.filter { $0.event == "ble.disconnected" }.compactMap { $0.fields["retrySec"] } }

    func testALinkThatBreaksAgainAndAgainIsTriedLessAndLess() async throws {
        XCTAssertEqual(AloWatchManager.Timing().backoff, [1, 3, 8, 15, 30])
        tune = { $0.backoff = [0.01, 0.02, 0.03, 0.04, 0.05] }
        let manager = try await paired()
        watch.breaks = 7
        watch.disconnectNow()
        await until("back in the end") { manager.link == .connected }
        XCTAssertEqual(waits(manager), ["0", "0.01", "0.02", "0.03", "0.04", "0.05", "0.05", "0.05"])

        // There was a session: the next time begins from the start, and a session that is lost is made again at once.
        watch.breaks = 1
        watch.disconnectNow()
        await until("back") { manager.link == .connected && self.waits(manager).count == 10 }
        XCTAssertEqual(waits(manager).suffix(2), ["0", "0.01"])
    }

    func testAnAppThatMayBePutToSleepAsksForTheWatchBeforeThat() async throws {
        XCTAssertLessThan(AloWatchManager.Timing().asleepBackoff, 10, "iOS gives about ten seconds")
        tune = { ($0.backoff, $0.asleepBackoff) = ([0.01, 0.03, 60], 0.02) }
        staysAwake = false
        let manager = try await paired()
        watch.breaks = 4
        watch.disconnectNow()
        await until("back") { manager.link == .connected }
        XCTAssertEqual(waits(manager), ["0", "0.01", "0.02", "0.02", "0.02"])
    }

    func testALongWaitDoesNotOutlastTheApp() async throws {
        tune = { $0.backoff = [60] }
        let manager = try await paired()
        watch.breaks = 1
        watch.disconnectNow()
        await until("it waits") { self.waits(manager) == ["0", "60"] }
        manager.sleepMayCome()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertNotEqual(manager.link, .connected, "it stays awake")
        staysAwake = false
        manager.sleepMayCome()
        await until("asked for before it sleeps") { manager.link == .connected }
    }

    func testWhoeverOpensThePageDoesNotWaitForTheNextTry() async throws {
        tune = { $0.backoff = [60] }
        let manager = try await paired()
        watch.breaks = 1
        watch.disconnectNow()
        await until("it waits") { self.waits(manager) == ["0", "60"] }
        manager.setInspectingTelemetry(true)
        await until("at once") { manager.link == .connected }
    }

    func testTheSignalIsReadOftenOnlyWhileSomethingHangsOnIt() async throws {
        XCTAssertGreaterThanOrEqual(AloWatchManager.Timing().idleStrength, 60)
        tune = { ($0.strength, $0.idleStrength, $0.status) = (0.01, 60, 60) }
        state = []
        let manager = try await paired()
        /// Whether it is read again and again.
        func isRead() async -> Bool {
            let before = watch.strengthReads
            try? await Task.sleep(for: .milliseconds(250))
            return watch.strengthReads > before + 1
        }
        var isBusy = await isRead()
        XCTAssertFalse(isBusy, "Ambient Listening is off, and nobody looks")
        XCTAssertEqual(watch.strengthReads, 1, "once, when it is there")

        state = [.ambient]
        manager.stateChanged()
        await until("near for a while") { self.watch.strengthReads >= AloWatchManager.steady }
        isBusy = await isRead()
        XCTAssertFalse(isBusy, "it is plainly here")

        watch.strength = -85
        manager.refreshWatchStatus()
        isBusy = await isRead()
        XCTAssertTrue(isBusy, "the wearer may be leaving, and Ambient Listening stops for that")
        watch.strength = -60
        let limit = Date().addingTimeInterval(5)
        repeat { isBusy = await isRead() } while isBusy && Date() < limit
        XCTAssertFalse(isBusy, "back")

        manager.setMayListen(true)
        isBusy = await isRead()
        XCTAssertTrue(isBusy, "the watch may be the one to listen")
        manager.setMayListen(false)
        isBusy = await isRead()
        XCTAssertFalse(isBusy)

        let asked = watch.commands.filter { $0 == 0x20 }.count
        manager.setInspectingTelemetry(true)
        isBusy = await isRead()
        XCTAssertTrue(isBusy, "somebody looks")
        XCTAssertEqual(watch.commands.filter { $0 == 0x20 }.count, asked + 1, "the status is not asked for with each reading")

        isLocked = true
        manager.refreshLock()
        isBusy = await isRead()
        XCTAssertFalse(isBusy, "Privacy Lock")
        XCTAssertNil(manager.telemetry.rssi)
    }

    func testTheLogKeepsOnlyWhatIsNews() async throws {
        state = []
        let manager = try await paired()
        func count(_ event: String) -> Int { manager.recentLogs.filter { $0.event == event }.count }
        func hear(_ value: Int) { watch.onEvent?(.strength(value)) }
        XCTAssertEqual(count("rssi.sample"), 1)
        hear(-65)
        XCTAssertEqual(count("rssi.sample"), 2, "excellent, then good")
        for value in [-66, -70, -63, -72] { hear(value) }
        XCTAssertEqual(count("rssi.sample"), 2)
        hear(-86)
        XCTAssertEqual(count("rssi.sample"), 3, "weak")
        hear(-95)
        XCTAssertEqual(count("rssi.sample"), 3)
        hear(-96)
        XCTAssertEqual(count("rssi.sample"), 4, "ten less")
        ahead.seconds += 301
        hear(-96)
        XCTAssertEqual(count("rssi.sample"), 5, "five minutes")
        XCTAssertEqual(manager.telemetry.rssi, -96, "the page shows each of them")

        func say(_ change: (inout FakeAlo) -> Void = { _ in }) {
            change(&watch.alo!)
            watch.say { $0.status() }
        }
        say()
        let before = count("status.sample")
        for _ in 0..<5 { say() }
        XCTAssertEqual(count("status.sample"), before)
        say { $0.battery = 79 }
        say { $0.isCharging = true }
        say { $0.listening = 1 }
        say { $0.isRecording = true }
        XCTAssertEqual(count("status.sample"), before + 4)
        say { $0.body = 0 }
        XCTAssertEqual(count("status.sample"), before + 5)
        XCTAssertEqual(manager.recentLogs.last { $0.event == "status.sample" }?.fields["body"], "withheld", "Ambient Listening is off")
        ahead.seconds += 601
        say()
        XCTAssertEqual(count("status.sample"), before + 6, "ten minutes")

        state = [.ambient]
        manager.stateChanged()
        say()
        XCTAssertEqual(manager.recentLogs.last { $0.event == "status.sample" }?.fields["body"], "unknown", "now it would have said")
    }
}

// MARK: - A watch

@MainActor
final class FakeWatch: AloWatchRadio {
    var onEvent: ((AloRadioEvent) -> Void)?
    var wasAsked = false
    var writeLimit = 244
    let id = UUID()

    // What it is.
    var platform: UInt8 = 21, recovery: UInt8 = 21, flags: UInt8 = 0x0C
    var version = AloOSVersion(0, 1, 0)
    var hasOwner = false, isOurs = false, isNear = true, isLinkedHere = false
    /// Nil is PebbleOS as it comes.
    var alo: FakeAlo?
    var claimsNewest: UInt8?
    var refusesGuests = 0
    var hasPebbleApp = false
    /// So many links break before anything is said.
    var breaks = 0
    var strength = -60
    private(set) var strengthReads = 0

    // What happened to it.
    private(set) var isOn = false, isLinked = false
    var touched: Set<AloWatchPort> = []
    var frames: [Data] = [], commands: [UInt8] = [], helloVersions: [UInt8] = []
    var acknowledged: [UInt32] = [], state: UInt16?
    var disconnects = 0, unlocks = 0

    // MARK: Radio

    func powerUp() {
        (isOn, wasAsked) = (true, true)
        later { self.onEvent?(.power(.on)) }
    }

    private var isLooking = false

    private(set) var lookedFor: [UUID?] = []

    func look(known: UUID?, unpaired: Bool) {
        lookedFor.append(known)
        isLooking = true
        later { self.showUp(known: known, unpaired: unpaired) }
    }

    private func showUp(known: UUID?, unpaired: Bool) {
        guard isLooking, isNear || known == id else { return }
        guard known == id || unpaired || alo != nil else { return }
        onEvent?(.sighted(AloWatchSighting(id: id, name: "Pebble 1A2B", isLinked: isLinkedHere)))
    }

    func stopLooking() { isLooking = false }
    private var isWanted = false

    func connect(_ id: UUID) {
        isWanted = true
        later { self.comeBack() }
    }

    func comeBack() {
        guard isWanted, isNear, !isLinked else { return }
        guard breaks == 0 else {
            breaks -= 1
            return disconnectNow()
        }
        isLinked = true
        var ports: Set<AloWatchPort> = [.pebbleStatus, .protocolFromWatch, .protocolToWatch]
        if alo != nil { ports.formUnion([.info, .control, .audio, .enso]) }
        onEvent?(.connected(id, ports))
    }

    func disconnect() {
        disconnects += 1
        isWanted = false
        drop()
    }

    func disconnectNow() {
        isWanted = false
        drop()
        onEvent?(.disconnected(id))
    }

    private func drop() {
        (isLinked, isProtocolOpen, isSubscribed, nextIn, nextOut, put) = (false, false, false, 0, 0, nil)
        inbox = PebbleDeframer()
        isUpdating = false
        alo?.close()
    }

    private var onTheAir: [@MainActor () -> Void] = []

    /// In the order it was said, as Bluetooth has it, whichever of the tasks wakes up first.
    private func later(_ work: @escaping @MainActor () -> Void) {
        onTheAir.append(work)
        later(0.001) { self.onTheAir.removeFirst()() }
    }

    private func later(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            work()
        }
    }

    func read(_ port: AloWatchPort) {
        touched.insert(port)
        later {
            guard self.isLinked else { return }
            switch port {
            case .info:
                let board = AloWatchBoard(rawValue: self.platform) ?? .getafixDVT2, isPaired = self.alo?.key != nil
                self.onEvent?(.value(.info, PebbleFiles.info(
                    board: board, state: isPaired ? 1 : 2, version: self.version, newest: self.claimsNewest ?? (self.alo?.newest ?? 0))))
            case .pebbleStatus: self.onEvent?(.value(.pebbleStatus, Data([1 | (self.isOurs ? 6 : 0) | (self.hasOwner ? 8 : 0), 0, 0, 0])))
            default: break
            }
        }
    }

    private var isSubscribed = false

    func subscribe(_ port: AloWatchPort, _ isOn: Bool) {
        touched.insert(port)
        if port == .protocolFromWatch {
            isSubscribed = isOn
            if !isOn { isProtocolOpen = false }
            // The system pairs the two for that.
            if isOn { (hasOwner, isOurs) = (true, true) }
        }
        later {
            self.onEvent?(.subscribed(port, isOn: isOn))
            // What the watch says to the app that has had it open all along.
            if port == .protocolFromWatch, isOn, self.hasPebbleApp { self.onEvent?(.value(.protocolFromWatch, Data([0, 1, 2]))) }
        }
    }

    func readStrength() {
        strengthReads += 1
        onEvent?(.strength(strength))
    }

    func write(_ data: Data, to port: AloWatchPort) {
        touched.insert(port)
        guard isLinked else { return }
        switch port {
        case .control:
            frames.append(data)
            later { self.control(data) }
        case .protocolToWatch: later { self.packet(data) }
        default: break
        }
    }

    // MARK: alo

    private(set) var code = ""
    private var pairing: (transcript: Data, shared: SharedSecret)?
    private var pairKey: P256.KeyAgreement.PrivateKey?, theirPublic = Data(), pairNonce = Data()

    private func notify(_ frame: Data) { onEvent?(.value(.control, frame)) }

    /// - Parameter kind: 0 is the wearer's, 1 what it hears by itself.
    func record(_ number: UInt16 = 7, kind: UInt8 = 0, codec: UInt8 = 1, at date: Date = Date()) {
        alo?.isRecording = kind == 0
        say { alo in alo.seal(Data([0x2A]) + AloAudioTests.state(number, isOn: true, kind: alo.version >= 2 ? kind : nil, codec: [codec, 4], at: date)) }
    }

    /// Three frames a packet.
    func talk(_ frames: Range<Int>, of number: UInt16 = 7) {
        for first in stride(from: frames.lowerBound, to: frames.upperBound, by: 3) {
            let packet = AloAudioTests.packet(number, first: first, Array(AloAudioTests.frames[first..<min(first + 3, frames.upperBound)]))
            if let frame = alo?.seal(sound: packet) { onEvent?(.value(.audio, frame)) }
        }
    }

    func stopRecording(_ number: UInt16 = 7, reason: UInt8 = 1) {
        alo?.isRecording = false
        say { alo in alo.seal(Data([0x2A]) + AloAudioTests.state(number, isOn: false, reason: reason)) }
    }
    func say(_ make: (inout FakeAlo) -> Data) { if alo != nil { notify(make(&alo!)) } }

    func lock() {
        alo?.isLocked = true
        alo?.lockNumber += 1
        say { alo in
            var data = Data([0x23])
            data.little(alo.lockNumber)
            return alo.seal(data)
        }
    }

    private func control(_ frame: Data) {
        guard isLinked, alo != nil else { return }
        func confirm(_ error: UInt8?) { onEvent?(.written(.control, error: error)) }
        if frame[1] == 0 {
            confirm(nil)
            let op = frame[2], payload = Data(frame.dropFirst(3))
            guard op >= 0x10 else { return pair(op, payload) }
            if op == 0x10 { helloVersions.append(frame[0]) }
            if op == 0x10, refusesGuests > 0 {
                refusesGuests -= 1
                return notify(Data([frame[0], 0, 0x1F, 3]))
            }
            if let answer = alo?.hear(frame) { notify(answer) }
            return
        }
        guard let (plain, counter) = alo?.open(frame) else { return confirm(0x80) }
        confirm(nil)
        let op = plain[0]
        commands.append(op)
        var result: UInt8 = 0, reader = AloByteReader(Data(plain.dropFirst()))
        switch op {
        case 0x22: state = try? reader.little(UInt16.self)
        case 0x23:
            if alo?.isLocked == false { alo?.lockNumber += 1 }
            alo?.isLocked = true
        case 0x24:
            if (try? reader.little(UInt32.self)) == alo?.lockNumber {
                alo?.isLocked = false
                unlocks += 1
            } else { result = 4 }
        case 0x25: alo?.isGhost = (try? reader.byte()) == 1
        case 0x2D: acknowledged.append((try? reader.little(UInt32.self)) ?? 0)
        default: break
        }
        say { alo in
            var data = Data([0x2E, op, result])
            data.little(counter)
            return alo.seal(data)
        }
        if op == 0x20 { say { $0.status() } }
        if op == 0x2C { alo?.key = nil }
    }

    private func pair(_ op: UInt8, _ payload: Data) {
        func clear(_ op: UInt8, _ payload: Data) { notify(Data([1, 0, op]) + payload) }
        switch op {
        case 1:
            let mine = P256.KeyAgreement.PrivateKey()
            (pairKey, theirPublic, pairNonce) = (mine, payload, AloSession.random(16))
            clear(2, mine.publicKey.rawRepresentation + aloHash("alo1 commit", mine.publicKey.rawRepresentation, payload, pairNonce))
        case 3:
            guard let mine = pairKey, let theirs = try? P256.KeyAgreement.PublicKey(rawRepresentation: theirPublic),
                  let shared = try? mine.sharedSecretFromKeyAgreement(with: theirs) else { return }
            let transcript = aloHash("alo1 pair", theirPublic, mine.publicKey.rawRepresentation, payload, pairNonce)
            pairing = (transcript, shared)
            code = String(format: "%06d", aloHash("alo1 code", transcript).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } % 1_000_000)
            clear(3, pairNonce)
        case 5:
            guard let pairing else { return }
            let key = AloWatchKey(derived("alo1 key", pairing).withUnsafeBytes { Data($0) })!
            alo?.key = key
            clear(6, aloProof("alo1 done", pairing.transcript, key: key.key))
        default: break
        }
    }

    private func derived(_ name: String, _ pairing: (transcript: Data, shared: SharedSecret)) -> SymmetricKey {
        pairing.shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: pairing.transcript, sharedInfo: Data(name.utf8), outputByteCount: 32)
    }

    func tap() {
        guard let pairing else { return }
        notify(Data([1, 0, 4]) + aloProof("watch", pairing.transcript, key: derived("alo1 confirm", pairing)))
    }

    func decline() { notify(Data([1, 0, 7, 1])) }

    static func clock() -> Data {
        var data = Data()
        data.little(UInt64(Date().timeIntervalSince1970 * 1_000))
        return data
    }

    // MARK: The Pebble Protocol

    private(set) var isProtocolOpen = false, wasProtocolOpened = false
    private var nextIn: UInt8 = 0, nextOut: UInt8 = 0, count = 0
    private var inbox = PebbleDeframer()
    var losesEvery = 0

    private func packet(_ data: Data) {
        guard isLinked, isSubscribed, let first = data.first else { return }
        count += 1
        if losesEvery > 0, count % losesEvery == 0 { return }
        let number = first >> 3
        func send(_ data: Data) { onEvent?(.value(.protocolFromWatch, data)) }
        switch first & 7 {
        case 2:
            (nextIn, nextOut, isProtocolOpen, put) = (0, 0, false, nil)
            inbox = PebbleDeframer()
            wasProtocolOpened = true
            send(Data([3, 18, 31]))
        case 3: isProtocolOpen = true
        case 0 where isProtocolOpen:
            guard number == nextIn else { return }
            nextIn = (nextIn + 1) % 32
            send(Data([number << 3 | 1]))
            inbox.feed(Data(data.dropFirst())).forEach(message)
        default: break
        }
    }

    /// Another app starts over in the same conversation.
    func appears() { onEvent?(.value(.protocolFromWatch, Data([3, 18, 31]))) }

    private func say(_ endpoint: UInt16, _ payload: Data) {
        var rest = PebbleMessage(endpoint, payload).framed
        while !rest.isEmpty {
            onEvent?(.value(.protocolFromWatch, Data([nextOut << 3]) + rest.prefix(200)))
            nextOut = (nextOut + 1) % 32
            rest = Data(rest.dropFirst(200))
        }
    }

    // What is on it.
    var flash: [UInt8: Data] = [:], objects: [UInt8: Data] = [:], apps: [UUID: Data] = [:]
    var blobPins: [UUID: Data] = [:], blobWatchPrefs: [Data: Data] = [:], blobHealthParams: [Data: Data] = [:]
    var reorderedApps: [UUID] = []
    var time: Data?
    var isUpdating = false, wasAborted = false, installed = 0, putCommands = 0, resumedAt: [Int] = []
    var dropsLinkAfterPuts: Int?, answersPutsAfter = 0.0
    private var put: (token: UInt32, type: UInt8, data: Data, total: Int)?
    private var committed: [UInt32: UInt8] = [:]
    private var installing: UUID?

    func open(app id: UUID) {
        var data = Data([1]) + id.data
        data.little(UInt32(42))
        say(0x1771, data)
    }

    private func message(_ message: PebbleMessage) {
        let payload = message.payload
        var reader = AloByteReader(payload)
        switch message.endpoint {
        case 0x10:
            // It asks back, as every watch does.
            say(0x11, Data([0]))
            say(0x10, PebbleFiles.version(platform: platform, recovery: recovery, flags: flags, tag: alo == nil ? "v4.48.4" : "v4.48.0-alo-os-\(version)-dirty"))
        case 0x11: XCTAssertEqual(payload.count, 25)
        case 0x0B: time = payload
        case 0x12:
            switch payload[1] {
            case 0x0B:
                var answer = Data([0, 0x0C, 0, 0])
                for type in [UInt8(3), 1] {
                    // One byte less than there is, as the watch has it.
                    let there = Data((flash[type] ?? Data()).dropLast())
                    answer.little(UInt32(there.count))
                    answer.little(PebbleChecksum.of(there))
                }
                say(0x12, answer)
            case 0x01:
                isUpdating = true
                _ = try? reader.skip(2)
                resumedAt.append((try? reader.little(UInt32.self)).map(Int.init) ?? -1)
                say(0x12, Data([0, 0x0A, 1]))
            case 0x02:
                isUpdating = false
                if installed == 2 { restart() }
            case 0x03: isUpdating = false
            default: break
            }
        case 0xBEEF:
            putCommands += 1
            if answersPutsAfter > 0 { later(answersPutsAfter) { self.putBytes(payload) } } else { putBytes(payload) }
        case 0xB1DB:
            guard payload.count >= 4 else { break }
            let cmd = payload[0], token = payload[1..<3], db = payload[3]
            if cmd == 0x01, payload.count >= 5 { // Insert
                let keyLen = Int(payload[4])
                if payload.count >= 5 + keyLen + 2 {
                    let key = Data(payload[5..<(5 + keyLen)])
                    let valStart = 5 + keyLen + 2
                    let val = Data(payload.dropFirst(valStart))
                    switch db {
                    case 1: if let id = key.uuid { blobPins[id] = val }
                    case 2: if let id = key.uuid { apps[id] = val }
                    case 7: blobHealthParams[key] = val
                    case 12: blobWatchPrefs[key] = val
                    default: break
                    }
                }
            } else if cmd == 0x0D, payload.count >= 9 { // InsertWithTimestamp
                let keyLen = Int(payload[8])
                if payload.count >= 9 + keyLen + 2 {
                    let key = Data(payload[9..<(9 + keyLen)])
                    let val = Data(payload.dropFirst(9 + keyLen + 2))
                    if db == 12 { blobWatchPrefs[key] = val }
                    else if db == 1, let id = key.uuid { blobPins[id] = val }
                }
            } else if cmd == 0x04, payload.count >= 5 { // Delete
                let keyLen = Int(payload[4])
                if payload.count >= 5 + keyLen {
                    let key = Data(payload[5..<(5 + keyLen)])
                    switch db {
                    case 1: if let id = key.uuid { blobPins[id] = nil }
                    case 2: if let id = key.uuid { apps[id] = nil }
                    case 7: blobHealthParams[key] = nil
                    case 12: blobWatchPrefs[key] = nil
                    default: break
                    }
                }
            } else if cmd == 0x05 { // Clear
                if db == 1 { blobPins.removeAll() }
                else if db == 2 { apps.removeAll() }
            }
            say(0xB1DB, token + [1])
        case 0x07D1:
            if payload.count >= 5, payload[0] == 0x00 {
                say(0x07D1, Data([0x01]) + payload.dropFirst(1).prefix(4))
            }
        case 0xABCD:
            if payload.count >= 2, payload[0] == 0x01 {
                let count = Int(payload[1])
                var parsed: [UUID] = []
                for idx in 0..<count {
                    let start = 2 + idx * 16
                    if start + 16 <= payload.count, let uuid = Data(payload[start..<(start + 16)]).uuid {
                        parsed.append(uuid)
                    }
                }
                reorderedApps = parsed
                say(0xABCD, Data([0x01]))
            }
        case 0x34: if let id = Data(payload.dropFirst()).uuid, apps[id] != nil { open(app: id) }
        default: break
        }
    }

    private func putBytes(_ payload: Data) {
        guard isLinked else { return }
        var reader = AloByteReader(Data(payload.dropFirst()))
        func answer(_ isYes: Bool, _ token: UInt32) {
            var data = Data([isYes ? 1 : 2])
            data.big(token)
            say(0xBEEF, data)
        }
        switch payload[0] {
        case 1:
            guard let total = try? reader.big(UInt32.self), let type = try? reader.byte() else { return answer(false, 0) }
            var data = Data()
            if type & 0x80 == 0 {
                if !isUpdating { return answer(false, 0) }
                if payload.count >= 15 {
                    let offset = Int(payload.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
                    data = Data((flash[type] ?? Data()).prefix(offset))
                } else { flash[type] = nil }
            }
            put = (UInt32.random(in: 1 ... .max), type, data, data.count + Int(total))
            answer(true, put!.token)
        case 2:
            guard var now = put, (try? reader.big(UInt32.self)) == now.token, let count = try? reader.big(UInt32.self), let part = try? reader.bytes(Int(count)),
                  now.data.count + part.count <= now.total else { return answer(false, 0) }
            now.data += part
            put = now
            if now.type & 0x80 == 0 { flash[now.type] = now.data }
            if let left = dropsLinkAfterPuts {
                dropsLinkAfterPuts = left > 1 ? left - 1 : nil
                if left == 1 { return disconnectNow() }
            }
            answer(true, now.token)
        case 3:
            guard let now = put, (try? reader.big(UInt32.self)) == now.token, now.data.count == now.total,
                  (try? reader.big(UInt32.self)) == PebbleChecksum.of(now.data) else { return answer(false, 0) }
            if now.type & 0x80 != 0 { objects[now.type & 0x7F] = now.data }
            committed[now.token] = now.type
            put = nil
            answer(true, now.token)
        case 4:
            (wasAborted, put) = (true, nil)
            answer(true, (try? reader.big(UInt32.self)) ?? 0)
        case 5:
            guard let token = try? reader.big(UInt32.self), let type = committed.removeValue(forKey: token) else { return answer(false, 0) }
            if type & 0x80 == 0 { installed += 1 }
            answer(true, token)
        default: answer(false, 0)
        }
    }

    /// Into what was put on it.
    private func restart() {
        guard let firmware = flash[1], let tag = firmware.range(of: Data("alo-os-".utf8)) else { return }
        let numbers = String(decoding: firmware[tag.upperBound...].prefix(5), as: UTF8.self).split(separator: ".").compactMap { UInt8($0) }
        version = AloOSVersion(numbers[0], numbers[1], numbers[2])
        flags = 0x04
        let key = alo?.key
        disconnectNow()
        alo = FakeAlo(key: key)
        later(0.05) { self.comeBack() }
    }
}
