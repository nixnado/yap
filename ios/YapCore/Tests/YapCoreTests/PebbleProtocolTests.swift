import CryptoKit
import XCTest
#if canImport(YapWatch)
@testable import YapCore
@testable import YapWatch
#else
@testable import yap_helper
#endif

/// The link, the messages and the files, against what PebbleOS does (`ppogatt.c`, `put_bytes.c`, `crc32_legacy.c`).
final class PebbleProtocolTests: XCTestCase {
    // MARK: - PPoGATT

    private typealias Event = PebblePPoGATT.Event

    private func opened(window: UInt8 = 4, limit: Int = 23) -> PebblePPoGATT {
        var link = PebblePPoGATT()
        link.writeLimit = limit
        _ = link.start(at: 0)
        _ = link.receive(Data([3, window, 25]), at: 0)
        return link
    }

    private func writes(_ events: [Event]) -> [Data] { events.compactMap { if case .write(let data) = $0 { return data } else { return nil } } }

    func testASessionIsAskedForAndConfirmed() {
        var link = PebblePPoGATT()
        XCTAssertEqual(link.start(at: 0), [.write(Data([2, 1]) + Data(count: 12))], "the version, and a serial number nobody has")
        XCTAssertFalse(link.isOpen)
        XCTAssertEqual(link.send(Data([1]), at: 0), [], "nothing goes out before it is open")
        XCTAssertEqual(link.receive(Data([3, 18, 31]), at: 0), [.write(Data([3, 25, 25])), .opened])
        XCTAssertTrue(link.isOpen)
    }

    func testAResetByTheWatchIsAnswered() {
        var link = opened()
        XCTAssertEqual(link.receive(Data([2, 1]), at: 1), [.closed(isFinal: false), .write(Data([3, 25, 25]))])
        XCTAssertEqual(link.receive(Data([3, 18, 31]), at: 1), [.opened], "whoever asked is the one who confirms")
    }

    func testBytesAreCutIntoNumberedPacketsAndSentInAWindow() {
        var link = opened(window: 2, limit: 5)
        let sent = link.send(Data(0..<10), at: 0)
        XCTAssertEqual(writes(sent), [Data([0 << 3, 0, 1, 2, 3]), Data([1 << 3, 4, 5, 6, 7])], "two at most, four bytes in each")
        XCTAssertEqual(writes(link.receive(Data([0 << 3 | 1]), at: 0)), [Data([2 << 3, 8, 9])], "one is there, so another may go")
        XCTAssertFalse(link.isIdle)
        XCTAssertEqual(link.receive(Data([2 << 3 | 1]), at: 0), [], "one answer for all before it")
        XCTAssertTrue(link.isIdle)
        XCTAssertNil(link.nextDeadline)
    }

    func testNumbersStartAgainAfterThirtyOne() {
        var link = opened(window: 25, limit: 2)
        for index in 0..<100 {
            XCTAssertEqual(writes(link.send(Data([7]), at: 0)), [Data([UInt8(index % 32) << 3, 7])])
            XCTAssertEqual(link.receive(Data([UInt8(index % 32) << 3 | 1]), at: 0), [])
            XCTAssertEqual(link.receive(Data([UInt8(index % 32) << 3, 9]), at: 0), [.write(Data([UInt8(index % 32) << 3 | 1])), .received(Data([9]))])
        }
    }

    func testWhatIsNotAcknowledgedIsSentAgainAndThenTheSessionStartsOver() {
        var link = opened(window: 4, limit: 3)
        let first = writes(link.send(Data([1, 2, 3, 4]), at: 0))
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(link.tick(at: 3.9), [])
        for round in 1...3 { XCTAssertEqual(writes(link.tick(at: Double(round) * 4)), first, "all of it, from the oldest on") }
        XCTAssertEqual(link.tick(at: 16), [.closed(isFinal: false), .write(Data([2, 1]) + Data(count: 12))])
        XCTAssertTrue(link.isIdle, "and what was on its way is lost, which whoever sent it is told")
    }

    func testAnAcknowledgmentGivesItTimeAgain() {
        var link = opened(window: 4, limit: 2)
        _ = link.send(Data([1, 2]), at: 0)
        XCTAssertEqual(link.receive(Data([0 << 3 | 1]), at: 3), [])
        XCTAssertEqual(link.tick(at: 5), [], "the second has four seconds from now")
        XCTAssertEqual(writes(link.tick(at: 7)), [Data([1 << 3, 2])])
    }

    func testItGivesUpOnAWatchThatNeverAnswers() {
        var link = PebblePPoGATT()
        _ = link.start(at: 0)
        var last: [Event] = [], rounds = 0
        while link.nextDeadline != nil, rounds < 20 {
            last = link.tick(at: Double(rounds + 1) * 5)
            rounds += 1
        }
        XCTAssertEqual(last, [.closed(isFinal: true)])
        XCTAssertEqual(rounds, 5)
    }

