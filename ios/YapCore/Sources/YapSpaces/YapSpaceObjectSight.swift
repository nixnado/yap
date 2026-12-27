import CoreGraphics
import Foundation
import ImageIO
import simd
import Vision

// How this iPhone sees the thing a pin was put on, and finds it again in the next scan. Only the iPhone scans rooms, so
// the Mac has no copy of this file.

/// A picture of a room, with where the camera was and how far away everything is.
public struct YapSpaceKeyframe: @unchecked Sendable {
    let picture: CGImage
    let cameraToWorld: simd_float4x4
    /// In points of the picture.
    let focal: SIMD2<Float>
    let centre: SIMD2<Float>
    let depth: Depth?

    /// Metres, row by row. 0 where nothing was measured.
    struct Depth: Sendable {
        let width: Int
        let height: Int
        let metres: [Float]
    }

    /// - Parameters:
    ///   - intrinsics: ARKit's, for a picture of the size `source`.
    public init?(picture: CGImage, cameraToWorld: simd_float4x4, intrinsics: simd_float3x3, source: CGSize) {
        self.init(picture: picture, cameraToWorld: cameraToWorld, intrinsics: intrinsics, source: source, depth: nil)
    }

    init?(picture: CGImage, cameraToWorld: simd_float4x4, intrinsics: simd_float3x3, source: CGSize, depth: Depth?) {
        guard source.width > 0, source.height > 0 else { return nil }
        let scale = SIMD2(Float(picture.width) / Float(source.width), Float(picture.height) / Float(source.height))
        focal = SIMD2(intrinsics.columns.0.x, intrinsics.columns.1.y) * scale
        centre = SIMD2(intrinsics.columns.2.x, intrinsics.columns.2.y) * scale
        guard focal.x > 1, focal.y > 1, focal.x.isFinite, focal.y.isFinite, abs(cameraToWorld.determinant) > 0.5 else { return nil }
        (self.picture, self.cameraToWorld, self.depth) = (picture, cameraToWorld, depth)
    }

    /// Where a point of the room is in the picture, from the top left, and how far in front of the camera. Nil when it is
    /// not in it.
    func project(_ point: SIMD3<Float>) -> (at: SIMD2<Float>, distance: Float)? {
        let seen = cameraToWorld.inverse * SIMD4(point, 1), distance = -seen.z
        guard distance > 0.1 else { return nil }
        let at = SIMD2(focal.x * seen.x / distance + centre.x, -focal.y * seen.y / distance + centre.y)
        guard at.x >= 0, at.y >= 0, at.x < Float(picture.width), at.y < Float(picture.height) else { return nil }
        return (at, distance)
    }

    /// As the camera has it: x to the right, y up, and z towards whoever holds it.
    func seen(_ at: SIMD2<Float>, _ distance: Float) -> SIMD3<Float> {
        [(at.x - centre.x) * distance / focal.x, -(at.y - centre.y) * distance / focal.y, -distance]
    }

    func inRoom(_ seen: SIMD3<Float>) -> SIMD3<Float> {
        let point = cameraToWorld * SIMD4(seen, 1)
        return [point.x, point.y, point.z]
    }

    func distance(at point: SIMD2<Float>) -> Float? {
        guard let depth else { return nil }
        let x = Int(point.x / Float(picture.width) * Float(depth.width)), y = Int(point.y / Float(picture.height) * Float(depth.height))
        guard (0..<depth.width).contains(x), (0..<depth.height).contains(y) else { return nil }
        let metres = depth.metres[y * depth.width + x]
        return metres > 0.1 ? metres : nil
    }

    /// How often the picture has to be turned to the left by a quarter for up to be up. The sensor lies on its side.
    var quarterTurns: Int {
        let up = simd_transpose(simd_float3x3(
            SIMD3(cameraToWorld.columns.0.x, cameraToWorld.columns.0.y, cameraToWorld.columns.0.z),
            SIMD3(cameraToWorld.columns.1.x, cameraToWorld.columns.1.y, cameraToWorld.columns.1.z),
            SIMD3(cameraToWorld.columns.2.x, cameraToWorld.columns.2.y, cameraToWorld.columns.2.z))) * SIMD3<Float>(0, 1, 0)
        if abs(up.y) >= abs(up.x) { return up.y >= 0 ? 0 : 2 }
        return up.x > 0 ? 1 : 3
    }
}

