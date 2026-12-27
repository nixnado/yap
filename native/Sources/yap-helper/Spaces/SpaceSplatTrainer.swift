import Compression
import CoreGraphics
import Dispatch
import Foundation
import ImageIO
import Metal
import simd

/// Pure-Metal differentiable 3D Gaussian Splatting trainer for local Mac compute offload.
///
/// Runs strictly on the GPU (never touches the ANE, so dictation never contends) with no Python and no cloud. It starts
/// from the fused LiDAR surface of a `.yapscan` and then fits every splat to the photos: place, turn, size, color and
/// opacity. The photos of a handheld scan disagree with each other, so what differs between them is fitted as well and
/// kept out of the room: the exposure and the last centimetres of the pose of each frame. What comes out lies where
/// ARKit's own poses put the room (`Anchor`): RoomPlan's walls, pins and the world map are measured from there.
///
/// The projection is the one of `YapSplatShaders`, term by term. What is learned here is what the iPhone draws.
enum SpaceSplatTrainer {
    struct Config: Sendable {
        /// Longest side of the photos trained against (aspect ratio preserved).
        var maxTrainSide: Int = 512
        /// Voxel pitch of the LiDAR surface in metres; grows if the scene would exceed `initialSplats`.
        var initialVoxelSize: Float = 0.015
        /// Splats the LiDAR surface may start with. The rest of `maxSplats` goes where the photos show detail.
        var initialSplats: Int = 300_000
        /// Upper bound on the splats returned (56 bytes each in the `.ply`).
        var maxSplats: Int = 420_000
        /// Full passes over the keyframes. Cut short to stay within `maxSeconds`.
        var epochs: Int = 36
        /// How many of the epochs run at half resolution first.
        var coarseEpochs: Int = 3
        /// Most keyframes taken from the `.yapscan`.
        var maxFrames: Int = 120
        /// What all of it may take, from reading the scan to the finished cloud. On a slower or a busy GPU there are fewer
        /// passes then, and a failure when there is no time for `leastPasses`. Well inside the 240 s the iPhone waits.
        var maxSeconds: Double = 60
        /// Fewer full-size passes than this and what the iPhone made of the same scan by itself is as good.
        var leastPasses: Int = 8

        // What the loss is made of.
        var ssimWeight: Float = 0.4
        var depthWeight: Float = 0.6
        /// How strongly splats are kept lying on the surface.
        var upright: Float = 0.5
        // Learning rates at the start.
        var positionRate: Float = 0.002
        var colorRate: Float = 0.03
        var opacityRate: Float = 0.15
        var scaleRate: Float = 0.06
        var rotationRate: Float = 0.03
        var poseRate: Float = 0.7
        var exposureRate: Float = 0.5

        /// Buffers are measured by these. Nothing is allocated by a number that was not looked at.
        func validated() throws -> Config {
            let rates = [positionRate, colorRate, opacityRate, scaleRate, rotationRate, poseRate, exposureRate]
            guard (64...2_048).contains(maxTrainSide), initialVoxelSize.isFinite, (0.003...0.5).contains(initialVoxelSize),
                  (YapSplatBuilder.minVoxels...mostSplats).contains(maxSplats), (YapSplatBuilder.minVoxels...mostSplats).contains(initialSplats),
                  (1...10_000).contains(epochs), (0..<epochs).contains(coarseEpochs), (1...10_000).contains(leastPasses),
                  (2...YapScanCapture.maxFrames).contains(maxFrames), maxSeconds.isFinite, maxSeconds > 0, maxSeconds <= 3_600,
                  (0...1).contains(ssimWeight), (0...10).contains(depthWeight), (0...1).contains(upright),
                  rates.allSatisfy({ (0...10).contains($0) }) else { throw Failure.invalidConfig }
            return self
        }
    }

    /// Where a photo was taken from as it turned out, in ARKit's world (Y up), and how it was exposed: what is on the photo
    /// is `gain` times the color of the room, plus `bias`.
    struct Camera: Sendable, Equatable {
        /// `FrameMeta.index`.
        let index: Int
        let cameraToWorld: simd_float4x4
        let gain: SIMD3<Float>
        let bias: SIMD3<Float>
    }

    struct Output: Sendable {
        let plyData: Data
        let splatCount: Int
        let framesUsed: Int
        /// Over the first pass and over the last one, against the photos trained on.
        let initialPSNR: Double
        let finalPSNR: Double
        let elapsedMs: Int
        /// Full-size passes over the photos.
        let passes: Int
        /// There was no time for all that was planned: fewer passes, or poses that were not laid on each other to the end.
        let isCutShort: Bool
        let cameras: [Camera]
    }

    enum Failure: Error, Equatable, Sendable {
        case invalidBundle
        case tooFewFrames
        case metalUnavailable
        case cancelled
        case outputTooLarge
        case invalidConfig
        case notEnoughMemory
        /// `maxSeconds` went by before there was anything worth having.
        case timedOut
        /// The photos do not say enough about the room, or the numbers went out of bounds.
        case poorQuality
    }

    /// Maximum raw `.ply` output bytes returned over Mac Compute E2EE (~28 MB raw -> ~37.3 MB base64 < 40 MB envelope).
    static let maxOutputPLYBytes = 28 * 1024 * 1024
    /// What fits into that at 56 bytes for each, with a kilobyte for the header.
    static let mostSplats = (maxOutputPLYBytes - 1_024) / 56

    /// How far it is. Between two of them is what can take long and cannot be broken off.
    enum Stage: Equatable, Sendable { case frame, aligned, seeded, buffer, step, trained, written }

    /// What it asks of the world around it. A test has a clock of its own.
    struct Surroundings: Sendable {
        /// Seconds that go on while the Mac sleeps, as the iPhone's do.
        var now: @Sendable () -> Double = {
            let d = Surroundings.start.duration(to: .now).components
            return Double(d.seconds) + Double(d.attoseconds) * 1e-18
        }
        /// Asked right before a GPU command is submitted. If false, that is `cancelled`.
        var mayTrain: @Sendable () -> Bool = { true }
        /// Runs `submit` (which calls `command.commit()`) only while training is allowed; synchronized with cancellation.
        var commitCommand: @Sendable (() -> Void) -> Bool = { submit in
            submit()
            return true
        }
        /// Told from any thread.
        var reached: @Sendable (Stage) -> Void = { _ in }
        private static let start = ContinuousClock.now
        init(
            now: (@Sendable () -> Double)? = nil,
            mayTrain: @escaping @Sendable () -> Bool = { true },
            commitCommand: (@Sendable (() -> Void) -> Bool)? = nil,
            reached: @escaping @Sendable (Stage) -> Void = { _ in }
        ) {
            if let now { self.now = now }
            self.mayTrain = mayTrain
            self.commitCommand = commitCommand ?? { [mayTrain] submit in
                guard mayTrain() else { return false }
                submit()
                return true
            }
            self.reached = reached
        }
    }

    static func train(
        yapscan: Data,
        config: Config = Config(),
        surroundings: Surroundings = Surroundings(),
        shouldStop: @escaping @Sendable () -> Bool = { false }
    ) throws -> Output {
        let config = try config.validated()
        let watch = Watch(seconds: config.maxSeconds, surroundings: surroundings, shouldStop: shouldStop)
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw Failure.metalUnavailable
        }
        // That turns away what no recorder writes, before it reads the frames: too much of a manifest, more frames than
        // `maxFrames`, or another number of them than it says.
        guard let decoded = try? YapScanCapture.decode(yapscan), let first = decoded.manifest.frames.first else { throw Failure.invalidBundle }
        try watch.check()

        let plan = try MemoryPlan(
            config: config, frames: decoded.manifest.frames.count, photoWidth: first.rgbWidth, photoHeight: first.rgbHeight,
            budget: MemoryPlan.budget(recommended: device.recommendedMaxWorkingSetSize, inUse: device.currentAllocatedSize)
        )
        var frames = try loadFrames(yapscan, decoded.manifest.frames, payloadStart: decoded.payloadOffset, plan: plan, watch: watch)
        let recorded = frames.map(\.camToWorld)

        var aligner = try Aligner(frames, watch: watch)
        // Its own share of the time, so that something is left to train with.
        let isAligned = try aligner.run(watch: watch, until: 0.4)
        for i in frames.indices { frames[i].camToWorld = aligner.poses[i] }
        watch.reached(.aligned)
        try watch.check()

        let seeds = try seedSplats(frames, voxelSize: config.initialVoxelSize, limit: min(config.initialSplats, plan.maxSplats), watch: watch)
        guard seeds.count >= YapSplatBuilder.minVoxels else { throw Failure.tooFewFrames }
        watch.reached(.seeded)
        try watch.check()

        let engine = try Engine(device: device, queue: queue, frames: frames, seeds: seeds, config: config, maxSplats: plan.maxSplats, watch: watch)
        try watch.check()
        let run = try engine.run(watch: watch)
        watch.reached(.trained)
        if watch.isCancelled { throw Failure.cancelled }

