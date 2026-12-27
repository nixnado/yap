import AppKit
import CoreGraphics
import ImageIO
import Metal
import XCTest
import simd
@testable import yap_helper

/// The trainer on a room that is made up here, so that what should come out is known: a box with a pattern on its walls.
final class SpaceSplatTrainerTests: XCTestCase {
    private static let half = SIMD3<Float>(1.5, 1.1, 1.8)

    // MARK: What it turns away

    func testWhatIsNotAScanIsTurnedAway() throws {
        try needsMetal()
        for data in [Data(), Data("YSCN".utf8), Data(repeating: 7, count: 4_096), Data("YSCN".utf8) + Data(repeating: 0xFF, count: 64)] {
            XCTAssertThrowsError(try SpaceSplatTrainer.train(yapscan: data)) { XCTAssertEqual($0 as? SpaceSplatTrainer.Failure, .invalidBundle) }
        }
    }

    func testOneFrameIsNotEnough() throws {
        try needsMetal()
        let scan = try scan(cameras: Self.cameras(1))
        XCTAssertThrowsError(try SpaceSplatTrainer.train(yapscan: scan)) { XCTAssertEqual($0 as? SpaceSplatTrainer.Failure, .tooFewFrames) }
    }

    /// The bundle comes over the network: whatever its manifest says must not be read past the end, or make a crash.
    func testAManifestThatLiesOnlyLosesItsFrames() throws {
        try needsMetal()
        let good = try scan(cameras: Self.cameras(3))
        for (key, value) in [
            ("rgbOffset", Int.max / 2), ("rgbOffset", -5), ("rgbLength", Int.max / 2), ("depthOffset", 1 << 40), ("depthLength", -1),
            ("depthWidth", Int.max / 2), ("depthWidth", 3), ("sourceWidth", 0), ("cameraToWorld", [Double]()), ("intrinsics", [1.0]),
            ("cameraToWorld", [Double](repeating: 0, count: 16)), ("intrinsics", [Double](repeating: 0, count: 9))
        ] as [(String, Any)] {
            let bad = try edit(good) { $0[key] = value }
            XCTAssertThrowsError(try SpaceSplatTrainer.train(yapscan: bad, config: Self.small), "\(key) = \(value)") {
                XCTAssertEqual($0 as? SpaceSplatTrainer.Failure, .tooFewFrames, "\(key) = \(value)")
            }
        }
    }

    func testABundleThatIsBrokenAllOverIsNotMadeARoomOf() throws {
        try needsMetal()
        let good = try scan(cameras: Self.cameras(10))
        let cut: (inout [String: Any]) -> Void = { $0["depthLength"] = 5 }
        XCTAssertEqual(try SpaceSplatTrainer.train(yapscan: try edit(good, only: [3], cut), config: Self.brief).framesUsed, 9, "one is no harm")
        for broken in [[2, 7], [0, 1, 2, 3, 4, 5, 6, 7]] {
            fails(.invalidBundle, "\(broken.count) of 10 are broken") { try SpaceSplatTrainer.train(yapscan: try self.edit(good, only: broken, cut), config: Self.small) }
        }
        fails(.tooFewFrames, "nine of 10") { try SpaceSplatTrainer.train(yapscan: try self.edit(good, only: Array(0..<9), cut), config: Self.small) }
        // Says that its photos are smaller than they are.
        fails(.tooFewFrames, "photos") { try SpaceSplatTrainer.train(yapscan: try self.edit(good) { $0["rgbWidth"] = 80 }, config: Self.small) }
        fails(.invalidBundle, "no size") { try SpaceSplatTrainer.train(yapscan: try self.edit(good) { $0["rgbWidth"] = Int.max }, config: Self.small) }
        for count in [0, 9, 11, -1] {
            fails(.invalidBundle, "says \(count) frames") { try SpaceSplatTrainer.train(yapscan: try self.edit(good, says: count) { _ in }, config: Self.small) }
        }
        fails(.invalidBundle, "more frames than a recorder writes") {
            try SpaceSplatTrainer.train(yapscan: try self.edit(good, times: 25) { _ in }, config: Self.small)
        }
        // Not one of them is opened.
        let opened = Counter()
        for (why, scan) in [
            ("too many frames", try edit(good, times: 25) { _ in }),
            ("too long a manifest", try edit(good, only: [0]) { $0["trackingState"] = String(repeating: "x", count: YapScanCapture.maxManifestBytes) }),
        ] {
            fails(.invalidBundle, why) { try SpaceSplatTrainer.train(yapscan: scan, config: Self.small, surroundings: .init(reached: { _ in opened.next() })) }
            XCTAssertThrowsError(try YapScanCapture.decode(scan), why) { XCTAssertEqual($0 as? YapSpaces.Failure, .malformed, why) }
        }
        XCTAssertEqual(opened.value, 0)
    }

    func testSettingsThatMakeNoSenseAreTurnedAway() throws {
        XCTAssertNoThrow(try SpaceSplatTrainer.Config().validated())
        XCTAssertNoThrow(try Self.small.validated())
        let bad: [(String, (inout SpaceSplatTrainer.Config) -> Void)] = [
            ("no splats", { $0.maxSplats = 0 }), ("less than none", { $0.maxSplats = -1 }), ("too many", { $0.maxSplats = .max }),
            ("more than fit into the file", { $0.maxSplats = SpaceSplatTrainer.mostSplats + 1 }),
            ("none to begin with", { $0.initialSplats = -5 }), ("too many to begin with", { $0.initialSplats = .max }),
            ("no photo", { $0.maxTrainSide = 0 }), ("a huge photo", { $0.maxTrainSide = 1 << 20 }), ("no frames", { $0.maxFrames = 0 }),
            ("no passes", { $0.epochs = 0 }), ("only coarse ones", { $0.coarseEpochs = $0.epochs }), ("fewer than none", { $0.coarseEpochs = -1 }),
            ("no least", { $0.leastPasses = 0 }), ("no voxel", { $0.initialVoxelSize = 0 }), ("not a voxel", { $0.initialVoxelSize = .nan }),
            ("no time", { $0.maxSeconds = 0 }), ("not a time", { $0.maxSeconds = .nan }), ("for ever", { $0.maxSeconds = .infinity }),
            ("backwards", { $0.positionRate = -0.1 }), ("not a rate", { $0.colorRate = .nan }), ("any rate", { $0.poseRate = .infinity }),
            ("not a weight", { $0.ssimWeight = .nan }), ("more than all", { $0.ssimWeight = 1.5 }), ("not a depth", { $0.depthWeight = -.infinity }),
        ]
        for (name, change) in bad {
            var config = SpaceSplatTrainer.Config()
            change(&config)
            // Before the scan is looked at, let alone anything allocated.
            fails(.invalidConfig, name) { try SpaceSplatTrainer.train(yapscan: Data(), config: config) }
        }
    }

    // MARK: Memory

    func testItMakesDoWithTheMemoryThereIs() throws {
        let config = SpaceSplatTrainer.Config()
        func plan(_ budget: Int, frames: Int = 120) throws -> SpaceSplatTrainer.MemoryPlan {
            try SpaceSplatTrainer.MemoryPlan(config: config, frames: frames, photoWidth: 960, photoHeight: 720, budget: budget)
        }
        let all = try plan(.max)
        XCTAssertEqual([all.width, all.height, all.frames, all.maxSplats], [512, 384, 120, config.maxSplats])
        XCTAssertEqual(try plan(all.bytes), all, "what it needs is enough")
        XCTAssertLessThan(all.bytes, 1 << 30)
        var last = all, budget = all.bytes
        while budget > 100_000_000 {
            guard let next = try? plan(budget) else { break }
            XCTAssertLessThanOrEqual(next.bytes, budget)
            XCTAssertLessThanOrEqual(next.maxSplats, last.maxSplats)
            XCTAssertLessThanOrEqual(next.width, last.width)
            XCTAssertLessThanOrEqual(next.frames, last.frames)
            // In that order.
            if next.width < all.width { XCTAssertEqual(next.maxSplats, 150_000) }
            if next.frames < all.frames { XCTAssertLessThanOrEqual(next.width, 320) }
            XCTAssertEqual(next.width % 2 + next.height % 2, 0)
            last = next
            budget -= 7_000_000
        }
        XCTAssertLessThan(last.frames, 60)
        fails(.notEnoughMemory, "nothing") { try plan(0) }
        fails(.notEnoughMemory, "100 MB") { try plan(100_000_000) }

        typealias Plan = SpaceSplatTrainer.MemoryPlan
        XCTAssertEqual(Plan.budget(recommended: 48 << 30, inUse: 0), 1 << 30, "never more than a gigabyte")
        XCTAssertEqual(Plan.budget(recommended: 2 << 30, inUse: 1 << 30), 1 << 28)
        XCTAssertEqual(Plan.budget(recommended: 1 << 30, inUse: 2 << 30), 0)
        XCTAssertEqual(Plan.budget(recommended: .max, inUse: 0), 1 << 30)
    }

    // MARK: Stopping

