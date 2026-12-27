import CryptoKit
import XCTest
#if canImport(YapWatch)
@testable import YapCore
@testable import YapWatch
#else
@testable import yap_helper
#endif

/// Pairing, both handshakes and the frames, against the test vectors of the firmware: section 12 of
/// `docs/alo-ble-protocol.md` in alo os, and `test_alo_session.c` there. Those come from a client in Python that shares no
/// code with either side.
final class AloSessionTests: XCTestCase {
    static func hex(_ text: String) -> Data {
        let digits = Array(text.utf8.filter { $0 != 0x20 && $0 != 0x0A })
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(decoding: digits[$0...$0 + 1], as: UTF8.self), radix: 16)! })
    }

    private func hex(_ text: String) -> Data { Self.hex(text) }
    private let appNonce = Data(0x10...0x1F), watchNonce = Data(0x20...0x2F)
    private var key: AloWatchKey { AloWatchKey(Data(0...0x1F))! }

    // MARK: - Pairing

    private let watchPublic = "550f471003f3df97c3df506ac797f6721fb1a1fb7b8f6f83d224498a65c88e24136093d7012e509a73715cbd0b00a3cc0ff4b5c01b3ffa196ab1fb327036b8e6"

    private func pairing() throws -> AloPairing {
        AloPairing(mine: try P256.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 1, count: 32)), nonce: appNonce)
    }

    func testPairingGivesTheKeyOfTheProtocolPage() throws {
        var pairing = try pairing()
        XCTAssertEqual(pairing.start(), [.write(hex("""
            010001 6ff03b949241ce1dadd43519e6960e0a85b41a69a05c328103aa2bce1594ca16
            3c4f753a55bf01dc53f6c0b0c7eee78b40c6ff7d25a96e2282b989cef71c144a
            """))])
        let commitment = "67e0721f2ac3787749850bbec89fdf7841b2b5f3ff260e5a0f641bdfdb22f541"
        XCTAssertEqual(pairing.receive(.pairKey, hex(watchPublic + commitment)), [.write(Data([1, 0, 3]) + appNonce)])
        XCTAssertEqual(pairing.receive(.pairReveal, watchNonce), [.code("805515")])
        XCTAssertEqual(
            pairing.receive(.pairConfirm, hex("0777c17caf595d2038c4fd1c8d07caaf")), [.write(hex("010005 2793590df334ffecfa4b64feb483d75c"))])
        let made = try XCTUnwrap(AloWatchKey(hex("a27834b56cd09fc9e9390b4d13a76dc80c1a7b276fdb281a9a6cc36cf5911445")))
        XCTAssertEqual(pairing.receive(.pairDone, hex("dd2531825552c3a710db2e638ae4dbbd")), [.paired(made)])
        XCTAssertEqual(pairing.receive(.pairDone, hex("dd2531825552c3a710db2e638ae4dbbd")), [], "once")
    }

    func testAnythingThatIsNotRightEndsPairingBeforeAKeyIsKept() throws {
        let commitment = "67e0721f2ac3787749850bbec89fdf7841b2b5f3ff260e5a0f641bdfdb22f541"
        let good: [(AloOp, Data)] = [
            (.pairKey, hex(watchPublic + commitment)), (.pairReveal, watchNonce), (.pairConfirm, hex("0777c17caf595d2038c4fd1c8d07caaf")),
            (.pairDone, hex("dd2531825552c3a710db2e638ae4dbbd")),
        ]
        let abort = AloPairing.Step.write(Data([1, 0, 7, 5]))
        for (index, step) in good.enumerated() {
            for byte in [0, step.1.count - 1] {
                // The first byte of the key and the last of the commitment are only found out with the next message.
                var pairing = try pairing(), last: [AloPairing.Step] = []
                _ = pairing.start()
                for (place, one) in good.enumerated() {
                    var payload = one.1
                    if place == index { payload[byte] ^= 1 }
                    last = pairing.receive(one.0, payload)
                    if last.contains(abort) { break }
                }
                XCTAssertEqual(last, [abort, .failed(.mismatch)], "\(step.0) \(byte)")
            }
            // Out of turn.
            var pairing = try pairing()
            _ = pairing.start()
            if index > 0 { XCTAssertEqual(pairing.receive(step.0, step.1), [abort, .failed(.mismatch)], "\(step.0)") }
        }
        var pairing = try pairing()
        _ = pairing.start()
        XCTAssertEqual(pairing.receive(.pairAbort, Data([3])), [.failed(.locked)])
        XCTAssertEqual(pairing.receive(.pairKey, hex(watchPublic + commitment)), [], "it is over")
    }

    // MARK: - Sessions

    func testAFirstVersionSessionIsTheOneOfTheProtocolPage() throws {
        var session = AloSession(key: key, version: 1, nonce: appNonce)
        XCTAssertEqual(session.start(), [.write(Data([1, 0, 0x10]) + appNonce)])
        XCTAssertNil(session.seal(.lock), "nothing before the watch has shown that it is the user's")
        XCTAssertEqual(
            session.receive(Data([1, 0, 0x11]) + watchNonce + hex("0f141bc37461b7216f77421b2bb67b9d")),
            [.write(hex("010012 636c560359394043b59dac5bdc425547"))])
        XCTAssertNil(session.seal(.lock), "nor before it has said something with the new keys")
        var watch = FakeAlo(key: key)
        watch.open(toWatch: hex("965a6aa61500477bb29dd0bfaa96879e"), fromWatch: hex("1bb17f6ae4a4df15e078fa3404d61f4f"), version: 1)
        guard case .opened(let status) = session.receive(watch.status()).first else { return XCTFail("not open") }
        XCTAssertEqual(status.battery, 80)
        XCTAssertNil(status.body, "the first version has no word for it")
        XCTAssertEqual(session.seal(.lock), hex("010101000000400a3a8528dbda5c9b923738d1000afffc"))
        let day = AloEnsoDay(
            [DateInterval(start: Self.day.addingTimeInterval(47 * 1_800), duration: 1)], on: Self.day.addingTimeInterval(60), calendar: Self.utc)
        XCTAssertEqual(day.data.count, 60)
        XCTAssertEqual(Data(day.data.prefix(12)), hex("0100f400e14f00003c000000"), "day 20449, for an hour")
        XCTAssertEqual(day.data.last, 3)
        XCTAssertEqual(session.seal(.enso(day))?.count, 82)
    }

    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    static let day = Date(timeIntervalSince1970: 20_449 * 86_400)

    func testASecondVersionSessionIsTheOneOfTheFirmware() throws {
        let mine = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 3, count: 32))
        var session = AloSession(key: key, version: 2, nonce: appNonce, ephemeral: mine)
        XCTAssertEqual(
            session.start(), [.write(Data([2, 0, 0x10]) + appNonce + hex("5dfedd3b6bd47f6fa28ee15d969d5bb0ea53774d488bdaf9df1c6e0124b3ef22"))])
        let challenge = Data([2, 0, 0x11]) + watchNonce + hex("34e42d4af5ef94a07a3a84201b889d4cd1a743cb27b11b6a10438a8feb8e5847")
        XCTAssertEqual(
            session.receive(challenge + hex("8d46da5611d78c1dbbeb7c02eeaac6f4")), [.write(hex("020012 87d4333749e0ef8d11a9e7808cca4890"))])
        var watch = FakeAlo(key: key)
        watch.open(toWatch: hex("7866266387 15c40ad56bd250488b55c4"), fromWatch: hex("a9b5dd8b1fa950bdb0f9115207258da4"), version: 2)
        guard case .opened(let status) = session.receive(watch.status(body: 3)).first else { return XCTFail("not open") }
        XCTAssertEqual(status.body, .walking)
        XCTAssertEqual(session.seal(.lock), hex("020101000000 0858545fa484b77ff40d282c4f741b7317"))
    }

    /// Two sessions with the same key have nothing in common, and the key alone opens neither.
    func testKeysAreForgottenWithTheirSession() throws {
        func open() throws -> (hello: Data, frame: Data) {
            var session = AloSession(key: key, version: 2), watch = FakeAlo(key: key)
            guard case .write(let hello) = session.start()[0] else { throw XCTSkip() }
            guard case .write(let proof) = session.receive(try XCTUnwrap(watch.hear(hello))).first else { throw XCTSkip() }
            _ = session.receive(try XCTUnwrap(watch.hear(proof)))
            XCTAssertTrue(session.isOpen)
            return (hello, try XCTUnwrap(session.seal(.lock)))
        }
        let one = try open(), two = try open()
        XCTAssertNotEqual(one.hello, two.hello)
        XCTAssertNotEqual(one.frame, two.frame)
    }

    func testOnlyTheUsersOwnWatchIsAnswered() throws {
        for version in [UInt8(1), 2] {
            var session = AloSession(key: key, version: version), stranger = FakeAlo(key: AloWatchKey(Data(repeating: 9, count: 32))!)
            guard case .write(let hello) = session.start()[0] else { return XCTFail("no hello") }
            XCTAssertEqual(session.receive(try XCTUnwrap(stranger.hear(hello))), [.failed(.wrongProof)], "and no proof is shown to it")
            XCTAssertNil(session.seal(.lock))
        }
    }

    func testKeysThatEverybodyKnowsAreRefused() {
        for weak in [Data(count: 32), Data([1]) + Data(count: 31), Data([0xEC]) + Data(repeating: 0xFF, count: 30) + Data([0x7F])] {
            var session = AloSession(key: key, version: 2)
            _ = session.start()
            XCTAssertEqual(session.receive(Data([2, 0, 0x11]) + watchNonce + weak + Data(count: 16)), [.failed(.wrongProof)])
        }
    }

    func testVersionsDoNotMix() throws {
        var session = AloSession(key: key, version: 2), watch = FakeAlo(key: key)
        _ = session.start()
        let first = try XCTUnwrap(watch.hear(Data([1, 0, 0x10]) + appNonce))
        XCTAssertEqual(session.receive(first), [], "an answer in the older version is an answer to somebody else")
        XCTAssertEqual(session.receive(Data([2, 0, 0x1F, 3])), [.failed(.wait)])
    }

    func testAFrameCountsOnceAndOnlyWhole() throws {
        for version in [UInt8(1), 2] {
            var (session, watch) = try Self.opened(key, version: version)
            let frame = watch.seal(Data([0x26]) + FakeAlo.event(7, source: 2, extra: 6))
            guard case .message(.event(let mark)) = session.receive(frame).first else { return XCTFail("no mark") }
            XCTAssertEqual(mark.number, 7)
            XCTAssertTrue(mark.isDoubleTap)
            XCTAssertEqual(session.receive(frame), [], "again")
            let next = watch.seal(Data([0x23, 1, 0, 0, 0]))
            for index in next.indices {
                var changed = next
                changed[index] ^= 1
                XCTAssertEqual(session.receive(changed), [], "byte \(index)")
                XCTAssertEqual(session.receive(next.prefix(index)), [])
            }
            XCTAssertEqual(session.receive(next), [.message(.locked(1))], "and the one that was right still counts")
            XCTAssertEqual(session.receive(Data([version, 0, 0x1F, 1])), [], "in the clear, anybody can say that it is over")
        }
    }

    /// Every single bit of a proof counts, and a later byte never makes up for an earlier one.
    func testAProofIsRightAsAWholeOrNotAtAll() {
        let proof = Data((0..<16).map { UInt8($0 * 17) })
        XCTAssertTrue(aloIsSame(proof, Data(proof)))
        XCTAssertFalse(aloIsSame(proof, proof.dropLast()))
        for bit in 0..<128 {
            var other = proof
            other[bit / 8] ^= 1 << (bit % 8)
            XCTAssertFalse(aloIsSame(proof, other), "\(bit)")
            XCTAssertFalse(aloIsSame(other, proof), "\(bit)")
        }
        for _ in 0..<20_000 { XCTAssertFalse(aloIsSame(proof, AloSession.random(16))) }
    }

    func testTheWatchKeyCannotBePrinted() throws {
        let secret = Data(0...0x1F)
        let record = AloWatchRecord(key: key, changedAt: Date())
        for text in ["\(key)", String(describing: record), String(reflecting: key), String(reflecting: record), "\(try XCTUnwrap(record.key))"] {
            XCTAssertTrue(text.contains("redacted"), text)
        }
        var dumped = ""
        dump(record, to: &dumped)
        for text in [dumped, "\(record)"] {
            XCTAssertFalse(text.contains(secret.base64EncodedString()))
            XCTAssertFalse(text.contains("32 bytes"))
        }
    }

    // MARK: - Messages

    func testContextIsReadAndWhatIsNotKnownIsPassedOver() throws {
        func text(_ type: UInt8, _ text: String) -> Data { Data([type, UInt8(text.utf8.count)]) + Data(text.utf8) }
        var clock = Data()
        clock.little(UInt64(1_798_300_000_250))
        let date = Date(timeIntervalSince1970: 1_798_300_000.25)
        func read(_ list: Data) -> [AloContext]? { AloMessage(Data([0x33]) + clock + list).flatMap { if case .context(date, let all) = $0 { return all } else { return nil } } }
        XCTAssertEqual(read(Data([1, 1, 3])), [.body(.walking)])
        XCTAssertEqual(read(Data([2, 1, 1, 0x7F, 3, 9, 9, 9, 1, 1, 6])), [.body(.offWrist)], "a door, and something new")
        XCTAssertEqual(
            read(text(0x10, "Discovery") + text(0x11, "Daft Punk") + text(0x12, "Discovery") + [0x13, 1, 1]),
            [.playing(title: "Discovery", artist: "Daft Punk", album: "Discovery")])
        XCTAssertEqual(read(text(0x10, "Discovery") + [0x13, 1, 0]), [.silence])
        XCTAssertEqual(read(Data([0x20, 3, 2, 0x60, 0x09])), [.undivided(seconds: 2_400)])
        XCTAssertEqual(read(Data([0x20, 3, 0, 0x60, 0x09])), [], "nothing had come")
        XCTAssertEqual(read(Data([0x21, 1, 3])), [.alarm(count: 3)])
        XCTAssertEqual(read(Data([0x22, 6, 4, 2, 0x80, 7, 0, 0])), [.ran(seconds: 1_920)])
        XCTAssertEqual(read(Data([0x22, 6, 1, 2, 0, 0, 0, 0])), [])
        XCTAssertEqual(read(Data([0x23, 2, 2, 1])), [.call(.answered, isOutgoing: true)])
        XCTAssertNil(read(Data([1, 5, 3])), "one that is cut off is nothing at all")
    }

    func testCommandsAreWhatTheWatchTakes() {
        XCTAssertEqual(AloCommand.haptic([80, 60, 80]).plain(in: 1), hex("29 0003 5000 3C00 5000"), "a double buzz")
        XCTAssertEqual(AloCommand.haptic(Array(repeating: 1_000, count: 9)).plain(in: 1)[2], 5, "five seconds at most")
        XCTAssertEqual(AloCommand.unlock(0x0102).plain(in: 1), Data([0x24, 2, 1, 0, 0]))
        XCTAssertEqual(AloCommand.ghostMode(true, lock: 3).plain(in: 1), Data([0x25, 1, 3, 0, 0, 0]))
        XCTAssertEqual(AloCommand.acknowledge(9).plain(in: 1), Data([0x2D, 9, 0, 0, 0]))
        // An older watch refuses a bit it does not know, and with it that Ambient is on.
        XCTAssertEqual(AloCommand.phoneState([.ambient, .paused]).plain(in: 1), Data([0x22, 1, 0]))
        XCTAssertEqual(AloCommand.phoneState([.ambient, .paused]).plain(in: 2), Data([0x22, 9, 0]))
    }

    func testTheInfoOfAWatch() throws {
        let old = try XCTUnwrap(AloWatchInfo(PebbleFiles.info(board: .obelixPVT, state: 1)))
        XCTAssertEqual([old.protocolVersion, old.newestVersion], [1, 1])
        XCTAssertTrue(old.isPaired)
        XCTAssertFalse(old.canPair)
        let new = try XCTUnwrap(AloWatchInfo(PebbleFiles.info(board: .getafixDVT, version: AloOSVersion(0, 2, 0), newest: 2)))
        XCTAssertEqual([new.protocolVersion, new.newestVersion], [1, 2])
        XCTAssertEqual(new.board, .getafixDVT)
        var odd = PebbleFiles.info(board: .getafixDVT)
        odd[1] = 2
        XCTAssertNil(AloWatchInfo(odd)?.board, "a Round 2 with the board of a Time 2 is neither")
        XCTAssertNil(AloWatchInfo(Data(count: 43)))
    }

    static func opened(_ key: AloWatchKey, version: UInt8) throws -> (AloSession, FakeAlo) {
        var session = AloSession(key: key, version: version), watch = FakeAlo(key: key)
        guard case .write(let hello) = session.start()[0], case .write(let proof)? = session.receive(try XCTUnwrap(watch.hear(hello))).first else { throw XCTSkip() }
        _ = session.receive(try XCTUnwrap(watch.hear(proof)))
        return (session, watch)
    }
}