    func testWhatComesTwiceIsTakenOnceAndAnsweredTwice() {
        var link = opened()
        XCTAssertEqual(link.receive(Data([0, 5]), at: 0), [.write(Data([1])), .received(Data([5]))])
        XCTAssertEqual(link.receive(Data([0, 5]), at: 0), [.write(Data([1]))])
        XCTAssertEqual(link.receive(Data([2 << 3, 6]), at: 0), [.write(Data([1]))], "one is missing: the last good one again")
        XCTAssertEqual(link.receive(Data([1 << 3, 6]), at: 0), [.write(Data([1 << 3 | 1])), .received(Data([6]))])
    }

    func testAnotherAppInTheSameConversationIsNoticed() {
        var link = opened()
        XCTAssertEqual(link.receive(Data([3, 18, 31]), at: 0), [.crowded], "a reset nobody here asked for")
        link = opened()
        // Answers to packets this side never sent.
        XCTAssertEqual(link.receive(Data([9 << 3 | 1]), at: 0), [])
        XCTAssertEqual(link.receive(Data([10 << 3 | 1]), at: 0), [])
        XCTAssertEqual(link.receive(Data([11 << 3 | 1]), at: 0), [.crowded])
        link = opened()
        for _ in 0..<5 { XCTAssertEqual(link.receive(Data([31 << 3 | 1]), at: 0), [], "the last one again is only a watch that missed something") }
    }

    func testNonsenseIsNothing() {
        var link = opened()
        for packet in [Data(), Data([4]), Data([0xFF, 1])] { XCTAssertEqual(link.receive(packet, at: 0), []) }
        link.stop()
        XCTAssertEqual(link.receive(Data([0, 1]), at: 0), [])
        XCTAssertEqual(link.receive(Data([2, 1]), at: 0), [], "closed is closed")
    }

    // MARK: - Messages

    func testMessagesAreFoundInTheStreamHoweverItIsCut() {
        let messages = [PebbleMessage(0x10, Data([1, 2, 3])), PebbleMessage(0xBEEF, Data()), PebbleMessage(0x12, Data(repeating: 9, count: 300))]
        let stream = messages.map(\.framed).reduce(Data(), +)
        for size in [1, 3, 7, 1_000] {
            var deframer = PebbleDeframer(), found: [PebbleMessage] = []
            for start in stride(from: 0, to: stream.count, by: size) { found += deframer.feed(Data(stream[start..<min(stream.count, start + size)])) }
            XCTAssertEqual(found, messages, "\(size)")
        }
    }

