import CryptoKit
import XCTest
#if canImport(YapWatch)
@testable import YapCore
@testable import YapWatch
#else
@testable import yap_helper
#endif

/// The sound of a watch, from its Speex to samples, and what is made of it on the way.
final class AloAudioTests: XCTestCase {
    /// 1.2 seconds from the encoder of alo os: the Speex of its `third_party/speex` in fixed point, wideband, with the
    /// settings of `voice_speex.c` (quality 6, complexity 1, 9800 bit/s). Each frame with its length before it. What went
    /// in is `original`, which nobody said.
    static let speex = Data(base64Encoded: """
        GR+8roAAOc5wABznOCgOc5IGcBFZk7cAAAcZH7yvFlA5yIsoHOc5lCSC4sZBuOWTgQAABxkfvK9dnD3Kd0gcfCf4iXOcyg3p8ZOAAAAHGR+8r3ZEOc6DIi2nOZEOdgMFLx1O
        k7YAAAcZH7yvlkQ7S3MiHOc7po9bnMtHDmuTtgAABxkfvK+epznOcyIJqKumjnOSyWeRzpOGAAAHGR+8r66aOdhbI7LnOZaY0tzLBznCk5YAAAcZH7yvvpc9znMiHc2KCMIa
        nMlsQW6TgAAABxkfvK+umi3OyyWtpTul2T4iyeK5zpOAAAAHGR+8r66KE0PLJYLnb6KCy5zL5zt5k7IAAAcZH7yvmDF6ynMlt6yHoY5znMvlOc6TtgAABxkfvK+OhmXDtBi9
        ZTujhNZd0uc5zpO2AAAHGR+8r3ZfKc5zJZzpvgxeGpzJZwhuk6EAAAcZH7yvPo4Jzrspuak5k851AsnnOc6TtgAABxkfvK8GTyhZd08c5w+nknOd0Ac6mZO2AAAHGR6dZkgA
        ospwnhKjoADOc5wCBbnOk7YAAAcZHp1mAAA5znAAHOc4AA5znAAHOc6TtgAABxkenWYAADnOcAAc5zgADnOcAAc5zpO2AAAHGR6dZgAAOc5wABznOAAOc5wABznOk7YAAAcZ
        Hp1mAAA5znAAHOc4AA5znAAHOc6TtgAABxkfvK6QADnOcAAc5zgADnOSBnARWZO3AAAHGR+8rxZwOciLOBznOYykgsLGRzjlk4EAAAcZH7yvXY09yndIHHwn+MlznMod6nGT
        gAAABxkfvK92RDnOUyIelzmRDnTEyOE5zpO2AAAHGR+8r5ZaE0t3SRznF6XWW53TRx8Rk7YAAAcZH7yvllo4bnMtcfGFlo5zi9NXkc6ThgAABxkfvK+mRDnYWyOE5zmS2NRV
        00c5wpOWAAAHGR+8r7ZLPW53S5w8LZYZc53TQkAuk4AAAAcZH7yvpktlx8siOOc5ks501s1iuc6TgAAABxkfvK+ulxIZj00c5xWRHJucyWc6YpOyAAAHGR+8r5gxesp3Qx2H
        GZfOc6jL7TnZk7YAAAcZH7yvhks503MnhOc5ksTjndLnOc6TtgAABxkfvK92S2hOd0cc6g4MXrKd0cdpzpOhAAAHGR+8rz6OZc7bKb9XOZPOdRXRw7nOk7YAAAcZH7yvDp7e
        A3dPMucNl4LLnMvHOc6TtgAABxkenWZGXsXucJ4yh2QBTnOcAAc5zpO2AAAHGR6dZgAAOc5wABznOAAOc5wABznOk7YAAAcZHp1mAAA5znAAHOc4AA5znAAHOc6TtgAABxke
        nWYAADnOcAAc5zgADnOcAAc5zpO2AAAHGR6dZgAAOc5wABznOAAOc5wABznOk7YAAAcZH7yukAA5znAAHOc4AA5zkgZwEVmTtwAABxkfvK8WcDnIizgc5zmMpILCxkc45ZOB
        AAAHGR+8r12NPcp3SBx8J/jJc5zKHepxk4AAAAcZH7yvdkQ5zlMiHpc5kQ50xMjhOc6TtgAABxkfvK+WWhNLd0kc5xel1lud00cfEZO2AAAHGR+8r5ZaOG5zLXHxhZaOc4vT
        V5HOk4YAAAcZH7yvpkQ52FsjhOc5ktjUVdNHOcKTlgAABxkfvK+2Sz1ud0ucPC2WGXOd00JALpOAAAAHGR+8r6ZLZcfLIjjnOZLOdNbNYrnOk4AAAAcZH7yvrpcSGY9NHOcV
        kRybnMlnOmKTsgAABxkfvK+YMXrKd0MdhxmXznOoy+052ZO2AAAHGR+8r4ZLOdNzJ4TnOZLE453S5znOk7YAAAcZH7yvdktoTndHHOoODF6yndHHac6ToQAABxkfvK8+jmXO
        2ym/VzmTznUV0cO5zpO2AAAHGR+8rw6e3gN3TzLnDZeCy5zLxznOk7YAAAcZHp1mRl7F7nCeModkAU5znAAHOc6TtgAABxkenWYAADnOcAAc5zgADnOcAAc5zpO2AAAHGR6d
        ZgAAOc5wABznOAAOc5wABznOk7YAAAcZHp1mAAA5znAAHOc4AA5znAAHOc6TtgAABxkenWYAADnOcAAc5zgADnOcAAc5zpO2AAAH
        """.filter { !$0.isWhitespace })!