/// The pictures of a `.yapscan`, read one at a time: all of them at once are more than an iPhone has room for.
struct YapSpaceScanPictures {
    private let data: Data
    private let start: Int
    let manifest: YapScanCapture.Manifest

    init(_ data: Data) throws {
        (manifest, start) = try YapScanCapture.decode(data)
        self.data = data
    }

    private func bytes(_ offset: Int, _ length: Int) -> Data? {
        guard offset >= 0, length > 0, offset <= data.count - start, length <= data.count - start - offset else { return nil }
        return data.subdata(in: data.startIndex + start + offset..<data.startIndex + start + offset + length)
    }

    private static func pose(_ frame: YapScanCapture.FrameMeta) -> (camera: simd_float4x4, lens: simd_float3x3)? {
        let c = frame.cameraToWorld, k = frame.intrinsics
        guard c.count == 16, k.count == 9, (c + k).allSatisfy(\.isFinite) else { return nil }
        return (
            simd_float4x4([c[0], c[1], c[2], c[3]], [c[4], c[5], c[6], c[7]], [c[8], c[9], c[10], c[11]], [c[12], c[13], c[14], c[15]]),
            simd_float3x3([k[0], k[1], k[2]], [k[3], k[4], k[5]], [k[6], k[7], k[8]]))
    }

    func picture(_ index: Int) -> YapSpaceKeyframe? {
        let frame = manifest.frames[index]
        guard let (camera, lens) = Self.pose(frame), let jpeg = bytes(frame.rgbOffset, frame.rgbLength),
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return YapSpaceKeyframe(
            picture: picture, cameraToWorld: camera, intrinsics: lens, source: CGSize(width: frame.sourceWidth, height: frame.sourceHeight),
            depth: depth(frame))
    }

    private func depth(_ frame: YapScanCapture.FrameMeta) -> YapSpaceKeyframe.Depth? {
        let (width, height) = (frame.depthWidth, frame.depthHeight)
        guard (1...4_096).contains(width), (1...4_096).contains(height), let packed = bytes(frame.depthOffset, frame.depthLength) else { return nil }
        func plain(_ data: Data, _ format: String) -> Data? {
            format.hasSuffix("_zlib") ? try? (data as NSData).decompressed(using: .zlib) as Data : data
        }
        guard let raw = plain(packed, frame.depthFormat), raw.count == width * height * 2 else { return nil }
        // What the sensor itself does not believe is left out.
        let sure = bytes(frame.confOffset, frame.confLength).flatMap { plain($0, frame.confFormat) }.flatMap { $0.count == width * height ? [UInt8]($0) : nil }
        let metres: [Float] = raw.withUnsafeBytes { buffer in
            (0..<width * height).map { index in
                sure?[index] == 0 ? 0 : Float(UInt16(littleEndian: buffer.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self))) / 1_000
            }
        }
        return .init(width: width, height: height, metres: metres)
    }

    /// The pictures a point can be seen best in: near the middle, and from about as far as somebody looks at a thing.
    func best(for point: SIMD3<Float>, _ count: Int) -> [Int] {
        var ranked: [(index: Int, score: Float)] = []
        for (index, frame) in manifest.frames.enumerated() {
            guard let (camera, lens) = Self.pose(frame), frame.sourceWidth > 0, frame.sourceHeight > 0 else { continue }
            let seen = camera.inverse * SIMD4(point, 1), distance = -seen.z
            guard distance > 0.25, distance < 5 else { continue }
            let x = (lens.columns.0.x * seen.x / distance + lens.columns.2.x) / Float(frame.sourceWidth) * 2 - 1
            let y = (-lens.columns.1.y * seen.y / distance + lens.columns.2.y) / Float(frame.sourceHeight) * 2 - 1
            let off = max(abs(x), abs(y))
            guard off < 0.9 else { continue }
            ranked.append((index, (1 - off * 0.7) * min(distance / 0.6, 1.4 / distance, 1)))
        }
        return ranked.sorted { ($1.score, $0.index) < ($0.score, $1.index) }.prefix(count).map(\.index)
    }

    /// Spread over the whole walk.
    func spread(_ count: Int) -> [Int] {
        let all = manifest.frames.count
        guard all > count else { return Array(0..<all) }
        return (0..<count).map { $0 * all / count }
    }
}