    func testTheTimeGoesWithItsZone() throws {
        let date = Date(timeIntervalSince1970: 1_798_300_000)
        let kolkata = PebbleRequest.setTime(date, in: try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata")))
        XCTAssertEqual(kolkata.endpoint, 0x0B)
        XCTAssertEqual(kolkata.payload, Data([3, 0x6B, 0x2F, 0xE1, 0x60, 0x01, 0x4A, 12]) + Data("Asia/Kolkata".utf8))
        let west = PebbleRequest.setTime(date, in: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))).payload
        XCTAssertEqual(Data(west[5..<7]), Data([0xFE, 0x20]), "minus eight hours, in minutes")
        // The watch refuses a message whose length is not exactly that of the name in it.
        XCTAssertEqual(west.count, 8 + Int(west[7]))
        let odd = PebbleRequest.setTime(date, in: TimeZone(secondsFromGMT: 3_600)!).payload
        XCTAssertEqual(Data(odd[5..<7]), Data([0, 60]))
    }

    func testTheChecksumIsTheOneOfPebbleOS() {
        // From `test_crc32_legacy.c`.
        XCTAssertEqual(PebbleChecksum.of(Data()), 0xFFFF_FFFF)
        XCTAssertEqual(PebbleChecksum.of(Data("A".utf8)), 0xF743_B0BB)
        XCTAssertEqual(PebbleChecksum.of(Data("123456789".utf8)), 0xAFF1_9057)
        XCTAssertEqual(PebbleChecksum.of(Data("1234".utf8)), 0xC209_1428)
        XCTAssertEqual(PebbleChecksum.of(Data("1111".utf8)), 0x13CB_C447)
        XCTAssertEqual(PebbleChecksum.of(Data("xx123456789".utf8).dropFirst(2)), 0xAFF1_9057, "a slice is not read from its beginning")
        XCTAssertEqual(PebbleZip.checksum(Data("123456789".utf8)), 0xCBF4_3926)
    }

    func testPutBytesAreAsTheWatchReadsThem() {
        XCTAssertEqual(PebblePutBytes.begin(.firmware, count: 0x0102_0304).payload, Data([1, 1, 2, 3, 4, 1, 0]))
        XCTAssertEqual(
            PebblePutBytes.begin(.systemResources, count: 5, offset: 0x0A0B).payload,
            Data([1, 0, 0, 0, 5, 3, 0, 0xBE, 0x43, 0x54, 0xEF, 0, 0, 0x0A, 0x0B]))
        XCTAssertEqual(PebblePutBytes.begin(.app, count: 6, app: 0x0000_0007).payload, Data([1, 0, 0, 0, 6, 0x85, 0, 0, 0, 7]))
        XCTAssertEqual(PebblePutBytes.put(Data([9, 8]), 0x0102_0304).payload, Data([2, 1, 2, 3, 4, 0, 0, 0, 2, 9, 8]))
        XCTAssertEqual(PebblePutBytes.commit(0xAABB_CCDD, 1).payload, Data([3, 0, 0, 0, 1, 0xAA, 0xBB, 0xCC, 0xDD]))
        XCTAssertEqual(PebblePutBytes.abort(1).payload, Data([4, 0, 0, 0, 1]))
        XCTAssertEqual(PebblePutBytes.install(1).payload, Data([5, 0, 0, 0, 1]))
        XCTAssertLessThanOrEqual(PebblePutBytes.put(Data(count: PebblePutBytes.chunk), 1).payload.count, PebbleMessage.maxPayload)
    }

    // MARK: - Files

    func testAZipIsReadWholeOrNotAtAll() throws {
        let long = Data(repeating: 65, count: 5_000)
        let zip = try PebbleZip(PebbleFiles.zip([("a.txt", Data("hello".utf8), false), ("b/c.bin", long, true), ("empty", Data(), false)]))
        XCTAssertEqual(zip.names, ["a.txt", "b/c.bin", "empty"])
        XCTAssertEqual(try zip.read("a.txt", limit: 100), Data("hello".utf8))
        XCTAssertEqual(try zip.read("b/c.bin", limit: 5_000), long)
        XCTAssertEqual(try zip.read("empty", limit: 1), Data())
        XCTAssertThrowsError(try zip.read("b/c.bin", limit: 4_999)) { XCTAssertEqual($0 as? PebbleZip.Failure, .tooLarge) }
        XCTAssertThrowsError(try zip.read("nobody", limit: 1)) { XCTAssertEqual($0 as? PebbleZip.Failure, .missing("nobody")) }
    }

    func testABrokenZipIsRefused() throws {
        let good = PebbleFiles.zip([("a", Data("hello there".utf8), false)])
        var bad = good
        bad[34] ^= 1
        XCTAssertThrowsError(try PebbleZip(bad).read("a", limit: 100), "one bit of the file")
        XCTAssertThrowsError(try PebbleZip(Data("PK".utf8)))
        XCTAssertThrowsError(try PebbleZip(Data(count: 100)))
        XCTAssertThrowsError(try PebbleZip(good.dropLast(30)))
        XCTAssertThrowsError(try PebbleZip(PebbleFiles.zip([("a", Data([1]), false), ("a", Data([2]), false)])), "two of one name")
        // Every place cut and every byte changed: refused, or read right, and never a crash.
        for index in good.indices {
            var changed = good
            changed[index] = ~changed[index]
            if let file = try? PebbleZip(changed).read("a", limit: 1_000) { XCTAssertEqual(file, Data("hello there".utf8)) }
            _ = try? PebbleZip(good.prefix(index)).read("a", limit: 1_000)
        }
    }

    func testAFirmwareIsForOneBoardAndSaysSoThreeTimes() throws {
        let file = PebbleFiles.firmware(.getafixDVT2)
        let bundle = try AloFirmwareBundle(file, sha256: PebbleFiles.sha256(file), for: .getafixDVT2)
        XCTAssertEqual(bundle.version, AloOSVersion(0, 2, 0))
        XCTAssertEqual(bundle.images.keys.sorted(), [0, 1])
        // Another board, whichever of the others it is.
        for board in AloWatchBoard.allCases where board != .getafixDVT2 {
            XCTAssertThrowsError(try AloFirmwareBundle(file, sha256: PebbleFiles.sha256(file), for: board)) {
                XCTAssertEqual($0 as? AloFirmwareBundle.Failure, .wrongBoard, board.name)
            }
        }
        // The manifest says one board, and the firmware in it is for another: in either half.
        for slot in 0...1 {
            let mixed = PebbleFiles.firmware(.getafixDVT2, built: [slot: .getafixDVT])
            XCTAssertThrowsError(try AloFirmwareBundle(mixed, sha256: PebbleFiles.sha256(mixed), for: .getafixDVT2)) {
                XCTAssertEqual($0 as? AloFirmwareBundle.Failure, .wrongBoard)
            }
        }
    }

    func testAFirmwareHasToAddUp() throws {
        let file = PebbleFiles.firmware(.obelixPVT)
        XCTAssertThrowsError(try AloFirmwareBundle(file, sha256: Data(count: 32), for: .obelixPVT)) {
            XCTAssertEqual($0 as? AloFirmwareBundle.Failure, .wrongDigest)
        }
        var changed = file
        changed[changed.count / 2] ^= 1
        XCTAssertThrowsError(try AloFirmwareBundle(changed, sha256: PebbleFiles.sha256(file), for: .obelixPVT)) {
            XCTAssertEqual($0 as? AloFirmwareBundle.Failure, .wrongDigest)
        }
        // A file that is what the list says, and wrong inside.
        for wrong in [
            PebbleFiles.firmware(.obelixPVT, halves: [0]), PebbleFiles.firmware(.obelixPVT, tag: "v4.48.4"),
            PebbleFiles.firmware(.obelixPVT, checksumOff: 1), PebbleFiles.firmware(.obelixPVT, swapsHalves: true),
            PebbleFiles.firmware(.obelixPVT, type: "recovery"), PebbleFiles.firmware(.obelixPVT, hasAbout: false),
        ] {
            XCTAssertThrowsError(try AloFirmwareBundle(wrong, sha256: PebbleFiles.sha256(wrong), for: .obelixPVT)) {
                XCTAssertEqual($0 as? AloFirmwareBundle.Failure, .malformed)
            }
        }
    }

    /// The bundles alo os was released with, when they are on this Mac.
    func testTheRealBundlesAreTakenForTheirBoardAlone() throws {
        let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("projects/alo-os/dist")
        let releases = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("alo-os-") }
        guard !releases.isEmpty else { throw XCTSkip("no alo os here") }
        var count = 0
        for release in releases {
            guard let sums = try? String(contentsOf: release.appendingPathComponent("SHA256SUMS"), encoding: .utf8) else { continue }
            for board in AloWatchBoard.allCases {
                let found = try XCTUnwrap(AloRelease(sums: sums, board: board), board.name)
                let data = try Data(contentsOf: release.appendingPathComponent(found.name))
                let bundle = try AloFirmwareBundle(data, sha256: found.sha256, for: board)
                XCTAssertEqual(bundle.version, found.version)
                XCTAssertEqual(release.lastPathComponent, "alo-os-\(bundle.version)")
                for other in AloWatchBoard.allCases where other != board {
                    XCTAssertThrowsError(try AloFirmwareBundle(data, sha256: found.sha256, for: other)) {
                        XCTAssertEqual($0 as? AloFirmwareBundle.Failure, .wrongBoard)
                    }
                }
                count += 1
            }
        }
        XCTAssertGreaterThanOrEqual(count, 4)
    }

    func testTheListOfAReleaseNamesOneFileForEachBoard() throws {
        let digest = String(repeating: "ab", count: 32)
        let sums = AloWatchBoard.allCases.map { "\(digest)  normal_\($0.hardware)_v4.48.0-alo-os-0.2.0-dirty.pbz\n" }.joined()
            + "\(digest)  slots/normal_getafix_dvt_v4.48.0-alo-os-0.2.0-dirty_slot0.pbz\n"
        for board in AloWatchBoard.allCases {
            let release = try XCTUnwrap(AloRelease(sums: sums, board: board))
            XCTAssertEqual(release.name, "normal_\(board.hardware)_v4.48.0-alo-os-0.2.0-dirty.pbz")
            XCTAssertEqual(release.version, AloOSVersion(0, 2, 0))
            XCTAssertEqual(release.sha256, Data(repeating: 0xAB, count: 32))
        }
        XCTAssertNil(AloRelease(sums: sums + sums, board: .getafixDVT), "two that both claim to be it")
        for bad in [
            "", "\(digest)", "\(digest)  normal_getafix_dvt_v4.48.0.pbz", "\(digest.dropLast(2))  normal_getafix_dvt_v4-alo-os-0.2.0.pbz",
            "\(digest)  ../normal_getafix_dvt_v4-alo-os-0.2.0.pbz", "\(digest)  normal_getafix_dvt_v4/../../x-alo-os-0.2.0.pbz",
            "\(digest)  normal_getafix_dvt_v4-alo-os-0.2.0.pbz?x=1", "zz\(digest.dropFirst(2))  normal_getafix_dvt_v4-alo-os-0.2.0.pbz",
        ] { XCTAssertNil(AloRelease(sums: bad, board: .getafixDVT), bad) }
    }

    func testVersionsAreReadOutOfTags() {
        XCTAssertEqual(AloOSVersion(tag: "v4.48.0-alo-os-0.1.0-dirty"), AloOSVersion(0, 1, 0))
        for tag in ["v4.48.4", "", "alo-os-", "v4-alo-os-1.2", "v4-alo-os-1.2.300"] { XCTAssertNil(AloOSVersion(tag: tag), tag) }
        XCTAssertLessThan(AloOSVersion(0, 9, 9), AloOSVersion(0, 10, 0))
    }

    func testAWatchfaceIsTakenInTheKindTheWatchCanRun() throws {
        let id = UUID()
        func app(_ folders: [(String, UInt8)]) -> Data { PebbleFiles.app(id, folders: folders) }
        let both = try PebbleAppBundle(app([("basalt/", 0x54), ("emery/", 0x78), ("chalk/", 0x54)]), for: .time2)
        XCTAssertEqual(both.program, PebbleFiles.program(id, folder: "emery/", sdk: 0x78))
        XCTAssertEqual(both.header.id, id)
        XCTAssertEqual(both.header.name, "Sumi")
        XCTAssertEqual(both.header.maker, "alo")
        XCTAssertTrue(both.header.isWatchface)
        XCTAssertEqual(both.header.record.count, 126, "as PebbleOS lists an app")
        XCTAssertEqual(try PebbleAppBundle(app([("basalt/", 0x54)]), for: .time2).program, PebbleFiles.program(id, folder: "basalt/", sdk: 0x54))
        for (folders, kind) in [([("basalt/", UInt8(0x55))], AloWatchKind.time2), ([("basalt/", 0x54)], .round2), ([("chalk/", 0x78)], .round2)] {
            XCTAssertThrowsError(try PebbleAppBundle(app(folders), for: kind)) { XCTAssertEqual($0 as? PebbleAppBundle.Failure, .notForThisWatch) }
        }
        XCTAssertThrowsError(try PebbleAppBundle(Data(count: 50), for: .time2)) { XCTAssertEqual($0 as? PebbleAppBundle.Failure, .malformed) }
    }

    func testNoBoardButTheFourIsKnownAndOneIsHeldBack() {
        XCTAssertEqual(AloWatchBoard.allCases.map(\.name).sorted(), ["getafix@dvt", "getafix@dvt2", "obelix@pvt", "obelix@pvt2"])
        for number in UInt8.min...UInt8.max where ![18, 20, 21, 22].contains(number) { XCTAssertNil(AloWatchBoard(rawValue: number)) }
        XCTAssertEqual(AloWatchBoard.allCases.filter(AloInstallPolicy.standard.allows), [.obelixPVT, .getafixDVT, .getafixDVT2])
        XCTAssertTrue(AloInstallPolicy(allowsPVT2: true).allows(.obelixPVT2))
    }

    func testOnlyABoardThatIsCertainIsWrittenTo() throws {
        func target(_ running: UInt8, recovery: UInt8? = nil, flags: UInt8 = 0x0C, info: AloWatchInfo? = nil) throws -> (AloWatchBoard, Int) {
            let version = try PebbleWatchVersion(PebbleFiles.version(platform: running, recovery: recovery ?? running, flags: flags))
            let target = try AloFirmwareInstaller.target(version, info: info, policy: .standard)
            return (target.board, target.slot)
        }
        func refusal(_ run: @autoclosure () throws -> (AloWatchBoard, Int)) -> AloInstallFailure? {
            do { _ = try run() } catch { return error as? AloInstallFailure }
            return nil
        }
        XCTAssertEqual(try target(21).0, .getafixDVT2)
        XCTAssertEqual(try target(21).1, 1, "it runs from the first half, so the second is written")
        XCTAssertEqual(try target(21, flags: 0x04).1, 0)
        XCTAssertEqual(refusal(try target(17)), .unknownWatch, "an earlier Time 2 that nobody has")
        XCTAssertEqual(refusal(try target(0xF2)), .unknownWatch, "an emulator")
        XCTAssertEqual(refusal(try target(22)), .notYet(.obelixPVT2))
        XCTAssertEqual(refusal(try target(21, recovery: 20)), .unknownWatch, "a recovery firmware of another board")
        XCTAssertEqual(refusal(try target(21, flags: 0x05)), .inRecovery)
        XCTAssertEqual(refusal(try target(21, flags: 0x00)), .oneSlot)
        let info = try XCTUnwrap(AloWatchInfo(PebbleFiles.info(board: .getafixDVT)))
        XCTAssertEqual(refusal(try target(21, info: info)), .unknownWatch, "the two services do not agree")
        XCTAssertEqual(try target(20, info: info).0, .getafixDVT)
    }

    func testNothingIsResumedOnTopOfSomethingElse() {
        let data = Data((0..<5_000).map { UInt8(truncatingIfNeeded: $0 * 7) })
        func part(_ count: Int, _ checksum: UInt32) -> PebbleFirmwareProgress.Part { .init(count: count, checksum: checksum) }
        XCTAssertEqual(part(3_001, PebbleChecksum.of(data.prefix(3_001))).resumePoint(in: data), 3_001)
        XCTAssertEqual(part(3_001, 1).resumePoint(in: data), 0)
        XCTAssertEqual(part(0, .max).resumePoint(in: data), 0)
        XCTAssertEqual(part(5_000, PebbleChecksum.of(data)).resumePoint(in: data), 0, "all of it, which a watch never says")
        XCTAssertEqual(part(9_000, 1).resumePoint(in: data), 0)
    }

    // MARK: - Pebble Timeline Pins & BlobDB Wire Format

    func testTimelinePinEncodesBinaryAccordingToPebbleOSSpec() throws {
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let pin = PebbleTimelinePin(
            sourceKey: "mac:ambient:session-1",
            source: .macAmbient,
            deviceLabel: "MacBook Pro",
            timestamp: timestamp,
            durationMinutes: 25,
            title: "Design Sync with Priya",
            subtitle: "Mac Ambient · 25m",
            body: "Agreed on local-first Pebble Timeline sync and floating glass bar.",
            headings: ["Highlights"],
            paragraphs: ["Zero cloud servers, fail-closed Privacy Lock."]
        )

        // Deterministic UUIDv5 stability across calls
        XCTAssertEqual(pin.id, PebbleTimelinePin.deterministicID(for: "mac:ambient:session-1"))
        XCTAssertNotEqual(pin.id, PebbleTimelinePin.deterministicID(for: "iphone:ambient:session-1"))

        let encoded = pin.encodeBinary()
        var reader = AloByteReader(encoded)
        let itemID = try reader.bytes(16)
        let parentID = try reader.bytes(16)
        let tsSecs = try reader.little(UInt32.self)
        let duration = try reader.little(UInt16.self)
        let itemType = try reader.byte()
        let flags = try reader.little(UInt16.self)
        let layout = try reader.byte()
        let dataLength = try reader.little(UInt16.self)
        let attrCount = try reader.byte()
        let actionCount = try reader.byte()

        XCTAssertEqual(itemID, pin.id.data)
        XCTAssertEqual(parentID, UUID(uuidString: "00000000-0000-0000-0000-000000000000")!.data)
        XCTAssertEqual(tsSecs, 1_800_000_000)
        XCTAssertEqual(duration, 25)
        XCTAssertEqual(itemType, 0x02, "TimelineItemType.Pin = 2")
        XCTAssertEqual(flags, 0x0001, "IS_VISIBLE flag")
        XCTAssertEqual(layout, 0x01, "GenericPin layout for Ambient")
        XCTAssertEqual(Int(dataLength), encoded.count - 46)
        XCTAssertGreaterThanOrEqual(attrCount, 6)
        XCTAssertEqual(actionCount, 1, "Remove action")

        // Verify redactingBody strips body/headings/paragraphs while keeping title & timestamp
        let redacted = pin.redactingBody()
        XCTAssertEqual(redacted.id, pin.id)
        XCTAssertEqual(redacted.title, pin.title)
        XCTAssertEqual(redacted.body, "")
        XCTAssertTrue(redacted.headings.isEmpty)
        XCTAssertTrue(redacted.paragraphs.isEmpty)
    }

    func testTimelinePinUtf8TruncationNeverSplitsMultiByteCharacters() throws {
        let emojiTitle = String(repeating: "🎙️", count: 40)
        let pin = PebbleTimelinePin(
            sourceKey: "utf8:test",
            source: .voiceNote,
            deviceLabel: "iPhone",
            timestamp: Date(timeIntervalSince1970: 1_800_000_100),
            title: emojiTitle,
            body: String(repeating: "日本語テスト", count: 80)
        )
        let encoded = pin.encodeBinary()
        XCTAssertGreaterThan(encoded.count, 46)
        // Parse first attribute (0x01 = Title) and verify valid UTF-8 and <= 64 bytes
        var reader = AloByteReader(Data(encoded.dropFirst(46)))
        let attrID = try reader.byte()
        let attrLen = Int(try reader.little(UInt16.self))
        let attrBytes = try reader.bytes(attrLen)
        XCTAssertEqual(attrID, 0x01)
        XCTAssertLessThanOrEqual(attrLen, 64)
        XCTAssertNotNil(String(data: attrBytes, encoding: .utf8))
    }

    func testTimelineSettingsFilterDeduplicateAndComputeDelta() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let macPin = PebbleTimelinePin(
            sourceKey: "mac:1", source: .macAmbient, deviceLabel: "Mac",
            timestamp: now.addingTimeInterval(-3600), title: "Mac Session", body: "Detailed summary"
        )
        let phonePin = PebbleTimelinePin(
            sourceKey: "phone:1", source: .iphoneAmbient, deviceLabel: "iPhone",
            timestamp: now.addingTimeInterval(-1800), title: "Phone Walk", body: "Walk summary"
        )
        let oldPin = PebbleTimelinePin(
            sourceKey: "mac:old", source: .macAmbient, deviceLabel: "Mac",
            timestamp: now.addingTimeInterval(-90 * 3600), title: "Three Days Ago"
        )

        var settings = PebbleTimelineSettings()
        settings.windowHours = 48
        settings.includePhoneAmbient = false
        settings.titlesOnly = true

        let selected = settings.selectPins(from: [macPin, phonePin, oldPin, macPin], now: now)
        XCTAssertEqual(selected.map(\.id), [macPin.id], "filtered out phone and out-of-window, deduplicated")
        XCTAssertEqual(selected[0].body, "", "titlesOnly redacted body")

        let firstDelta = PebbleTimelineDelta.compute(desired: selected, syncedDigests: [:])
        XCTAssertEqual(firstDelta.upserts.map(\.id), [macPin.id])
        XCTAssertTrue(firstDelta.removals.isEmpty)

        // Second sync with identical digest produces empty delta
        let synced = [macPin.id: selected[0].contentDigest]
        let noChange = PebbleTimelineDelta.compute(desired: selected, syncedDigests: synced)
        XCTAssertTrue(noChange.isEmpty)

        // Removing the pin produces a removal
        let removal = PebbleTimelineDelta.compute(desired: [], syncedDigests: synced)
        XCTAssertTrue(removal.upserts.isEmpty)
        XCTAssertEqual(removal.removals, [macPin.id])
    }

    // MARK: - Official PebbleOS WatchPrefs Wire Encoding

    func testWatchPrefsWireRecordsMatchPebbleOSBlobDBSpec() throws {
        var prefs = PebbleWatchPrefs()
        prefs.backlightEnabled = false
        prefs.backlightIntensity = .blinding
        prefs.systemTextSize = .larger
        prefs.notificationTextSize = .sameAsSystem
        prefs.imperialUnits = true
        prefs.qlUp = PebbleQuickLaunchBinding(enabled: true, uuid: PebbleSystemApp.alarms.uuid)

        // Round 2 (gabbro) and Time 2 (emery) apply +1 textSizeOffset to systemTextSize, NOT to sameAsSystem (4)
        let records = prefs.wireRecords(for: .time2)
        let byKey = Dictionary(uniqueKeysWithValues: records.map { ($0.key, $0) })

        // WatchPrefs keys are NUL-terminated in database 12 (.watchPrefs)
        let light = try XCTUnwrap(byKey[Data("lightEnabled\0".utf8)])
        XCTAssertFalse(light.isHealthParams)
        XCTAssertEqual(light.value, Data([0]))

        let intensity = try XCTUnwrap(byKey[Data("lightIntensity\0".utf8)])
        XCTAssertEqual(intensity.value, Data([100]))

        let sysText = try XCTUnwrap(byKey[Data("systemTextSize\0".utf8)])
        XCTAssertEqual(sysText.value, Data([3]), "larger (2) + 1 offset on Time 2")

        let notifText = try XCTUnwrap(byKey[Data("notifTextSize\0".utf8)])
        XCTAssertEqual(notifText.value, Data([4]), "sameAsSystem (4) never offset")

        // Quick Launch struct is exactly 17 bytes: 1 byte enabled + 16 byte UUID
        let qlUp = try XCTUnwrap(byKey[Data("qlUp\0".utf8)])
        XCTAssertEqual(qlUp.value.count, 17)
        XCTAssertEqual(qlUp.value[0], 1)
        XCTAssertEqual(Data(qlUp.value.dropFirst()), PebbleSystemApp.alarms.uuid.data)

        // Quiet time schedule is 4 bytes: fromHour, fromMin, toHour, toMin
        let qtWeek = try XCTUnwrap(byKey[Data("dndWeekdaySchedule\0".utf8)])
        XCTAssertEqual(qtWeek.value, Data([22, 0, 7, 0]))

        // HealthParams unitsDistance lives in database 7 (.healthParams), non-NUL key
        let units = try XCTUnwrap(byKey[Data("unitsDistance".utf8)])
        XCTAssertTrue(units.isHealthParams)
        XCTAssertEqual(units.value, Data([1]))

        // Delta helper emits only modified records
        var modified = prefs
        modified.quietTimeManual = true
        let delta = modified.changedWireRecords(from: prefs, for: .time2)
        XCTAssertEqual(delta.count, 1)
        XCTAssertEqual(delta[0].key, Data("dndManuallyEnabled\0".utf8))
        XCTAssertEqual(delta[0].value, Data([1]))
    }

    func testNewPebbleRequestsEncodeBlobDBPingAndAppReorder() throws {
        let insertTS = PebbleRequest.blobInsertWithTimestamp(
            database: .watchPrefs,
            key: Data("lightEnabled\0".utf8),
            value: Data([1]),
            timestamp: Date(timeIntervalSince1970: 1_800_000_000),
            token: 0x1234
        )
        XCTAssertEqual(insertTS.endpoint, PebbleMessage.Endpoint.blobDB)
        XCTAssertEqual(insertTS.payload[0], 0x0D)
        XCTAssertEqual(insertTS.payload[3], PebbleRequest.BlobDatabase.watchPrefs.rawValue)

        let clear = PebbleRequest.blobClear(database: .pin, token: 0x5678)
        XCTAssertEqual(clear.endpoint, PebbleMessage.Endpoint.blobDB)
        XCTAssertEqual(clear.payload, Data([0x05, 0x78, 0x56, 0x01]))

        let ping = PebbleRequest.ping(cookie: 0xDEAD_BEEF)
        XCTAssertEqual(ping.endpoint, PebbleMessage.Endpoint.ping)
        XCTAssertEqual(ping.payload, Data([0x00, 0xDE, 0xAD, 0xBE, 0xEF]))

        let pong = try XCTUnwrap(PebblePong(Data([0x01, 0xDE, 0xAD, 0xBE, 0xEF])))
        XCTAssertEqual(pong.cookie, 0xDEAD_BEEF)

        let a = UUID(), b = UUID()
        let reorder = PebbleRequest.reorderApps([a, b])
        XCTAssertEqual(reorder.endpoint, PebbleMessage.Endpoint.appReorder)
        XCTAssertEqual(reorder.payload, Data([0x01, 0x02]) + a.data + b.data)
    }
}