    /// Everywhere, from reading the scan to the last pass, and with steps still under way on the GPU.
    func testItStopsWhenAskedToAndLetsGoOfTheGPU() throws {
        let device = try needsMetal()
        let scan = try scan(cameras: Self.cameras(6)), all = Counter()
        XCTAssertNoThrow(try SpaceSplatTrainer.train(yapscan: scan, config: Self.brief) { all.next(); return false })
        let before = device.currentAllocatedSize
        for share in [0, 0.02, 0.1, 0.3, 0.5, 0.7, 0.85, 0.95] {
            let asked = Counter(), since = Moment()
            autoreleasepool {
                fails(.cancelled, "after \(share) of it") {
                    try SpaceSplatTrainer.train(yapscan: scan, config: Self.brief) {
                        guard Double(asked.next()) > share * Double(all.value) else { return false }
                        since.mark()
                        return true
                    }
                }
            }
            // At once, and not at the end of a pass.
            XCTAssertLessThan(try XCTUnwrap(since.seconds), 5, "\(share)")
        }
        let plan = try SpaceSplatTrainer.MemoryPlan(config: Self.brief, frames: 6, photoWidth: 160, photoHeight: 120, budget: .max)
        XCTAssertLessThan(device.currentAllocatedSize - before, plan.bytes, "eight of them were stopped, and not one stays behind")
        XCTAssertNoThrow(try SpaceSplatTrainer.train(yapscan: scan, config: Self.brief), "and the next one is none the worse")
    }

    /// `maxSeconds` is for all of it. What is cut short says so, and what never came to anything fails.
    func testItKeepsToItsTime() throws {
        try needsMetal()
        let scan = try scan(cameras: Self.cameras(8))
        var config = Self.small, ends: Set<String> = []
        (config.epochs, config.leastPasses) = (10_000, 1)
        for seconds in [0.001, 0.02, 0.1, 0.3, 0.8, 2, 8] {
            config.maxSeconds = seconds
            let since = Moment()
            since.mark()
            do {
                let out = try SpaceSplatTrainer.train(yapscan: scan, config: config)
                XCTAssertTrue(out.isCutShort)
                XCTAssertGreaterThanOrEqual(out.passes, 1)
                ends.insert("cut short")
            } catch SpaceSplatTrainer.Failure.timedOut { ends.insert("timed out") }
            XCTAssertLessThan(try XCTUnwrap(since.seconds), seconds + 4, "\(seconds) s")
        }
        XCTAssertTrue(ends.contains("timed out"))
        // It is no use to anybody after a few passes.
        (config.maxSeconds, config.leastPasses) = (3, 10_000)
        fails(.timedOut, "too few passes") { try SpaceSplatTrainer.train(yapscan: scan, config: config) }
    }

    /// The time goes by in the middle of something that cannot be broken off, wherever that is.
    func testTimeThatRunsOutInTheMiddleOfSomethingIsNoticedRightAfter() throws {
        try needsMetal()
        typealias Stage = SpaceSplatTrainer.Stage
        let scan = try scan(cameras: Self.cameras(6)), steps = 6 * 6
        /// The clock stands still but for one jump over the end, when `stage` is reached for the `nth` time.
        func train(_ stage: Stage, _ nth: Int = 1, least: Int = 2) throws -> (end: Result<SpaceSplatTrainer.Output, Error>, reached: [Stage]) {
            let clock = Clock(), log = Log()
            var config = Self.brief
            config.leastPasses = least
            let around = SpaceSplatTrainer.Surroundings(now: { clock.now }, reached: {
                if log.add($0) == nth, $0 == stage { clock.now = config.maxSeconds }
            })
            return (Result { try SpaceSplatTrainer.train(yapscan: scan, config: config, surroundings: around) }, log.all)
        }
        // Too early for anything worth having. Nothing that comes after it is begun.
        for (stage, nth, after) in [
            (.frame, 1, .aligned), (.frame, 6, .aligned), (.aligned, 1, .seeded), (.seeded, 1, .buffer), (.buffer, 1, .step),
            (.buffer, 9, .step), (.step, 1, .trained), (.step, 12, .trained),
        ] as [(Stage, Int, Stage)] {
            let (end, reached) = try train(stage, nth)
            XCTAssertThrowsError(try end.get(), "\(stage) \(nth)") { XCTAssertEqual($0 as? SpaceSplatTrainer.Failure, .timedOut, "\(stage) \(nth)") }
            XCTAssertFalse(reached.contains(after), "\(stage) \(nth)")
            if stage != .frame { XCTAssertEqual(reached.filter { $0 == stage }.count, nth, "not one more: \(stage)") }
        }
        // All was planned and all was done, but not in time: over the last step on the GPU, or over writing it down.
        for (stage, nth) in [(.step, steps), (.trained, 1), (.written, 1)] as [(Stage, Int)] {
            let (end, reached) = try train(stage, nth), out = try end.get()
            XCTAssertEqual(reached.filter { $0 == .step }.count, steps)
            XCTAssertEqual(out.passes, 5)
            XCTAssertTrue(out.isCutShort, "\(stage)")
            XCTAssertGreaterThanOrEqual(Double(out.elapsedMs), Self.brief.maxSeconds * 1_000)
            // The same with less than what is worth having.
            let few = try train(stage, nth, least: 6).end
            XCTAssertThrowsError(try few.get(), "\(stage)") { XCTAssertEqual($0 as? SpaceSplatTrainer.Failure, .timedOut, "\(stage)") }
        }
        // And when it never does.
        let (end, reached) = try train(.step, .max), out = try end.get()
        XCTAssertFalse(out.isCutShort)
        XCTAssertEqual(reached.filter { $0 == .step }.count, steps)
        XCTAssertEqual(reached.suffix(2), [.trained, .written])
    }

    /// A step is only begun when it will be done in time, with what the GPU still has before it.
    func testHowLongTheNextStepWillTake() {
        let pace = SpaceSplatTrainer.Pace()
        XCTAssertEqual(pace.needed(isCoarse: true), 0, "nothing to go by yet")
        pace.begin()
        pace.end(isCoarse: true, begun: 0, now: 0.5, isDone: true)
        XCTAssertEqual(pace.needed(isCoarse: true), 0.5)
        XCTAssertEqual(pace.needed(isCoarse: false), 2, "four times the pixels")
        for _ in 0..<3 { pace.begin() }
        XCTAssertEqual(pace.needed(isCoarse: false), 8)
        // They were all handed over at once, and it does one after the other.
        for now in [2.5, 4.5, 6.5] { pace.end(isCoarse: false, begun: 0.5, now: now, isDone: true) }
        XCTAssertEqual(pace.needed(isCoarse: false), 2, accuracy: 1e-9)
        XCTAssertEqual(pace.faults, 0)
        // One that was slow counts for a while, and not for ever.
        pace.begin()
        pace.end(isCoarse: false, begun: 6.5, now: 16.5, isDone: false)
        XCTAssertEqual(pace.needed(isCoarse: false), 10, accuracy: 1e-9)
        for i in 0..<20 { pace.begin(); pace.end(isCoarse: false, begun: 17 + Double(i), now: 18 + Double(i), isDone: true) }
        XCTAssertEqual(pace.needed(isCoarse: false), 1, accuracy: 0.02)
        XCTAssertEqual(pace.faults, 1)
    }

    /// The lock went on while the scan was read: the GPU gets nothing to do.
    func testTheLockIsAskedRightBeforeTheGPUBegins() async throws {
        try needsMetal()
        let scan = try scan(cameras: Self.cameras(6)), asked = Counter(), steps = Counter()
        fails(.cancelled, "locked") {
            try SpaceSplatTrainer.train(yapscan: scan, config: Self.brief, surroundings: .init(mayTrain: { asked.next(); return false }) { if $0 == .step { steps.next() } })
        }
        XCTAssertEqual([asked.value, steps.value], [1, 0])
        // And the iPhone's request goes by that: open when the trainer is called, and locked when the GPU would begin.
        let looks = Counter()
        do {
            _ = try await PhoneSyncParityLive.reconstructSpace(scan, isPrivacyLocked: { looks.next() == 2 })
            XCTFail("it was made")
        } catch { XCTAssertEqual(error as? SpaceSplatTrainer.Failure, .cancelled) }
        XCTAssertEqual(looks.value, 2)

        // Mid-run lock transition right before a subsequent GPU commit cancels immediately without submitting it.
        let midLooks = Counter()
        do {
            _ = try await PhoneSyncParityLive.reconstructSpace(scan, isPrivacyLocked: { midLooks.next() >= 4 })
            XCTFail("mid-run lock did not stop submission")
        } catch { XCTAssertEqual(error as? SpaceSplatTrainer.Failure, .cancelled) }
        XCTAssertEqual(midLooks.value, 4)
    }