/// Looks at what is under a pin, and for it in a new scan. Asks before every picture whether it may still look.
public struct YapSpaceObjectSight: Sendable {
    /// A cut-out is always drawn at this size: a print tells how large a picture is as well as what is in it.
    static let side = 256
    /// Smaller than this, in points, there is too little of it to know it by.
    static let minSide = 40
    static let maxPictures = 40
    static let maxObjects = 12

    private let extractor: YapSpaceObjectFeatureExtractor
    private let isOver: @Sendable () -> Bool

    /// - Parameter isOver: Privacy Lock is on as it is saved, or nobody waits for this any more.
    public init(_ extractor: YapSpaceObjectFeatureExtractor = YapSpaceVisionFeatures(), isOver: @escaping @Sendable () -> Bool) {
        self.extractor = extractor
        self.isOver = isOver
    }

    // MARK: Under a pin

    /// The thing at a point, in the picture that the camera has now. Nil on a bare wall.
    public func anchor(at point: SIMD3<Float>, in keyframe: YapSpaceKeyframe, now: Date = Date()) -> YapSpaceObjectAnchor? {
        anchor(at: point, in: keyframe, planes: [], objects: [], isWhole: false, now: now)
    }

    /// The thing at a point, in the scan of the room it is in.
    ///
    /// - Parameter planes: those of the room now. A scan of it as it was measured from elsewhere says nothing about this
    ///   point.
    public func anchor(at point: SIMD3<Float>, inScan data: Data, of planes: [YapSpacePlane], now: Date = Date()) -> YapSpaceObjectAnchor? {
        guard !isOver(), let scan = try? YapSpaceScanPictures(data), scan.manifest.planes == planes else { return nil }
        for index in scan.best(for: point, 6) {
            guard !isOver() else { return nil }
            let anchor = autoreleasepool {
                scan.picture(index).flatMap {
                    self.anchor(at: point, in: $0, planes: scan.manifest.planes, objects: scan.manifest.objects, isWhole: true, now: now)
                }
            }
            if let anchor { return anchor }
        }
        return nil
    }

    private func anchor(
        at point: SIMD3<Float>, in keyframe: YapSpaceKeyframe, planes: [YapSpacePlane], objects: [YapSpaceObject], isWhole: Bool, now: Date
    ) -> YapSpaceObjectAnchor? {
        guard !isOver(), let hit = keyframe.project(point) else { return nil }
        // Something else is in the way.
        if let measured = keyframe.distance(at: hit.at), abs(measured - hit.distance) > 0.4 { return nil }
        func finish(_ mask: YapSpaceObjectMask) -> YapSpaceObjectAnchor? {
            guard let thing = Self.measure(mask, in: keyframe, around: hit.distance), !isWhole || !thing.isCut,
                  simd_distance(thing.centroid, point) <= max(0.4, thing.size.x), !isOver(),
                  let picture = Self.cutOut(mask, thing.box, of: keyframe), let print = try? extractor.descriptor(of: picture), !isOver() else { return nil }
            return YapSpaceObjectAnchor(
                featurePrintData: print, descriptorVersion: extractor.descriptorVersion, boundingExtentMeters: thing.size, anchorUpdatedAt: now)
        }
        let found = (try? extractor.objects(in: keyframe.picture)) ?? []
        if let mask = found.first(where: { Self.isIn($0, hit.at, keyframe) }), let anchor = finish(mask) { return anchor }
        // Vision saw nothing there. What stands out from the walls and the table does, and after that the furniture itself.
        let flat = planes + objects.map(\.top)
        if !flat.isEmpty, let mask = Self.mask(in: keyframe, where: { spot in
            simd_distance(spot, point) < 0.3 && !flat.contains { Self.isOn($0, spot) }
        }), let anchor = finish(mask) { return anchor }
        for object in objects where Self.isIn(object, point) {
            if let mask = Self.mask(in: keyframe, where: { Self.isIn(object, $0) }), let anchor = finish(mask) { return anchor }
        }
        return nil
    }

