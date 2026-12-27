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
        files = [name: file, "SHA256SUMS": Data("\(PebbleFiles.sha256(file).map { String(format: "%02x", $0) }.joined())  \(name)\n".utf8)]
    }

    private func manager(_ role: AloWatchManager.Role = .phone, policy: AloInstallPolicy = .standard) -> AloWatchManager {
        var timing = AloWatchManager.Timing()
        (timing.listen, timing.subscribe, timing.guestWait, timing.retry, timing.strength, timing.restart) = (0.05, 1, 0.1, 0.05, 0.05, 3)
        (timing.packets.acknowledge, timing.packets.reset) = (0.2, 0.2)
        var host = AloWatchHost()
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
        host.keyChanged = { [unowned self] in self.keyChanges += 1 }
        let feed = AloReleaseFeed(isLocked: { [saved] in saved.isOn }) { [weak self] url, limit in
            try await MainActor.run { [weak self] in
                guard let self else { throw AloReleaseFeed.Failure.offline }
                self.downloads.append(url.lastPathComponent)
                XCTAssertEqual(url.scheme, "https")
                guard let file = self.files[url.lastPathComponent] else { throw AloReleaseFeed.Failure.nothingThere }
                XCTAssertLessThanOrEqual(file.count, limit)
                return file
            }
        }
        return AloWatchManager(radio: watch, role: role, keys: AloWatchKeyStore(secrets: secrets), feed: feed, folder: folder, policy: policy, host: host, timing: timing)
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
        XCTAssertEqual(downloads, ["SHA256SUMS"])
        XCTAssertFalse(watch.wasProtocolOpened)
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

    /// There is no way to make its sound into speech here, so the watch is not left recording into nothing.
    func testARecordingThatNobodyCanHearIsStopped() async throws {
        let manager = try await paired()
        watch.say { $0.seal(Data([0x2A, 1, 0, 1, 0, 1, 4, 0x80, 0x3E, 0x40, 1]) + Data(count: 18)) }
        await until("stopped") { self.watch.commands.contains(0x2B) }
        _ = manager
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
        XCTAssertEqual(watch.touched, [.info, .control], "anything else would have macOS ask to pair")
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

    func readStrength() { onEvent?(.strength(-60)) }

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
            let token = payload[1..<3], id = Data(payload[5..<21]).uuid!
            if payload[0] == 1 { apps[id] = Data(payload.dropFirst(23)) } else { apps[id] = nil }
            say(0xB1DB, token + [1])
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