    func testPrivacyLockStopsTheRealTrainerAndKeepsWhatItMade() async throws {
        try needsMetal()
        let scan = try scan(cameras: Self.cameras(10)), ended = Flag(), since = Moment()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("yap-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = folder.appendingPathComponent("config.json")
        try Data("{\"ambientEncryptWithSecureEnclave\": false}".utf8).write(to: settings)
        let hooks = HookEngine(
            store: HookStore(url: folder.appendingPathComponent("hooks.json"), keyProvider: InMemoryHookKeyProvider()),
            history: HookRunHistory(url: folder.appendingPathComponent("runs")), watchFilesystem: false)
        // As the app has it, but for the file its settings are in.
        var host = PhoneSyncParityHost.live(
            gate: { .open }, compute: PhoneSyncComputeHost(), hookEngine: hooks, allowedHookEvents: { [] },
            isPrivacyLocked: { JournalCLI.isPersistedPrivacyLocked(configURL: settings, env: [:]) })
        host.isDictating = { false }
        host.log = { _ in }
        let real = host.reconstructSpace
        host.reconstructSpace = { scan in
            do {
                let ply = try await real(scan)
                XCTFail("it was made to the end")
                return ply
            } catch {
                XCTAssertEqual(error as? SpaceSplatTrainer.Failure, .cancelled)
                ended.raise()
                throw error
            }
        }
        let handler = PhoneSyncParityHandler(host: host)
        let device = PhoneSyncDevice(deviceId: "phone", deviceName: "iPhone", tokenHash: "x", pairedAt: 0)
        let request = PhoneSyncHTTPRequest(method: "POST", path: PhoneSyncParityExtraRoute.reconstructSpace.rawValue, body: scan)
        func code(_ response: PhoneSyncHTTPResponse) -> String? {
            (try? JSONSerialization.jsonObject(with: response.body) as? [String: Any])?["code"] as? String
        }
        let gpu = try needsMetal(), idle = gpu.currentAllocatedSize
        async let answer = handler.respond(to: request, device: device)
        // Its buffers are there: it is training.
        for _ in 0..<3_000 where gpu.currentAllocatedSize < idle + 50_000_000 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThanOrEqual(gpu.currentAllocatedSize, idle + 50_000_000)
        // Settings that cannot be read are a lock.
        try Data("{ \"privacyLockEnabled\": tr".utf8).write(to: settings)
        since.mark()
        let response = await answer
        XCTAssertEqual(response.status, 403)
        XCTAssertEqual(code(response), "privacy_locked")
        XCTAssertFalse(response.body.prefix(3).elementsEqual("ply".utf8))
        XCTAssertTrue(ended.isUp, "the GPU is free again when the iPhone hears of it")
        XCTAssertTrue(handler.jobs.isIdle)
        XCTAssertLessThan(try XCTUnwrap(since.seconds), 3)
        let next = await handler.respond(to: request, device: device)
        XCTAssertEqual(code(next), "privacy_locked", "and nothing is begun")
    }

    // MARK: What comes out

    @MainActor func testARoomIsLearned() throws {
        try needsMetal()
        let out = try SpaceSplatTrainer.train(yapscan: try scan(cameras: Self.cameras(10)), config: Self.small)
        XCTAssertEqual(out.framesUsed, 10)
        XCTAssertFalse(out.isCutShort)
        XCTAssertGreaterThan(out.finalPSNR, 24)
        XCTAssertGreaterThan(out.finalPSNR, out.initialPSNR + 3)
        XCTAssertLessThanOrEqual(out.splatCount, Self.small.maxSplats)
        XCTAssertLessThanOrEqual(out.plyData.count, SpaceSplatTrainer.maxOutputPLYBytes)

        let cloud = try YapSplatCloud(ply: out.plyData)
        XCTAssertEqual(cloud.count, out.splatCount)
        XCTAssertLessThan(try offWall(cloud), 0.012)
        for scale in cloud.scales {
            // The cutaway of the viewer only takes a splat for part of a wall when it is this flat.
            XCTAssertLessThan(exp(scale.z), 0.45 * exp(min(scale.x, scale.y)))
            XCTAssertLessThan(exp(max(scale.x, scale.y)), 0.13)
        }
        // And it has to lie on the wall, with its front to the room: +Z is where the viewer looks for that.
        let inwards = cloud.positions.indices.filter { i in
            let q = cloud.rotations[i], p = cloud.positions[i]
            let normal = simd_quatf(ix: q.x, iy: q.y, iz: q.z, r: q.w).act(SIMD3<Float>(0, 0, 1))
            return simd_dot(normal, Self.inwards(p)) > 0.7
        }
        XCTAssertGreaterThan(Double(inwards.count), 0.9 * Double(cloud.count))
        // The viewer must not take it for a raw LiDAR cloud, whose sizes it makes up itself.
        XCTAssertEqual(cloud.refinedAdaptiveLiDARIfUniform(), cloud)

        // From where no photo was taken, drawn as the app draws it.
        let unseen = try look(cloud, from: Self.between(10), in: .box)
        XCTAssertGreaterThan(unseen.psnr, 25)
        XCTAssertLessThan(unseen.holes, 0.01)
    }

    /// Other rooms and other ways to walk through them, again judged from where no photo was taken, by the poses as given.
    @MainActor func testOtherRoomsAndOtherWalks() throws {
        try needsMetal()
        for (name, room, seen, unseen) in Self.walks {
            let out = try SpaceSplatTrainer.train(yapscan: try scan(cameras: seen, room: room), config: Self.small)
            let view = try look(try YapSplatCloud(ply: out.plyData), from: unseen, in: room)
            XCTAssertGreaterThan(view.psnr, 22, name)
            XCTAssertLessThan(view.holes, 0.03, name)
        }
    }

    /// ARKit's poses are off by centimetres. Left like that, every wall is there several times. Put right, the room has to be
    /// where those poses had it all the same: RoomPlan's walls and the pins are in ARKit's world, and nothing moves them.
    func testPosesThatAreOffAreSetRightAndTheRoomStaysWhereARKitHadIt() throws {
        try needsMetal()
        let real = Self.cameras(16), told = Self.wrong(real, by: Self.world)
        let out = try SpaceSplatTrainer.train(yapscan: try scan(cameras: real, told: told), config: Self.small)
        XCTAssertGreaterThan(out.finalPSNR, 24)
        // Back in the room's own coordinates, Y up.
        let back = Self.world.inverse
        let cloud = try YapSplatCloud(ply: out.plyData).positions.map { p -> SIMD3<Float> in
            let q = back * SIMD4(p.x, -p.y, -p.z, 1)
            return SIMD3(q.x, q.y, q.z)
        }
        let before = Self.points(real, told).map { p -> SIMD3<Float> in
            let q = back * SIMD4(p, 1)
            return SIMD3(q.x, q.y, q.z)
        }
        let was = Self.thickness(before), now = Self.thickness(cloud)
        XCTAssertGreaterThan(was, 0.009)
        XCTAssertLessThan(now, 0.5 * was, "\(was) m, then \(now) m")

        // RoomPlan's walls. Not only thin: in their place.
        for axis in 0..<3 {
            for side: Float in [-1, 1] {
                let off = try XCTUnwrap(Self.off(cloud, axis, side), "\(axis) \(side)")
                XCTAssertLessThan(abs(off), 0.012, "the wall \(axis) \(side) is \(off) m from where it was")
            }
        }
        // And the splats lie on them, with their front to the room.
        let turned = try YapSplatCloud(ply: out.plyData).rotations.map { q -> SIMD3<Float> in
            let n = simd_quatf(vector: q).act([0, 0, 1]), m = back * SIMD4(n.x, -n.y, -n.z, 0)
            return SIMD3(m.x, m.y, m.z)
        }
        let leaning = zip(turned, cloud).map { acos(min(1, simd_dot($0, Self.inwards($1)))) }.sorted()
        XCTAssertLessThan(leaning[leaning.count / 2], 0.08)
        XCTAssertLessThan(leaning[leaning.count * 9 / 10], 0.5)
        // The cameras are where the photos were really taken, and not where they were said to be.
        XCTAssertEqual(out.cameras.map(\.index), Array(real.indices))
        func away(_ poses: [simd_float4x4]) -> Float { zip(poses, real).map { simd_distance(back * $0.columns.3, $1.columns.3) }.sorted()[real.count / 2] }
        XCTAssertGreaterThan(away(told), 0.025)
        XCTAssertLessThan(away(out.cameras.map(\.cameraToWorld)), 0.015)
        // A pin on a wall is seen on the photo where that spot of the wall is.
        func missed(_ poses: [simd_float4x4]) -> Float {
            var off: [Float] = []
            for (i, pose) in poses.enumerated() {
                for x in stride(from: Float(20), to: 160, by: 40) {
                    for y in stride(from: Float(20), to: 120, by: 40) {
                        let eye = real[i].columns.3, d = real[i] * SIMD4((x - 80) / 130, -(y - 60) / 130, -1, 0)
                        let way = SIMD3(d.x, d.y, d.z), from = SIMD3(eye.x, eye.y, eye.z), pin = from + way * Room.box.hit(from, way)
                        let p = pose.inverse * Self.world * SIMD4(pin, 1)
                        off.append(simd_distance(SIMD2(-p.x / p.z * 130 + 80, p.y / p.z * 130 + 60), SIMD2(x, y)))
                    }
                }
            }
            return off.sorted()[off.count / 2]
        }
        let told_ = missed(told), found = missed(out.cameras.map(\.cameraToWorld))
        XCTAssertGreaterThan(told_, 1.8)
        XCTAssertLessThan(found, 0.6 * told_, "\(told_) pixels, then \(found)")
    }

    /// Poses that are right stay right: comparing the photos must not pull at them. It did, by up to 3 cm.
    func testPosesThatAreRightAreLeftAlone() throws {
        try needsMetal()
        for (name, room, seen, _) in Self.walks {
            let out = try SpaceSplatTrainer.train(yapscan: try scan(cameras: seen, room: room), config: Self.small)
            let off = zip(out.cameras, seen).map { simd_distance($0.cameraToWorld.columns.3, $1.columns.3) }.sorted()
            XCTAssertLessThan(off[off.count / 2], 0.007, name)
            XCTAssertLessThan(off[off.count - 1], 0.016, name)
        }
    }

    /// ARKit jumps for a few photos and comes back. They are brought to the others, and the others are not dragged half way
    /// to them: RoomPlan's walls are where most of the poses have them.
    func testAFewWrongPosesDoNotMoveTheRoom() throws {
        try needsMetal()
        let real = Self.cameras(16)
        var told = real
        for i in 5...8 { told[i].columns.3 += SIMD4(0.07, 0, 0.07, 0) }
        let out = try SpaceSplatTrainer.train(yapscan: try scan(cameras: real, told: told), config: Self.brief)
        let cloud = try YapSplatCloud(ply: out.plyData).positions.map { SIMD3($0.x, -$0.y, -$0.z) }
        for (axis, side) in [(0, -1), (0, 1), (2, -1), (2, 1)] as [(Int, Float)] {
            let off = try XCTUnwrap(Self.off(cloud, axis, side), "\(axis) \(side)")
            XCTAssertLessThan(abs(off), 0.01, "the wall \(axis) \(side) is \(off) m from where it was")
        }
    }

    /// The one motion that lays the cameras back on ARKit's.
    func testTheRoomIsLaidBackOnARKitsPoses() {
        let given = Self.cameras(12), seen = given.map { camera in
            (0..<40).map { i -> SIMD3<Float> in
                let way = SIMD3(Float(i % 8) / 8 - 0.5, Float(i / 8) / 5 - 0.5, -1), d = camera * SIMD4(way, 0), eye = camera.columns.3
                return way * Room.box.hit(SIMD3(eye.x, eye.y, eye.z), SIMD3(d.x, d.y, d.z))
            }
        }
        typealias Anchor = SpaceSplatTrainer.Anchor
        func far(_ m: simd_float4x4) -> Float {
            [SIMD4<Float>(0, 0, 0, 1), SIMD4(2, 0, 0, 1), SIMD4(0, 2, 0, 1), SIMD4(0, 0, 2, 1)].map { simd_distance(m * $0, $0) }.max()!
        }
        XCTAssertLessThan(far(Anchor.motion(from: given, to: given, seen: seen)), 1e-5)
        let moved = given.map { Self.world.inverse * $0 }, back = Anchor.motion(from: moved, to: given, seen: seen)
        XCTAssertLessThan(far(back * Self.world.inverse), 1e-3)
        // No scale and no mirror: metres stay metres.
        XCTAssertEqual(back.determinant, 1, accuracy: 1e-4)
        // One pose that ARKit got quite wrong does not drag the room along.
        var one = given
        one[4].columns.3 += SIMD4(0.6, 0, 0.3, 0)
        XCTAssertLessThan(far(Anchor.motion(from: moved, to: one, seen: seen) * Self.world.inverse), 0.01)
        XCTAssertEqual(Anchor.motion(from: moved, to: given, seen: given.map { _ in [] }), matrix_identity_float4x4, "nothing to go by")
    }

    /// Long, flat splats that lie along the walls lie along them again when the room is laid back, and the same way round.
    func testSplatsTurnWithTheRoom() {
        typealias Anchor = SpaceSplatTrainer.Anchor
        // How the room got away: more than it ever does, about an axis that is none of the room's.
        var away = simd_float4x4(simd_quatf(angle: 0.6, axis: simd_normalize([0.3, 1, -0.5])))
        away.columns.3 = SIMD4(0.4, -0.2, 0.7, 1)
        let given = Self.cameras(12).map { Self.world * $0 }, seen = Self.cameras(12).map { camera in
            (0..<40).map { i -> SIMD3<Float> in
                let way = SIMD3(Float(i % 8) / 8 - 0.5, Float(i / 8) / 5 - 0.5, -1), d = camera * SIMD4(way, 0), eye = camera.columns.3
                return way * Room.box.hit(SIMD3(eye.x, eye.y, eye.z), SIMD3(d.x, d.y, d.z))
            }
        }
        let back = Anchor.motion(from: given.map { away * $0 }, to: given, seen: seen), moved = Anchor.inPLY(back)
        /// A point of ARKit's world in a PLY, and the other way round.
        func flip(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3(p.x, -p.y, -p.z) }
        func at(_ m: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> { let q = m * SIMD4(p, 1); return SIMD3(q.x, q.y, q.z) }
        for axis in 0..<3 {
            for side: Float in [-1, 1] {
                for lean in stride(from: Float(0), to: 3, by: 0.5) {
                    var inwards = SIMD3<Float>.zero, along = SIMD3<Float>.zero, middle = SIMD3<Float>(0.2, -0.3, 0.4)
                    inwards[axis] = -side
                    (along[(axis + 1) % 3], along[(axis + 2) % 3]) = (cos(lean), sin(lean))
                    middle[axis] = side * Self.half[axis]
                    // The tips of its three axes, where they belong and where the trainer had them.
                    let across = simd_cross(inwards, along), ways = [along * 0.09, across * 0.03, inwards * 0.004]
                    let right = ([.zero] + ways).map { flip(at(Self.world, middle + $0)) }, wrong = ([.zero] + ways).map { flip(at(away * Self.world, middle + $0)) }
                    let axes = (1...3).map { simd_normalize(wrong[$0] - wrong[0]) }
                    let q = simd_quatf(simd_float3x3(axes[0], axes[1], axes[2]))
                    let laid = Anchor.laid(wrong[0], turned: SIMD4(q.real, q.imag.x, q.imag.y, q.imag.z), by: moved), turn = simd_quatf(vector: laid.rotation)
                    XCTAssertEqual(simd_length(laid.rotation), 1, accuracy: 1e-5)
                    XCTAssertLessThan(simd_distance(laid.position, right[0]), 1e-3)
                    for (i, unit) in [SIMD3<Float>(1, 0, 0), [0, 1, 0], [0, 0, 1]].enumerated() {
                        let is_ = turn.act(unit), should = simd_normalize(right[i + 1] - right[0])
                        XCTAssertLessThan(simd_distance(is_, should), 2e-3, "wall \(axis) \(side), axis \(i) at \(lean)")
                    }
                    // Flat on the wall of the room itself, which knows nothing of any of this.
                    let n = Self.world.inverse * SIMD4(flip(turn.act([0, 0, 1])), 0), long = Self.world.inverse * SIMD4(flip(turn.act([1, 0, 0])), 0)
                    XCTAssertGreaterThan(-side * n[axis], 0.99999)
                    XCTAssertLessThan(abs(long[axis]), 2e-3)
                }
            }
        }
    }

    /// The numbers the trainer is judged by, on a room that is known. Every fourth photo is kept back, all of them have poses
    /// that are off by 3 cm and more than a degree and an exposure of their own, and what is kept back is compared as it was
    /// recorded: neither its pose nor its exposure is fitted to anything.
    @MainActor func testPhotosThatWereKeptBackAreMetAtTheirRecordedPoses() throws {
        try needsMetal()
        let room = Self.furnished, all = Self.ring(24, 0)
        let isKept = all.indices.map { $0 % 4 == 1 }
        let seen = all.indices.filter { !isKept[$0] }.map { all[$0] }, kept = all.indices.filter { isKept[$0] }.map { all[$0] }
        let gains = seen.indices.map { [Float(0.94), 1.06, 1][$0 % 3] }, keptGains = kept.indices.map { $0 % 2 == 0 ? Float(0.95) : 1.05 }
        let told = Self.wrong(kept, by: Self.world, seed: 31)
        let out = try SpaceSplatTrainer.train(yapscan: try scan(cameras: seen, told: Self.wrong(seen, by: Self.world), gains: gains, room: room), config: Self.small)
        XCTAssertEqual(out.framesUsed, 18)
        let cloud = try YapSplatCloud(ply: out.plyData)
        let score = try judge(cloud, recorded: told, taken: kept, gains: keptGains, in: room, world: Self.world)
        // The best there is to be had: the room itself, seen from where the photos are said to be from.
        let best = zip(zip(told, kept), keptGains).map { pose, gain in
            Self.compare(Self.photo(Self.world.inverse * pose.0, room, 1), Self.photo(pose.1, room, gain))
        }
        let psnr = best.map(\.psnr).reduce(0, +) / Double(best.count), ssim = best.map(\.ssim).reduce(0, +) / Double(best.count)
        print("kept back, as recorded: \(score); the room itself: \(psnr) dB, \(ssim)")
        XCTAssertGreaterThan(score.psnr, 20.5)
        XCTAssertGreaterThan(score.psnr, psnr - 3.5)
        XCTAssertGreaterThan(score.ssim, 0.83)
        XCTAssertGreaterThan(score.ssim, ssim - 0.07)
        XCTAssertLessThan(score.holes, 0.025)
        XCTAssertLessThan(score.depth, 0.025)
        XCTAssertGreaterThan(score.measured, 0.97, "wherever there is no hole")
        XCTAssertLessThan(score.floaters, 0.005)

        // Each of the numbers tells what it is there to tell: the same cloud, damaged on purpose.
        func damaged(_ change: (Int, SIMD3<Float>) -> SIMD3<Float>?) throws -> Score {
            let kept_ = cloud.positions.indices.compactMap { i in change(i, cloud.positions[i]).map { (i, $0) } }
            return try judge(YapSplatCloud(
                positions: kept_.map(\.1), scales: kept_.map { cloud.scales[$0.0] }, rotations: kept_.map { cloud.rotations[$0.0] },
                opacities: kept_.map { cloud.opacities[$0.0] }, colors: kept_.map { cloud.colors[$0.0] }
            ), recorded: told, taken: kept, gains: keptGains, in: room, world: Self.world)
        }
        let moved = try damaged { $1 + SIMD3(0.12, 0, 0.12) }, thin = try damaged { i, p in i % 2 == 0 ? p : nil }
        let middle = Self.world.columns.3, strewn = try damaged { i, p in i % 10 == 0 ? p + (SIMD3(middle.x, -middle.y, -middle.z) - p) * 0.4 : p }
        print("moved: \(moved); thinned: \(thin); strewn: \(strewn)")
        XCTAssertLessThan(moved.psnr, score.psnr - 2)
        XCTAssertLessThan(moved.ssim, score.ssim - 0.1)
        XCTAssertGreaterThan(moved.depth, 2 * score.depth)
        XCTAssertGreaterThan(thin.holes, 3 * score.holes)
        XCTAssertGreaterThan(strewn.floaters, 0.05)
    }

    /// Automatic exposure makes the same wall bright in one photo and dark in the next. The room has one color.
    @MainActor func testExposureIsNotPaintedOnTheWalls() throws {
        try needsMetal()
        let gains = (0..<10).map { $0 % 2 == 0 ? Float(0.75) : 1.1 }, middle = gains.reduce(0, +) / 10
        let photos = try scan(cameras: Self.cameras(10), gains: gains)
        var config = Self.small
        config.epochs = 36
        var blind = config
        blind.exposureRate = 0
        let out = try SpaceSplatTrainer.train(yapscan: photos, config: config)
        let without = try SpaceSplatTrainer.train(yapscan: photos, config: blind)
        XCTAssertGreaterThan(out.finalPSNR, without.finalPSNR + 3)
        // How each was exposed, against all of them.
        for (camera, gain) in zip(out.cameras, gains) {
            for c in 0..<3 { XCTAssertEqual(camera.gain[c] * 0.5 + camera.bias[c], gain / middle * 0.5, accuracy: 0.03, "frame \(camera.index)") }
        }
        XCTAssertTrue(without.cameras.allSatisfy { simd_distance($0.gain, .one) + simd_length($0.bias) < 1e-5 })
        // One color for the wall, whoever saw it: how far it is from the one it has, as exposed on average.
        func off(_ cloud: YapSplatCloud) -> Float {
            let all = cloud.positions.indices.map { i -> Float in
                let p = cloud.positions[i], d = cloud.colors[i] * YapSplatCloud.shC0 + 0.5 - Room.color(SIMD3(p.x, -p.y, -p.z)) * middle
                return simd_reduce_add(simd_abs(d)) / 3
            }.sorted()
            return all[all.count * 3 / 4]
        }
        let cloud = try YapSplatCloud(ply: out.plyData), painted = try YapSplatCloud(ply: without.plyData)
        XCTAssertLessThan(off(cloud), 0.06)
        XCTAssertLessThan(off(cloud), 0.7 * off(painted))
        // And from where no photo was taken.
        let seen = try look(cloud, from: Self.between(10), in: .box, gain: middle).psnr
        XCTAssertGreaterThan(seen, 23)
        XCTAssertGreaterThan(seen, try look(painted, from: Self.between(10), in: .box, gain: middle).psnr + 2)
    }

    // MARK: The file

    /// 56 bytes for a splat of degree 0, as this Mac and the iPhone read it: they have the same source for that.
    func testTheFileIsReadAsItWasWrittenHereAndOnTheIPhone() throws {
        try needsMetal()
        let out = try SpaceSplatTrainer.train(yapscan: try scan(cameras: Self.cameras(6)), config: Self.brief)
        let end = try XCTUnwrap(out.plyData.range(of: Data("end_header\n".utf8)))
        XCTAssertEqual(out.plyData.count - end.upperBound, out.splatCount * 56)
        let head = String(decoding: out.plyData[..<end.lowerBound], as: UTF8.self)
        XCTAssertTrue(head.hasPrefix("ply\nformat binary_little_endian 1.0\nelement vertex \(out.splatCount)\n"))
        XCTAssertEqual(
            head.split(separator: "\n").dropFirst(3).map { $0.split(separator: " ").last.map(String.init) },
            ["x", "y", "z", "f_dc_0", "f_dc_1", "f_dc_2", "opacity", "scale_0", "scale_1", "scale_2", "rot_0", "rot_1", "rot_2", "rot_3"])
        let cloud = try YapSplatCloud(ply: out.plyData)
        XCTAssertEqual(cloud.count, out.splatCount, "none is dropped")
        XCTAssertEqual(cloud.shDegree, 0)
        XCTAssertTrue(cloud.rotations.allSatisfy { abs(simd_length($0) - 1) < 1e-4 })
        XCTAssertEqual(try YapSplatCloud(ply: cloud.encodePLY()).positions, cloud.positions)
        XCTAssertLessThanOrEqual(SpaceSplatTrainer.mostSplats * 56 + 1_024, SpaceSplatTrainer.maxOutputPLYBytes)

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for (mac, phone) in [("YapSpaceSnapshot", "ios/YapCore/Sources/YapSpaces"), ("YapSpaceModels", "ios/YapCore/Sources/YapSpaces"), ("YapSpaceScene", "ios/Yap/Views")] {
            let here = try Data(contentsOf: root.appendingPathComponent("native/Sources/yap-helper/Spaces/\(mac).swift"))
            XCTAssertEqual(here, try Data(contentsOf: root.appendingPathComponent("\(phone)/\(mac).swift")), mac)
        }
    }

    // MARK: Numbers that are none

    func testAPassThatSaysNothingIsAFailure() throws {
        func meter(_ v: Float...) throws -> Double { try SpaceSplatTrainer.Meter(v).psnr(pixels: 1_000) }
        XCTAssertEqual(try meter(10, 1_000, 900, 0, 0, 5_000), 20, accuracy: 1e-4)
        let bad: [(String, [Float])] = [
            ("nothing was counted", [0, 0, 0, 0, 0, 0]), ("too few pixels", [1, 150, 900, 0, 0, 5_000]), ("an empty room", [10, 1_000, 100, 0, 0, 5_000]),
            ("not a number", [.nan, 1_000, 900, 0, 0, 5_000]), ("without end", [.infinity, 1_000, 900, 0, 0, 5_000]), ("not a count", [10, .nan, 900, 0, 0, 5_000]),
            ("broken pixels", [10, 1_000, 900, 5, 0, 5_000]), ("broken splats", [10, 1_000, 900, 0, 50, 5_000]), ("nothing moved", [10, 1_000, 900, 0, 0, 0]),
        ]
        for (name, v) in bad { fails(.poorQuality, name) { try SpaceSplatTrainer.Meter(v).psnr(pixels: 1_000) } }
    }

    /// Straight to the shaders with what must not get through them.
    func testTheShadersLetNothingThroughThatIsNoNumber() throws {
        let device = try needsMetal(), library = try device.makeLibrary(source: SpaceSplatTrainer.shaders, options: nil), queue = try XCTUnwrap(device.makeCommandQueue())
        typealias Splat = SpaceSplatTrainer.Splat
        let fine = Splat(pos: [0, 0, 2, 1e3], colorOpa: [0.5, 0.5, 0.5, 1], scale: [-3, -3, -4.6, 0], rot: [1, 0, 0, 0])
        var u = SpaceSplatTrainer.Uniforms(
            view: matrix_identity_float4x4, intrinsics: [60, 60, 32, 32], dims: [64, 64, 4, 4], counts: [0, 0, 1, 0],
            rates: SIMD4(repeating: 0.01), frameRates: [0.01, 0.5, 0.5, 0], loss: [0.4, 0.6, 60, 0.5], backdrop: .zero)
        func made<T>(_ all: [T]) throws -> MTLBuffer { try XCTUnwrap(all.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) }
        func zeros(_ bytes: Int) throws -> MTLBuffer { try made([UInt8](repeating: 0, count: bytes)) }
        func read(_ b: MTLBuffer) -> [Float] { Array(UnsafeBufferPointer(start: b.contents().bindMemory(to: Float.self, capacity: b.length / 4), count: b.length / 4)) }
        func run(_ name: String, _ buffers: [MTLBuffer], _ threads: Int) throws {
            let state = try device.makeComputePipelineState(function: try XCTUnwrap(library.makeFunction(name: name)))
            let command = try XCTUnwrap(queue.makeCommandBuffer()), enc = try XCTUnwrap(command.makeComputeCommandEncoder())
            enc.setComputePipelineState(state)
            enc.setBytes(&u, length: MemoryLayout.stride(ofValue: u), index: 0)
            for (i, b) in buffers.enumerated() { enc.setBuffer(b, offset: 0, index: i + 1) }
            enc.dispatchThreads(MTLSize(width: threads, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            enc.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
        }
        let fits = try made([SpaceSplatTrainer.FrameFit()])

        // Where they are on the photo.
        var bad = [fine]
        for (i, value) in [(0, Float.nan), (1, .infinity), (4, .nan), (7, -.infinity), (8, .nan), (9, .infinity), (12, .nan)] {
            var s = fine
            withUnsafeMutableBytes(of: &s) { $0.storeBytes(of: value, toByteOffset: i * 4, as: Float.self) }
            bad.append(s)
        }
        let projected = try zeros(bad.count * 48), counts = try zeros(16 * 4)
        try run("projectAndBin", [try made(bad), projected, counts, try zeros(16 * 2_048 * 8), fits], bad.count)
        let drawn = (0..<bad.count).map { read(projected)[$0 * 12 + 11] }
        XCTAssertEqual(drawn, [1] + [Float](repeating: 0, count: bad.count - 1), "only the first is drawn")
        XCTAssertTrue(read(projected).allSatisfy(\.isFinite))
        XCTAssertLessThanOrEqual(UnsafeBufferPointer(start: counts.contents().bindMemory(to: UInt32.self, capacity: 16), count: 16).max() ?? 9, 1)

        // The step: one with a pull that is no number, one that is fine, one that is pulled without measure.
        let shown = [[Float]](repeating: Array(read(projected).prefix(12)), count: 3).flatMap { $0 }
        var grads = [Float](repeating: 0.001, count: 36)
        for i in 0..<3 { grads[i * 12 + 7] = 4 }
        grads[2] = .nan
        for i in 24..<31 { grads[i] = 3e38 }
        let splats = try made([fine, fine, fine]), moments = try zeros(3 * 128), tallies = try zeros(48), meter = try zeros(24)
        try run("stepSplats", [splats, try made(shown), try made(grads), moments, tallies, fits, meter], 3)
        let after = read(splats), start = read(try made([fine]))
        XCTAssertEqual(Array(after[0..<16]), start, "stays as it was")
        XCTAssertNotEqual(Array(after[16..<32]), start)
        XCTAssertTrue((after + read(moments) + read(tallies)).allSatisfy(\.isFinite))
        XCTAssertGreaterThanOrEqual(read(meter)[4], 1)
        XCTAssertEqual(read(meter)[5], 3)

        // The loss, with a pixel that is broken.
        var image = [Float](repeating: 0.5, count: 64 * 64 * 8)
        for p in 0..<(64 * 64) { (image[p * 8 + 3], image[p * 8 + 4]) = (0, 0) }
        (image[100 * 8], image[2_000 * 8 + 1]) = (.nan, .infinity)
        let photo = try made([UInt8](repeating: 100, count: 64 * 64 * 4)), lidar = try zeros(64 * 64 * 4), pixels = try made(image)
        let slopes = try zeros(64 * 64 * 48), pulls = try zeros(64 * 64 * 16), counted = try zeros(24)
        try run("windowStatistics", [pixels, photo, fits, slopes], 64 * 64)
        try run("lossGradient", [pixels, photo, fits, slopes, lidar, pulls, counted], 64 * 64)
        XCTAssertTrue((read(slopes) + read(pulls) + read(counted)).allSatisfy(\.isFinite))
        XCTAssertEqual(read(counted)[3], 2)
        XCTAssertEqual(read(counted)[1], 64 * 64 - 2)

        // And what the frame learns from it.
        let sums = try zeros(43 * 4)
        try run("measureFrame", [pixels, photo, fits, lidar, sums], 64 * 64)
        XCTAssertTrue(read(sums).allSatisfy(\.isFinite))
        u.counts.w = 1
        try run("stepFrame", [fits, try made([Float](repeating: .nan, count: 43))], 1)
        XCTAssertEqual(Array(read(fits).prefix(4)), [1, 1, 1, 0])
        XCTAssertTrue(read(fits).allSatisfy(\.isFinite))
    }

    // MARK: The room

    private static var small: SpaceSplatTrainer.Config {
        var config = SpaceSplatTrainer.Config()
        config.maxTrainSide = 160
        config.initialVoxelSize = 0.04
        config.initialSplats = 16_000
        config.maxSplats = 24_000
        config.epochs = 16
        config.coarseEpochs = 2
        return config
    }

    /// Enough to have been through all of it.
    private static var brief: SpaceSplatTrainer.Config {
        var config = small
        (config.epochs, config.coarseEpochs, config.leastPasses) = (6, 1, 2)
        return config
    }

    @discardableResult private func needsMetal() throws -> MTLDevice {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No GPU here") }
        return device
    }

    private func fails<T>(_ expected: SpaceSplatTrainer.Failure, _ why: String, line: UInt = #line, _ work: () throws -> T) {
        XCTAssertThrowsError(try work(), why, line: line) { XCTAssertEqual($0 as? SpaceSplatTrainer.Failure, expected, why, line: line) }
    }

    private static func cameras(_ count: Int) -> [simd_float4x4] {
        (0..<count).map { i in
            let turn = Float(i) / Float(max(count, 6)) * 2 * .pi, tilt: Float = i % 2 == 0 ? 0.25 : -0.3
            var pose = simd_float4x4(simd_quatf(angle: turn, axis: [0, 1, 0]) * simd_quatf(angle: tilt, axis: [1, 0, 0]))
            pose.columns.3 = SIMD4(0.35 * sin(turn), 0.1 * cos(2 * turn), 0.35 * cos(turn), 1)
            return pose
        }
    }

    private static func pose(_ at: SIMD3<Float>, turn: Float, tilt: Float) -> simd_float4x4 {
        var pose = simd_float4x4(simd_quatf(angle: turn, axis: [0, 1, 0]) * simd_quatf(angle: tilt, axis: [1, 0, 0]))
        pose.columns.3 = SIMD4(at, 1)
        return pose
    }

    /// Halfway between `cameras(count)`, a little lower or higher and further in: no photo was taken from any of them.
    private static func between(_ count: Int) -> [simd_float4x4] {
        (0..<count).map { i in
            let turn = (Float(i) + 0.5) / Float(count) * 2 * .pi
            return pose([0.2 * sin(turn), 0.12 * sin(3 * turn), 0.2 * cos(turn)], turn: turn, tilt: 0.1 * cos(2 * turn))
        }
    }

    /// ARKit's world is somewhere else than the middle of the room, and turned.
    private static let world: simd_float4x4 = {
        var m = simd_float4x4(simd_quatf(angle: 0.7, axis: [0, 1, 0]))
        m.columns.3 = SIMD4(0.8, -0.3, 1.1, 1)
        return m
    }()

    /// Each is turned by 0.02 and 3 cm out of place. Of every two neighbours one is off by the opposite of the other,
    /// so that all in all the room is where it should be.
    private static func wrong(_ cameras: [simd_float4x4], by world: simd_float4x4, seed: UInt64 = 9) -> [simd_float4x4] {
        var random = SystemRandom(state: seed), turn = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), move = SIMD3<Float>.zero
        return cameras.enumerated().map { i, camera in
            func way() -> SIMD3<Float> { simd_normalize(SIMD3(random.next(), random.next(), random.next()) + 0.001) }
            (turn, move) = i % 2 == 0 ? (simd_quatf(angle: 0.02, axis: way()), 0.03 * way()) : (turn.inverse, -move)
            var wrong = simd_float4x4(turn) * camera
            wrong.columns.3 = camera.columns.3 + SIMD4(move, 0)
            return world * wrong
        }
    }

    /// What the cameras saw, where the poses they are told to have put it (Y up).
    private static func points(_ real: [simd_float4x4], _ told: [simd_float4x4]) -> [SIMD3<Float>] {
        zip(real, told).flatMap { real, told in
            (0..<400).map { i -> SIMD3<Float> in
                let d = real * SIMD4(Float(i % 20) / 20 - 0.5, Float(i / 20) / 20 - 0.5, -1, 0), eye = SIMD3(real.columns.3.x, real.columns.3.y, real.columns.3.z)
                let way = SIMD3(d.x, d.y, d.z), q = told * real.inverse * SIMD4(eye + way * Room.box.hit(eye, way), 1)
                return SIMD3(q.x, q.y, q.z)
            }
        }
    }

    /// A box, seen from inside, with blocks standing in it (Y up).
    private struct Room {
        var half = SpaceSplatTrainerTests.half
        var blocks: [(low: SIMD3<Float>, high: SIMD3<Float>)] = []
        static let box = Room()

        /// How often the way fits until it meets something.
        func hit(_ from: SIMD3<Float>, _ along: SIMD3<Float>) -> Float {
            var nearest = Float.infinity
            for axis in 0..<3 where abs(along[axis]) > 1e-6 {
                let t = ((along[axis] > 0 ? half[axis] : -half[axis]) - from[axis]) / along[axis]
                if t > 0 { nearest = min(nearest, t) }
            }
            for block in blocks {
                var enter = -Float.infinity, leave = Float.infinity
                for axis in 0..<3 {
                    let way = abs(along[axis]) > 1e-6 ? along[axis] : 1e-6
                    let a = (block.low[axis] - from[axis]) / way, b = (block.high[axis] - from[axis]) / way
                    (enter, leave) = (max(enter, min(a, b)), min(leave, max(a, b)))
                }
                if enter > 0, enter < leave { nearest = min(nearest, enter) }
            }
            return nearest
        }

        /// How far it is to the nearest thing there is.
        func away(_ p: SIMD3<Float>) -> Float {
            let gap = half - simd_abs(p)
            // Outside of it, the walls are as far as the box is.
            var least = gap.min() >= 0 ? gap.min() : simd_length(simd_min(gap, .zero))
            for block in blocks {
                let d = simd_max(block.low - p, p - block.high)
                least = min(least, d.max() > 0 ? simd_length(simd_max(d, .zero)) : -d.max())
            }
            return least
        }

        /// Soft patches of color, without an edge that would need a finer photo.
        static func color(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let a = sin(p.x * 9 + 1) * cos(p.y * 8), b = sin(p.y * 7 + p.z * 6), c = cos(p.z * 9 - p.x * 4)
            return SIMD3(0.5 + 0.28 * a, 0.5 + 0.28 * b, 0.45 + 0.25 * c)
        }
    }

    /// A bed and a shelf in it.
    private static let furnished = Room(half: [1.8, 1.2, 2], blocks: [([-1.8, -1.2, -2], [-0.7, -0.65, -0.3]), ([1.35, -1.2, -0.6], [1.8, 0.5, 0.6])])

    /// All round from the middle.
    private static func ring(_ count: Int, _ shift: Float) -> [simd_float4x4] {
        (0..<count).map { i in
            let turn = (Float(i) + shift) / Float(count) * 2 * .pi
            return pose([0.3 * sin(turn), 0.1 * cos(2 * turn), 0.3 * cos(turn) + 0.3], turn: turn, tilt: i % 2 == 0 ? 0.2 : -0.3)
        }
    }

    /// A room, the photos of it, and where it is looked at from afterwards.
    private static let walks: [(String, Room, [simd_float4x4], [simd_float4x4])] = {
        // A wall cuts into it: L-shaped. Along both legs, and back.
        let corner = Room(half: [2, 1.2, 2], blocks: [([0.4, -1.2, 0.4], [2, 1.2, 2])])
        func legs(_ count: Int, _ shift: Float) -> [simd_float4x4] {
            (0..<count).map { i in
                let t = (Float(i) + shift) / Float(count), turn = t * 6 * .pi, tilt: Float = i % 2 == 0 ? 0.15 : -0.25
                return t < 0.5 ? pose([-0.8, 0, 1.2 - 4 * t], turn: turn, tilt: tilt) : pose([-0.8 + 4 * (t - 0.5), 0, -0.8], turn: turn, tilt: tilt)
            }
        }
        // Long and narrow, walked from one end to the other, looking left and right.
        let hall = Room(half: [0.9, 1.2, 2.6])
        func along(_ count: Int, _ shift: Float) -> [simd_float4x4] {
            (0..<count).map { i in
                let t = (Float(i) + shift) / Float(count)
                return pose([0.15 * sin(9 * t), 0, 2 - 4 * t], turn: Float(i % 4) * .pi / 2 + 0.5 * shift, tilt: i % 3 == 0 ? 0.2 : -0.2)
            }
        }
        return [
            ("a furnished room, all round", furnished, ring(16, 0), ring(16, 0.5)),
            ("an L-shaped room, along both legs", corner, legs(24, 0), legs(24, 0.5)),
            ("a hall, from end to end", hall, along(24, 0), along(24, 0.5)),
        ]
    }()

    private struct Score: CustomStringConvertible {
        /// Means over the photos.
        var psnr = 0.0, ssim = 0.0
        /// Of the pixels something else than the room shows through, of the splats more than 6 cm from everything there is.
        var holes = 0.0, floaters = 0.0
        /// The middle one, in metres, against the LiDAR of the photo, and on how much of the photos that could be told.
        var depth = 0.0, measured = 0.0
        var description: String {
            String(format: "%.2f dB, SSIM %.3f, holes %.2f %%, floaters %.2f %%, depth %.1f mm", psnr, ssim, holes * 100, floaters * 100, depth * 1_000)
        }
    }

    /// - Parameters:
    ///   - recorded: where the photos are said to be from, in ARKit's world. That is where the cloud is looked at from.
    ///   - taken: where they are really from, in the room.
    @MainActor private func judge(
        _ cloud: YapSplatCloud, recorded: [simd_float4x4], taken: [simd_float4x4], gains: [Float], in room: Room, world: simd_float4x4
    ) throws -> Score {
        var score = Score(), off: [Float] = [], holes = 0
        let color = try stage(cloud), pixels = 160 * 120
        for (i, camera) in recorded.enumerated() {
            let mine = try drawn(color, camera, isDark: false), dark = try drawn(color, camera, isDark: true)
            let match = Self.compare(mine, Self.photo(taken[i], room, gains[i]))
            score.psnr += match.psnr / Double(recorded.count)
            score.ssim += match.ssim / Double(recorded.count)
            // The same splats, colored by how far they are: a third of the way in each of red, green and blue. The sum of the
            // three is as good as 10 bits, and what is mixed of several splats is mixed of their depths.
            let into = camera.inverse, third: Float = 1.7
            let far = try stage(YapSplatCloud(
                positions: cloud.positions, scales: cloud.scales, rotations: cloud.rotations, opacities: cloud.opacities,
                colors: cloud.positions.map { p in
                    let z = -(into * SIMD4(p.x, -p.y, -p.z, 1)).z / third
                    return (simd_clamp(SIMD3(z, z - 1, z - 2), .zero, .one) - 0.5) / YapSplatCloud.shC0
                }))
            let depth = try drawn(far, camera, isDark: true)
            let eye = SIMD3(taken[i].columns.3.x, taken[i].columns.3.y, taken[i].columns.3.z)
            for p in 0..<pixels {
                let through = Int(mine[p * 4]) - Int(dark[p * 4])
                guard through <= 23 else { holes += 1; continue }
                // Without the share of what is behind it: 0xF7 when it is light, and 0x13, 0x13, 0x15 when it is dark.
                let behind = Float(max(0, through)) / Float(0xF7 - 0x13), sum = Float(Int(depth[p * 4]) + Int(depth[p * 4 + 1]) + Int(depth[p * 4 + 2]))
                let z = third * (sum - behind * Float(0x13 + 0x13 + 0x15)) / (1 - behind) / 255
                off.append(abs(z - room.hit(eye, Self.along(taken[i], Float(p % 160) + 0.5, Float(p / 160) + 0.5))))
            }
        }
        off.sort()
        score.depth = Double(try XCTUnwrap(off.isEmpty ? nil : off[off.count / 2]))
        score.measured = Double(off.count) / Double(recorded.count * pixels)
        score.holes = Double(holes) / Double(recorded.count * pixels)
        let home = world.inverse
        score.floaters = Double(cloud.positions.filter { p in
            let q = home * SIMD4(p.x, -p.y, -p.z, 1)
            return room.away(SIMD3(q.x, q.y, q.z)) > 0.06
        }.count) / Double(cloud.count)
        return score
    }

    /// PSNR over red, green and blue, and SSIM of the brightness over windows of 7 by 7.
    private static func compare(_ a: [UInt8], _ b: [UInt8]) -> (psnr: Double, ssim: Double) {
        let width = 160, height = 120
        var error = 0.0
        func light(_ rgba: [UInt8]) -> [Double] {
            (0..<(width * height)).map { (0.299 * Double(rgba[$0 * 4]) + 0.587 * Double(rgba[$0 * 4 + 1]) + 0.114 * Double(rgba[$0 * 4 + 2])) / 255 }
        }
        for p in 0..<(width * height) { for c in 0..<3 { error += pow((Double(a[p * 4 + c]) - Double(b[p * 4 + c])) / 255, 2) } }
        let x = light(a), y = light(b)
        var total = 0.0, count = 0.0
        for top in stride(from: 0, through: height - 7, by: 2) {
            for left in stride(from: 0, through: width - 7, by: 2) {
                var sx = 0.0, sy = 0.0, xx = 0.0, yy = 0.0, xy = 0.0
                for j in top..<(top + 7) {
                    for i in left..<(left + 7) {
                        let u = x[j * width + i], v = y[j * width + i]
                        sx += u; sy += v; xx += u * u; yy += v * v; xy += u * v
                    }
                }
                let mx = sx / 49, my = sy / 49, vx = xx / 49 - mx * mx, vy = yy / 49 - my * my, both = xy / 49 - mx * my
                total += (2 * mx * my + 1e-4) * (2 * both + 9e-4) / ((mx * mx + my * my + 1e-4) * (vx + vy + 9e-4))
                count += 1
            }
        }
        return (-10 * log10(max(1e-9, error / Double(3 * width * height))), total / count)
    }

    @MainActor private func stage(_ cloud: YapSplatCloud) throws -> YapSpaceSplatMetalView {
        let view = try XCTUnwrap(YapSpaceSplatMetalView.make())
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 160, height: 120)
        XCTAssertTrue(view.load(cloud))
        return view
    }

    @MainActor private func drawn(_ view: YapSpaceSplatMetalView, _ camera: simd_float4x4, isDark: Bool) throws -> [UInt8] {
        let width = 160, height = 120
        let eye = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z), out = SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        view.setDark(isDark)
        view.setCamera(eye: eye, target: eye - out, fovDegrees: 2 * atan(60 / Float(130)) * 180 / .pi)
        let image = try XCTUnwrap(view.snapshotImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual([image.width, image.height], [width, height])
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        rgba.withUnsafeMutableBytes {
            CGContext(
                data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return rgba
    }

    /// Drawn with the app's own view and shader, against what is really to be seen from there. No pose and no exposure is
    /// fitted first.
    @MainActor private func look(_ cloud: YapSplatCloud, from cameras: [simd_float4x4], in room: Room, gain: Float = 1) throws -> (psnr: Double, holes: Double) {
        let width = 160, height = 120
        let view = try stage(cloud)
        var error = 0.0, holes = 0
        for camera in cameras {
            let mine = try drawn(view, camera, isDark: false), dark = try drawn(view, camera, isDark: true), real = Self.photo(camera, room, gain)
            for p in 0..<(width * height) {
                for c in 0..<3 { error += pow((Double(mine[p * 4 + c]) - Double(real[p * 4 + c])) / 255, 2) }
                // What is behind it shines through.
                if Int(mine[p * 4]) - Int(dark[p * 4]) > 23 { holes += 1 }
            }
        }
        let pixels = Double(cameras.count * width * height)
        return (-10 * log10(max(1e-9, error / (3 * pixels))), Double(holes) / pixels)
    }

    private static func along(_ camera: simd_float4x4, _ x: Float, _ y: Float) -> SIMD3<Float> {
        let d = camera * SIMD4((x - 80) / 130, -(y - 60) / 130, -1, 0)
        return SIMD3(d.x, d.y, d.z)
    }

    private static func photo(_ camera: simd_float4x4, _ room: Room, _ gain: Float) -> [UInt8] {
        let eye = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
        var rgba = [UInt8](repeating: 255, count: 160 * 120 * 4)
        for y in 0..<120 {
            for x in 0..<160 {
                let way = along(camera, Float(x) + 0.5, Float(y) + 0.5), rgb = Room.color(eye + way * room.hit(eye, way)) * gain
                for c in 0..<3 { rgba[(y * 160 + x) * 4 + c] = UInt8(min(max(rgb[c], 0), 1) * 255) }
            }
        }
        return rgba
    }

    /// The middle distance of a wall from where it is, over what lies near it.
    private static func off(_ points: [SIMD3<Float>], _ axis: Int, _ side: Float) -> Float? {
        let u = (axis + 1) % 3, v = (axis + 2) % 3
        let wall = points.filter { abs($0[axis] - side * half[axis]) < 0.15 && abs($0[u]) < half[u] - 0.2 && abs($0[v]) < half[v] - 0.2 }
        return wall.count > 100 ? wall.map { $0[axis] - side * half[axis] }.sorted()[wall.count / 2] : nil
    }

    /// In the coordinates of a `.ply` (Y down). The box is the same upside down.
    private static func inwards(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let gap = half - simd_abs(p)
        var out = SIMD3<Float>.zero
        let axis = gap.x < gap.y ? (gap.x < gap.z ? 0 : 2) : (gap.y < gap.z ? 1 : 2)
        out[axis] = p[axis] > 0 ? -1 : 1
        return out
    }

    /// How far apart what should be one flat wall lies: the middle distance from a plane laid through each of them.
    private static func thickness(_ points: [SIMD3<Float>]) -> Float {
        var off: [Float] = []
        for axis in 0..<3 {
            for side: Float in [-1, 1] {
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                let wall = points.filter { abs($0[axis] - side * half[axis]) < 0.15 && abs($0[u]) < half[u] - 0.25 && abs($0[v]) < half[v] - 0.25 }
                guard wall.count > 30 else { continue }
                var A = simd_float3x3(0), b = SIMD3<Float>.zero
                for p in wall {
                    let row = SIMD3(1, p[u], p[v])
                    A += simd_float3x3(row * row.x, row * row.y, row * row.z)
                    b += row * p[axis]
                }
                let plane = A.inverse * b
                off += wall.map { abs($0[axis] - simd_dot(plane, SIMD3(1, $0[u], $0[v]))) }
            }
        }
        off.sort()
        return off.isEmpty ? .infinity : off[off.count / 2]
    }

    /// Middle distance of the splats from the nearest wall.
    private func offWall(_ cloud: YapSplatCloud) throws -> Float {
        let off = cloud.positions.map { p -> Float in
            let gap = Self.half - simd_abs(p)
            return abs(min(gap.x, min(gap.y, gap.z)))
        }.sorted()
        return try XCTUnwrap(off.isEmpty ? nil : off[off.count / 2])
    }

    /// - Parameter told: the poses that are written down, when they are not where the photos were taken.
    private func scan(cameras: [simd_float4x4], told: [simd_float4x4]? = nil, gains: [Float]? = nil, room: Room = .box) throws -> Data {
        let width = 160, height = 120, depthWidth = 96, depthHeight = 72, focal: Float = 130
        var recorder = YapScanCapture.Recorder()
        for (i, camera) in cameras.enumerated() {
            let eye = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z), rgba = Self.photo(camera, room, gains?[i] ?? 1)
            var depth = [UInt16](repeating: 0, count: depthWidth * depthHeight)
            for y in 0..<depthHeight {
                for x in 0..<depthWidth {
                    // The way is one metre deep, so how often it fits is the depth.
                    let t = room.hit(eye, Self.along(camera, (Float(x) + 0.5) * 160 / 96, (Float(y) + 0.5) * 120 / 72))
                    depth[y * depthWidth + x] = UInt16((t * 1_000).rounded()).littleEndian
                }
            }
            recorder.append(
                timestamp: Double(i), cameraToWorld: told?[i] ?? camera,
                intrinsics: simd_float3x3(SIMD3(focal, 0, 0), SIMD3(0, focal, 0), SIMD3(80, 60, 1)),
                sourceWidth: width, sourceHeight: height, rgbWidth: width, rgbHeight: height, rgbJPEG: try jpeg(rgba, width, height),
                depthWidth: depthWidth, depthHeight: depthHeight, depthMillimeters: depth.withUnsafeBytes { Data($0) },
                confidence: Data(repeating: 2, count: depthWidth * depthHeight), isSmoothedDepth: true, trackingState: "normal",
                exposureDuration: 0.01, exposureOffset: 0
            )
        }
        return try XCTUnwrap(recorder.encode(planes: [], objects: [], voxelSize: 0.02, splatCount: 0))
    }

    private func jpeg(_ rgba: [UInt8], _ width: Int, _ height: Int) throws -> Data {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(rgba) as CFData)), space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent
        ))
        let out = NSMutableData()
        let sink = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(sink, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(sink))
        return out as Data
    }

    /// The same bundle with something else in the manifest of every frame, or of some.
    /// - Parameters:
    ///   - says: how many frames it says there are.
    ///   - times: how often all of them are in it.
    private func edit(_ scan: Data, only: [Int]? = nil, says: Int? = nil, times: Int = 1, _ change: (inout [String: Any]) -> Void) throws -> Data {
        let length = Int(scan.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian })
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: scan[12..<(12 + length)]) as? [String: Any])
        var frames = try XCTUnwrap(manifest["frames"] as? [[String: Any]])
        for i in only ?? Array(frames.indices) { change(&frames[i]) }
        frames = (0..<times).flatMap { _ in frames }
        manifest["frameCount"] = says ?? frames.count
        manifest["frames"] = frames
        let json = try JSONSerialization.data(withJSONObject: manifest)
        var out = Data(scan[0..<8]), size = UInt32(json.count).littleEndian
        withUnsafeBytes(of: &size) { out.append(contentsOf: $0) }
        return out + json + scan[(12 + length)...]
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    @discardableResult func next() -> Int { lock.withLock { count += 1; return count } }
}

/// Stands still until it is set.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = 0.0
    var now: Double {
        get { lock.withLock { time } }
        set { lock.withLock { time = newValue } }
    }
}

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var stages: [SpaceSplatTrainer.Stage] = []
    var all: [SpaceSplatTrainer.Stage] { lock.withLock { stages } }
    /// - Returns: how often this one was reached by now.
    func add(_ stage: SpaceSplatTrainer.Stage) -> Int { lock.withLock { stages.append(stage); return stages.count { $0 == stage } } }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false
    var isUp: Bool { lock.withLock { up } }
    func raise() { lock.withLock { up = true } }
}

/// How long ago something happened for the first time.
private final class Moment: @unchecked Sendable {
    private let lock = NSLock()
    private var at: ContinuousClock.Instant?
    func mark() { lock.withLock { if at == nil { at = .now } } }
    var seconds: Double? {
        lock.withLock { at.map { let d = $0.duration(to: .now).components; return Double(d.seconds) + Double(d.attoseconds) * 1e-18 } }
    }
}

/// The same numbers every time (-1...1).
private struct SystemRandom {
    var state: UInt64
    mutating func next() -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(state >> 40) / Float(1 << 23) - 1
    }
}