    /// The same, but for a thing that another pin sticks to already: then they go together.
    public func joined(_ anchor: YapSpaceObjectAnchor, at point: SIMD3<Float>, with pins: [YapSpacePin]) -> YapSpaceObjectAnchor {
        YapSpaceObjectRelocator().joined(anchor, at: point, with: pins, distance: extractor.distance)
    }

    // MARK: In a new scan

    /// Everything that may be one of the things that are looked for. Nil when it was not to look any more.
    public func candidates(
        inScan data: Data, for anchors: [YapSpaceObjectAnchor], by rules: YapSpaceObjectRelocator = .init()
    ) -> [YapSpaceObjectCandidate]? {
        let anchors = anchors.filter { $0.descriptorVersion == extractor.descriptorVersion }
        guard !isOver() else { return nil }
        guard !anchors.isEmpty, let scan = try? YapSpaceScanPictures(data) else { return [] }
        var sightings: [YapSpaceObjectSighting] = []
        for index in scan.spread(Self.maxPictures) {
            guard !isOver() else { return nil }
            autoreleasepool {
                if let keyframe = scan.picture(index) { sightings += self.sightings(in: keyframe, index, scan.manifest.objects) }
            }
        }
        guard !isOver() else { return nil }
        let candidates = rules.candidates(from: sightings, for: anchors, distance: extractor.distance)
        return isOver() ? nil : candidates
    }

    private func sightings(in keyframe: YapSpaceKeyframe, _ index: Int, _ objects: [YapSpaceObject]) -> [YapSpaceObjectSighting] {
        // Without a measurement nobody knows where it is.
        guard keyframe.depth != nil else { return [] }
        var things: [YapSpaceObjectSighting] = []
        func add(_ mask: YapSpaceObjectMask) {
            guard things.count < Self.maxObjects, !isOver(), let thing = Self.measure(mask, in: keyframe, around: nil), !thing.isCut,
                  // A sofa that both found is one sofa.
                  !things.contains(where: { simd_distance($0.centroid, thing.centroid) < 0.1 }),
                  let picture = Self.cutOut(mask, thing.box, of: keyframe), let print = try? extractor.descriptor(of: picture) else { return }
            things.append(.init(frame: index, centroid: thing.centroid, extentMeters: thing.size, descriptor: print))
        }
        ((try? extractor.objects(in: keyframe.picture)) ?? []).forEach(add)
        for object in objects where keyframe.project(object.place.position) != nil {
            if let mask = Self.mask(in: keyframe, where: { Self.isIn(object, $0) }) { add(mask) }
        }
        return things
    }

    // MARK: Measuring

    struct Thing {
        let centroid: SIMD3<Float>
        /// The longest side first.
        let size: SIMD3<Float>
        /// In points of the picture, from the top left.
        let box: CGRect
        /// It goes on beyond the picture.
        let isCut: Bool
    }

