import CoreGraphics
import Foundation
import simd

/// Where one thing is in a picture. Row by row from the top left, at whatever size the finder works in.
public struct YapSpaceObjectMask: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let isInside: [Bool]

    /// Nil when it is not as large as it says.
    public init?(width: Int, height: Int, isInside: [Bool]) {
        guard width > 0, height > 0, isInside.count == width * height else { return nil }
        (self.width, self.height, self.isInside) = (width, height, isInside)
    }
}

/// Finds things in a picture and says how alike two of them look. Apple's Vision does both today; another finder, such
/// as SAM 2.1, only has to bring its own `objects(in:)`. None of them says what a thing is.
public protocol YapSpaceObjectFeatureExtractor: Sendable {
    /// Another one for descriptors that cannot be compared with those before.
    var descriptorVersion: Int { get }
    func objects(in picture: CGImage) throws -> [YapSpaceObjectMask]
    /// - Parameter picture: one thing, cut out, upright and always at the same size.
    func descriptor(of picture: CGImage) throws -> Data
    /// 0 for the same picture. Nil when the two cannot be compared.
    func distance(_ one: Data, _ other: Data) -> Float?
}

/// One thing in one picture of a scan.
public struct YapSpaceObjectSighting: Equatable, Sendable {
    public let frame: Int
    public let centroid: SIMD3<Float>
    public let extentMeters: SIMD3<Float>?
    public let descriptor: Data

    public init(frame: Int, centroid: SIMD3<Float>, extentMeters: SIMD3<Float>?, descriptor: Data) {
        (self.frame, self.centroid, self.extentMeters, self.descriptor) = (frame, centroid, extentMeters, descriptor)
    }
}

/// One thing in a new scan, put together from every picture it is in.
public struct YapSpaceObjectCandidate: Equatable, Sendable {
    public let centroid: SIMD3<Float>
    public let extentMeters: SIMD3<Float>?
    /// How far it is from looking like each thing that is looked for, by the id of its anchor.
    public let distances: [UUID: Float]
    public let visibilityCount: Int

    public init(centroid: SIMD3<Float>, extentMeters: SIMD3<Float>? = nil, distances: [UUID: Float], visibilityCount: Int) {
        (self.centroid, self.extentMeters, self.distances, self.visibilityCount) = (centroid, extentMeters, distances, visibilityCount)
    }
}

/// Decides which pin goes where after a scan. The same answer for the same scan, and in doubt a pin stays: one that is
/// where it was is found again sooner than one that went along with the wrong thing.
public struct YapSpaceObjectRelocator: Equatable, Sendable {
    /// Between Vision's prints of things cut out at 256 points: up to about 0.5 for one thing from another side or in
    /// other light, and from 0.65 for two of a kind.
    public var maxDistance: Float = 0.6
    /// Two that look this much alike cannot be told apart.
    public var margin: Float = 0.08
    /// How many times as large one may seem as the other. From one side a thing is never seen whole.
    public var maxExtentRatio: Float = 2
    /// Something seen only once may be a reflection, or somebody walking by.
    public var minVisibility = 2
    /// Closer together than this it is one thing.
    public var sameThing: Float = 0.3

    public init() {}

    public struct Outcome: Equatable, Sendable {
        /// Every pin that was handed in, in the same order.
        public let pins: [YapSpacePin]
        public let followed: Set<UUID>
    }

    private struct Pair {
        let anchor: UUID
        let candidate: Int
        let distance: Float
    }

    /// Two notes on one thing do not lie in each other: the next one is this much higher.
    static let step: Float = 0.36

    /// 1 for the very same picture. Two descriptors are never further apart than 2.
    public static func confidence(_ distance: Float) -> Float { min(max(1 - distance / 2, 0), 1) }

    /// The closest two first, and each thing only once. Pins with the same anchor are on one thing, and go together.
    ///
    /// - Parameter pins: all of a Space, whatever Dimension they are in: there is one of each thing in the room.
    public func relocate(_ pins: [YapSpacePin], among candidates: [YapSpaceObjectCandidate], now: Date) -> Outcome {
        var open: [Pair] = [], asked: Set<UUID> = []
        for pin in pins {
            guard let anchor = pin.objectAnchor, !pin.isRemoved, asked.insert(anchor.id).inserted else { continue }
            for (place, candidate) in candidates.enumerated() {
                guard let distance = candidate.distances[anchor.id], distance.isFinite, (0...maxDistance).contains(distance),
                      candidate.visibilityCount >= minVisibility, Self.isFinite(candidate.centroid),
                      isAsLarge(anchor.boundingExtentMeters, candidate.extentMeters) else { continue }
                open.append(Pair(anchor: anchor.id, candidate: place, distance: distance))
            }
        }
        open.sort { ($0.distance, $0.anchor.uuidString, $0.candidate) < ($1.distance, $1.anchor.uuidString, $1.candidate) }

        var found: [UUID: Pair] = [:]
        while let best = open.first {
            // It could just as well be that other one over there.
            let isUnsure = open.contains {
                $0.anchor == best.anchor && $0.candidate != best.candidate && $0.distance < best.distance + margin
                    && simd_distance(candidates[$0.candidate].centroid, candidates[best.candidate].centroid) > sameThing
            }
            // Or it could be what another pin sticks to, which has nothing better to go to either.
            let rivals = Set(open.filter { one in
                one.candidate == best.candidate && one.anchor != best.anchor && one.distance < best.distance + margin
                    && open.first { $0.anchor == one.anchor }?.candidate == best.candidate
            }.map(\.anchor))
            guard !isUnsure, rivals.isEmpty else {
                open.removeAll { $0.anchor == best.anchor || rivals.contains($0.anchor) }
                continue
            }
            found[best.anchor] = best
            open.removeAll { $0.anchor == best.anchor || $0.candidate == best.candidate }
        }

        var next = pins, followed: Set<UUID> = [], there: [UUID: Float] = [:]
        for index in pins.indices where !pins[index].isRemoved {
            guard let id = pins[index].objectAnchor?.id, let match = found[id] else { continue }
            let place = pins[index].place, above = there[id, default: 0]
            there[id] = above + 1
            next[index].place = YapSpaceTransform(
                position: candidates[match.candidate].centroid + [0, above * Self.step, 0], rotation: place.rotation, scale: place.scale)
            next[index].objectAnchor?.anchorUpdatedAt = YapSpaces.whole(now)
            next[index].objectAnchor?.lastMatchConfidence = Self.confidence(match.distance)
            next[index].objectAnchor?.relocationHistoryCount += 1
            followed.insert(pins[index].id)
        }
        return Outcome(pins: next, followed: followed)
    }