/// Files and answers as the real ones are, small.
enum PebbleFiles {
    static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    /// - Parameter files: the last of the three is whether it is packed.
    static func zip(_ files: [(String, Data, Bool)]) -> Data {
        var body = Data(), list = Data()
        for (name, data, isPacked) in files {
            // swiftlint:disable:next force_try
            let packed = isPacked ? try! (data as NSData).compressed(using: .zlib) as Data : data
            var about = Data()
            about.little(UInt16(0))
            about.little(UInt16(isPacked ? 8 : 0))
            about.little(UInt32(0))
            about.little(PebbleZip.checksum(data))
            about.little(UInt32(packed.count))
            about.little(UInt32(data.count))
            about.little(UInt16(name.utf8.count))
            about.little(UInt16(0))
            let offset = UInt32(body.count)
            body.little(UInt32(0x0403_4B50))
            body.little(UInt16(20))
            body += about + Data(name.utf8) + packed
            list.little(UInt32(0x0201_4B50))
            list.little(UInt16(20))
            list.little(UInt16(20))
            list += about + Data(count: 10)
            list.little(offset)
            list += Data(name.utf8)
        }
        var end = Data()
        end.little(UInt32(0x0605_4B50))
        end.little(UInt32(0))
        end.little(UInt16(files.count))
        end.little(UInt16(files.count))
        end.little(UInt32(list.count))
        end.little(UInt32(body.count))
        end.little(UInt16(0))
        return body + list + end
    }