    static let original: [Float] = (0..<(60 * 320)).map { index in
        let time = Double(index) / 16_000, beat = time.truncatingRemainder(dividingBy: 0.4)
        guard beat < 0.3 else { return 0 }
        let loudness = pow(max(0, sin(.pi * beat / 0.3)), 2)
        let voice = (1...30).reduce(0.0) { sum, harmonic in
            let pitch = Double(harmonic) * 120
            let strength = [(500.0, 250.0, 1.0), (1_500, 300, 0.5), (2_500, 400, 0.25)].reduce(0.0) { $0 + $1.2 * exp(-pow((pitch - $1.0) / $1.1, 2)) }
            return sum + strength * sin(2 * .pi * pitch * time)
        }
        return Float((4_000 * loudness * voice).rounded() / 32_768)
    }

    static let frames: [Data] = {
        var reader = AloByteReader(speex), frames: [Data] = []
        while let length = try? reader.byte(), let frame = try? reader.bytes(Int(length)) { frames.append(frame) }
        return frames
    }()

    static func packet(_ recording: UInt16, first: Int, _ frames: [Data]) -> Data {
        var data = Data()
        data.little(recording)
        data.little(UInt32(first))
        data += [UInt8(frames.count)]
        for frame in frames { data += [UInt8(frame.count)] + frame }
        return data
    }

    private func recording(_ kind: AloRecording.Kind = .jot, _ number: UInt16 = 7) -> AloRecording {
        AloRecording(number: number, kind: kind, startedAt: Date(timeIntervalSince1970: 1_798_300_000))
    }

    /// How alike two sounds are, from -1 to 1. A codec answers late: by `delay` samples.
    private func likeness(_ one: [Float], _ other: [Float], delay: Int) -> Float {
        let count = min(one.count, other.count - delay)
        var (product, a, b) = (Float(0), Float(0), Float(0))
        for index in 0..<count {
            product += one[index] * other[index + delay]
            a += one[index] * one[index]
            b += other[index + delay] * other[index + delay]
        }
        return product / (a * b).squareRoot()
    }

    // MARK: - Speex