    /// - Parameter distance: how far away it is where nothing was measured.
    static func measure(_ mask: YapSpaceObjectMask, in keyframe: YapSpaceKeyframe, around distance: Float?) -> Thing? {
        var (left, right, top, bottom, count) = (mask.width, -1, mask.height, -1, 0)
        for y in 0..<mask.height { for x in 0..<mask.width where mask.isInside[y * mask.width + x] {
            (left, right, top, bottom, count) = (min(left, x), max(right, x), min(top, y), max(bottom, y), count + 1)
        } }
        // The whole picture is no thing in it.
        guard count > 0, Float(count) < 0.7 * Float(mask.isInside.count) else { return nil }
        let scale = SIMD2(Float(keyframe.picture.width) / Float(mask.width), Float(keyframe.picture.height) / Float(mask.height))
        let box = CGRect(
            x: CGFloat(Float(left) * scale.x), y: CGFloat(Float(top) * scale.y),
            width: CGFloat(Float(right - left + 1) * scale.x), height: CGFloat(Float(bottom - top + 1) * scale.y))
        guard max(box.width, box.height) >= CGFloat(minSide) else { return nil }

        let step = max(1, Int(Float(count / 3_000).squareRoot()))
        var looked = 0, points: [SIMD3<Float>] = []
        for y in stride(from: top, through: bottom, by: step) { for x in stride(from: left, through: right, by: step) where mask.isInside[y * mask.width + x] {
            looked += 1
            let at = SIMD2(Float(x) + 0.5, Float(y) + 0.5) * scale
            if let away = keyframe.depth == nil ? distance : keyframe.distance(at: at) { points.append(keyframe.seen(at, away)) }
        } }
        guard points.count >= 12, points.count * 4 >= looked else { return nil }
        // Along its edge there is what is behind it.
        let middle = points.map(\.z).sorted()[points.count / 2]
        points.removeAll { abs($0.z - middle) > 0.6 }
        func range(_ axis: Int) -> (low: Float, high: Float) {
            let sorted = points.map { $0[axis] }.sorted()
            return (sorted[sorted.count / 50], sorted[sorted.count - 1 - sorted.count / 50])
        }
        let x = range(0), y = range(1), z = range(2)
        let sides = [x.high - x.low, y.high - y.low, z.high - z.low].sorted(by: >)
        return Thing(
            centroid: keyframe.inRoom([(x.low + x.high) / 2, (y.low + y.high) / 2, middle]), size: [sides[0], sides[1], sides[2]], box: box,
            isCut: left == 0 || top == 0 || right == mask.width - 1 || bottom == mask.height - 1)
    }

    /// Whether a point of the picture is on the thing, or right beside it.
    private static func isIn(_ mask: YapSpaceObjectMask, _ at: SIMD2<Float>, _ keyframe: YapSpaceKeyframe) -> Bool {
        let x = Int(at.x / Float(keyframe.picture.width) * Float(mask.width)), y = Int(at.y / Float(keyframe.picture.height) * Float(mask.height))
        let reach = max(1, mask.width / 50)
        for row in max(0, y - reach)...min(mask.height - 1, max(0, y + reach)) {
            for column in max(0, x - reach)...min(mask.width - 1, max(0, x + reach)) where mask.isInside[row * mask.width + column] { return true }
        }
        return false
    }

    /// The part of a picture that is in some part of the room.
    private static func mask(in keyframe: YapSpaceKeyframe, where isWanted: (SIMD3<Float>) -> Bool) -> YapSpaceObjectMask? {
        guard let depth = keyframe.depth else { return nil }
        let scale = SIMD2(Float(keyframe.picture.width) / Float(depth.width), Float(keyframe.picture.height) / Float(depth.height))
        var isInside = [Bool](repeating: false, count: depth.width * depth.height), count = 0
        for y in 0..<depth.height { for x in 0..<depth.width {
            let away = depth.metres[y * depth.width + x]
            guard away > 0.1, isWanted(keyframe.inRoom(keyframe.seen(SIMD2(Float(x) + 0.5, Float(y) + 0.5) * scale, away))) else { continue }
            isInside[y * depth.width + x] = true
            count += 1
        } }
        return count < 60 ? nil : YapSpaceObjectMask(width: depth.width, height: depth.height, isInside: isInside)
    }

    private static func isIn(_ object: YapSpaceObject, _ point: SIMD3<Float>) -> Bool {
        let off = object.place.rotation.inverse.act(point - object.place.position), half = object.size / 2 + 0.05
        return abs(off.x) <= half.x && abs(off.y) <= half.y && abs(off.z) <= half.z
    }

    private static func isOn(_ plane: YapSpacePlane, _ point: SIMD3<Float>) -> Bool {
        let off = plane.place.rotation.inverse.act(point - plane.place.position)
        return abs(off.z) < 0.035 && abs(off.x) <= plane.width / 2 + 0.05 && abs(off.y) <= plane.height / 2 + 0.05
    }