    /// What PebbleOS says of itself, 47 bytes.
    static func about(tag: String, platform: UInt8, flags: UInt8) -> Data {
        var data = Data([0x6B, 0x2E, 1, 2])
        data.text(tag, 32)
        data.text("b99cf40", 8)
        return data + [flags, platform, 1]
    }

    static func image(_ board: AloWatchBoard, slot: Int, tag: String, count: Int = 9_001, hasAbout: Bool = true) -> Data {
        var data = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ slot) })
        if hasAbout { data.replaceSubrange(4_000..<4_047, with: about(tag: tag, platform: board.rawValue, flags: slot == 0 ? 0x0C : 0x04)) }
        return data
    }

    static let resources = Data((0..<4_321).map { UInt8(truncatingIfNeeded: $0 &* 13) })

    static func firmware(
        _ board: AloWatchBoard, tag: String = "v4.48.0-alo-os-0.2.0-dirty", built: [Int: AloWatchBoard] = [:], halves: [Int] = [0, 1],
        checksumOff: UInt32 = 0, swapsHalves: Bool = false, type: String = "normal", hasAbout: Bool = true
    ) -> Data {
        zip(halves.flatMap { slot -> [(String, Data, Bool)] in
            let image = image(built[slot] ?? board, slot: swapsHalves ? 1 - slot : slot, tag: tag, hasAbout: hasAbout)
            let manifest = """
            {"manifestVersion": 2, "type": "firmware", "debug": {}, "firmware": {"name": "pebbleos.bin", "type": "\(type)", "timestamp": 1,
            "commit": "b99cf4097", "hwrev": "\(board.hardware)", "size": \(image.count), "crc": \(PebbleChecksum.of(image) &+ checksumOff),
            "versionTag": "\(tag)", "slot": \(slot)}, "resources": {"name": "system_resources.pbpack", "timestamp": 1,
            "size": \(resources.count), "crc": \(PebbleChecksum.of(resources))}}
            """
            return [("slot\(slot)/pebbleos.bin", image, true), ("slot\(slot)/system_resources.pbpack", resources, true),
                    ("slot\(slot)/LICENSE", Data("Apache".utf8), false), ("slot\(slot)/manifest.json", Data(manifest.utf8), true)]
        })
    }

    static func version(platform: UInt8, recovery: UInt8, flags: UInt8 = 0x0C, tag: String = "v4.48.4") -> Data {
        Data([1]) + about(tag: tag, platform: platform, flags: flags) + about(tag: "v4.9.0", platform: recovery, flags: 0x01) + Data(count: 60)
    }

    static func info(
        board: AloWatchBoard, state: UInt8 = 2, version: AloOSVersion = AloOSVersion(0, 1, 0), oldest: UInt8 = 1, newest: UInt8 = 0
    ) -> Data {
        var data = Data([oldest, board.kind == .round2 ? 1 : 2, board.rawValue, state])
        // A watch of version 2 can listen, among other things.
        data.little(UInt32(newest >= 2 ? 0x7DF : 0x1F))
        data += [version.major, version.minor, version.patch, newest]
        data.text("v4.48.0-alo-os-\(version)-dirty", 32)
        return data
    }

    static func program(_ id: UUID, folder: String, sdk: UInt8) -> Data {
        var data = Data("PBLAPP\0\0".utf8) + [0x10, 1, 5, sdk, 1, 2]
        data.little(UInt16(500))
        data.little(UInt32(0))
        data.little(UInt32(0))
        data.text("Sumi", 32)
        data.text("alo", 32)
        data.little(UInt32(3))
        data.little(UInt32(0))
        data.little(UInt32(1))
        data.little(UInt32(0))
        return data + id.data + Data(folder.utf8) + Data(count: 3_000)
    }

    static func app(_ id: UUID, folders: [(String, UInt8)]) -> Data {
        zip([("appinfo.json", Data("{}".utf8), false)] + folders.flatMap { folder, sdk -> [(String, Data, Bool)] in
            let program = program(id, folder: folder, sdk: sdk)
            let manifest = """
            {"manifestVersion": 2, "type": "application", "application": {"name": "pebble-app.bin", "size": \(program.count),
            "crc": \(PebbleChecksum.of(program))}, "resources": {"name": "app_resources.pbpack", "size": \(resources.count)}}
            """
            return [(folder + "manifest.json", Data(manifest.utf8), true), (folder + "pebble-app.bin", program, true),
                    (folder + "app_resources.pbpack", resources, false)]
        })
    }
}