    func testWhatTheWatchEncodedSoundsLikeWhatWentIn() throws {
        XCTAssertEqual(Self.frames.count, 60)
        XCTAssertEqual(Set(Self.frames.map(\.count)), [25], "10 kbit/s")
        var stream = try XCTUnwrap(AloAudioStream(recording())), samples: [Float] = []
        for first in stride(from: 0, to: 60, by: 3) {
            let packet = try XCTUnwrap(AloAudioPacket(Self.packet(7, first: first, Array(Self.frames[first..<first + 3]))))
            samples += try XCTUnwrap(stream.take(packet))
        }
        XCTAssertEqual(samples.count, 60 * 320, "20 ms a frame, at 16 kHz")
        XCTAssertEqual(stream.seconds, 1.2, accuracy: 0.0001)
        XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) <= 1 })
        // Where the two are most alike is how late the codec is: always the same, and less than two frames.
        let delay = try XCTUnwrap((0..<640).max { likeness(Self.original, samples, delay: $0) < likeness(Self.original, samples, delay: $1) })
        XCTAssertEqual(delay, 356, accuracy: 8)
        XCTAssertGreaterThan(likeness(Self.original, samples, delay: delay), 0.94)
        XCTAssertGreaterThan(samples.map(abs).max() ?? 0, 0.3, "as loud as it was")
    }

    func testALostPacketLeavesEverythingAfterItInItsPlace() throws {
        func decoded(without lost: Range<Int>) throws -> [Float] {
            var stream = try XCTUnwrap(AloAudioStream(recording())), samples: [Float] = []
            for first in stride(from: 0, to: 60, by: 3) where !lost.contains(first) {
                samples += try XCTUnwrap(stream.take(XCTUnwrap(AloAudioPacket(Self.packet(7, first: first, Array(Self.frames[first..<first + 3]))))))
            }
            return samples
        }
        let whole = try decoded(without: 0..<0), short = try decoded(without: 21..<24), long = try decoded(without: 18..<39)
        XCTAssertEqual(short.count, whole.count)
        XCTAssertEqual(long.count, whole.count)
        XCTAssertEqual(Array(short.prefix(21 * 320)), Array(whole.prefix(21 * 320)))
        XCTAssertTrue(short[(21 * 320)..<(24 * 320)].contains { $0 != 0 }, "made up for")
        XCTAssertTrue(long[(29 * 320)..<(39 * 320)].allSatisfy { $0 == 0 }, "but not for long")
        // The third beat, long after either.
        for one in [short, long] { XCTAssertGreaterThan(likeness(Array(whole.suffix(15 * 320)), Array(one.suffix(15 * 320)), delay: 0), 0.95) }
    }

    func testWhatDoesNotBelongIsNotHeard() throws {
        let frames = Array(Self.frames.prefix(3)), good = Self.packet(7, first: 0, frames)
        XCTAssertEqual(AloAudioPacket(good)?.frames, frames)
        for bad in [Data(), good.prefix(6), good.dropLast(), good + [0], Data([0, 0]) + good.dropFirst(2), Self.packet(7, first: 0, [])] {
            XCTAssertNil(AloAudioPacket(Data(bad)), "\(bad.count)")
        }
        XCTAssertNil(AloAudioPacket(Self.packet(7, first: 0, Array(repeating: Self.frames[0], count: 9))))
        XCTAssertNil(AloAudioPacket(Self.packet(7, first: 0, [Data()])))
        var stream = try XCTUnwrap(AloAudioStream(recording()))
        XCTAssertEqual(stream.take(try XCTUnwrap(AloAudioPacket(good)))?.count, 960)
        XCTAssertNil(stream.take(try XCTUnwrap(AloAudioPacket(Self.packet(8, first: 3, frames)))), "of another recording")
        XCTAssertNil(stream.take(try XCTUnwrap(AloAudioPacket(Self.packet(7, first: 3_004, frames)))), "more than a minute is missing")
        XCTAssertNil(stream.take(try XCTUnwrap(AloAudioPacket(Self.packet(7, first: Int(UInt32.max), frames)))))
        XCTAssertEqual(stream.take(try XCTUnwrap(AloAudioPacket(good))), [], "heard already")
        XCTAssertEqual(stream.take(try XCTUnwrap(AloAudioPacket(Self.packet(7, first: 2, frames))))?.count, 640, "the first of them was")
        XCTAssertEqual(stream.seconds, 0.1, accuracy: 0.0001)
    }

    func testNoiseInPlaceOfFramesIsOnlyNoise() throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<40 {
            let speex = try XCTUnwrap(AloSpeex())
            for _ in 0..<100 {
                let frame = Data((0..<Int.random(in: 1...255, using: &random)).map { _ in UInt8.random(in: .min ... .max, using: &random) })
                let samples = speex.decode(frame)
                XCTAssertEqual(samples.count, 320)
                XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) <= 1 })
            }
        }
    }

    // MARK: - The word that it begins or ends

    static func state(
        _ number: UInt16 = 7, isOn: Bool, reason: UInt8 = 0, kind: UInt8? = 0, codec: [UInt8] = [1, 4], rate: UInt16 = 16_000, samples: UInt16 = 320,
        at date: Date = Date()
    ) -> Data {
        var data = Data()
        data.little(number)
        data += [isOn ? 1 : 0, reason] + codec
        data.little(rate)
        data.little(samples)
        data.little(UInt64(date.timeIntervalSince1970 * 1_000))
        data.little(UInt64(5_000))
        return data + (kind.map { [$0, 0] } ?? [])
    }

    func testOnlySoundThatCanBeReadIsPlayable() throws {
        let state = try AloRecordState(Self.state(isOn: true, at: Date(timeIntervalSince1970: 1_798_300_000)))
        XCTAssertTrue(state.isOn && state.isPlayable)
        XCTAssertEqual(state.kind, .jot)
        XCTAssertEqual(state.clock, Date(timeIntervalSince1970: 1_798_300_000))
        XCTAssertEqual(try AloRecordState(Self.state(isOn: true, kind: 1)).kind, .ambient)
        XCTAssertNil(try AloRecordState(Self.state(isOn: true, kind: 2)).kind)
        XCTAssertEqual(Self.state(isOn: true, kind: nil).count, 26)
        XCTAssertEqual(Self.state(isOn: true).count, 28)
        XCTAssertEqual(try AloRecordState(Self.state(isOn: true, kind: nil)).kind, .jot, "from a session of version 1")
        for other in [
            Self.state(0, isOn: true), Self.state(isOn: true, codec: [2, 4]), Self.state(isOn: true, codec: [1, 5]), Self.state(isOn: true, rate: 8_000),
            Self.state(isOn: true, samples: 160),
        ] { XCTAssertFalse(try AloRecordState(other).isPlayable) }
        XCTAssertThrowsError(try AloRecordState(Self.state(isOn: true, kind: nil).dropLast()))
    }

    func testWhichOnesAreKept() throws {
        let kept = try (0...12).filter { try AloRecordState(Self.state(isOn: false, reason: UInt8($0))).end?.isKept ?? false }
        // Privacy Lock, Ghost Mode and a flick have it go, and so does a reason this app does not know.
        XCTAssertEqual(kept, [1, 2, 5, 6, 8, 9])
    }

    // MARK: - What the wearer says into it

    @MainActor private final class Desk {
        let jots = AloJots()
        var mayKeep = true, turn = 0, words: String? = "two lemons", kept: [(String, DateInterval)] = [], asked = 0, done = 0, lost = 0
        var reading: CheckedContinuation<Void, Never>?, waits = false

        init() {
            jots.settles = 0
            jots.mayKeep = { [unowned self] in self.mayKeep }
            jots.turn = { [unowned self] in self.turn }
            jots.keep = { [unowned self] in self.kept.append(($0, $1)) }
            jots.done = { [unowned self] in self.done += 1 }
            jots.lost = { [unowned self] in self.lost += 1 }
            jots.read = { [unowned self] _ in
                self.asked += 1
                if self.waits { await withCheckedContinuation { self.reading = $0 } }
                return self.words
            }
        }

        func say(_ seconds: Double = 2) { jots.heard([Float](repeating: 0.1, count: Int(seconds * 16_000))) }

        func settle(_ isSo: () -> Bool = { false }) async {
            for _ in 0..<60 where !isSo() { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }

    @MainActor func testAJotIsReadAndKeptWithTheTimeItWasSaid() async throws {
        let desk = Desk()
        desk.jots.began(recording())
        desk.say()
        desk.say(1)
        desk.jots.ended(isKept: true)
        XCTAssertTrue(desk.jots.isReading)
        await desk.settle { desk.done == 1 }
        XCTAssertEqual(desk.kept.first?.0, "two lemons")
        XCTAssertEqual(desk.kept.first?.1, DateInterval(start: recording().startedAt, duration: 3))
        XCTAssertFalse(desk.jots.isReading)
        // A touch by mistake, one that the watch says is to go, and one with nothing in it.
        desk.jots.began(recording())
        desk.say(0.4)
        desk.jots.ended(isKept: true)
        desk.jots.began(recording())
        desk.say()
        desk.jots.ended(isKept: false)
        XCTAssertEqual(desk.asked, 1)
        XCTAssertEqual(desk.lost, 0, "none of which anybody expects to find")
        desk.words = "  "
        desk.jots.began(recording())
        desk.say()
        desk.jots.ended(isKept: true)
        await desk.settle { desk.done == 2 }
        XCTAssertEqual(desk.kept.count, 1)
        XCTAssertEqual(desk.lost, 1, "the wearer is told")
    }

    @MainActor func testAJotDoesNotSurviveALockAtAnyPointOfTheWay() async throws {
        // While it is said, also when the lock is off again by the end of it.
        var desk = Desk()
        desk.jots.began(recording())
        desk.say()
        (desk.mayKeep, desk.turn) = (false, 1)
        desk.say()
        desk.mayKeep = true
        desk.say()
        desk.jots.ended(isKept: true)
        await desk.settle()
        XCTAssertEqual(desk.asked, 0, "it was not even read")
        // And while it is read.
        for isLockedStill in [true, false] {
            desk = Desk()
            desk.waits = true
            desk.jots.began(recording())
            desk.say()
            desk.jots.ended(isKept: true)
            await desk.settle { desk.reading != nil }
            (desk.mayKeep, desk.turn) = (!isLockedStill, isLockedStill ? 0 : 1)
            desk.reading?.resume()
            await desk.settle()
            XCTAssertEqual(desk.asked, 1)
            XCTAssertTrue(desk.kept.isEmpty)
            XCTAssertEqual(desk.lost, 0)
        }
        desk = Desk()
        desk.waits = true
        desk.jots.began(recording())
        desk.say()
        desk.jots.ended(isKept: true)
        await desk.settle { desk.reading != nil }
        desk.jots.drop()
        desk.reading?.resume()
        await desk.settle()
        XCTAssertTrue(desk.kept.isEmpty)
    }

    @MainActor func testAStrikeReachesAJotThatIsNotWrittenDownYet() async throws {
        let desk = Desk(), start = recording().startedAt
        desk.waits = true
        desk.jots.began(recording())
        desk.say()
        desk.jots.ended(isKept: true)
        await desk.settle { desk.reading != nil }
        desk.jots.strike(from: start.addingTimeInterval(1), to: start.addingTimeInterval(61))
        desk.reading?.resume()
        await desk.settle()
        XCTAssertTrue(desk.kept.isEmpty)
        // One that is still being said goes on without what was struck.
        desk.waits = false
        desk.jots.began(recording())
        desk.say(5)
        desk.jots.strike(from: start.addingTimeInterval(-60), to: start.addingTimeInterval(5))
        desk.say(3)
        desk.jots.ended(isKept: true)
        await desk.settle { !desk.kept.isEmpty }
        XCTAssertEqual(desk.kept.map(\.1), [DateInterval(start: start.addingTimeInterval(5), duration: 3)])
        // And one from another time is left alone.
        desk.waits = true
        desk.reading = nil
        desk.jots.began(recording())
        desk.say()
        desk.jots.ended(isKept: true)
        await desk.settle { desk.reading != nil }
        desk.jots.strike(from: start.addingTimeInterval(-120), to: start.addingTimeInterval(-60))
        desk.reading?.resume()
        await desk.settle { desk.kept.count == 2 }
        XCTAssertEqual(desk.kept.count, 2)
    }

    // MARK: - Who made it

    /// The list and the signature of alo os 0.2.0, as `scripts/sign-alo-os-manifest.swift` wrote it.
    static let sums = """
        3d574dea1bc9b6ce0cf513efb5187036093d71b020d9b7ca6a357756092e2bba  normal_getafix_dvt2_v4.48.0-alo-os-0.2.0-dirty.pbz
        bf6c0d39fae2da401d6772b50ed61aedbf19e5be45a9c7322f685aa21dc83ae9  normal_getafix_dvt_v4.48.0-alo-os-0.2.0-dirty.pbz
        be5f947d0a0ef7effd2d66febbb9049ccc325e221dae30d704c93fdfeb4b8a27  normal_obelix_pvt2_v4.48.0-alo-os-0.2.0-dirty.pbz
        4d8f08023400f54dbc12bcb68246a74fb07649d44a1caec112b526ead87da873  normal_obelix_pvt_v4.48.0-alo-os-0.2.0-dirty.pbz
        6e7a03bf1f08b911387ef20b1e07dbb4b4100be0700c0ba4613d2bd124c5c163  slots/normal_getafix_dvt2_v4.48.0-alo-os-0.2.0-dirty_slot0.pbz
        7162bada9010331370ad7a9b97139fd78ec62dfce512bc129e15c11f63ba797b  slots/normal_getafix_dvt2_v4.48.0-alo-os-0.2.0-dirty_slot1.pbz
        5a504eff180fd0a7626dc8f82c37f8d2f3be19c956297a37fd5bb06b757fe69d  slots/normal_getafix_dvt_v4.48.0-alo-os-0.2.0-dirty_slot0.pbz
        a79a0cbf14f8536029d105902abc9a88357dc079e2df3885d7eb8c14db77a30f  slots/normal_getafix_dvt_v4.48.0-alo-os-0.2.0-dirty_slot1.pbz
        19e7b26909c52f9d8c3b5d979ee9a9787fb109a368fe2a85448b300a4961c5b0  slots/normal_obelix_pvt2_v4.48.0-alo-os-0.2.0-dirty_slot0.pbz
        b928beb789f8e9056fd8c1d3042f20dbede9b28d30a55a88c2c49a7c325e1810  slots/normal_obelix_pvt2_v4.48.0-alo-os-0.2.0-dirty_slot1.pbz
        9a95f027967b78a74b687eda10ff608133ec20aab5d7b9e1e610b641742ea1d2  slots/normal_obelix_pvt_v4.48.0-alo-os-0.2.0-dirty_slot0.pbz
        e432e6941c0cc05d21754157f632b04eb6f09df02cb2d4fb4874166aa8d250c0  slots/normal_obelix_pvt_v4.48.0-alo-os-0.2.0-dirty_slot1.pbz

        """
    static let signature = AloSessionTests.hex("86ae384268b3342795c51b4eafb925ff0c588fb0ff03d2776a15958e50454717c4f1b35b48910c60d6534d063af00ded33d8e831ccabf2dedffd497ce8ae410a")

    func testTheReleaseOfAloOSIsSignedWithTheKeyInTheApp() throws {
        let sums = Data(Self.sums.utf8)
        XCTAssertEqual(sums.count, 1_488)
        XCTAssertTrue(AloReleaseKey.alo.hasSigned(sums, Self.signature))
        for board in AloWatchBoard.allCases {
            let release = try XCTUnwrap(AloRelease(sums: Self.sums, board: board), board.name)
            XCTAssertEqual(release.version, AloOSVersion(0, 2, 0))
            XCTAssertEqual(release.name, "normal_\(board.hardware)_v4.48.0-alo-os-0.2.0-dirty.pbz")
        }
    }

    func testNothingElseIsSigned() throws {
        let sums = Data(Self.sums.utf8), signature = Self.signature, key = AloReleaseKey.alo
        for index in stride(from: 0, to: sums.count, by: 97) {
            var other = sums
            other[index] ^= 1
            XCTAssertFalse(key.hasSigned(other, signature), "\(index)")
        }
        for index in 0..<64 {
            var other = signature
            other[index] ^= 0x10
            XCTAssertFalse(key.hasSigned(sums, other), "\(index)")
        }
        XCTAssertFalse(key.hasSigned(sums + [0x0A], signature))
        XCTAssertFalse(key.hasSigned(sums.dropLast(), signature))
        for other in [Data(), Data(count: 64), signature.dropLast(), signature + [0], Data(signature.base64EncodedString().utf8)] {
            XCTAssertFalse(key.hasSigned(sums, Data(other)), "\(other.count)")
        }
        XCTAssertFalse(key.hasSigned(Data(), signature))
        // Somebody else's key, and no key at all.
        let stranger = Curve25519.Signing.PrivateKey()
        XCTAssertFalse(key.hasSigned(sums, try stranger.signature(for: sums)))
        XCTAssertTrue(AloReleaseKey(stranger.publicKey).hasSigned(sums, try stranger.signature(for: sums)))
        for hex in ["", "00", String(repeating: "g", count: 64), String(repeating: "a", count: 66)] {
            XCTAssertFalse(AloReleaseKey(hex: hex).hasSigned(sums, signature), hex)
        }
    }

    private final class Shelf: @unchecked Sendable {
        var files: [String: Data] = [:], asked: [String] = []
    }

    /// Before a name on the list is believed, and before any firmware is fetched.
    func testAListWithoutItsSignatureIsNotRead() async throws {
        let sums = Data(Self.sums.utf8), shelf = Shelf()
        let feed = AloReleaseFeed(isLocked: { false }) { url, limit in
            shelf.asked.append(url.lastPathComponent)
            guard let file = shelf.files[url.lastPathComponent] else { throw AloReleaseFeed.Failure.nothingThere }
            guard file.count <= limit else { throw AloReleaseFeed.Failure.wrongFile }
            return file
        }
        func latest() async -> AloReleaseFeed.Failure? {
            do { _ = try await feed.latest(for: .getafixDVT2) } catch { return error as? AloReleaseFeed.Failure }
            return nil
        }
        shelf.files = ["SHA256SUMS": sums, "SHA256SUMS.sig": Self.signature]
        var failure = await latest()
        XCTAssertNil(failure)
        var other = Self.signature
        other[3] ^= 1
        for signature in [nil, other, Data(), Self.signature + [0], Data(Self.signature.base64EncodedString().utf8)] {
            shelf.files["SHA256SUMS.sig"] = signature
            failure = await latest()
            XCTAssertEqual(failure, .notSigned, "\(signature?.count ?? -1)")
        }
        shelf.files = ["SHA256SUMS": Data(Self.sums.replacingOccurrences(of: "3d574dea", with: "3d574deb").utf8), "SHA256SUMS.sig": Self.signature]
        failure = await latest()
        XCTAssertEqual(failure, .notSigned)
        shelf.files = ["SHA256SUMS.sig": Self.signature]
        failure = await latest()
        XCTAssertEqual(failure, .nothingThere)
        XCTAssertFalse(shelf.asked.contains { $0.hasSuffix(".pbz") })
    }
}