    /// The thing alone, upright, on grey.
    static func cutOut(_ mask: YapSpaceObjectMask, _ box: CGRect, of keyframe: YapSpaceKeyframe) -> CGImage? {
        let across = CGFloat(mask.width) / CGFloat(keyframe.picture.width), down = CGFloat(mask.height) / CGFloat(keyframe.picture.height)
        let part = CGRect(x: box.minX * across, y: box.minY * down, width: box.width * across, height: box.height * down).integral
        guard let picture = keyframe.picture.cropping(to: box), let gray = CGColorSpace(name: CGColorSpace.linearGray),
              let provider = CGDataProvider(data: Data(mask.isInside.map { $0 ? 255 : 0 }) as CFData),
              let stencil = CGImage(
                  width: mask.width, height: mask.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: mask.width, space: gray,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true,
                  intent: .defaultIntent)?.cropping(to: part),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(
                  data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let whole = CGFloat(side)
        canvas.setFillColor(CGColor(gray: 0.5, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: whole, height: whole))
        canvas.interpolationQuality = .high
        canvas.translateBy(x: whole / 2, y: whole / 2)
        canvas.rotate(by: CGFloat(keyframe.quarterTurns) * .pi / 2)
        let scale = whole * 0.9 / max(box.width, box.height)
        let place = CGRect(x: -box.width * scale / 2, y: -box.height * scale / 2, width: box.width * scale, height: box.height * scale)
        canvas.clip(to: place, mask: stencil)
        canvas.draw(picture, in: place)
        return canvas.makeImage()
    }
}

/// Things as Apple's Vision sees them, on this device. On the GPU, or the CPU: the Neural Engine is for speech.
public struct YapSpaceVisionFeatures: YapSpaceObjectFeatureExtractor {
    /// The second revision of the print, of a thing cut out as `YapSpaceObjectSight` does it.
    public let descriptorVersion = 2

    public init() {}

    private static func leaveSpeechAlone(_ request: VNRequest) {
        for (stage, devices) in (try? request.supportedComputeStageDevices) ?? [:] {
            let gpu = devices.first { if case .gpu = $0 { return true } else { return false } }
            let cpu = devices.first { if case .cpu = $0 { return true } else { return false } }
            if let device = gpu ?? cpu { request.setComputeDevice(device, for: stage) }
        }
    }

    public func objects(in picture: CGImage) throws -> [YapSpaceObjectMask] {
        let request = VNGenerateForegroundInstanceMaskRequest()
        Self.leaveSpeechAlone(request)
        try VNImageRequestHandler(cgImage: picture).perform([request])
        guard let found = request.results?.first else { return [] }
        let labels = found.instanceMask
        guard CVPixelBufferGetPixelFormatType(labels) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(labels, .readOnly) == kCVReturnSuccess else { return [] }
        defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(labels)?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let (width, height, row) = (CVPixelBufferGetWidth(labels), CVPixelBufferGetHeight(labels), CVPixelBufferGetBytesPerRow(labels))
        return found.allInstances.compactMap { label in
            YapSpaceObjectMask(width: width, height: height, isInside: (0..<width * height).map { Int(base[$0 / width * row + $0 % width]) == label })
        }
    }

    public func descriptor(of picture: CGImage) throws -> Data {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        Self.leaveSpeechAlone(request)
        try VNImageRequestHandler(cgImage: picture).perform([request])
        guard let print = request.results?.first else { throw YapSpaces.Failure.malformed }
        return try NSKeyedArchiver.archivedData(withRootObject: print, requiringSecureCoding: true)
    }

    public func distance(_ one: Data, _ other: Data) -> Float? {
        func read(_ data: Data) -> VNFeaturePrintObservation? {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data)
        }
        guard let one = read(one), let other = read(other) else { return nil }
        var distance: Float = 0
        do { try one.computeDistance(&distance, to: other) } catch { return nil }
        return distance.isFinite ? distance : nil
    }
}