    /// What was just seen under a pin, or what another pin right there sticks to already when that is the same thing.
    ///
    /// - Parameter pins: one's own in the same Space, with what they stick to.
    public func joined(
        _ anchor: YapSpaceObjectAnchor, at point: SIMD3<Float>, with pins: [YapSpacePin], distance: (Data, Data) -> Float?
    ) -> YapSpaceObjectAnchor {
        let near = max(sameThing, anchor.boundingExtentMeters?.max() ?? 0)
        let other = pins.compactMap { pin -> YapSpaceObjectAnchor? in
            guard let one = pin.objectAnchor, one.descriptorVersion == anchor.descriptorVersion, simd_distance(pin.foot, point) <= near,
                  isAsLarge(one.boundingExtentMeters, anchor.boundingExtentMeters),
                  let apart = distance(one.featurePrintData, anchor.featurePrintData), apart <= maxDistance * 0.6 else { return nil }
            return one
        }.first
        guard let other else { return anchor }
        return YapSpaceObjectAnchor(
            id: other.id, featurePrintData: other.featurePrintData, descriptorVersion: other.descriptorVersion,
            boundingExtentMeters: other.boundingExtentMeters, anchorUpdatedAt: anchor.anchorUpdatedAt)
    }

    /// By the two longest sides: how deep a thing is can hardly be seen from the front. Without a size nothing is said
    /// against it.
    func isAsLarge(_ one: SIMD3<Float>?, _ other: SIMD3<Float>?) -> Bool {
        guard let one, let other else { return true }
        guard Self.isFinite(one), Self.isFinite(other) else { return false }
        func sides(_ size: SIMD3<Float>) -> [Float] { [size.x, size.y, size.z].sorted(by: >).prefix(2).map { max($0, 0.03) } }
        return zip(sides(one), sides(other)).allSatisfy { max($0, $1) <= min($0, $1) * maxExtentRatio }
    }

    private static func isFinite(_ point: SIMD3<Float>) -> Bool { (0..<3).allSatisfy { point[$0].isFinite } }

    // MARK: - From pictures to things

    /// Puts together what is one thing in several pictures: in the same place, looking alike, and never twice in one
    /// picture.
    ///
    /// - Parameter distance: that of the extractor both were made with.
    public func candidates(
        from sightings: [YapSpaceObjectSighting], for anchors: [YapSpaceObjectAnchor], distance: (Data, Data) -> Float?
    ) -> [YapSpaceObjectCandidate] {
        var things: [[YapSpaceObjectSighting]] = []
        for one in sightings where Self.isFinite(one.centroid) {
            let near = things.indices.filter { index in
                simd_distance(Self.middle(things[index].map(\.centroid)), one.centroid) <= sameThing
                    && !things[index].contains { $0.frame == one.frame }
            }
            let alike = near.compactMap { index -> (index: Int, distance: Float)? in
                things[index].compactMap { distance($0.descriptor, one.descriptor) }.min().map { (index, $0) }
            }.filter { $0.distance <= maxDistance }.min { $0.distance < $1.distance }
            if let alike { things[alike.index].append(one) } else { things.append([one]) }
        }
        return things.map { seen in
            var distances: [UUID: Float] = [:]
            for anchor in anchors {
                distances[anchor.id] = seen.compactMap { distance(anchor.featurePrintData, $0.descriptor) }.min()
            }
            let sizes = seen.compactMap(\.extentMeters)
            return YapSpaceObjectCandidate(
                centroid: Self.middle(seen.map(\.centroid)), extentMeters: sizes.isEmpty ? nil : Self.middle(sizes), distances: distances,
                visibilityCount: seen.count)
        }
    }

    /// The median of each axis: one bad measurement does not move it.
    static func middle(_ points: [SIMD3<Float>]) -> SIMD3<Float> {
        guard !points.isEmpty else { return .zero }
        func median(_ axis: Int) -> Float { points.map { $0[axis] }.sorted()[points.count / 2] }
        return [median(0), median(1), median(2)]
    }
}
