import Foundation
import simd
import XCTest
@testable import YapSpaces

/// What keeps a scanned room crisp: two sides of a thin wall that do not mix, splats that are neither
/// dots nor puffballs, and nothing hanging in the air.
final class YapSpacesBuilderQualityTests: XCTestCase {
    private static let red = SIMD3<Float>(0.9, 0.1, 0.1), blue = SIMD3<Float>(0.1, 0.1, 0.9)
    private static let side = 14

    /// A wall with one sample in the middle of each of 14 x 14 voxels.
    private func wall(_ rgb: SIMD3<Float>, facing normal: SIMD3<Float>, weight: Float = 1) -> [YapSplatBuilder.Sample] {
        let size = YapSplatBuilder.defaultVoxelSize
        return (0..<Self.side * Self.side).map { index in
            let cell = SIMD3<Float>(Float(index % Self.side), Float(index / Self.side), -50) + 0.5
            return .init(position: cell * size, normal: normal, rgb: rgb, weight: weight)
        }
    }

    private func colors(_ walls: [YapSplatBuilder.Sample]...) throws -> [SIMD3<Float>] {
        var builder = YapSplatBuilder()
        walls.forEach { builder.ingest($0) }
        XCTAssertEqual(builder.count, Self.side * Self.side, "all of them are in the same voxels")
        return try XCTUnwrap(builder.buildCloud()).colors.map { $0 * YapSplatCloud.shC0 + 0.5 }
    }

    private func assertAll(_ colors: [SIMD3<Float>], are expected: SIMD3<Float>, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(colors.count, YapSplatBuilder.minVoxels, line: line)
        let furthest = colors.map { simd_distance($0, expected) }.max() ?? .infinity
        XCTAssertLessThan(furthest, 0.001, line: line)
    }

    /// `side` x `side` splats, `spacing` metres apart.
    private func grid(spacing: Float, side: Int = side) -> [SIMD3<Float>] {
        (0..<side * side).map { [Float($0 % side) * spacing, Float($0 / side) * spacing, -1] }
    }

    /// Every splat has its place in `positions` as its opacity, to be known by afterwards.
    private func cloud(_ positions: [SIMD3<Float>]) -> YapSplatCloud {
        YapSplatCloud(
            positions: positions, scales: Array(repeating: SIMD3(repeating: log(0.018)), count: positions.count),
            rotations: Array(repeating: [0, 0, 0, 1], count: positions.count), opacities: positions.indices.map { Float($0) },
            colors: Array(repeating: .zero, count: positions.count))
    }

    // MARK: Limits

    func testTheVoxelsAreSmallAndThereAreNotTooMany() {
        XCTAssertEqual(YapSplatBuilder.defaultVoxelSize, 0.018)
        XCTAssertEqual(YapSplatBuilder.maxVoxels, 320_000)
        let builder = YapSplatBuilder()
        XCTAssertEqual(builder.voxelSize, 0.018)
        XCTAssertEqual(builder.maxVoxels, 320_000)
    }

    // MARK: Two sides of a wall

    func testTheBackOfAWallDoesNotColorItsFront() throws {
        // However good the view of the other side was, and whichever was seen first.
        for weight in [Float(0.5), 1, 20] {
            assertAll(
                try colors(wall(Self.red, facing: [0, 0, 1]), wall(Self.blue, facing: [0, 0, -1], weight: weight)), are: Self.red)
            assertAll(
                try colors(wall(Self.blue, facing: [0, 0, -1]), wall(Self.red, facing: [0, 0, 1], weight: weight)), are: Self.blue)
        }
        // Nor does the wall it meets in the corner.
        assertAll(try colors(wall(Self.red, facing: [0, 0, 1]), wall(Self.blue, facing: [1, 0, 0])), are: Self.red)
    }

    /// The same colours, facing the same way: this is what the test above would see if they did mix.
    func testTwoViewsOfOneSideAreMixed() throws {
        let slanted = simd_normalize(SIMD3<Float>(1, 0, 1))
        for normal in [[0, 0, 1], slanted] {
            // Three fifths the best view, and two fifths all of them by weight.
            let average = (Self.red + Self.blue * 0.5) / 1.5
            assertAll(
                try colors(wall(Self.red, facing: [0, 0, 1]), wall(Self.blue, facing: normal, weight: 0.5)),
                are: 0.6 * Self.red + 0.4 * average)
        }
    }