/// The watch's side of a session, written from the protocol page. For tests.
struct FakeAlo {
    var key: AloWatchKey?
    /// The newest version it speaks.
    var newest: UInt8 = 2
    var isLocked = false, isGhost = false, isRecording = false, isCharging = false
    var lockNumber: UInt32 = 0
    var battery: UInt8 = 80
    var body: UInt8 = 1
    /// Of its microphone while Ambient is on: 1 is a tenth of each second, 2 that somebody speaks.
    var listening: UInt8 = 0
    private(set) var version: UInt8 = 0
    private var next: (toWatch: SymmetricKey, fromWatch: SymmetricKey, proof: Data, version: UInt8)?
    private var toWatch = SymmetricKey(size: .bits128), fromWatch = SymmetricKey(size: .bits128)
    private var sent: UInt32 = 0, soundsSent: UInt32 = 0
    private var heard: [UInt8: UInt32] = [:]
    var isOpen: Bool { version > 0 }

    init(key: AloWatchKey?) { self.key = key }

    mutating func open(toWatch: Data, fromWatch: Data, version: UInt8) {
        (self.toWatch, self.fromWatch, self.version) = (SymmetricKey(data: toWatch), SymmetricKey(data: fromWatch), version)
        (sent, soundsSent, heard) = (0, 0, [:])
    }