        let fitted = engine.cameras()
        let back = Anchor.motion(from: fitted.map(\.cameraToWorld), to: recorded, seen: frames.map(Anchor.points))
        let cloud = try engine.cloud(movedBy: back)
        guard cloud.count >= YapSplatBuilder.minVoxels else { throw Failure.poorQuality }
        let ply = cloud.encodePLY()
        guard ply.count <= maxOutputPLYBytes else { throw Failure.outputTooLarge }
        watch.reached(.written)
        // The last word on the time, with nothing left to do.
        let isLate = try watch.isLate(passes: run.passes, least: config.leastPasses)
        return Output(
            plyData: ply,
            splatCount: cloud.count,
            framesUsed: frames.count,
            initialPSNR: run.first,
            finalPSNR: run.last,
            elapsedMs: max(1, Int((watch.elapsed * 1000).rounded())),
            passes: run.passes,
            isCutShort: run.isCutShort || !isAligned || isLate,
            cameras: fitted.map { Camera(index: $0.index, cameraToWorld: back * $0.cameraToWorld, gain: $0.gain, bias: $0.bias) }
        )
    }

    // MARK: - Time and memory

    /// One clock for all of it, and whether somebody wants it to stop.
    private struct Watch: Sendable {
        private let start: Double
        let seconds: Double
        private let surroundings: Surroundings
        private let shouldStop: @Sendable () -> Bool

        init(seconds: Double, surroundings: Surroundings, shouldStop: @escaping @Sendable () -> Bool) {
            start = surroundings.now()
            self.seconds = seconds
            self.surroundings = surroundings
            self.shouldStop = shouldStop
        }
        var elapsed: Double { surroundings.now() - start }
        var mayTrain: Bool { surroundings.mayTrain() }
        func commitCommand(_ submit: () -> Void) -> Bool {
            guard !isCancelled else { return false }
            return surroundings.commitCommand(submit)
        }
        func reached(_ stage: Stage) { surroundings.reached(stage) }
        var left: Double { seconds - elapsed }
        var isCancelled: Bool { shouldStop() }
        /// - Parameter share: of the time, that must not be used up.
        func isOver(_ share: Double = 1) -> Bool { elapsed >= seconds * share || isCancelled }
        func check() throws {
            if isCancelled { throw Failure.cancelled }
            if left <= 0 { throw Failure.timedOut }
        }
        /// After something that could not be broken off: whether the time went by over it. What there is by then is still
        /// worth having after `least` passes, and nothing before.
        func isLate(passes: Int, least: Int) throws -> Bool {
            if isCancelled { throw Failure.cancelled }
            guard left <= 0 else { return false }
            guard passes >= least else { throw Failure.timedOut }
            return true
        }
    }

    /// What the GPU has under way, how long a step takes it, and how many it gave up on. It says so on a thread of its own.
    final class Pace: @unchecked Sendable {
        private let lock = NSLock()
        private var underWay = 0, given = 0, ended = -Double.infinity, coarse = 0.0, full = 0.0
        var faults: Int { lock.withLock { given } }
        func begin() { lock.withLock { underWay += 1 } }
        func end(isCoarse: Bool, begun: Double, now: Double, isDone: Bool) {
            lock.withLock {
                underWay -= 1
                if !isDone { given += 1 }
                // One after the other: it had not begun before the last one was done.
                let took = max(0, now - max(begun, ended))
                ended = now
                // The slower ones count for a while. The GPU is shared.
                if isCoarse { coarse = max(took, 0.7 * coarse + 0.3 * took) } else { full = max(took, 0.7 * full + 0.3 * took) }
            }
        }
        /// What is under way and one more. Nothing when there was no step yet to go by.
        func needed(isCoarse: Bool) -> Double {
            lock.withLock { Double(underWay + 1) * (isCoarse ? coarse : full > 0 ? full : 4 * coarse) }
        }
    }

    /// What is trained on how much memory. A Mac shares it between the GPU, the recognizer and everything else.
    struct MemoryPlan: Equatable {
        static let bytesPerSplat = 64 + 128 + 16 + 48 + Engine.gradFloats * 4
        private(set) var width: Int
        private(set) var height: Int
        private(set) var frames: Int
        private(set) var maxSplats: Int

        /// Of the photos in both sizes with their depth, here and on the GPU; of what is drawn, once; of the splats.
        var bytes: Int {
            let pixels = width * height, tiles = ((width + Engine.tile - 1) / Engine.tile) * ((height + Engine.tile - 1) / Engine.tile)
            // And 2.5 MB for each frame while it is laid on the others.
            return frames * (pixels * 20 + 2_500_000) + pixels * (32 + 48 + 16) + tiles * (Engine.tileSplats * 12 + 4) + maxSplats * Self.bytesPerSplat
        }

        /// A quarter of what the GPU can work with and is not in use, and never more than a gigabyte.
        static func budget(recommended: UInt64, inUse: Int) -> Int {
            let free = max(0, Int(clamping: recommended) - max(0, inUse))
            return min(1 << 30, free / 4)
        }

        init(config: Config, frames count: Int, photoWidth: Int, photoHeight: Int, budget: Int) throws {
            guard (16...8_192).contains(photoWidth), (16...8_192).contains(photoHeight) else { throw Failure.invalidBundle }
            var side = config.maxTrainSide
            func size(_ side: Int) -> (Int, Int) {
                let scale = min(1, Double(side) / Double(max(photoWidth, photoHeight)))
                // Even, so that half of it is whole.
                return (max(64, Int((Double(photoWidth) * scale / 2).rounded()) * 2), max(64, Int((Double(photoHeight) * scale / 2).rounded()) * 2))
            }
            (width, height) = size(side)
            frames = min(count, config.maxFrames)
            maxSplats = config.maxSplats
            // What is missed least goes first: splats were found to matter less than sharp photos, and photos less than many.
            while bytes > budget {
                if maxSplats > 150_000 {
                    maxSplats = max(150_000, maxSplats - max(1, (bytes - budget + Self.bytesPerSplat - 1) / Self.bytesPerSplat))
                } else if side > 320 {
                    side = max(320, side * 7 / 8)
                    (width, height) = size(side)
                } else if frames > 40 {
                    frames -= 1
                } else {
                    throw Failure.notEnoughMemory
                }
            }
        }
    }

    // MARK: - Reading the scan

    private static let flipX180 = simd_float4x4(diagonal: SIMD4<Float>(1, -1, -1, 1))

    /// The photo and the depth at one training resolution.
    fileprivate struct Level {
        let width: Int
        let height: Int
        let rgba: [UInt8]
        /// Per pixel: depth in millimetres, then how far it is trusted (0...255). `noSurface` where nothing is known to be.
        let depth: [SIMD2<UInt16>]
    }

    private static let noSurface: UInt16 = 0xFFFF

    fileprivate struct Frame {
        let meta: YapScanCapture.FrameMeta
        var camToWorld: simd_float4x4
        /// PLY world (Y down) to a camera that looks along +Z with Y down.
        var view: simd_float4x4 { flipX180 * camToWorld.inverse * flipX180 }
        let full: Level
        let half: Level
        let depthMM: [UInt16]
        let conf: [UInt8]?

        func intrinsics(_ width: Int, _ height: Int) -> SIMD4<Float> {
            let sx = Float(width) / Float(meta.sourceWidth), sy = Float(height) / Float(meta.sourceHeight)
            return SIMD4(meta.intrinsics[0] * sx, meta.intrinsics[4] * sy, meta.intrinsics[6] * sx, meta.intrinsics[7] * sy)
        }
    }

    private static func loadFrames(
        _ scan: Data, _ all: [YapScanCapture.FrameMeta], payloadStart: Int, plan: MemoryPlan, watch: Watch
    ) throws -> [Frame] {
        // Evenly over the whole walk.
        let metas = (0..<plan.frames).map { all[$0 * all.count / plan.frames] }
        guard metas.count >= 2 else { throw Failure.tooFewFrames }
        let width = plan.width, height = plan.height

        func slice(_ offset: Int, _ length: Int) -> Data? {
            guard offset >= 0, length > 0, length <= scan.count, offset <= scan.count - payloadStart - length else { return nil }
            let start = scan.startIndex + payloadStart + offset
            return scan[start..<(start + length)]
        }
        func load(_ meta: YapScanCapture.FrameMeta) -> Frame? {
            let pixels = meta.depthWidth.multipliedReportingOverflow(by: meta.depthHeight)
            guard meta.cameraToWorld.count == 16, meta.intrinsics.count == 9,
                  meta.cameraToWorld.allSatisfy(\.isFinite), meta.intrinsics.allSatisfy(\.isFinite),
                  // Four times what the LiDAR of an iPhone has.
                  meta.depthWidth > 4, meta.depthHeight > 4, !pixels.overflow, pixels.partialValue <= 200_000,
                  meta.sourceWidth > 0, meta.sourceHeight > 0,
                  (0.1...20).contains(meta.intrinsics[0] / Float(meta.sourceWidth)), (0.1...20).contains(meta.intrinsics[4] / Float(meta.sourceHeight)),
                  (-1...2).contains(meta.intrinsics[6] / Float(meta.sourceWidth)), (-1...2).contains(meta.intrinsics[7] / Float(meta.sourceHeight)),
                  let jpeg = slice(meta.rgbOffset, meta.rgbLength), let packed = slice(meta.depthOffset, meta.depthLength),
                  // Unpacking a photo is most of the work. Nothing that is late is worth the next step.
                  let photo = openJPEG(jpeg, width: meta.rgbWidth, height: meta.rgbHeight), !watch.isOver(),
                  let rgba = draw(photo, width: width, height: height), !watch.isOver(),
                  let halfRGBA = draw(photo, width: width / 2, height: height / 2), !watch.isOver(),
                  let raw = unpack(packed, meta.depthFormat, bytes: pixels.partialValue * 2) else { return nil }
            let depth = raw.withUnsafeBytes { bytes in
                (0..<pixels.partialValue).map { UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self)) }
            }
            let conf = slice(meta.confOffset, meta.confLength).flatMap { unpack($0, meta.confFormat, bytes: pixels.partialValue) }.map { [UInt8]($0) }
            let c = meta.cameraToWorld
            let pose = simd_float4x4(columns: (
                SIMD4(c[0], c[1], c[2], c[3]), SIMD4(c[4], c[5], c[6], c[7]),
                SIMD4(c[8], c[9], c[10], c[11]), SIMD4(c[12], c[13], c[14], c[15])
            ))
            // A turn and a place in a room, nothing else: what is far out would not fit the grids.
            let isTurn = [pose.columns.0, pose.columns.1, pose.columns.2].allSatisfy { abs(simd_length($0) - 1) < 0.05 }
            guard isTurn, abs(pose.determinant - 1) < 0.1, abs(pose.columns.3.w - 1) < 0.01,
                  simd_reduce_max(simd_abs(pose.columns.3)) < 100 else { return nil }
            func level(_ w: Int, _ h: Int, _ rgba: [UInt8]) -> Level {
                Level(width: w, height: h, rgba: rgba, depth: spreadDepth(depth, conf, meta.depthWidth, meta.depthHeight, w, h))
            }
            return Frame(
                meta: meta, camToWorld: pose,
                full: level(width, height, rgba), half: level(width / 2, height / 2, halfRGBA), depthMM: depth, conf: conf
            )
        }
        var out = [Frame?](repeating: nil, count: metas.count)
        out.withUnsafeMutableBufferPointer { slots in
            let slots = Slots(base: slots.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: metas.count) { i in
                if !watch.isOver() { slots.base[i] = autoreleasepool { load(metas[i]) } }
                watch.reached(.frame)
            }
        }
        try watch.check()
        let frames = out.compactMap { $0 }
        guard frames.count >= 2 else { throw Failure.tooFewFrames }
        // One photo that did not make it is no harm. A bundle that is broken all over is not quietly made a room of.
        guard frames.count * 10 >= metas.count * 9 || metas.count - frames.count <= 1 else { throw Failure.invalidBundle }
        return frames
    }

    /// Lets `concurrentPerform` fill an array, one place per iteration.
    private struct Slots<Element>: @unchecked Sendable { let base: UnsafeMutablePointer<Element> }

    /// The depth map at the size of the photo, bilinear on surfaces. It is not trusted at edges, where LiDAR smears.
    private static func spreadDepth(_ depth: [UInt16], _ conf: [UInt8]?, _ dw: Int, _ dh: Int, _ w: Int, _ h: Int) -> [SIMD2<UInt16>] {
        var out = [SIMD2<UInt16>](repeating: SIMD2(0, noSurface), count: w * h)
        for y in 0..<h {
            let fy = min(max((Float(y) + 0.5) * Float(dh) / Float(h) - 0.5, 0), Float(dh - 1) - 0.001)
            let y0 = Int(fy), ty = fy - Float(y0)
            for x in 0..<w {
                let fx = min(max((Float(x) + 0.5) * Float(dw) / Float(w) - 0.5, 0), Float(dw - 1) - 0.001)
                let x0 = Int(fx), tx = fx - Float(x0), o = y0 * dw + x0
                let a = Float(depth[o]), b = Float(depth[o + 1]), c = Float(depth[o + dw]), d = Float(depth[o + dw + 1])
                let low = min(min(a, b), min(c, d)), high = max(max(a, b), max(c, d))
                guard low > 150, high < 5_500 else { continue }
                let z = (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty
                var trust: UInt16 = 0
                if high - low < 0.045 * low, high < 5_000 {
                    let level = conf.map { min(min($0[o], $0[o + 1]), min($0[o + dw], $0[o + dw + 1])) } ?? 2
                    trust = level >= 2 ? 255 : level == 1 ? 80 : 0
                }
                out[y * w + x] = SIMD2(UInt16(z.rounded()), trust)
            }
        }
        return out
    }

    private static func unpack(_ data: Data, _ format: String, bytes: Int) -> Data? {
        if format.hasSuffix("_raw") { return data.count == bytes ? Data(data) : nil }
        guard bytes > 0, !data.isEmpty else { return nil }
        var out = Data(count: bytes)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src -> Int in
                guard let to = dst.bindMemory(to: UInt8.self).baseAddress, let from = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(to, bytes, from, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == bytes ? out : nil
    }

    /// Nil when it is not as large as it was said to be: what it takes to unpack it was not reckoned with.
    private static func openJPEG(_ data: Data, width: Int, height: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              image.width == width, image.height == height, width <= 8_192, height <= 8_192 else { return nil }
        return image
    }

    private static func draw(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? rgba : nil
    }

    // MARK: - The LiDAR surface

    /// As the shaders read it.
    struct Splat {
        /// xyz, and the size of a pixel at the closest photo that shows it (metres; large until it was seen).
        var pos: SIMD4<Float>
        /// rgb (0...1), opacity before the sigmoid.
        var colorOpa: SIMD4<Float>
        /// log of the size; z is across the surface. Then the normal LiDAR found, packed.
        var scale: SIMD4<Float>
        /// w, x, y, z.
        var rot: SIMD4<Float>
    }

    private struct Voxel {
        var sumPos: SIMD3<Float> = .zero
        var sumNormal: SIMD3<Float> = .zero
        var bestColor: SIMD3<Float> = .zero
        var weight: Float = 0
        var bestQuality: Float = 0
        var key: UInt64 = .max
    }

    /// Voxels by place, in the order they were found: a scan always gives the same splats.
    private struct VoxelGrid {
        private(set) var size: Float
        private(set) var cells: [Voxel] = []
        private var slots: [Int32]
        private var mask: Int

        init(size: Float, capacity: Int) {
            self.size = size
            var n = 1_024
            while n < capacity * 2 { n *= 2 }
            slots = [Int32](repeating: -1, count: n)
            mask = n - 1
            cells.reserveCapacity(capacity)
        }

        func cell(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((p / size).rounded(.down)) }
        static func key(_ c: SIMD3<Int32>) -> UInt64 {
            let m: UInt64 = 0x1F_FFFF
            return (UInt64(bitPattern: Int64(c.x)) & m) | (UInt64(bitPattern: Int64(c.y)) & m) << 21 | (UInt64(bitPattern: Int64(c.z)) & m) << 42
        }
        private func slot(_ key: UInt64) -> Int {
            var h = key &* 0x9E37_79B9_7F4A_7C15
            h ^= h >> 32
            var i = Int(truncatingIfNeeded: h) & mask
            while slots[i] >= 0, cells[Int(slots[i])].key != key { i = (i + 1) & mask }
            return i
        }
        func find(_ c: SIMD3<Int32>) -> Int? {
            let at = slots[slot(Self.key(c))]
            return at >= 0 ? Int(at) : nil
        }
        /// - Returns: false when the voxel is new and there is no room for it.
        mutating func add(_ v: Voxel, at c: SIMD3<Int32>, limit: Int) -> Bool {
            let key = Self.key(c), i = slot(key)
            if slots[i] < 0 {
                guard cells.count < limit else { return false }
                slots[i] = Int32(cells.count)
                var new = v
                new.key = key
                cells.append(new)
                return true
            }
            let at = Int(slots[i])
            // The other side of something thin does not belong to this one.
            guard simd_dot(cells[at].sumNormal, v.sumNormal) > 0 else { return true }
            cells[at].sumPos += v.sumPos
            cells[at].sumNormal += v.sumNormal
            cells[at].weight += v.weight
            if v.bestQuality > cells[at].bestQuality {
                cells[at].bestQuality = v.bestQuality
                cells[at].bestColor = v.bestColor
            }
            return true
        }
        mutating func coarsen(capacity: Int) {
            var next = VoxelGrid(size: size * 1.15, capacity: capacity)
            for v in cells { _ = next.add(v, at: next.cell(v.sumPos / v.weight), limit: .max) }
            self = next
        }
    }

    private struct Sample {
        let voxel: Voxel
        let position: SIMD3<Float>
        let isSure: Bool
    }

    private static func surfaceSamples(_ fr: Frame) -> [Sample] {
        let dw = fr.meta.depthWidth, dh = fr.meta.depthHeight, k = fr.intrinsics(dw, dh)
        let level = fr.full, c2w = fr.camToWorld
        let eye = SIMD3(c2w.columns.3.x, c2w.columns.3.y, c2w.columns.3.z)
        let turn = simd_float3x3(
            SIMD3(c2w.columns.0.x, c2w.columns.0.y, c2w.columns.0.z),
            SIMD3(c2w.columns.1.x, c2w.columns.1.y, c2w.columns.1.z),
            SIMD3(c2w.columns.2.x, c2w.columns.2.y, c2w.columns.2.z)
        )
        func depth(_ x: Int, _ y: Int) -> Float { Float(fr.depthMM[y * dw + x]) * 0.001 }
        func place(_ x: Int, _ y: Int, _ z: Float) -> SIMD3<Float> {
            SIMD3((Float(x) + 0.5 - k.z) * z / k.x, -(Float(y) + 0.5 - k.w) * z / k.y, -z)
        }
        var out: [Sample] = []
        out.reserveCapacity(dw * dh)
        for y in 1..<(dh - 1) {
            for x in 1..<(dw - 1) {
                let z = depth(x, y)
                guard z > 0.2, z < 5.5 else { continue }
                let l = depth(x - 1, y), r = depth(x + 1, y), u = depth(x, y - 1), d = depth(x, y + 1)
                guard min(min(l, r), min(u, d)) > 0.1 else { continue }
                let bend = max(abs(0.5 * (l + r) - z), abs(0.5 * (u + d) - z))
                let jump = max(max(abs(l - z), abs(r - z)), max(abs(u - z), abs(d - z)))
                var normal = simd_cross(place(x + 1, y, r) - place(x - 1, y, l), place(x, y - 1, u) - place(x, y + 1, d))
                let length = simd_length(normal)
                guard length > 1e-9 else { continue }
                normal = turn * (normal / length)
                let p = eye + turn * place(x, y, z), toEye = eye - p
                var facing = simd_dot(normal, toEye) / simd_length(toEye)
                if facing < 0 { normal = -normal; facing = -facing }
                let conf = fr.conf?[y * dw + x] ?? 2
                let isSure = conf >= 1 && z < 5 && facing > 0.2 && bend < max(0.02, 0.012 * z) && jump < max(0.08, 0.06 * z)
                let ix = min((2 * x + 1) * level.width / (2 * dw), level.width - 1), iy = min((2 * y + 1) * level.height / (2 * dh), level.height - 1)
                let o = (iy * level.width + ix) * 4
                let rgb = SIMD3(Float(level.rgba[o]), Float(level.rgba[o + 1]), Float(level.rgba[o + 2])) / 255
                let trust: Float = conf >= 2 ? 1 : conf == 1 ? 0.35 : 0.1
                let w = facing * trust / (z * z)
                // PLY is Y down.
                let ply = SIMD3(p.x, -p.y, -p.z), n = SIMD3(normal.x, -normal.y, -normal.z)
                out.append(Sample(
                    voxel: Voxel(sumPos: ply * w, sumNormal: n * w, bestColor: rgb, weight: w, bestQuality: w),
                    position: ply, isSure: isSure
                ))
            }
        }
        return out
    }

    private static func seedSplats(_ frames: [Frame], voxelSize: Float, limit: Int, watch: Watch) throws -> [Splat] {
        var samples = [[Sample]](repeating: [], count: frames.count)
        samples.withUnsafeMutableBufferPointer { slots in
            let slots = Slots(base: slots.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: frames.count) { i in if !watch.isOver() { slots.base[i] = surfaceSamples(frames[i]) } }
        }
        try watch.check()
        var grid = VoxelGrid(size: max(0.006, voxelSize), capacity: limit)
        for list in samples {
            try watch.check()
            for s in list where s.isSure {
                while !grid.add(s.voxel, at: grid.cell(s.position), limit: limit) { grid.coarsen(capacity: limit) }
            }
        }
        // Edges, glass and dark things: LiDAR is not sure of them, but a guess to train from is better than a hole.
        var guesses = VoxelGrid(size: grid.size * 1.6, capacity: limit / 3)
        for list in samples {
            try watch.check()
            for s in list where !s.isSure {
                let c = grid.cell(s.position)
                var isTaken = false
                search: for dz: Int32 in -1...1 { for dy: Int32 in -1...1 { for dx: Int32 in -1...1 {
                    if grid.find(c &+ SIMD3(dx, dy, dz)) != nil { isTaken = true; break search }
                } } }
                if !isTaken { _ = guesses.add(s.voxel, at: guesses.cell(s.position), limit: limit / 3) }
            }
        }
        return try splats(grid, opacity: 2.2, watch: watch) + splats(guesses, opacity: -0.4, watch: watch)
    }

    /// Two times 12 bits, octahedral: what a Float holds exactly.
    private static func packNormal(_ n: SIMD3<Float>) -> Float {
        let sum = abs(n.x) + abs(n.y) + abs(n.z)
        var e = SIMD2(n.x, n.y) / sum
        if n.z < 0 { e = SIMD2((1 - abs(e.y)) * (e.x >= 0 ? 1 : -1), (1 - abs(e.x)) * (e.y >= 0 ? 1 : -1)) }
        let q = ((e * 0.5 + 0.5) * 4_095).rounded(.toNearestOrAwayFromZero)
        return q.x + q.y * 4_096
    }

    private static func splats(_ grid: VoxelGrid, opacity: Float, watch: Watch) throws -> [Splat] {
        var out: [Splat] = []
        out.reserveCapacity(grid.cells.count)
        let v = grid.size
        for (at, cell) in grid.cells.enumerated() {
            if at % 8_192 == 0 { try watch.check() }
            let p = cell.sumPos / cell.weight, c = grid.cell(p)
            var near = SIMD4<Float>(repeating: 1e9), count = 0
            for dz: Int32 in -2...2 { for dy: Int32 in -2...2 { for dx: Int32 in -2...2 where dx != 0 || dy != 0 || dz != 0 {
                guard let j = grid.find(c &+ SIMD3(dx, dy, dz)) else { continue }
                count += 1
                let d = simd_distance_squared(grid.cells[j].sumPos / grid.cells[j].weight, p)
                if d < near.w, d > 1e-8 {
                    near.w = d
                    if near.w < near.z { near = SIMD4(near.x, near.y, near.w, near.z) }
                    if near.z < near.y { near = SIMD4(near.x, near.z, near.y, near.w) }
                    if near.y < near.x { near = SIMD4(near.y, near.x, near.z, near.w) }
                }
            } } }
            // Alone in the air.
            guard count >= 4 else { continue }
            let span = near.w < 1e8 ? sqrt(near.w) : 2 * v
            let across = log(min(max(span * 0.62, v * 0.5), v * 1.8))
            let n = simd_length(cell.sumNormal) > 1e-9 ? simd_normalize(cell.sumNormal) : SIMD3<Float>(0, -1, 0)
            // Turns +Z onto the normal. The viewer's cutaway reads it from there.
            let q = n.z < -0.9999 ? SIMD4<Float>(0, 1, 0, 0) : simd_normalize(SIMD4<Float>(1 + n.z, -n.y, n.x, 0))
            out.append(Splat(
                pos: SIMD4(p, 1e3), colorOpa: SIMD4(cell.bestColor, opacity),
                scale: SIMD4(across, across, across + log(Float(0.2)), packNormal(n)), rot: q
            ))
        }
        return out
    }

    // MARK: - Where the photos were taken from

    /// ARKit's poses are written down while it is still finding out where it is: neighbouring frames of a real scan were
    /// found one to four centimetres apart. Every pair that sees the same surface is laid on top of each other here, by
    /// its depth and by its picture, all at once. Nothing gets sharp without this.
    private struct Aligner {
        /// The picture at one size.
        struct Picture {
            let width: Int, height: Int
            let k: SIMD4<Float>
            /// How bright it is.
            let light: [Float]
            /// The same against its surroundings, whatever the exposure. That tells whether two photos show the same thing. It
            /// does not tell where: from closer by the surroundings are fewer, and every camera would be pulled backwards.
            let pattern: [Float]
            func at(_ u: Float, _ v: Float) -> SIMD3<Float>? { at(u, v, light) }
            func patternAt(_ u: Float, _ v: Float) -> Float? { at(u, v, pattern)?.x }
            private func at(_ u: Float, _ v: Float, _ light: [Float]) -> SIMD3<Float>? {
                guard u >= 1, v >= 1, u < Float(width - 2), v < Float(height - 2) else { return nil }
                let x = Int(u), y = Int(v), a = u - Float(x), b = v - Float(y), o = y * width + x
                let p = light[o], q = light[o + 1], r = light[o + width], s = light[o + width + 1]
                return SIMD3(
                    (p * (1 - a) + q * a) * (1 - b) + (r * (1 - a) + s * a) * b,
                    (q - p) * (1 - b) + (s - r) * b,
                    (r - p) * (1 - a) + (s - q) * a
                )
            }
        }
        struct View {
            let width: Int, height: Int
            let k: SIMD4<Float>
            /// In the camera (Y up, looking along -Z); z is 0 where nothing is known.
            let points: [SIMD3<Float>]
            let normals: [SIMD3<Float>]
            /// From coarse to fine.
            let pictures: [Picture]
            /// The points the others are asked about, as an index into `points`.
            let probes: [Int32]
        }

        private static let widths = [48, 96, 192, 384]
        private static let colorWeight: Float = 2
        private static let least: Float = 0.6
        let views: [View]
        private(set) var poses: [simd_float4x4]
        private let given: [simd_float4x4]

        init(_ frames: [Frame], watch: Watch) throws {
            poses = frames.map(\.camToWorld)
            given = poses
            guard let views = Self.each(frames.count, until: { watch.isOver() }, { Self.view(frames[$0]) }) else {
                try watch.check()
                throw Failure.timedOut
            }
            self.views = views
        }

        private static func view(_ fr: Frame) -> View {
            let w = fr.meta.depthWidth, h = fr.meta.depthHeight, k = fr.intrinsics(w, h)
            var points = [SIMD3<Float>](repeating: .zero, count: w * h), normals = points
            for y in 0..<h {
                for x in 0..<w {
                    let o = y * w + x, z = Float(fr.depthMM[o]) * 0.001
                    guard z > 0.2, z < 4.8, (fr.conf?[o] ?? 2) >= 1 else { continue }
                    points[o] = SIMD3((Float(x) + 0.5 - k.z) * z / k.x, -(Float(y) + 0.5 - k.w) * z / k.y, -z)
                }
            }
            var probes: [Int32] = []
            // About as many whatever the size of the map: how much is enough to go by is counted in them.
            let apart = max(1, w * h / 3_780)
            for y in 2..<(h - 2) {
                for x in 2..<(w - 2) {
                    let o = y * w + x, l = points[o - 2], r = points[o + 2], u = points[o - 2 * w], d = points[o + 2 * w]
                    guard points[o].z < 0, l.z < 0, r.z < 0, u.z < 0, d.z < 0 else { continue }
                    guard max(abs(l.z - r.z), abs(u.z - d.z)) < 0.08 * -points[o].z else { continue }
                    let n = simd_cross(r - l, u - d), length = simd_length(n)
                    guard length > 1e-9 else { continue }
                    normals[o] = n / length
                    // Spread out, and not in rows.
                    if (x &* 5 &+ y &* 11) % apart == 0 { probes.append(Int32(o)) }
                }
            }
            return View(width: w, height: h, k: k, points: points, normals: normals, pictures: pictures(fr), probes: probes)
        }

        private static func pictures(_ fr: Frame) -> [Picture] {
            let level = fr.full
            return widths.map { wanted in
                let step = max(1, level.width / wanted), w = level.width / step, h = level.height / step
                var light = [Float](repeating: 0, count: w * h)
                for y in 0..<h {
                    for x in 0..<w {
                        var sum = 0
                        for j in 0..<step {
                            for i in 0..<step {
                                let o = ((y * step + j) * level.width + x * step + i) * 4
                                sum += 3 * Int(level.rgba[o]) + 5 * Int(level.rgba[o + 1]) + 2 * Int(level.rgba[o + 2])
                            }
                        }
                        light[y * w + x] = Float(sum) / Float(2_550 * step * step)
                    }
                }
                // Mean and spread around each place, from sums over the picture.
                let r = max(3, w / 24)
                var one = [Double](repeating: 0, count: (w + 1) * (h + 1)), two = one
                for y in 0..<h {
                    var a = 0.0, b = 0.0
                    for x in 0..<w {
                        let v = Double(light[y * w + x])
                        a += v
                        b += v * v
                        one[(y + 1) * (w + 1) + x + 1] = one[y * (w + 1) + x + 1] + a
                        two[(y + 1) * (w + 1) + x + 1] = two[y * (w + 1) + x + 1] + b
                    }
                }
                var out = light
                for y in 0..<h {
                    for x in 0..<w {
                        let x0 = max(0, x - r), x1 = min(w, x + r + 1), y0 = max(0, y - r) * (w + 1), y1 = min(h, y + r + 1) * (w + 1)
                        let n = Double((x1 - x0) * (y1 - y0) / (w + 1))
                        let mean = (one[y1 + x1] - one[y0 + x1] - one[y1 + x0] + one[y0 + x0]) / n
                        let square = (two[y1 + x1] - two[y0 + x1] - two[y1 + x0] + two[y0 + x0]) / n
                        // The floor keeps the noise of an even wall from looking like a pattern.
                        out[y * w + x] = Float((Double(light[y * w + x]) - mean) / (max(0, square - mean * mean) + 0.0009).squareRoot())
                    }
                }
                // What is left over at the right and at the bottom is not in it.
                let k = fr.intrinsics(level.width, level.height) / Float(step)
                return Picture(width: w, height: h, k: k, light: light, pattern: out)
            }
        }

        private struct Pair { let a: Int, b: Int }
        private struct Pull {
            var H = [Double](repeating: 0, count: 36), g = [Double](repeating: 0, count: 6), used = 0
        }

        /// How much of a is in sight of b.
        private func overlap(_ a: Int, _ b: Int) -> Float {
            let t = poses[b].inverse * poses[a], from = views[a], to = views[b]
            var seen = 0, asked = 0
            for i in stride(from: 0, to: from.probes.count, by: 12) {
                let p = t * SIMD4(from.points[Int(from.probes[i])], 1)
                asked += 1
                guard p.z < -0.15 else { continue }
                let x = Int(-p.x / p.z * to.k.x + to.k.z), y = Int(p.y / p.z * to.k.y + to.k.w)
                guard x >= 0, y >= 0, x < to.width, y < to.height else { continue }
                let there = to.points[y * to.width + x].z
                if there < 0, abs(there - p.z) < 0.25 { seen += 1 }
            }
            return asked > 20 ? Float(seen) / Float(asked) : 0
        }

        private func pairs(_ least: Float, most: Int, until isOver: () -> Bool) -> [Pair]? {
            let n = views.count
            guard let share = Self.each(n, until: isOver, { a in (0..<n).map { a == $0 ? 0 : overlap(a, $0) } }) else { return nil }
            var out: [Pair] = []
            for a in 0..<n {
                let best = (0..<n).filter { share[a][$0] > least }.sorted { share[a][$0] != share[a][$1] ? share[a][$0] > share[a][$1] : $0 < $1 }
                out += best.prefix(most).map { Pair(a: a, b: $0) }
            }
            return out
        }

        /// How well the two pictures correlate where they show the same surface (-1...1), and on how much of it. Nil when
        /// there is nothing on it to tell by.
        private func likeness(_ pair: Pair, _ world: simd_float4x4, _ b: simd_float4x4, level: Int) -> (value: Float?, share: Float) {
            let from = views[pair.a], to = views[pair.b], picA = from.pictures[level], picB = to.pictures[level], t = b.inverse * world
            var n: Float = 0, sx: Float = 0, sy: Float = 0, xx: Float = 0, yy: Float = 0, xy: Float = 0
            for o in from.probes {
                let p = from.points[Int(o)], q = t * SIMD4(p, 1)
                guard q.z < -0.15 else { continue }
                let x = -q.x / q.z, y = q.y / q.z, u = Int(x * to.k.x + to.k.z), v = Int(y * to.k.y + to.k.w)
                guard u >= 0, v >= 0, u < to.width, v < to.height, abs(to.points[v * to.width + u].z - q.z) < 0.06,
                      let one = picA.patternAt(-p.x / p.z * picA.k.x + picA.k.z - 0.5, p.y / p.z * picA.k.y + picA.k.w - 0.5),
                      let two = picB.patternAt(x * picB.k.x + picB.k.z - 0.5, y * picB.k.y + picB.k.w - 0.5) else { continue }
                n += 1
                sx += one; sy += two
                xx += one * one; yy += two * two; xy += one * two
            }
            guard n > 150 else { return (0, 0) }
            let vx = xx - sx * sx / n, vy = yy - sy * sy / n
            // Two even walls look alike wherever they are.
            guard min(vx, vy) > 0.08 * n else { return (nil, n / Float(from.probes.count)) }
            return ((xy - sx * sy / n) / (vx * vy).squareRoot(), n / Float(from.probes.count))
        }

        /// Two frames that were found to show the same thing: where a is seen from b, and how firmly that is known.
        private struct Link {
            let pair: Pair
            let relative: simd_float4x4
            let H: [Double]
            let likeness: Float
        }

        /// Lays one frame on another, from far off to near. Nil when the photos do not agree in the end.
        private func link(_ pair: Pair) -> Link? {
            let b = poses[pair.b], start = poses[pair.a], place = SIMD3(start.columns.3.x, start.columns.3.y, start.columns.3.z)
            let isNext = abs(pair.a - pair.b) == 1
            var now = start, H = [Double](repeating: 0, count: 36)
            for (level, gate, rounds) in [(0, 0.25, 8), (1, 0.15, 6), (2, 0.08, 6)] as [(Int, Float, Int)] {
                for _ in 0..<rounds {
                    var pull = pull(pair, now, b, level: level, gate: gate, colorWeight: Self.colorWeight)
                    guard pull.used > 100 else { return nil }
                    H = pull.H
                    var x = [Double](repeating: 0, count: 6)
                    // Along an even wall nothing holds it but what ARKit said.
                    Self.hold(&pull.H, &x, 6, 0, nil, Self.off(now, start), place, 1 / (0.04 * 0.04), 1 / ((isNext ? 0.04 : 0.12) * (isNext ? 0.04 : 0.12)))
                    for r in 0..<6 { x[r] -= pull.g[r] }
                    guard Self.solve(&pull.H, &x, 6) else { return nil }
                    now = Self.motion(x.map { Float(min(max($0, -0.08), 0.08)) }) * now
                    if x.allSatisfy({ abs($0) < 0.0004 }) { break }
                }
            }
            let (value, share) = likeness(pair, now, b, level: 2)
            // From one frame to the next ARKit is not far off, and the shape of the room is enough.
            let isClose = abs(pair.a - pair.b) <= 2, sure = value ?? (isClose ? 0.3 : 0)
            guard sure > (isClose ? 0.25 : Self.least), share > 0.12 else { return nil }
            return Link(pair: pair, relative: b.inverse * now, H: H, likeness: sure)
        }

        /// Both kinds of residual are a direction in the world along which a point of `a` should move against `b`.
        private func pull(_ pair: Pair, _ world: simd_float4x4, _ b: simd_float4x4, level: Int, gate: Float, colorWeight: Float) -> Pull {
            let from = views[pair.a], to = views[pair.b], picA = from.pictures[level], picB = to.pictures[level]
            let back = b.inverse
            let turn = simd_float3x3(
                SIMD3(b.columns.0.x, b.columns.0.y, b.columns.0.z), SIMD3(b.columns.1.x, b.columns.1.y, b.columns.1.z),
                SIMD3(b.columns.2.x, b.columns.2.y, b.columns.2.z)
            )
            var out = Pull()
            var h = [Float](repeating: 0, count: 21), g = SIMD8<Float>.zero
            func add(_ place: SIMD3<Float>, _ along: SIMD3<Float>, _ e: Float, _ w: Float) {
                let c = simd_cross(place, along), j = SIMD8<Float>(c.x, c.y, c.z, along.x, along.y, along.z, 0, 0)
                g += j * (e * w)
                var at = 0
                for r in 0..<6 { for c in 0...r { h[at] += w * j[r] * j[c]; at += 1 } }
            }
            // What both see, and how it looks in each.
            struct Spot { let place: SIMD3<Float>, along: SIMD3<Float>, own: Float, other: Float }
            var spots: [Spot] = []
            spots.reserveCapacity(from.probes.count)
            for o in from.probes {
                let p = from.points[Int(o)], at = world * SIMD4(p, 1), q4 = back * at, q = SIMD3(q4.x, q4.y, q4.z), place = SIMD3(at.x, at.y, at.z)
                guard q.z < -0.15 else { continue }
                let x = -q.x / q.z, y = q.y / q.z, z = -q.z
                let u = Int(x * to.k.x + to.k.z), v = Int(y * to.k.y + to.k.w)
                guard u >= 0, v >= 0, u < to.width, v < to.height else { continue }
                let t = v * to.width + u, there = to.points[t], n = to.normals[t]
                guard there.z < 0 else { continue }
                if n != .zero {
                    let e = simd_dot(q - there, n)
                    if abs(e) < gate {
                        out.used += 1
                        let s = 0.006 + 0.004 * z
                        add(place, turn * n, e, 1 / (s * s + e * e))
                    }
                }
                // Only where b sees the same thing, and not something in front of it.
                guard colorWeight > 0, abs(there.z - q.z) < gate + 0.02,
                      let own = picA.at(-p.x / p.z * picA.k.x + picA.k.z - 0.5, p.y / p.z * picA.k.y + picA.k.w - 0.5),
                      let other = picB.at(x * picB.k.x + picB.k.z - 0.5, y * picB.k.y + picB.k.w - 0.5) else { continue }
                let gu = other.y * picB.k.x / z, gv = other.z * picB.k.y / z
                // u = x fx / z and v = -y fy / z, with z = -q.z.
                spots.append(Spot(place: place, along: turn * SIMD3(gu, -gv, gu * x + gv * y), own: own.x, other: other.x))
            }
            // One may be exposed longer than the other. All that both see has to be alike but for that.
            let n = Float(max(1, spots.count))
            var mean = SIMD2<Float>.zero, spread = mean
            for s in spots { mean += SIMD2(s.own, s.other) / n }
            for s in spots { spread += (SIMD2(s.own, s.other) - mean) * (SIMD2(s.own, s.other) - mean) / n }
            // The floor keeps the noise of an even wall from looking like something.
            spread = (spread + 0.0009).squareRoot()
            for s in spots {
                let e = (s.other - mean.y) / spread.y - (s.own - mean.x) / spread.x
                add(s.place, s.along / spread.y, e, colorWeight / (0.16 + e * e))
            }
            var at = 0
            for r in 0..<6 {
                out.g[r] = Double(g[r])
                for c in 0...r { out.H[r * 6 + c] = Double(h[at]); out.H[c * 6 + r] = Double(h[at]); at += 1 }
            }
            return out
        }

        /// - Parameter share: of all the time there is, that may be gone by the end of this.
        /// - Returns: false when it was not done by then. The poses are as good as they had become.
        mutating func run(watch: Watch, until share: Double) throws -> Bool {
            let isDone = align { watch.isOver(share) }
            try watch.check()
            return isDone
        }

        private mutating func align(until isOver: () -> Bool) -> Bool {
            // Twice: what is far apart comes into reach once the rest is in place.
            var links: [Link] = []
            for round in 0..<2 {
                guard let candidates = pairs(round == 0 ? 0.12 : 0.15, most: 24, until: isOver) else { return false }
                let now = self
                guard let found = Self.each(candidates.count, until: isOver, { now.link(candidates[$0]) }) else { return false }
                links = found.compactMap { $0 }
                for _ in 0..<12 {
                    if isOver() { return false }
                    guard let most = step(links.map { link in
                        // Links that ask for something else than all the others count for little.
                        let d = Self.off(poses[link.pair.b] * link.relative, poses[link.pair.a])
                        let turn = SIMD3(d[0], d[1], d[2]), c = poses[link.pair.a].columns.3, at = SIMD3(Double(c.x), Double(c.y), Double(c.z))
                        let move = SIMD3(d[3], d[4], d[5]) - simd_cross(turn, at), x = [turn.x, turn.y, turn.z, move.x, move.y, move.z]
                        let miss = (d[3] * d[3] + d[4] * d[4] + d[5] * d[5]) / (0.03 * 0.03) + simd_length_squared(turn) / (0.015 * 0.015)
                        let w = Double(link.likeness) / ((1 + miss) * (1 + miss))
                        var g = [Double](repeating: 0, count: 6)
                        for r in 0..<6 { for c in 0..<6 { g[r] -= w * link.H[r * 6 + c] * x[c] } }
                        return (link.pair, link.H.map { $0 * w }, g)
                    }) else { return true }
                    if most < 0.0003 { break }
                }
            }
            // Then all at once, on the surfaces and photos themselves.
            for (level, gate, rounds) in [(2, 0.06, 5), (3, 0.04, 6)] as [(Int, Float, Int)] {
                guard let candidates = pairs(0.15, most: 20, until: isOver) else { return false }
                let now = self
                guard let sure = Self.each(candidates.count, until: isOver, { i -> Float in
                    let pair = candidates[i], isClose = abs(pair.a - pair.b) <= 2
                    let value = now.likeness(pair, now.poses[pair.a], now.poses[pair.b], level: 2).value ?? 0.3
                    return value > (isClose ? 0.25 : Self.least - 0.05) ? value : 0
                }) else { return false }
                let kept = candidates.indices.filter { sure[$0] > 0 }
                for _ in 0..<rounds {
                    let now = self
                    guard let pulls = Self.each(kept.count, until: isOver, { i -> (Pair, [Double], [Double]) in
                        let pair = candidates[kept[i]], w = Double(sure[kept[i]] * sure[kept[i]])
                        let pull = now.pull(pair, now.poses[pair.a], now.poses[pair.b], level: level, gate: gate, colorWeight: Self.colorWeight)
                        return (pair, pull.H.map { $0 * w }, pull.g.map { $0 * w })
                    }) else { return false }
                    guard let most = step(pulls) else { return true }
                    if most < 0.0002 { break }
                }
            }
            return true
        }

        /// Nil when it was over before all of them were done.
        private static func each<T>(_ count: Int, until isOver: () -> Bool, _ work: (Int) -> T) -> [T]? {
            var out = [T?](repeating: nil, count: count)
            withoutActuallyEscaping({ isOver() ? nil : work($0) } as (Int) -> T?) { work in
                out.withUnsafeMutableBufferPointer { slots in
                    guard let base = slots.baseAddress else { return }
                    let slots = Slots(base: base), work = Work(run: work)
                    DispatchQueue.concurrentPerform(iterations: count) { i in slots.base[i] = work.run(i) }
                }
            }
            let done = out.compactMap { $0 }
            return done.count == count ? done : nil
        }
        private struct Work<T>: @unchecked Sendable { let run: (Int) -> T }

        /// Moves all of them towards what the pairs ask for. Returns the largest step, or nil when it cannot be solved.
        private mutating func step(_ pulls: [(Pair, [Double], [Double])]) -> Double? {
            let n = views.count, size = n * 6
            var A = [Double](repeating: 0, count: size * size), x = [Double](repeating: 0, count: size)
            for (pair, H, g) in pulls {
                for r in 0..<6 {
                    x[pair.a * 6 + r] -= g[r]
                    x[pair.b * 6 + r] += g[r]
                    for c in 0..<6 {
                        let v = H[r * 6 + c]
                        A[(pair.a * 6 + r) * size + pair.a * 6 + c] += v
                        A[(pair.b * 6 + r) * size + pair.b * 6 + c] += v
                        A[(pair.a * 6 + r) * size + pair.b * 6 + c] -= v
                        A[(pair.b * 6 + r) * size + pair.a * 6 + c] -= v
                    }
                }
            }
            // What ARKit said counts too: a little for where a frame is, more for how it moved from the one before.
            for i in 0..<n {
                let c = poses[i].columns.3, place = SIMD3(c.x, c.y, c.z)
                Self.hold(&A, &x, size, i, nil, Self.off(poses[i], given[i]), place, 1 / (0.05 * 0.05), 1 / (0.15 * 0.15))
                guard i > 0 else { continue }
                let expected = poses[i - 1] * given[i - 1].inverse * given[i]
                Self.hold(&A, &x, size, i, i - 1, Self.off(poses[i], expected), place, 20 / (0.03 * 0.03), 20 / (0.05 * 0.05))
            }
            guard Self.solve(&A, &x, size) else { return nil }
            var most = 0.0
            for i in 0..<n {
                for r in 0..<6 { most = max(most, abs(x[i * 6 + r])) }
                poses[i] = Self.motion((0..<6).map { Float(min(max(x[i * 6 + $0], -0.1), 0.1)) }) * poses[i]
            }
            return most
        }

        /// - Parameter e: how far a is turned, then how far its camera is from where it should be.
        private static func hold(
            _ A: inout [Double], _ x: inout [Double], _ size: Int, _ a: Int, _ b: Int?, _ e: [Double],
            _ place: SIMD3<Float>, _ turnWeight: Double, _ moveWeight: Double
        ) {
            // A turn about the origin moves the camera too.
            let p = SIMD3<Double>(place)
            let J: [[Double]] = [
                [1, 0, 0, 0, 0, 0], [0, 1, 0, 0, 0, 0], [0, 0, 1, 0, 0, 0],
                [0, p.z, -p.y, 1, 0, 0], [-p.z, 0, p.x, 0, 1, 0], [p.y, -p.x, 0, 0, 0, 1]
            ]
            for k in 0..<6 {
                let w = k < 3 ? turnWeight : moveWeight
                for r in 0..<6 where J[k][r] != 0 {
                    x[a * 6 + r] -= w * J[k][r] * e[k]
                    if let b { x[b * 6 + r] += w * J[k][r] * e[k] }
                    for c in 0..<6 where J[k][c] != 0 {
                        let v = w * J[k][r] * J[k][c]
                        A[(a * 6 + r) * size + a * 6 + c] += v
                        guard let b else { continue }
                        A[(b * 6 + r) * size + b * 6 + c] += v
                        A[(a * 6 + r) * size + b * 6 + c] -= v
                        A[(b * 6 + r) * size + a * 6 + c] -= v
                    }
                }
            }
        }

        /// The turn from then to now, and how far the camera went.
        private static func off(_ now: simd_float4x4, _ then: simd_float4x4) -> [Double] {
            let q = simd_quatf(now * then.inverse), v = q.imag * (q.real < 0 ? -2 : 2), m = now.columns.3 - then.columns.3
            return [v.x, v.y, v.z, m.x, m.y, m.z].map(Double.init)
        }

        private static func motion(_ x: [Float]) -> simd_float4x4 {
            let v = SIMD3(x[0], x[1], x[2]), angle = simd_length(v)
            var m = simd_float4x4(angle > 1e-9 ? simd_quatf(angle: angle, axis: v / angle) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
            m.columns.3 = SIMD4(x[3], x[4], x[5], 1)
            return m
        }

        /// Cholesky, in place.
        static func solve(_ A: inout [Double], _ x: inout [Double], _ n: Int) -> Bool {
            A.withUnsafeMutableBufferPointer { a in
                x.withUnsafeMutableBufferPointer { x in
                    for i in 0..<n {
                        for j in 0...i {
                            var s = a[i * n + j]
                            for k in 0..<j { s -= a[i * n + k] * a[j * n + k] }
                            if i == j {
                                guard s > 1e-12 else { return false }
                                a[i * n + i] = s.squareRoot()
                            } else {
                                a[i * n + j] = s / a[j * n + j]
                            }
                        }
                    }
                    for i in 0..<n {
                        for k in 0..<i { x[i] -= a[i * n + k] * x[k] }
                        x[i] /= a[i * n + i]
                    }
                    for i in stride(from: n - 1, through: 0, by: -1) {
                        for k in stride(from: i + 1, to: n, by: 1) { x[i] -= a[k * n + i] * x[k] }
                        x[i] /= a[i * n + i]
                    }
                    return true
                }
            }
        }
    }

    /// Cameras that were laid on each other agree with each other, and nothing says any more where the room was. This does:
    /// the one turn and move of the whole that brings what every photo saw back to where ARKit's own pose had put it, all in
    /// all. RoomPlan's walls, the pins and the world map are in that place, and the viewer moves none of them.
    enum Anchor {
        /// What a camera saw, spread over the photo, in the camera (Y up, looking along -Z).
        fileprivate static func points(_ fr: Frame) -> [SIMD3<Float>] {
            let w = fr.meta.depthWidth, h = fr.meta.depthHeight, k = fr.intrinsics(w, h)
            var out: [SIMD3<Float>] = []
            for j in 0..<9 {
                for i in 0..<12 {
                    let x = (2 * i + 1) * w / 24, y = (2 * j + 1) * h / 18, z = Float(fr.depthMM[y * w + x]) * 0.001
                    guard z > 0.2, z < 5 else { continue }
                    out.append(SIMD3((Float(x) + 0.5 - k.z) * z / k.x, -(Float(y) + 0.5 - k.w) * z / k.y, -z))
                }
            }
            return out
        }

        /// The same motion for a cloud that is Y down, as a PLY is, when it was found in ARKit's world, where Y is up.
        static func inPLY(_ motion: simd_float4x4) -> simd_float4x4 { flipX180 * motion * flipX180 }

        /// A splat goes along with the room, and turns with it: one that lay on a wall lies on the wall.
        /// - Parameters:
        ///   - rotation: w, x, y, z, as the shaders have it.
        ///   - moved: of the room, in the coordinates of the splat.
        /// - Returns: with the rotation as x, y, z, w, as `YapSplatCloud` has it.
        static func laid(
            _ position: SIMD3<Float>, turned rotation: SIMD4<Float>, by moved: simd_float4x4
        ) -> (position: SIMD3<Float>, rotation: SIMD4<Float>) {
            let at = moved * SIMD4(position, 1), q = simd_quatf(ix: rotation.y, iy: rotation.z, iz: rotation.w, r: rotation.x)
            return (SIMD3(at.x, at.y, at.z), simd_normalize((simd_quatf(moved) * q).vector))
        }

        /// Least squares over the points, where a camera that is far out counts for less. No scale: LiDAR measures in metres.
        static func motion(from: [simd_float4x4], to: [simd_float4x4], seen: [[SIMD3<Float>]]) -> simd_float4x4 {
            var pairs: [(a: SIMD3<Double>, b: SIMD3<Double>)] = [], middle = SIMD3<Double>.zero
            for (i, points) in seen.enumerated() where i < from.count && i < to.count {
                for p in points {
                    let a = from[i] * SIMD4(p, 1), b = to[i] * SIMD4(p, 1)
                    pairs.append((SIMD3(Double(a.x), Double(a.y), Double(a.z)), SIMD3(Double(b.x), Double(b.y), Double(b.z))))
                    middle += pairs[pairs.count - 1].a
                }
            }
            guard pairs.count >= 12 else { return matrix_identity_float4x4 }
            middle /= Double(pairs.count)
            var turn = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), move = SIMD3<Double>.zero
            var usual = 0.05
            for round in 0..<40 {
                var far: [Double] = []
                far.reserveCapacity(pairs.count)
                var H = [Double](repeating: 0, count: 36), x = [Double](repeating: 0, count: 6)
                for (a, b) in pairs {
                    let arm = turn.act(a - middle), e = arm + middle + move - b
                    // At first all alike, however far it is.
                    let w = round < 10 ? 1 : 1 / (1 + simd_length_squared(e) / (usual * usual))
                    far.append(simd_length(e))
                    // Of a turn about the middle, and of a move.
                    let J: [SIMD3<Double>] = [[0, -arm.z, arm.y], [arm.z, 0, -arm.x], [-arm.y, arm.x, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]]
                    for r in 0..<6 {
                        x[r] -= w * simd_dot(J[r], e)
                        for c in 0..<6 { H[r * 6 + c] += w * simd_dot(J[r], J[c]) }
                    }
                }
                // What counts as far out depends on how far off most of them are.
                far.sort()
                usual = max(0.015, 1.5 * far[far.count / 2])
                // All that was seen may lie in a line.
                for r in 0..<6 { H[r * 7] += 1e-6 * Double(pairs.count) }
                guard Aligner.solve(&H, &x, 6), x.allSatisfy(\.isFinite) else { return matrix_identity_float4x4 }
                let v = SIMD3(x[0], x[1], x[2]), angle = simd_length(v)
                if angle > 1e-12 { turn = (simd_quatd(angle: min(angle, 1), axis: v / angle) * turn).normalized }
                move += SIMD3(x[3], x[4], x[5])
                if round > 12, angle < 1e-7, simd_length(SIMD3(x[3], x[4], x[5])) < 1e-7 { break }
            }
            let place = middle + move - turn.act(middle)
            var out = simd_float4x4(simd_quatf(ix: Float(turn.imag.x), iy: Float(turn.imag.y), iz: Float(turn.imag.z), r: Float(turn.real)))
            out.columns.3 = SIMD4(Float(place.x), Float(place.y), Float(place.z), 1)
            return out
        }
    }

    // MARK: - Training

    struct Uniforms {
        var view: simd_float4x4
        var intrinsics: SIMD4<Float>
        /// width, height, tiles across, tiles down.
        var dims: SIMD4<UInt32>
        /// splats, frame, step, whether the frame is fitted too.
        var counts: SIMD4<UInt32>
        /// position, color, opacity, scale.
        var rates: SIMD4<Float>
        /// rotation; how much of the fitted pose and exposure is taken over at once.
        var frameRates: SIMD4<Float>
        /// SSIM weight, depth weight, focal length at full resolution, pull towards the normal of the surface.
        var loss: SIMD4<Float>
        /// What is behind the room, for this step.
        var backdrop: SIMD4<Float>
    }

    /// What a photo has of its own.
    struct FrameFit {
        var gain = SIMD4<Float>(1, 1, 1, 0)
        var bias = SIMD4<Float>.zero
        var turn = SIMD4<Float>.zero
        var move = SIMD4<Float>.zero
    }

    /// Per splat, since `reshape` last looked at them.
    private struct Tally {
        /// Sum of the pull on it in the image, how often it was seen, how much of the photos it covered. The fourth is spare.
        var value: SIMD4<Float>
    }

    private final class Engine {
        static let tile = 16, tileSplats = 2_048, gradFloats = 12
        private static let frameSumCount = 43

        private let queue: MTLCommandQueue
        private let config: Config
        private let frames: [Frame]
        private var count: Int
        private var isCleaned = false
        private let capacity: Int

        private let clear, project, forward, statistics, loss, measure, backward, adam, stepFrame: MTLComputePipelineState
        private let splats, moments, tallies, projected, grads: MTLBuffer
        private let tileCounts, tileEntries, tileOrder, image, slopes, imageGrads: MTLBuffer
        private let fits, frameSums, meter: MTLBuffer
        private var photos: [(full: MTLBuffer, half: MTLBuffer)] = []
        private var depths: [(full: MTLBuffer, half: MTLBuffer)] = []

        init(device: MTLDevice, queue: MTLCommandQueue, frames: [Frame], seeds: [Splat], config: Config, maxSplats: Int, watch: Watch) throws {
            self.queue = queue
            self.config = config
            self.frames = frames
            count = min(seeds.count, maxSplats)
            capacity = maxSplats
            guard let library = try? device.makeLibrary(source: SpaceSplatTrainer.shaders, options: nil) else { throw Failure.metalUnavailable }
            // Building the shaders and getting hold of memory can each take seconds on a Mac that has little to spare.
            func pipeline(_ name: String) throws -> MTLComputePipelineState {
                try watch.check()
                guard let function = library.makeFunction(name: name),
                      let state = try? device.makeComputePipelineState(function: function) else { throw Failure.metalUnavailable }
                return state
            }
            func buffer(_ length: Int, _ options: MTLResourceOptions = .storageModePrivate) throws -> MTLBuffer {
                try watch.check()
                guard let made = device.makeBuffer(length: max(16, length), options: options) else { throw Failure.metalUnavailable }
                watch.reached(.buffer)
                return made
            }
            clear = try pipeline("clearWords")
            project = try pipeline("projectAndBin")
            forward = try pipeline("sortAndDraw")
            statistics = try pipeline("windowStatistics")
            loss = try pipeline("lossGradient")
            backward = try pipeline("drawBackward")
            adam = try pipeline("stepSplats")
            measure = try pipeline("measureFrame")
            stepFrame = try pipeline("stepFrame")
            guard forward.maxTotalThreadsPerThreadgroup >= 256, backward.maxTotalThreadsPerThreadgroup >= 256 else { throw Failure.metalUnavailable }

            let pixels = frames[0].full.width * frames[0].full.height
            let tiles = ((frames[0].full.width + Self.tile - 1) / Self.tile) * ((frames[0].full.height + Self.tile - 1) / Self.tile)
            splats = try buffer(capacity * MemoryLayout<Splat>.stride, .storageModeShared)
            // Two float4 for each of the four float4 of a splat.
            moments = try buffer(capacity * 128, .storageModeShared)
            tallies = try buffer(capacity * MemoryLayout<Tally>.stride, .storageModeShared)
            projected = try buffer(capacity * 48)
            grads = try buffer(capacity * Self.gradFloats * 4)
            tileCounts = try buffer(tiles * 4)
            tileEntries = try buffer(tiles * Self.tileSplats * 8)
            tileOrder = try buffer(tiles * Self.tileSplats * 4)
            image = try buffer(pixels * 32)
            slopes = try buffer(pixels * 48)
            imageGrads = try buffer(pixels * 16)
            fits = try buffer(frames.count * MemoryLayout<FrameFit>.stride, .storageModeShared)
            frameSums = try buffer(Self.frameSumCount * 4)
            meter = try buffer(Meter.count * 4, .storageModeShared)

            for shared in [moments, tallies, meter] { memset(shared.contents(), 0, shared.length) }
            _ = seeds.withUnsafeBytes { memcpy(splats.contents(), $0.baseAddress!, count * MemoryLayout<Splat>.stride) }
            let fit = fits.contents().bindMemory(to: FrameFit.self, capacity: frames.count)
            for i in 0..<frames.count { fit[i] = FrameFit() }
            for fr in frames {
                try watch.check()
                func photo(_ level: Level) throws -> MTLBuffer {
                    guard let made = device.makeBuffer(bytes: level.rgba, length: level.rgba.count) else { throw Failure.metalUnavailable }
                    return made
                }
                func depth(_ level: Level) throws -> MTLBuffer {
                    guard let made = device.makeBuffer(bytes: level.depth, length: level.depth.count * 4) else { throw Failure.metalUnavailable }
                    return made
                }
                photos.append((try photo(fr.full), try photo(fr.half)))
                depths.append((try depth(fr.full), try depth(fr.half)))
            }
        }

        struct Run {
            var first = 0.0, last = 0.0, passes = 0, isCutShort = false
        }

        func run(watch: Watch) throws -> Run {
            let coarse = min(config.coarseEpochs, config.epochs - 1), photoPixels = frames[0].full.width * frames[0].full.height
            var out = Run(), epochs = config.epochs, epoch = 0, step = 0, progress = 0.0, full = 0.0, cleaning = 0.0
            var order = Array(0..<frames.count), random = SplitMix(state: 0x5EED_C0DE_1234_5678)
            // Never more than a few steps ahead, so that a dictation gets the GPU back at once.
            let ahead = DispatchSemaphore(value: 4), pace = Pace()
            func settle() {
                for _ in 0..<4 { ahead.wait() }
                for _ in 0..<4 { ahead.signal() }
            }
            // However this ends, the GPU is done with the buffers before they go.
            defer { settle() }
            /// What the last look at the cloud and writing it down will take.
            func left() -> Double { watch.left - min(max(0.03 * watch.seconds, 2.5 * cleaning), 0.25 * watch.seconds) }

            training: while epoch < epochs {
                let began = watch.elapsed, isCoarse = epoch < coarse
                for i in stride(from: order.count - 1, through: 1, by: -1) { order.swapAt(i, Int(random.next() % UInt64(i + 1))) }
                memset(meter.contents(), 0, meter.length)
                var latest: MTLCommandBuffer?
                for (at, frame) in order.enumerated() {
                    // The GPU may be somebody else's for a while.
                    var hasRoom = false
                    while !hasRoom {
                        if watch.isCancelled { throw Failure.cancelled }
                        // A step that would not be done in time is not begun.
                        if left() <= pace.needed(isCoarse: isCoarse) {
                            guard out.passes >= config.leastPasses else { throw Failure.timedOut }
                            out.isCutShort = true
                            break training
                        }
                        hasRoom = ahead.wait(timeout: .now() + 0.05) == .success
                    }
                    step += 1
                    progress = max(progress, (Double(epoch) + Double(at) / Double(order.count)) / Double(epochs))
                    let backdrop = SIMD4<Float>(random.unit(), random.unit(), random.unit(), 0)
                    guard let command = queue.makeCommandBuffer(),
                          encode(command, frame: frame, step: step, progress: progress, isCoarse: isCoarse, backdrop: backdrop) else {
                        ahead.signal()
                        throw Failure.metalUnavailable
                    }
                    let begun = watch.elapsed
                    var committed = false
                    let allowed = watch.commitCommand {
                        pace.begin()
                        command.addCompletedHandler { done in
                            pace.end(isCoarse: isCoarse, begun: begun, now: watch.elapsed, isDone: done.status == .completed)
                            ahead.signal()
                        }
                        command.commit()
                        committed = true
                    }
                    guard allowed, committed else {
                        ahead.signal()
                        throw Failure.cancelled
                    }
                    watch.reached(.step)
                    latest = command
                }
                latest?.waitUntilCompleted()
                guard latest?.status == .completed, pace.faults == 0 else { throw Failure.metalUnavailable }

                let values = Array(UnsafeBufferPointer(start: meter.contents().bindMemory(to: Float.self, capacity: Meter.count), count: Meter.count))
                out.last = try Meter(values).psnr(pixels: frames.count * photoPixels / (isCoarse ? 4 : 1))
                if epoch == 0 { out.first = out.last }
                anchorFits()
                epoch += 1
                if !isCoarse { out.passes += 1 }
                let took = watch.elapsed - began
                // A coarse pass has a quarter of the pixels, but as many splats.
                full = max(1e-3, isCoarse ? 3 * took : max(took, full * 0.7))
                if epoch < epochs {
                    let before = watch.elapsed
                    reshape(epoch: epoch, epochs: epochs, coarse: coarse)
                    cleaning = max(cleaning * 0.7, watch.elapsed - before)
                }
                guard count >= YapSplatBuilder.minVoxels else { throw Failure.poorQuality }
                // A slower GPU gets fewer passes rather than a phone that gave up waiting. If it is faster again later, so are
                // these: the steps get smaller with `progress`, and that never goes back.
                let coarseLeft = Double(max(0, coarse - epoch)), fits = Int(max(0, (left() - coarseLeft * took) / full) + coarseLeft)
                epochs = min(config.epochs, max(epoch + fits, coarse + config.leastPasses))
            }
            // The last steps are waited for before the time is looked at, and not after.
            settle()
            guard pace.faults == 0 else { throw Failure.metalUnavailable }
            let isLate = try watch.isLate(passes: out.passes, least: config.leastPasses)
            out.isCutShort = out.isCutShort || epoch < config.epochs || isLate
            guard out.last >= SpaceSplatTrainer.leastPSNR else { throw Failure.poorQuality }
            return out
        }

        private func encode(_ command: MTLCommandBuffer, frame: Int, step: Int, progress: Double, isCoarse: Bool, backdrop: SIMD4<Float>) -> Bool {
            guard let enc = command.makeComputeCommandEncoder() else { return false }
            let fr = frames[frame], level = isCoarse ? fr.half : fr.full
            let across = (level.width + Self.tile - 1) / Self.tile, down = (level.height + Self.tile - 1) / Self.tile
            let photo = isCoarse ? photos[frame].half : photos[frame].full, depth = isCoarse ? depths[frame].half : depths[frame].full
            // Falls to a fiftieth.
            let decay = Float(pow(0.02, progress)), gentle = Float(pow(0.1, progress))
            var u = Uniforms(
                view: fr.view,
                intrinsics: fr.intrinsics(level.width, level.height),
                dims: SIMD4(UInt32(level.width), UInt32(level.height), UInt32(across), UInt32(down)),
                counts: SIMD4(UInt32(count), UInt32(frame), UInt32(step), progress > 0.04 ? 1 : 0),
                rates: SIMD4(config.positionRate * decay, config.colorRate * gentle, config.opacityRate * gentle, config.scaleRate * gentle),
                frameRates: SIMD4(config.rotationRate * gentle, config.poseRate, config.exposureRate, 0),
                loss: SIMD4(config.ssimWeight, config.depthWeight, fr.intrinsics(fr.full.width, fr.full.height).x, config.upright),
                backdrop: backdrop
            )
            func run(_ state: MTLComputePipelineState, _ buffers: [MTLBuffer], threads: Int) {
                bind(state, buffers)
                enc.dispatchThreads(MTLSize(width: threads, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(256, state.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
            }
            func bind(_ state: MTLComputePipelineState, _ buffers: [MTLBuffer]) {
                enc.setComputePipelineState(state)
                for (i, buffer) in buffers.enumerated() { enc.setBuffer(buffer, offset: 0, index: i + 1) }
                enc.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            }
            let tiles = MTLSize(width: across * down, height: 1, depth: 1), group = MTLSize(width: 256, height: 1, depth: 1)
            let pixels = level.width * level.height
            run(clear, [tileCounts], threads: across * down)
            run(clear, [grads], threads: count * Self.gradFloats)
            run(clear, [frameSums], threads: Self.frameSumCount)
            run(project, [splats, projected, tileCounts, tileEntries, fits], threads: count)
            bind(forward, [projected, tileCounts, tileEntries, tileOrder, image, depth])
            enc.dispatchThreadgroups(tiles, threadsPerThreadgroup: group)
            run(statistics, [image, photo, fits, slopes], threads: pixels)
            run(loss, [image, photo, fits, slopes, depth, imageGrads, meter], threads: pixels)
            run(measure, [image, photo, fits, depth, frameSums], threads: pixels)
            bind(backward, [projected, tileCounts, tileOrder, image, imageGrads, depth, grads])
            enc.dispatchThreadgroups(tiles, threadsPerThreadgroup: group)
            run(adam, [splats, projected, grads, moments, tallies, fits, meter], threads: count)
            run(stepFrame, [fits, frameSums], threads: 1)
            enc.endEncoding()
            return true
        }

        /// The room could walk away with all of its cameras, and no photo would tell. It stays where ARKit had it on average:
        /// pins hang there.
        private func anchorFits() {
            let fit = fits.contents().bindMemory(to: FrameFit.self, capacity: frames.count)
            var turn = SIMD4<Float>.zero, move = SIMD4<Float>.zero
            for i in 0..<frames.count {
                let r = frames[i].view
                turn += r.transpose * SIMD4(fit[i].turn.x, fit[i].turn.y, fit[i].turn.z, 0)
                move += r.transpose * SIMD4(fit[i].move.x, fit[i].move.y, fit[i].move.z, 0)
            }
            turn /= Float(frames.count)
            move /= Float(frames.count)
            turn.w = 0
            move.w = 0
            // Nor would one tell if all of them took a step back while the room got a little larger. LiDAR knows how large it is.
            let ahead = (0..<frames.count).reduce(Float(0)) { $0 + fit[$1].move.z } / Float(frames.count)
            for i in 0..<frames.count {
                fit[i].move.z -= ahead
                let r = frames[i].view
                var t = r * turn, m = r * move
                t.w = 0
                m.w = 0
                fit[i].turn -= t
                fit[i].move -= m
            }
        }

        /// Takes out what covers nothing and spends the freed budget where the photos still pull.
        private func reshape(epoch: Int, epochs: Int, coarse: Int) {
            let interval = 2, stop = max(coarse + 1, epochs * 6 / 10)
            let grows = epoch >= max(1, coarse) && epoch <= stop && (epoch - coarse) % interval == 0
            // How many there will be may have changed since the last one.
            let isLast = !isCleaned && epoch >= max(1, epochs - 5)
            guard grows || isLast else { return }
            let s = splats.contents().bindMemory(to: Splat.self, capacity: capacity)
            let m = moments.contents().bindMemory(to: Moments.self, capacity: capacity)
            let t = tallies.contents().bindMemory(to: Tally.self, capacity: capacity)

            var stands = standing(cleans: epoch >= coarse + 2)
            // While there is still time to close what this opens.
            if isLast {
                isCleaned = true
                dropStrays(&stands)
                dropCrumbs(&stands)
            }
            var kept = 0
            for i in 0..<count {
                let opacity = 1 / (1 + exp(-s[i].colorOpa.w)), tally = t[i].value
                let isHidden = tally.y > 0 && tally.z < 0.5
                if opacity < 0.05 || isHidden || !stands[i] { continue }
                if kept != i { (s[kept], m[kept], t[kept]) = (s[i], m[i], t[i]) }
                kept += 1
            }
            count = kept
            if grows {
                let rounds = (stop - epoch) / interval + 1
                let room = (config.maxSplats - count) / rounds
                var wanted: [(score: Float, at: Int)] = []
                wanted.reserveCapacity(count)
                for i in 0..<count where t[i].value.y > 0 {
                    let size = exp(max(s[i].scale.x, s[i].scale.y))
                    // Finer than the photos is only noise.
                    guard size > 0.8 * s[i].pos.w else { continue }
                    wanted.append((t[i].value.x / t[i].value.y, i))
                }
                wanted.sort { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }
                for (_, i) in wanted.prefix(max(0, room)) {
                    var a = s[i], b = s[i]
                    let isX = a.scale.x >= a.scale.y, size = exp(isX ? a.scale.x : a.scale.y)
                    let q = simd_quatf(ix: a.rot.y, iy: a.rot.z, iz: a.rot.w, r: a.rot.x)
                    let off = q.act(isX ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0)) * size * 0.75
                    a.pos += SIMD4(off, 0)
                    b.pos -= SIMD4(off, 0)
                    if isX { a.scale.x -= 0.415 } else { a.scale.y -= 0.415 }
                    b.scale = a.scale
                    s[i] = a
                    s[count] = b
                    m[i] = Moments()
                    m[count] = Moments()
                    count += 1
                }
            }
            memset(tallies.contents(), 0, tallies.length)
        }

        /// Which splats are where LiDAR found something. The photos alone would let a splat hang in the air right in front
        /// of the one camera it was made for: nobody sees that from there, and everybody does from outside.
        private func standing(cleans: Bool) -> [Bool] {
            let s = splats.contents().bindMemory(to: Splat.self, capacity: capacity)
            var out = (0..<count).map { isFinite(s[$0]) && max(abs(s[$0].pos.x), max(abs(s[$0].pos.y), abs(s[$0].pos.z))) < 200 }
            guard cleans else { return out }
            let fit = fits.contents().bindMemory(to: FrameFit.self, capacity: frames.count)
            let width = frames[0].full.width, height = frames[0].full.height
            // Straight from the buffers: counting references to 69 arrays from ten threads took longer than the work.
            let cameras = frames.indices.map { i in
                Eye(
                    view: Self.corrected(fit[i], frames[i].view), k: frames[i].intrinsics(width, height),
                    depth: depths[i].full.contents().bindMemory(to: SIMD2<UInt16>.self, capacity: width * height)
                )
            }
            let chunk = 4_096, total = count
            out.withUnsafeMutableBufferPointer { slots in
                cameras.withUnsafeBufferPointer { cameras in
                    let slots = Slots(base: slots.baseAddress!), s = Slots(base: s), cameras = Cameras(all: cameras)
                    DispatchQueue.concurrentPerform(iterations: (total + chunk - 1) / chunk) { part in
                        for i in (part * chunk)..<min(total, (part + 1) * chunk) {
                            let p = SIMD4(s.base[i].pos.x, s.base[i].pos.y, s.base[i].pos.z, 1)
                            var on: Float = 0, before: Float = 0
                            for camera in cameras.all {
                                let t = camera.view * p
                                guard t.z > 0.12 else { continue }
                                let x = camera.k.x * t.x / t.z + camera.k.z, y = camera.k.y * t.y / t.z + camera.k.w
                                guard x >= 0, y >= 0, x < Float(width), y < Float(height) else { continue }
                                let d = camera.depth[Int(y) * width + Int(x)]
                                guard d.x > 0 else { continue }
                                let z = Float(d.x) * 0.001, slack = 0.03 + 0.02 * z, trust = 0.15 + Float(min(d.y, 255)) / 255
                                if abs(t.z - z) < slack { on += trust } else if t.z < z { before += trust }
                            }
                            slots.base[i] = slots.base[i] && on > 0.2 && before < 0.5 * on
                        }
                    }
                }
            }
            return out
        }

        private struct Eye {
            let view: simd_float4x4
            let k: SIMD4<Float>
            let depth: UnsafeMutablePointer<SIMD2<UInt16>>
        }
        private struct Cameras: @unchecked Sendable { let all: UnsafeBufferPointer<Eye> }

        /// The viewer lifts off the walls and the ceiling that are in the way by how their splats lie. One that lies otherwise
        /// than everything around it would stay behind, in the middle of the air.
        private func dropStrays(_ stands: inout [Bool]) {
            let s = splats.contents().bindMemory(to: Splat.self, capacity: capacity), reach: Float = 0.09
            func normal(_ i: Int) -> SIMD3<Float> {
                let q = s[i].rot
                return SIMD3(2 * (q.y * q.w + q.x * q.z), 2 * (q.z * q.w - q.x * q.y), 1 - 2 * (q.y * q.y + q.z * q.z))
            }
            func cell(_ i: Int) -> SIMD3<Int32> { SIMD3<Int32>((SIMD3(s[i].pos.x, s[i].pos.y, s[i].pos.z) / reach).rounded(.down)) }
            var sums: [SIMD3<Int32>: SIMD4<Float>] = [:]
            for i in stands.indices where stands[i] { sums[cell(i), default: .zero] += SIMD4(normal(i), 1) }
            for i in stands.indices where stands[i] {
                guard let sum = sums[cell(i)], sum.w >= 8 else { continue }
                let mean = SIMD3(sum.x, sum.y, sum.z) / sum.w
                // Only where the others agree. Folds and edges lie every way.
                if simd_length(mean) > 0.75, simd_dot(simd_normalize(mean), normal(i)) < 0.5 { stands[i] = false }
            }
        }

        /// Takes out crumbs that hang on nothing: small groups of splats with a gap all around them.
        private func dropCrumbs(_ stands: inout [Bool]) {
            let s = splats.contents().bindMemory(to: Splat.self, capacity: capacity), reach: Float = 0.06, least = count / 80
            let kept = stands.indices.filter { stands[$0] }
            var ids: [SIMD3<Int32>: Int] = [:], cells: [SIMD3<Int32>] = [], sizes: [Int] = []
            let of = kept.map { i -> Int in
                let c = SIMD3<Int32>((SIMD3(s[i].pos.x, s[i].pos.y, s[i].pos.z) / reach).rounded(.down))
                if let id = ids[c] { sizes[id] += 1; return id }
                ids[c] = cells.count
                cells.append(c)
                sizes.append(1)
                return cells.count - 1
            }
            var isCrumb = [Bool](repeating: false, count: cells.count), isSeen = isCrumb
            for start in cells.indices where !isSeen[start] {
                var group = [start], at = 0, total = 0
                isSeen[start] = true
                while at < group.count {
                    let c = cells[group[at]]
                    total += sizes[group[at]]
                    at += 1
                    for dz: Int32 in -1...1 { for dy: Int32 in -1...1 { for dx: Int32 in -1...1 {
                        if let next = ids[c &+ SIMD3(dx, dy, dz)], !isSeen[next] { isSeen[next] = true; group.append(next) }
                    } } }
                }
                if total < least { for id in group { isCrumb[id] = true } }
            }
            for (i, id) in zip(kept, of) where isCrumb[id] { stands[i] = false }
        }

        private func isFinite(_ s: Splat) -> Bool {
            let sum = s.pos + s.colorOpa + s.scale + s.rot
            return sum.x.isFinite && sum.y.isFinite && sum.z.isFinite && sum.w.isFinite
        }

        private struct Moments {
            var pos = SIMD8<Float>.zero, color = SIMD8<Float>.zero, scale = SIMD8<Float>.zero, rot = SIMD8<Float>.zero
        }

        /// As exposed as the photos were on average, not as whatever the fit began with.
        private func exposure() -> (gain: SIMD4<Float>, bias: SIMD4<Float>) {
            let fit = fits.contents().bindMemory(to: FrameFit.self, capacity: frames.count)
            var gain = SIMD4<Float>.zero, bias = SIMD4<Float>.zero
            for i in 0..<frames.count {
                gain += fit[i].gain / Float(frames.count)
                bias += fit[i].bias / Float(frames.count)
            }
            return (gain, bias)
        }

        /// Where the photos were taken from in the end, before the whole is moved back.
        func cameras() -> [Camera] {
            let fit = fits.contents().bindMemory(to: FrameFit.self, capacity: frames.count), room = exposure()
            return frames.indices.map { i in
                let f = fit[i], view = Self.corrected(f, frames[i].view)
                let gain = SIMD3(f.gain.x / room.gain.x, f.gain.y / room.gain.y, f.gain.z / room.gain.z)
                return Camera(
                    index: frames[i].meta.index, cameraToWorld: rigid(flipX180 * view.inverse * flipX180), gain: gain,
                    bias: SIMD3(f.bias.x, f.bias.y, f.bias.z) - SIMD3(room.bias.x, room.bias.y, room.bias.z) * gain
                )
            }
        }

        /// As `seen` in the shaders: a small turn, not quite a turn.
        private static func corrected(_ f: FrameFit, _ view: simd_float4x4) -> simd_float4x4 {
            let t = f.turn, m = f.move
            return simd_float4x4(SIMD4(1, t.z, -t.y, 0), SIMD4(-t.z, 1, t.x, 0), SIMD4(t.y, -t.x, 1, 0), SIMD4(m.x, m.y, m.z, 1)) * view
        }

        private func rigid(_ m: simd_float4x4) -> simd_float4x4 {
            let z = simd_normalize(SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)), y = SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
            let x = simd_normalize(simd_cross(y, z)), up = simd_cross(z, x)
            return simd_float4x4(SIMD4(x, 0), SIMD4(up, 0), SIMD4(z, 0), SIMD4(m.columns.3.x, m.columns.3.y, m.columns.3.z, 1))
        }

        /// - Parameter motion: of the whole room, in ARKit's world (Y up).
        func cloud(movedBy motion: simd_float4x4) throws -> YapSplatCloud {
            let s = splats.contents().bindMemory(to: Splat.self, capacity: capacity)
            var positions: [SIMD3<Float>] = [], scales: [SIMD3<Float>] = [], rotations: [SIMD4<Float>] = []
            var opacities: [Float] = [], colors: [SIMD3<Float>] = []
            let (gain, bias) = exposure()
            // PLY is Y down.
            let moved = Anchor.inPLY(motion)
            // The shaders let none of these through. If there are any all the same, the rest is not to be trusted either.
            let broken = (0..<count).reduce(0) { $0 + (isFinite(s[$1]) ? 0 : 1) }
            guard broken * 1_000 <= count else { throw Failure.poorQuality }
            var stands = standing(cleans: true)
            dropStrays(&stands)
            dropCrumbs(&stands)
            for i in 0..<count where stands[i] {
                let v = s[i], q = v.rot
                guard 1 / (1 + exp(-v.colorOpa.w)) >= 0.05 else { continue }
                let laid = Anchor.laid(SIMD3(v.pos.x, v.pos.y, v.pos.z), turned: q, by: moved)
                positions.append(laid.position)
                scales.append(SIMD3(v.scale.x, v.scale.y, v.scale.z))
                rotations.append(laid.rotation)
                opacities.append(v.colorOpa.w)
                let rgb = simd_clamp(v.colorOpa * gain + bias, SIMD4(repeating: 0), SIMD4(repeating: 1))
                colors.append((SIMD3(rgb.x, rgb.y, rgb.z) - 0.5) / YapSplatCloud.shC0)
            }
            return YapSplatCloud(positions: positions, scales: scales, rotations: rotations, opacities: opacities, colors: colors)
        }
    }

    /// Less than this and the room does not look like its photos at all.
    static let leastPSNR = 12.0

    /// What the shaders counted in one pass over the photos.
    struct Meter: Equatable {
        static let count = 6
        /// Of the square of what is off, and of the pixels it was taken from.
        var error: Float, weight: Float
        /// Pixels with something of the room in them; pixels, then splats, that came out as no number at all; splats moved.
        var covered: Float, brokenPixels: Float, brokenSplats: Float, movedSplats: Float

        /// - Parameter values: as they are in the buffer.
        init(_ values: [Float]) {
            (error, weight, covered, brokenPixels, brokenSplats, movedSplats) = (values[0], values[1], values[2], values[3], values[4], values[5])
        }

        /// - Parameter pixels: of all the photos of the pass.
        /// - Throws: when it would mean nothing: too little to go by, or numbers that ran away.
        func psnr(pixels: Int) throws -> Double {
            let all = Float(max(1, pixels)), values = [error, weight, covered, brokenPixels, brokenSplats, movedSplats]
            guard values.allSatisfy({ $0.isFinite && $0 >= 0 }), weight >= 0.2 * all, covered >= 0.2 * all, movedSplats > 0,
                  brokenPixels <= 0.001 * all, brokenSplats <= 0.001 * movedSplats else { throw Failure.poorQuality }
            return -10 * log10(max(1e-7, Double(error) / Double(weight)))
        }
    }

    /// Fixed, so that a scan comes out alike every time.
    private struct SplitMix {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
    }

    // MARK: - Shaders

    static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    constant uint TILE = 16;
    constant uint TILE_SPLATS = 2048;
    constant uint CHUNK = 128;
    constant uint GRADS = 12;
    constant float BLUR = 0.3f;       // of the viewer, in square pixels
    constant float OPAQUE = 1.0f / 400.0f;

    struct Splat { float4 pos; float4 colorOpa; float4 scale; float4 rot; };
    struct Projected {
        float2 mean; float depth; float opacity;
        float4 conic;                 // a, b, c, cutoff of the exponent
        float4 color;                 // rgb, 1 when it is drawn
    };
    struct Moments { float4 mPos, vPos, mColor, vColor, mScale, vScale, mRot, vRot; };
    struct Fit { float4 gain, bias, turn, move; };
    struct Uniforms {
        float4x4 view;
        float4 intrinsics;
        uint4 dims;
        uint4 counts;
        float4 rates;
        float4 frameRates;
        float4 loss;
        float4 backdrop;
    };
    struct Entry { float depth; uint splat; };
    struct Pixel { float4 color; float4 more; };      // rgb and what is left of the light; distance from the LiDAR surface, depth
    struct Slope { float4 mean, square, cross; };

    /// Whether it is a number. By its bits: the compiler is allowed to take it that there is nothing else, and then `isfinite`
    /// is always true.
    inline bool isSound(float x) { return (as_type<uint>(x) & 0x7F800000u) != 0x7F800000u; }
    inline bool isSound(float2 x) { return all((as_type<uint2>(x) & 0x7F800000u) != 0x7F800000u); }
    inline bool isSound(float3 x) { return all((as_type<uint3>(x) & 0x7F800000u) != 0x7F800000u); }
    inline bool isSound(float4 x) { return all((as_type<uint4>(x) & 0x7F800000u) != 0x7F800000u); }

    inline float3x3 turned(float4 q) {
        float r = q.x, x = q.y, y = q.z, z = q.w;
        return float3x3(
            float3(1.0f - 2.0f*(y*y + z*z), 2.0f*(x*y + r*z),       2.0f*(x*z - r*y)),
            float3(2.0f*(x*y - r*z),        1.0f - 2.0f*(x*x + z*z), 2.0f*(y*z + r*x)),
            float3(2.0f*(x*z + r*y),        2.0f*(y*z - r*x),        1.0f - 2.0f*(x*x + y*y))
        );
    }

    /// Where a point is for this photo, with its corrected pose.
    inline float3 seen(constant Uniforms& u, constant Fit& f, float3 p) {
        float3 t = (u.view * float4(p, 1.0f)).xyz;
        return t + cross(f.turn.xyz, t) + f.move.xyz;
    }

    /// Two times 12 bits, octahedral.
    inline float3 unpackNormal(float packed) {
        float2 e = float2(fmod(packed, 4096.0f), floor(packed / 4096.0f)) / 4095.0f * 2.0f - 1.0f;
        float3 n = float3(e, 1.0f - abs(e.x) - abs(e.y));
        if (n.z < 0.0f) n.xy = (1.0f - abs(n.yx)) * select(float2(-1.0f), float2(1.0f), n.xy >= 0.0f);
        return normalize(n);
    }

    inline void jacobian(constant Uniforms& u, float3 t, thread float3& j0, thread float3& j1) {
        float fx = u.intrinsics.x, fy = u.intrinsics.y, invZ = 1.0f / t.z;
        float limX = 1.3f * 0.5f * float(u.dims.x) / fx, limY = 1.3f * 0.5f * float(u.dims.y) / fy;
        j0 = float3(fx * invZ, 0.0f, -fx * clamp(t.x * invZ, -limX, limX) * invZ);
        j1 = float3(0.0f, fy * invZ, -fy * clamp(t.y * invZ, -limY, limY) * invZ);
    }

    kernel void clearWords(device uint* words [[buffer(1)]], uint at [[thread_position_in_grid]]) { words[at] = 0; }

    kernel void projectAndBin(
        constant Uniforms& u [[buffer(0)]],
        const device Splat* splats [[buffer(1)]],
        device Projected* projected [[buffer(2)]],
        device atomic_uint* tileCounts [[buffer(3)]],
        device Entry* entries [[buffer(4)]],
        constant Fit* fits [[buffer(5)]],
        uint at [[thread_position_in_grid]]
    ) {
        Projected out;
        out.mean = 0; out.depth = 0; out.opacity = 0; out.conic = 0; out.color = 0;
        Splat s = splats[at];
        float opacity = 1.0f / (1.0f + exp(-s.colorOpa.w));
        float3 t = seen(u, fits[u.counts.y], s.pos.xyz);
        projected[at] = out;
        if (!isSound(s.pos) || !isSound(s.colorOpa) || !isSound(s.scale) || !isSound(s.rot) || !isSound(t)) return;
        if (t.z < 0.1f || opacity < 0.004f) return;

        float3x3 W = float3x3(u.view[0].xyz, u.view[1].xyz, u.view[2].xyz);
        float3x3 R = turned(s.rot);
        float3 size = exp(s.scale.xyz);
        float3x3 M = W * float3x3(R[0] * size.x, R[1] * size.y, R[2] * size.z);
        float3 j0, j1;
        jacobian(u, t, j0, j1);
        float3 a = j0 * M, b = j1 * M;
        float c00 = dot(a, a) + BLUR, c01 = dot(a, b), c11 = dot(b, b) + BLUR;
        float det = c00 * c11 - c01 * c01;
        if (!isSound(float4(c00, c01, c11, det)) || !(det > 1e-8f)) return;

        // As far out as the viewer draws: 3.5 sigma, or where it falls under 1/255.
        float reach = min(12.25f, 2.0f * log(max(1.0f, 255.0f * opacity)));
        if (reach <= 0.0f) return;
        float2 half_ = sqrt(reach * float2(c00, c11));
        float2 mean = float2(u.intrinsics.x * t.x / t.z + u.intrinsics.z, u.intrinsics.y * t.y / t.z + u.intrinsics.w);
        if (!isSound(float4(mean, half_)) || !isSound(float3(c11 / det, c01 / det, c00 / det))) return;
        float2 low = mean - half_, high = mean + half_;
        if (!(high.x > 0.0f && high.y > 0.0f && low.x < float(u.dims.x) && low.y < float(u.dims.y))) return;
        // Right in front of the lens, and wider than the photo.
        if (max(half_.x, half_.y) > float(u.dims.x)) return;

        out.mean = mean;
        out.depth = t.z;
        out.opacity = opacity;
        out.conic = float4(c11 / det, -c01 / det, c00 / det, reach);
        out.color = float4(s.colorOpa.xyz, 1.0f);
        projected[at] = out;

        int x0 = max(0, int(low.x) / int(TILE)), x1 = min(int(u.dims.z) - 1, int(high.x) / int(TILE));
        int y0 = max(0, int(low.y) / int(TILE)), y1 = min(int(u.dims.w) - 1, int(high.y) / int(TILE));
        for (int y = y0; y <= y1; y++) {
            for (int x = x0; x <= x1; x++) {
                uint tile = uint(y) * u.dims.z + uint(x);
                uint slot = atomic_fetch_add_explicit(&tileCounts[tile], 1u, memory_order_relaxed);
                if (slot < TILE_SPLATS) entries[tile * TILE_SPLATS + slot] = Entry{t.z, at};
            }
        }
    }

    /// Four rows of eight for each SIMD group: neighbours that touch the same splats.
    inline uint2 pixelIn(uint tile, uint lane, constant Uniforms& u) {
        uint block = lane / 32, in = lane % 32;
        return uint2(tile % u.dims.z, tile / u.dims.z) * TILE + uint2((block % 2) * 8 + in % 8, (block / 2) * 4 + in / 8);
    }

    inline float alphaAt(threadgroup const Projected& s, float2 p, thread float2& d, thread float2& q) {
        d = p - s.mean;
        q = float2(s.conic.x * d.x + s.conic.y * d.y, s.conic.y * d.x + s.conic.z * d.y);
        float r2 = dot(d, q);
        return r2 < s.conic.w ? s.opacity * exp(-0.5f * r2) : 0.0f;
    }

    /// How far a splat is from what LiDAR saw in this pixel, beyond its noise, as a part of the distance.
    inline float offSurface(float depth, float lidar) {
        return min(max(abs(depth - lidar) - (0.008f + 0.006f * lidar), 0.0f) / lidar, 0.25f);
    }

    kernel void sortAndDraw(
        constant Uniforms& u [[buffer(0)]],
        const device Projected* projected [[buffer(1)]],
        const device uint* tileCounts [[buffer(2)]],
        const device Entry* entries [[buffer(3)]],
        device uint* order [[buffer(4)]],
        device Pixel* image [[buffer(5)]],
        const device ushort2* lidar [[buffer(6)]],
        uint tile [[threadgroup_position_in_grid]],
        uint lane [[thread_index_in_threadgroup]]
    ) {
        threadgroup Entry list[TILE_SPLATS];
        threadgroup Projected near[CHUNK];
        threadgroup atomic_uint busy;
        uint count = min(tileCounts[tile], TILE_SPLATS), size = 256;
        while (size < count) size <<= 1;
        for (uint i = lane; i < size; i += 256) list[i] = i < count ? entries[tile * TILE_SPLATS + i] : Entry{INFINITY, 0xFFFFFFFFu};
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint k = 2; k <= size; k <<= 1) {
            for (uint j = k >> 1; j > 0; j >>= 1) {
                for (uint n = lane; n < size / 2; n += 256) {
                    uint a = (n / j) * j * 2 + n % j, b = a + j;
                    Entry x = list[a], y = list[b];
                    bool isAfter = x.depth > y.depth || (x.depth == y.depth && x.splat > y.splat);
                    if (isAfter == ((a & k) == 0)) { list[a] = y; list[b] = x; }
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }
        for (uint i = lane; i < count; i += 256) order[tile * TILE_SPLATS + i] = list[i].splat;

        uint2 px = pixelIn(tile, lane, u);
        bool inside = px.x < u.dims.x && px.y < u.dims.y;
        float2 p = float2(px) + 0.5f;
        uint at = px.y * u.dims.x + px.x;
        float2 known = inside ? float2(lidar[at]) : float2(0.0f);
        float z = known.x * 0.001f;
        bool hasDepth = known.y > 0.0f && known.y < 256.0f && z > 0.1f;
        float light = inside ? 1.0f : 0.0f, off = 0.0f, deep = 0.0f;
        float3 color = 0.0f;
        for (uint base = 0; base < count; base += CHUNK) {
            uint n = min(CHUNK, count - base);
            if (lane == 0) atomic_store_explicit(&busy, 0u, memory_order_relaxed);
            if (lane < n) near[lane] = projected[list[base + lane].splat];
            threadgroup_barrier(mem_flags::mem_threadgroup);
            for (uint i = 0; i < n && light > OPAQUE; i++) {
                float2 d, q;
                float alpha = alphaAt(near[i], p, d, q);
                if (alpha < 1.0f / 255.0f) continue;
                color += near[i].color.xyz * (alpha * light);
                deep += near[i].depth * alpha * light;
                if (hasDepth) off += offSurface(near[i].depth, z) * alpha * light;
                light *= 1.0f - alpha;
            }
            if (light > OPAQUE) atomic_store_explicit(&busy, 1u, memory_order_relaxed);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            uint more = atomic_load_explicit(&busy, memory_order_relaxed);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (more == 0u) break;
        }
        if (inside) image[at] = Pixel{float4(color + light * u.backdrop.xyz, light), float4(off + (hasDepth ? light * 0.25f : 0.0f), deep / max(1.0f - light, 1e-3f), 0, 0)};
    }

    inline float3 shown(const device Pixel* image, constant Fit& f, uint at) { return f.gain.xyz * image[at].color.xyz + f.bias.xyz; }
    inline float3 photographed(const device uchar4* photo, uint at) { return float3(photo[at].xyz) / 255.0f; }

    constant float WINDOW[5] = { 0.26601f, 0.21301f, 0.10937f, 0.03600f, 0.00760f };     // sigma 1.5

    /// How the structural similarity around a pixel changes with the three averages it is made of.
    kernel void windowStatistics(
        constant Uniforms& u [[buffer(0)]],
        const device Pixel* image [[buffer(1)]],
        const device uchar4* photo [[buffer(2)]],
        constant Fit* fits [[buffer(3)]],
        device Slope* slopes [[buffer(4)]],
        uint at [[thread_position_in_grid]]
    ) {
        constant Fit& f = fits[u.counts.y];
        int2 p = int2(at % u.dims.x, at / u.dims.x), end = int2(u.dims.xy) - 1;
        float3 mx = 0, my = 0, xx = 0, yy = 0, xy = 0;
        for (int j = -4; j <= 4; j++) {
            for (int i = -4; i <= 4; i++) {
                int2 q = clamp(p + int2(i, j), int2(0), end);
                uint o = uint(q.y) * u.dims.x + uint(q.x);
                float w = WINDOW[abs(i)] * WINDOW[abs(j)];
                float3 x = shown(image, f, o), y = photographed(photo, o);
                mx += w * x; my += w * y; xx += w * x * x; yy += w * y * y; xy += w * x * y;
            }
        }
        float3 A1 = 2.0f * mx * my + 1e-4f, A2 = 2.0f * (xy - mx * my) + 9e-4f;
        float3 B1 = mx * mx + my * my + 1e-4f, B2 = max(xx - mx * mx, 0.0f) + max(yy - my * my, 0.0f) + 9e-4f;
        float3 S = A1 * A2 / (B1 * B2), across = 2.0f * A1 / (B1 * B2);
        float3 byMean = 2.0f * my * A2 / (B1 * B2) - 2.0f * mx * S / B1 - my * across + 2.0f * mx * S / B2, bySquare = -S / B2;
        bool isFine = isSound(byMean) && isSound(bySquare) && isSound(across);
        slopes[at].mean = float4(isFine ? byMean : float3(0.0f), 0);
        slopes[at].square = float4(isFine ? bySquare : float3(0.0f), 0);
        slopes[at].cross = float4(isFine ? across : float3(0.0f), 0);
    }

    kernel void lossGradient(
        constant Uniforms& u [[buffer(0)]],
        const device Pixel* image [[buffer(1)]],
        const device uchar4* photo [[buffer(2)]],
        constant Fit* fits [[buffer(3)]],
        const device Slope* slopes [[buffer(4)]],
        const device ushort2* lidar [[buffer(5)]],
        device float4* grads [[buffer(6)]],
        device atomic_float* meter [[buffer(7)]],
        uint at [[thread_position_in_grid]]
    ) {
        constant Fit& f = fits[u.counts.y];
        int2 p = int2(at % u.dims.x, at / u.dims.x), end = int2(u.dims.xy) - 1;
        float3 x = shown(image, f, at), y = photographed(photo, at), similar = 0;
        for (int j = -4; j <= 4; j++) {
            for (int i = -4; i <= 4; i++) {
                int2 q = p + int2(i, j);
                if (any(q < 0) || any(q > end)) continue;
                const device Slope& s = slopes[uint(q.y) * u.dims.x + uint(q.x)];
                similar += WINDOW[abs(i)] * WINDOW[abs(j)] * (s.mean.xyz + 2.0f * x * s.square.xyz + y * s.cross.xyz);
            }
        }
        float3 off = x - y;
        float3 g = ((1.0f - u.loss.x) * off / max(abs(off), 0.01f) - u.loss.x * similar) / 3.0f;
        // Where there is nothing to be drawn, a splat at the edge must not be stretched over it.
        float weight = lidar[at].y > 255 ? 1.0f - image[at].color.w : 1.0f;
        // Blown out: the photo does not say how bright it was.
        g *= weight * select(float3(1.0f), float3(0.0f), y > 0.985f && x > 0.985f);
        bool isFine = isSound(g) && isSound(off) && isSound(weight) && isSound(image[at].more.x);
        if (!isFine) { g = 0.0f; off = 0.0f; weight = 0.0f; }
        grads[at] = float4(g * f.gain.xyz, lidar[at].y > 255 || !isFine ? 0.0f : u.loss.y * float(lidar[at].y) / 255.0f);

        float4 seen = float4(dot(off, off) / 3.0f * weight, weight, isFine && image[at].color.w < 0.5f ? 1.0f : 0.0f, isFine ? 0.0f : 1.0f);
        seen = simd_sum(seen);
        if (simd_is_first()) {
            for (uint c = 0; c < 4; c++) atomic_fetch_add_explicit(&meter[c], seen[c], memory_order_relaxed);
        }
    }

    /// Front to back a second time. What is behind a splat is what the pixel became, less what came until then: nothing is
    /// divided by the light that is left, so nothing blows up behind something opaque.
    kernel void drawBackward(
        constant Uniforms& u [[buffer(0)]],
        const device Projected* projected [[buffer(1)]],
        const device uint* tileCounts [[buffer(2)]],
        const device uint* order [[buffer(3)]],
        const device Pixel* image [[buffer(4)]],
        const device float4* imageGrads [[buffer(5)]],
        const device ushort2* lidar [[buffer(6)]],
        device atomic_float* grads [[buffer(7)]],
        uint tile [[threadgroup_position_in_grid]],
        uint lane [[thread_index_in_threadgroup]]
    ) {
        threadgroup Projected near[CHUNK];
        threadgroup atomic_uint busy;
        uint count = min(tileCounts[tile], TILE_SPLATS);
        uint2 px = pixelIn(tile, lane, u);
        bool inside = px.x < u.dims.x && px.y < u.dims.y;
        float2 p = float2(px) + 0.5f;
        uint at = px.y * u.dims.x + px.x;
        float4 g = inside ? imageGrads[at] : float4(0.0f);
        float4 rest = inside ? float4(image[at].color.xyz, image[at].more.x) : float4(0.0f);
        float z = inside ? float(lidar[at].x) * 0.001f : 1.0f;
        bool hasDepth = g.w > 0.0f && z > 0.1f;
        float light = inside ? 1.0f : 0.0f;
        for (uint base = 0; base < count; base += CHUNK) {
            uint n = min(CHUNK, count - base);
            if (lane == 0) atomic_store_explicit(&busy, 0u, memory_order_relaxed);
            if (lane < n) near[lane] = projected[order[tile * TILE_SPLATS + base + lane]];
            threadgroup_barrier(mem_flags::mem_threadgroup);
            for (uint i = 0; i < n; i++) {
                float2 d, q;
                float alpha = light > OPAQUE ? alphaAt(near[i], p, d, q) : 0.0f;
                bool isOn = alpha >= 1.0f / 255.0f;
                if (!simd_any(isOn)) continue;
                float4 one = 0, two = 0, three = 0;
                if (isOn) {
                    float w = alpha * light;
                    float off = hasDepth ? offSurface(near[i].depth, z) : 0.0f;
                    float4 own = float4(near[i].color.xyz, off);
                    rest -= own * w;
                    float byAlpha = dot(g, own * light - rest / (1.0f - alpha));
                    float byPower = byAlpha * alpha;
                    float2 byMean = byPower * q;
                    one = float4(byMean, byAlpha * alpha / near[i].opacity, length(byMean));
                    two = float4(-0.5f * byPower * d.x * d.x, -byPower * d.x * d.y, -0.5f * byPower * d.y * d.y, w);
                    float pull = off > 0.0f && off < 0.25f ? g.w * w * sign(near[i].depth - z) / z : 0.0f;
                    three = float4(g.xyz * w, pull);
                    light *= 1.0f - alpha;
                }
                one = simd_sum(one); two = simd_sum(two); three = simd_sum(three);
                if (simd_is_first()) {
                    uint o = order[tile * TILE_SPLATS + base + i] * GRADS;
                    for (uint c = 0; c < 4; c++) {
                        atomic_fetch_add_explicit(&grads[o + c], one[c], memory_order_relaxed);
                        atomic_fetch_add_explicit(&grads[o + 4 + c], two[c], memory_order_relaxed);
                        atomic_fetch_add_explicit(&grads[o + 8 + c], three[c], memory_order_relaxed);
                    }
                }
            }
            if (light > OPAQUE) atomic_store_explicit(&busy, 1u, memory_order_relaxed);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            uint more = atomic_load_explicit(&busy, memory_order_relaxed);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (more == 0u) break;
        }
    }

    inline float4 adamStep(float4 g, device float4& m, device float4& v, float b1, float b2, float seen) {
        // Its square has to be a number too.
        g = clamp(g, -1e12f, 1e12f);
        m = b1 * m + (1.0f - b1) * g;
        v = b2 * v + (1.0f - b2) * g * g;
        return (m / (1.0f - pow(b1, seen))) / (sqrt(v / (1.0f - pow(b2, seen))) + 1e-9f);
    }

    kernel void stepSplats(
        constant Uniforms& u [[buffer(0)]],
        device Splat* splats [[buffer(1)]],
        const device Projected* projected [[buffer(2)]],
        const device float* grads [[buffer(3)]],
        device Moments* moments [[buffer(4)]],
        device float4* tallies [[buffer(5)]],
        constant Fit* fits [[buffer(6)]],
        device atomic_float* meter [[buffer(7)]],
        uint at [[thread_position_in_grid]]
    ) {
        Projected pr = projected[at];
        const device float* g = grads + at * GRADS;
        float covered = g[7];
        bool isPulled = isSound(float4(g[0], g[1], g[2], g[3])) && isSound(float4(g[4], g[5], g[6], g[7])) && isSound(float4(g[8], g[9], g[10], g[11]));
        // One whose pull is no number stays as it was.
        bool isOn = pr.color.w > 0.5f && (covered > 0.0f || !isPulled), isBroken = isOn && !isPulled;
        if (isOn && isPulled) {
            Splat s = splats[at];
            float3 t = seen(u, fits[u.counts.y], s.pos.xyz);
            float3 j0, j1;
            jacobian(u, t, j0, j1);
            float fx = u.intrinsics.x, fy = u.intrinsics.y;
            float3 byPlace = float3(g[0] * fx, g[1] * fy, -(g[0] * fx * t.x + g[1] * fy * t.y) / t.z) / t.z;
            byPlace.z += g[11];

            float3x3 W = float3x3(u.view[0].xyz, u.view[1].xyz, u.view[2].xyz);
            float3x3 R = turned(s.rot);
            float2x2 Q = float2x2(float2(pr.conic.x, pr.conic.y), float2(pr.conic.y, pr.conic.z));
            float2x2 G = Q * float2x2(float2(g[4], 0.5f * g[5]), float2(0.5f * g[5], g[6])) * Q;
            float3x3 WR = W * R;
            float3 a = j0 * WR, b = j1 * WR;
            // What pulls on the covariance, along the axes of the splat.
            float3x3 A;
            for (int c = 0; c < 3; c++) A[c] = -(a * (G[0][0] * a[c] + G[1][0] * b[c]) + b * (G[0][1] * a[c] + G[1][1] * b[c]));
            float3 size2 = exp(2.0f * s.scale.xyz);
            float3 byScale = 2.0f * size2 * float3(A[0][0], A[1][1], A[2][2]);
            float3 byRotation = 2.0f * float3(A[1][2] * (size2.y - size2.z), A[2][0] * (size2.z - size2.x), A[0][1] * (size2.x - size2.y));

            // All in range by itself, and too much together.
            if (!isSound(byPlace) || !isSound(byScale) || !isSound(byRotation)) {
                isBroken = true;
                byPlace = byScale = byRotation = 0.0f;
            }
            device Moments& m = moments[at];
            float n = m.mPos.w + 1.0f;
            float4 stepPos = adamStep(float4(byPlace * W, 0.0f), m.mPos, m.vPos, 0.9f, 0.99f, n);
            m.mPos.w = n;
            float4 stepColor = adamStep(float4(g[8], g[9], g[10], g[2] * pr.opacity * (1.0f - pr.opacity)), m.mColor, m.vColor, 0.9f, 0.99f, n);
            float4 stepScale = adamStep(float4(byScale, 0.0f), m.mScale, m.vScale, 0.9f, 0.99f, n);
            float4 stepRot = adamStep(float4(byRotation, 0.0f), m.mRot, m.vRot, 0.9f, 0.99f, n);

            s.pos.xyz -= u.rates.x * stepPos.xyz;
            s.pos.w = min(s.pos.w, t.z / u.loss.z);
            s.colorOpa.xyz = clamp(s.colorOpa.xyz - u.rates.y * stepColor.xyz, 0.0f, 1.0f);
            s.colorOpa.w = clamp(s.colorOpa.w - u.rates.z * stepColor.w, -6.0f, 4.59f);

            // No finer than the closest photo shows, no needles, and flat: the viewer's cutaway tells walls by that.
            float3 k = s.scale.xyz - u.rates.w * stepScale.xyz;
            float least = log(max(0.0008f, 0.5f * min(s.pos.w, 0.02f))), most = log(0.12f);
            k.xy = clamp(k.xy, least, most);
            float wide = max(k.x, k.y);
            k.xy = max(k.xy, wide - 1.8f);
            k.z = clamp(k.z, log(0.0006f), min(k.x, k.y) - 0.92f);
            s.scale.xyz = k;

            float3 h = -0.5f * u.frameRates.x * stepRot.xyz;
            float4 q = s.rot;
            q = float4(q.x - dot(q.yzw, h), q.yzw + q.x * h + cross(q.yzw, h));
            q /= max(length(q), 1e-6f);
            // Back a little towards how the surface lies. What stands across it is a streak from any other side.
            float3 lies = unpackNormal(s.scale.w), now = turned(q)[2];
            float3 back = 0.5f * u.loss.w * cross(now, lies);
            q = float4(q.x - dot(q.yzw, back), q.yzw + q.x * back + cross(back, q.yzw));
            s.rot = q / max(length(q), 1e-6f);
            if (!isBroken && isSound(s.pos) && isSound(s.colorOpa) && isSound(s.scale) && isSound(s.rot)) {
                splats[at] = s;
                tallies[at] += float4(g[3], 1.0f, covered, 0.0f);
            } else {
                isBroken = true;
                m.mPos = m.vPos = m.mColor = m.vColor = m.mScale = m.vScale = m.mRot = m.vRot = float4(0.0f);
            }
        }
        float2 moved = simd_sum(float2(isBroken ? 1.0f : 0.0f, isOn ? 1.0f : 0.0f));
        if (simd_is_first() && moved.y > 0.0f) {
            atomic_fetch_add_explicit(&meter[4], moved.x, memory_order_relaxed);
            atomic_fetch_add_explicit(&meter[5], moved.y, memory_order_relaxed);
        }
    }

    constant uint DOF = 6;             // turn, move
    constant uint HALF = 21;           // of a symmetric 6 x 6

    /// How the photo would have to be turned, moved and exposed to look like the room: the sums of a least squares fit.
    kernel void measureFrame(
        constant Uniforms& u [[buffer(0)]],
        const device Pixel* image [[buffer(1)]],
        const device uchar4* photo [[buffer(2)]],
        constant Fit* fits [[buffer(3)]],
        const device ushort2* lidar [[buffer(4)]],
        device atomic_float* sums [[buffer(5)]],
        uint at [[thread_position_in_grid]]
    ) {
        constant Fit& f = fits[u.counts.y];
        int2 p = int2(at % u.dims.x, at / u.dims.x), end = int2(u.dims.xy) - 1;
        float3 own = image[at].color.xyz, y = photographed(photo, at), r = shown(image, f, at) - y;
        bool isCovered = image[at].color.w < 0.1f && isSound(image[at].color) && isSound(image[at].more) && isSound(r);
        // Nothing times what is no number is no number either.
        if (!isCovered) { own = 0.0f; r = 0.0f; }
        bool isLit = isCovered && all(y < 0.97f) && all(y > 0.02f);
        float3 w = isLit ? 1.0f / (abs(r) + 0.04f) : float3(0.0f);
        float3 light[5] = { simd_sum(w), simd_sum(w * own), simd_sum(w * y), simd_sum(w * own * own), simd_sum(w * own * y) };

        float J[6];
        float e = 0, trust = 0;
        for (uint i = 0; i < DOF; i++) J[i] = 0;
        float z = image[at].more.y;
        if (isCovered && lidar[at].y > 0 && lidar[at].y < 256 && z > 0.2f && all(p > 1) && all(p < end - 1)) {
            // Both pictures over 3 x 3, and the slope of their mean.
            const float3 LUMA = float3(0.3f, 0.5f, 0.2f);
            float mine = 0, theirs = 0;
            float2 slope = 0;
            for (int j = -1; j <= 1; j++) {
                for (int i = -1; i <= 1; i++) {
                    uint o = uint(p.y + j) * u.dims.x + uint(p.x + i);
                    float a = dot(LUMA, shown(image, f, o)), b = dot(LUMA, photographed(photo, o));
                    float k = (2 - abs(i)) * (2 - abs(j)) / 16.0f;
                    mine += k * a; theirs += k * b;
                    slope += float2(i * (2 - abs(j)), j * (2 - abs(i))) * (a + b) / 16.0f;
                }
            }
            e = mine - theirs;
            float2 q = (float2(p) + 0.5f - u.intrinsics.zw) / u.intrinsics.xy;
            float3 t = float3(q * z, z);
            float2 s = slope * u.intrinsics.xy / z;
            float3 byMove = float3(s, -(s.x * q.x + s.y * q.y)), byTurn = cross(t, byMove);
            for (uint c = 0; c < 3; c++) { J[c] = byTurn[c]; J[3 + c] = byMove[c]; }
            trust = 1.0f / (abs(e) + 0.03f);
            if (!isSound(e) || !isSound(byMove) || !isSound(byTurn)) {
                e = trust = 0;
                for (uint i = 0; i < DOF; i++) J[i] = 0;
            }
        }
        float H[21], b[6];
        uint n = 0;
        for (uint i = 0; i < DOF; i++) {
            for (uint j = 0; j <= i; j++) H[n++] = simd_sum(trust * J[i] * J[j]);
            b[i] = simd_sum(trust * J[i] * e);
        }
        float used = simd_sum(trust);
        if (simd_is_first()) {
            for (uint i = 0; i < HALF; i++) atomic_fetch_add_explicit(&sums[i], H[i], memory_order_relaxed);
            for (uint i = 0; i < DOF; i++) atomic_fetch_add_explicit(&sums[HALF + i], b[i], memory_order_relaxed);
            atomic_fetch_add_explicit(&sums[HALF + DOF], used, memory_order_relaxed);
            for (uint k = 0; k < 5; k++) {
                for (uint c = 0; c < 3; c++) atomic_fetch_add_explicit(&sums[HALF + DOF + 1 + k * 3 + c], light[k][c], memory_order_relaxed);
            }
        }
    }

    kernel void stepFrame(
        constant Uniforms& u [[buffer(0)]],
        device Fit* fits [[buffer(1)]],
        const device float* sums [[buffer(2)]]
    ) {
        device Fit& f = fits[u.counts.y];
        const device float* l = sums + HALF + DOF + 1;
        for (uint c = 0; c < 3 && u.frameRates.z > 0.0f; c++) {
            // Held to 1 and 0 where a photo is too even to tell the one from the other.
            float n = l[c], hold = 0.002f * n + 1e-3f, tight = 0.02f * n + 1e-3f;
            float xx = l[9 + c] + hold, x = l[3 + c], xy = l[12 + c] + hold, y = l[6 + c], nn = n + tight;
            float det = xx * nn - x * x;
            if (isSound(det) && det > 1e-9f) {
                float gain = clamp((xy * nn - x * y) / det, 0.3f, 3.0f), bias = clamp((xx * y - x * xy) / det, -0.3f, 0.3f);
                if (isSound(gain) && isSound(bias)) {
                    f.gain[c] = mix(f.gain[c], gain, u.frameRates.z);
                    f.bias[c] = mix(f.bias[c], bias, u.frameRates.z);
                }
            }
        }
        if (u.counts.w == 0u || u.frameRates.y <= 0.0f) return;
        float have[6] = { f.turn.x, f.turn.y, f.turn.z, f.move.x, f.move.y, f.move.z };
        // Once they were laid on each other the poses are right to within this much (radians, metres). Neighbouring pixels say
        // the same, so few of them count.
        float likely[2] = { 0.005f, 0.008f };
        float count = max(sums[HALF + DOF], 1.0f);
        float A[6][6], x[6];
        uint n = 0;
        for (uint i = 0; i < DOF; i++) {
            for (uint j = 0; j <= i; j++) { A[i][j] = sums[n++]; }
            float hold = 2e-5f * count / (likely[i / 3] * likely[i / 3]);
            A[i][i] = A[i][i] * 1.001f + hold;
            x[i] = sums[HALF + i] - hold * have[i];
        }
        for (uint i = 0; i < DOF; i++) {
            for (uint j = 0; j <= i; j++) {
                float s = A[i][j];
                for (uint k = 0; k < j; k++) s -= A[i][k] * A[j][k];
                if (i == j) {
                    if (!isSound(s) || !(s > 1e-12f)) return;
                    A[i][i] = sqrt(s);
                } else A[i][j] = s / A[j][j];
            }
        }
        for (uint i = 0; i < DOF; i++) { for (uint k = 0; k < i; k++) x[i] -= A[i][k] * x[k]; x[i] /= A[i][i]; }
        for (int i = int(DOF) - 1; i >= 0; i--) { for (uint k = uint(i) + 1; k < DOF; k++) x[i] -= A[k][i] * x[k]; x[i] /= A[i][i]; }
        for (uint i = 0; i < DOF; i++) { if (!isSound(x[i])) return; }
        for (uint i = 0; i < DOF; i++) x[i] = clamp(have[i] + u.frameRates.y * clamp(x[i], -0.02f, 0.02f), -0.12f, 0.12f);
        f.turn.xyz = float3(x[0], x[1], x[2]);
        f.move.xyz = float3(x[3], x[4], x[5]);
    }
    """
}