    // MARK: How large a splat is

    func testSplatsAreNeitherDotsNorPuffballs() throws {
        func sizes(spacing: Float) throws -> (tangent: ClosedRange<Float>, normal: ClosedRange<Float>) {
            let refined = cloud(grid(spacing: spacing)).refinedAdaptiveLiDAR()
            XCTAssertGreaterThanOrEqual(refined.count, YapSplatBuilder.minVoxels)
            XCTAssertTrue(refined.scales.allSatisfy { $0.x == $0.y }, "round, and flat")
            let tangent = refined.scales.map { exp($0.x) * 1_000 }, normal = refined.scales.map { exp($0.z) * 1_000 }
            let slack: Float = 0.001
            XCTAssertTrue(tangent.allSatisfy { (6 - slack...30 + slack).contains($0) }, "\(spacing)")
            XCTAssertTrue(normal.allSatisfy { (1.5 - slack...5.5 + slack).contains($0) }, "\(spacing)")
            return (try XCTUnwrap(tangent.min())...XCTUnwrap(tangent.max()), try XCTUnwrap(normal.min())...XCTUnwrap(normal.max()))
        }
        // 5 mm apart would be 3 mm splats, and 47 mm apart would be ones of 31 mm and more.
        let dense = try sizes(spacing: 0.005), sparse = try sizes(spacing: 0.047), between = try sizes(spacing: 0.02)
        XCTAssertEqual(dense.tangent.lowerBound, 6, accuracy: 0.001)
        XCTAssertEqual(dense.tangent.upperBound, 6, accuracy: 0.001)
        XCTAssertEqual(dense.normal.upperBound, 1.5, accuracy: 0.001)
        XCTAssertEqual(sparse.tangent.lowerBound, 30, accuracy: 0.001)
        XCTAssertEqual(sparse.tangent.upperBound, 30, accuracy: 0.001)
        // 18 % of the widest there is, which is just under the limit of its own.
        XCTAssertEqual(sparse.normal.upperBound, 5.4, accuracy: 0.001)
        // In between they follow the gaps: 58 % of how far the third to the fifth neighbour are. Those are
        // 20, 20 and 28 mm away inside the wall, and 28, 40 and 40 mm in its corners.
        let diagonal = 20 * Float(2).squareRoot()
        XCTAssertEqual(between.tangent.lowerBound, 0.58 * (40 + diagonal) / 3, accuracy: 0.001)
        XCTAssertEqual(between.tangent.upperBound, 0.58 * (80 + diagonal) / 3, accuracy: 0.001)
        XCTAssertEqual(between.normal.lowerBound, between.tangent.lowerBound * 0.18, accuracy: 0.001)
    }

    // MARK: What hangs in the air

    func testWhatHasFewerThanThreeNeighboursIsGone() {
        let wall = grid(spacing: 0.018)
        /// `count` splats a centimetre apart, a metre and more from everything else.
        func cluster(_ count: Int, at x: Float) -> [SIMD3<Float>] { (0..<count).map { [x + Float($0) * 0.01, 2, 0] } }
        let floaters = cluster(1, at: 0) + cluster(2, at: 2) + cluster(3, at: 4), kept = cluster(4, at: 6)
        let refined = cloud(wall + floaters + kept).refinedAdaptiveLiDAR()

        let survivors = Array(wall.indices) + (0..<kept.count).map { wall.count + floaters.count + $0 }
        XCTAssertEqual(refined.opacities, survivors.map { Float($0) }, "the wall and the four, in order")
        XCTAssertEqual(refined.positions, wall + kept, "and each is still where it was")
        for count in [refined.scales.count, refined.rotations.count, refined.colors.count] { XCTAssertEqual(count, refined.count) }
    }

    func testACloudOfNothingButFloatersIsLeftAsItIs() {
        let scattered = cloud(grid(spacing: 1))
        XCTAssertEqual(scattered.refinedAdaptiveLiDAR(), scattered, "better a rough room than none")
        let few = cloud(Array(grid(spacing: 0.018).prefix(YapSplatBuilder.minVoxels - 1)))
        XCTAssertEqual(few.refinedAdaptiveLiDAR(), few)
    }
}