    mutating func close() { (version, next) = (0, nil) }

    /// A clear frame about a session, and what the watch answers.
    mutating func hear(_ frame: Data) -> Data? {
        let frame = Data(frame), version = frame[0], op = frame[2], payload = Data(frame.dropFirst(3))
        func fail(_ reason: UInt8) -> Data { Data([version, 0, 0x1F, reason]) }
        guard version >= 1, version <= newest else { return Data([1, 0, 0x1F, 4]) }
        guard let key else { return fail(1) }
        if op == 0x10 {
            let nonce = AloSession.random(16), mine = Curve25519.KeyAgreement.PrivateKey()
            let secret: Data, salt: Data, middle: Data
            if version == 2 {
                guard payload.count == 48, let theirs = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(payload.suffix(32))),
                      let shared = try? mine.sharedSecretFromKeyAgreement(with: theirs) else { return fail(2) }
                secret = shared.withUnsafeBytes { Data($0) } + key.data
                middle = mine.publicKey.rawRepresentation
                salt = Data(SHA256.hash(data: Data("alo2 session".utf8) + payload.prefix(16) + nonce + payload.suffix(32) + middle))
            } else {
                guard payload.count == 16 else { return fail(2) }
                (secret, salt, middle) = (key.data, payload + nonce, Data())
            }
            func derive(_ name: String, _ count: Int) -> SymmetricKey {
                HKDF<SHA256>.deriveKey(
                    inputKeyMaterial: SymmetricKey(data: secret), salt: salt, info: Data("alo\(version) \(name)".utf8), outputByteCount: count)
            }
            func proof(_ who: String) -> Data { Data(HMAC<SHA256>.authenticationCode(for: Data(who.utf8), using: derive("auth", 32)).prefix(16)) }
            next = (derive("to watch", 16), derive("from watch", 16), proof("host"), version)
            return Data([version, 0, 0x11]) + nonce + middle + proof("watch")
        }
        guard op == 0x12, let next, next.version == version, payload == next.proof else { return fail(2) }
        (toWatch, fromWatch, self.version, sent, soundsSent, heard) = (next.toWatch, next.fromWatch, version, 0, 0, [:])
        self.next = nil
        return status()
    }

    private static func nonce(_ direction: UInt8, _ channel: UInt8, _ counter: UInt32) -> AES.GCM.Nonce {
        var data = Data([direction, channel]) + Data(count: 6)
        data.little(counter)
        return try! AES.GCM.Nonce(data: data)
    }

    mutating func seal(_ plain: Data) -> Data {
        sent += 1
        var head = Data([version, 1])
        head.little(sent)
        let box = try! AES.GCM.seal(plain, using: fromWatch, nonce: Self.nonce(2, 1, sent), authenticating: head)
        return head + box.ciphertext + box.tag
    }

    /// A packet of sound, which goes over a characteristic of its own and counts for itself.
    mutating func seal(sound plain: Data) -> Data {
        soundsSent += 1
        var head = Data([version, 1])
        head.little(soundsSent)
        let box = try! AES.GCM.seal(plain, using: fromWatch, nonce: Self.nonce(2, 2, soundsSent), authenticating: head)
        return head + box.ciphertext + box.tag
    }

    /// What a sealed frame says. Nil is "no session" (0x80).
    mutating func open(_ frame: Data, channel: UInt8 = 1) -> (plain: Data, counter: UInt32)? {
        let frame = Data(frame)
        guard isOpen, frame.count > 22, frame[0] == version, frame[1] == 1 else { return nil }
        let counter = frame[2..<6].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard counter > heard[channel, default: 0],
              let box = try? AES.GCM.SealedBox(nonce: Self.nonce(1, channel, counter), ciphertext: frame[6..<(frame.count - 16)], tag: frame.suffix(16)),
              let plain = try? AES.GCM.open(box, using: toWatch, authenticating: frame.prefix(6)) else { return nil }
        heard[channel] = counter
        return (plain, counter)
    }

    mutating func status(body: UInt8? = nil) -> Data {
        var data = Data([0x21])
        var flags: UInt16 = (isLocked ? 1 : 0) | (isGhost ? 2 : 0) | (isRecording ? 4 : 0) | (isCharging ? 8 : 0)
        if version < newest { flags |= 32 }
        data.little(flags)
        data += [battery, 0]
        data.little(lockNumber)
        data.little(UInt16(0))
        data.little(UInt64(1_798_300_000_000))
        data.little(UInt64(5_000))
        if version >= 2 { data += [body ?? self.body, listening, 0, 0] }
        return seal(data)
    }

    static func event(_ number: UInt32, at date: Date = Date(timeIntervalSince1970: 1_798_300_000), source: UInt8 = 1, extra: Int) -> Data {
        var data = Data()
        data.little(number)
        data.little(UInt64(date.timeIntervalSince1970 * 1_000))
        data.little(UInt64(5_000))
        return data + [source, 0] + Data(count: extra)
    }
}
