import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import YapCore

final class YapLiftAnythingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("YapLiftAnything-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    // MARK: - Where

    func testAPointCountedFromTheTopIsTurnedOverForVisionAndBack() {
        let point = YapLiftTapPoint(topLeft: CGPoint(x: 0.25, y: 0.125))
        XCTAssertEqual(point.topLeft, CGPoint(x: 0.25, y: 0.125))
        XCTAssertEqual(point.bottomLeft, CGPoint(x: 0.25, y: 0.875))
        XCTAssertEqual(YapLiftTapPoint(bottomLeft: point.bottomLeft), point)
        XCTAssertEqual(YapLiftTapPoint(bottomLeft: CGPoint(x: 0.25, y: 0.125)).topLeft, CGPoint(x: 0.25, y: 0.875))
    }

    func testTheCornersAreTheSameCornersEitherWay() {
        for (top, bottom) in [((0.0, 0.0), (0.0, 1.0)), ((1, 0), (1, 1)), ((0, 1), (0, 0)), ((1, 1), (1, 0))] {
            let fromTop = YapLiftTapPoint(topLeft: CGPoint(x: top.0, y: top.1))
            XCTAssertEqual(fromTop, YapLiftTapPoint(bottomLeft: CGPoint(x: bottom.0, y: bottom.1)))
            XCTAssertEqual(fromTop.bottomLeft, CGPoint(x: bottom.0, y: bottom.1))
        }
    }

    func testAPointBesideThePhotoIsMovedToItsEdge() {
        XCTAssertEqual(YapLiftTapPoint(topLeft: CGPoint(x: -0.5, y: 1.5)).topLeft, CGPoint(x: 0, y: 1))
        XCTAssertEqual(YapLiftTapPoint(bottomLeft: CGPoint(x: 1.5, y: 1.5)).topLeft, CGPoint(x: 1, y: 0))
        XCTAssertEqual(YapLiftTapPoint(bottomLeft: CGPoint(x: 0, y: -3)).topLeft, CGPoint(x: 0, y: 1))
        XCTAssertEqual(YapLiftTapPoint(x: .nan, y: .infinity), YapLiftTapPoint(x: 0, y: 1))
    }

    func testATapInAViewIsAPartOfItsSides() {
        let size = CGSize(width: 200, height: 400)
        XCTAssertEqual(YapLiftTapPoint(location: CGPoint(x: 50, y: 100), in: size), YapLiftTapPoint(x: 0.25, y: 0.25))
        XCTAssertEqual(YapLiftTapPoint(location: CGPoint(x: 300, y: -4), in: size), YapLiftTapPoint(x: 1, y: 0))
        XCTAssertNil(YapLiftTapPoint(location: .zero, in: .zero))
        XCTAssertNil(YapLiftTapPoint(location: .zero, in: CGSize(width: 10, height: 0)))
        XCTAssertNil(YapLiftTapPoint(location: .zero, in: CGSize(width: CGFloat.infinity, height: 10)))
    }

    // MARK: - Which

    /// 1 fills a square near the top left, and 2 one near the bottom right.
    private func labels(_ side: Int = 200, stride: Int? = nil) -> [UInt8] {
        let stride = stride ?? side
        var labels = [UInt8](repeating: 0, count: stride * side)
        for row in 0..<side {
            // Whatever is in the padding is none of the photo's.
            for column in side..<max(side, stride) { labels[row * stride + column] = 9 }
            for column in 0..<side {
                if (20..<60).contains(row), (20..<60).contains(column) { labels[row * stride + column] = 1 }
                if (120..<180).contains(row), (100..<180).contains(column) { labels[row * stride + column] = 2 }
            }
        }
        return labels
    }

    private func at(_ column: Double, _ row: Double, of side: Double = 200) -> YapLiftTapPoint {
        YapLiftTapPoint(x: (column + 0.5) / side, y: (row + 0.5) / side)
    }

    func testATapFindsTheObjectUnderItAndNotTheOther() throws {
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: labels(), width: 200, height: 200))
        XCTAssertEqual(mask.instance(at: at(40, 40)), 1)
        XCTAssertEqual(mask.instance(at: at(140, 150)), 2)
        // The very corners of the first.
        for (column, row) in [(20.0, 20.0), (59, 20), (20, 59), (59, 59)] { XCTAssertEqual(mask.instance(at: at(column, row)), 1) }
        XCTAssertEqual(mask.objects.map(\.id), [1, 2])
    }

    /// The first is at the top. Taken for a point of Vision's, the same numbers mean the bottom.
    func testTheRowsOfAMaskCountFromTheTop() throws {
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: labels(), width: 200, height: 200))
        let place = CGPoint(x: 0.2, y: 0.2)
        XCTAssertEqual(mask.instance(at: YapLiftTapPoint(topLeft: place)), 1)
        XCTAssertNil(mask.instance(at: YapLiftTapPoint(bottomLeft: place)))
        XCTAssertEqual(mask.instance(at: YapLiftTapPoint(bottomLeft: CGPoint(x: 0.2, y: 0.8))), 1)
        XCTAssertEqual(mask.instance(at: YapLiftTapPoint(bottomLeft: CGPoint(x: 0.7, y: 0.25))), 2)
    }

    func testATapJustBesideAnObjectStillMeansIt() throws {
        // 2.5 % of 200 is 5.
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: labels(), width: 200, height: 200))
        XCTAssertEqual(mask.instance(at: at(63, 40)), 1)
        XCTAssertEqual(mask.instance(at: at(40, 16)), 1)
        XCTAssertEqual(mask.instance(at: at(97, 150)), 2)
        XCTAssertNil(mask.instance(at: at(66, 40)), "too far to the side")
        XCTAssertNil(mask.instance(at: at(40, 13)), "too far above")
        XCTAssertNil(mask.instance(at: at(64, 64)), "each way is near enough, and the two together are not")
        XCTAssertNil(mask.instance(at: at(190, 10)))
        XCTAssertNil(mask.instance(at: at(0, 199)))
    }

    func testTheNearerOfTwoObjectsIsTaken() throws {
        var labels = [UInt8](repeating: 0, count: 200 * 200)
        for row in 0..<200 {
            labels[row * 200 + 100] = 1
            labels[row * 200 + 106] = 2
        }
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: labels, width: 200, height: 200))
        XCTAssertEqual(mask.instance(at: at(102, 90)), 1)
        XCTAssertEqual(mask.instance(at: at(104, 90)), 2)
        XCTAssertEqual(mask.instance(at: at(106, 90)), 2)
    }

    /// Vision's map is a square for a photo of any shape: near is near in the photo.
    func testNearIsMeasuredInThePhotoAndNotInTheMap() throws {
        var labels = [UInt8](repeating: 0, count: 200 * 200)
        for row in 95...105 { for column in 95...105 { labels[row * 200 + column] = 1 } }
        // 1600 x 400: a label is 8 across and 2 down, and a tap may be 10 away.
        let wide = try XCTUnwrap(YapInstanceMaskHitTester(labels: labels, width: 200, height: 200, imageSize: CGSize(width: 1_600, height: 400)))
        XCTAssertEqual(wide.instance(at: at(106, 100)), 1)
        XCTAssertNil(wide.instance(at: at(108, 100)))
        XCTAssertEqual(wide.instance(at: at(100, 110)), 1)
        XCTAssertNil(wide.instance(at: at(100, 112)))
    }

    func testThePaddingOfARowIsNoObject() throws {
        let padded = labels(stride: 256)
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: padded, width: 200, height: 200, rowStride: 256))
        XCTAssertEqual(mask.objects.map(\.id), [1, 2])
        XCTAssertEqual(mask.instance(at: at(140, 150)), 2)
        XCTAssertNil(mask.instance(at: at(199, 40)))
        // Without it after the last row.
        XCTAssertNotNil(YapInstanceMaskHitTester(labels: Array(padded.dropLast(56)), width: 200, height: 200, rowStride: 256))
        XCTAssertNil(YapInstanceMaskHitTester(labels: Array(padded.dropLast(57)), width: 200, height: 200, rowStride: 256))
    }

    func testAMapThatIsNoneIsRefused() {
        XCTAssertNil(YapInstanceMaskHitTester(labels: [UInt8](), width: 0, height: 0))
        XCTAssertNil(YapInstanceMaskHitTester(labels: [UInt8](repeating: 0, count: 3), width: 2, height: 2))
        XCTAssertNil(YapInstanceMaskHitTester(labels: [UInt8](repeating: 0, count: 4), width: 2, height: 2, rowStride: 1))
        XCTAssertNil(YapInstanceMaskHitTester(labels: [UInt8](repeating: 0, count: 4), width: 2, height: 2, imageSize: .zero))
    }

    func testTheEdgesOfThePhotoCanBeTapped() throws {
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: [Int](repeating: 3, count: 16), width: 4, height: 4))
        for point in [YapLiftTapPoint(x: 0, y: 0), .init(x: 1, y: 1), .init(x: 1, y: 0), .init(x: 0, y: 1)] {
            XCTAssertEqual(mask.instance(at: point), 3)
        }
        let empty = try XCTUnwrap(YapInstanceMaskHitTester(labels: [Int](repeating: 0, count: 16), width: 4, height: 4))
        XCTAssertNil(empty.instance(at: YapLiftTapPoint(x: 1, y: 1)))
        XCTAssertTrue(empty.objects.isEmpty)
    }

    func testVoiceOverPressesAPlaceThatIsOnTheObject() throws {
        // A ring: its middle is not on it.
        var labels = [UInt8](repeating: 0, count: 100 * 100)
        for row in 0..<100 {
            for column in 0..<100 {
                let distance = hypot(Double(column) - 50, Double(row) - 40)
                if (20...25).contains(distance) { labels[row * 100 + column] = 4 }
            }
        }
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: labels, width: 100, height: 100))
        let ring = try XCTUnwrap(mask.objects.first)
        XCTAssertEqual(ring.id, 4)
        XCTAssertEqual(ring.frame.minX, 0.25, accuracy: 1e-9)
        XCTAssertEqual(ring.frame.minY, 0.15, accuracy: 1e-9)
        XCTAssertEqual(ring.frame.width, 0.51, accuracy: 1e-9)
        let label = labels[Int(ring.anchor.y * 100) * 100 + Int(ring.anchor.x * 100)]
        XCTAssertEqual(label, 4)
        XCTAssertEqual(mask.instance(at: ring.anchor), 4)
    }

    // MARK: - One or All

    func testATapIsAboutOneObjectAndNoTapAboutAll() throws {
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: labels(), width: 200, height: 200))
        XCTAssertEqual(YapLiftSelectionMode(tappedAt: nil), .allForeground)
        XCTAssertEqual(YapLiftSelectionMode(tappedAt: CGPoint(x: 0.2, y: 0.1)), .singleObject(at: YapLiftTapPoint(x: 0.2, y: 0.1)))
        XCTAssertEqual(YapLiftSelectionMode.allForeground.instances(in: mask), IndexSet([1, 2]))
        XCTAssertEqual(YapLiftSelectionMode.singleObject(at: at(40, 40)).instances(in: mask), IndexSet(integer: 1))
        XCTAssertEqual(YapLiftSelectionMode.singleObject(at: at(140, 150)).instances(in: mask), IndexSet(integer: 2))
        XCTAssertNil(YapLiftSelectionMode.singleObject(at: at(190, 10)).instances(in: mask), "and not all of them instead")
        let empty = try XCTUnwrap(YapInstanceMaskHitTester(labels: [UInt8](repeating: 0, count: 4), width: 2, height: 2))
        XCTAssertNil(YapLiftSelectionMode.allForeground.instances(in: empty))
    }

    func testTheStickerIsCutToWhatTheMaskCovers() {
        func bounds(_ covered: [(column: Int, row: Int, Float)], stride: Int = 12) -> CGRect? {
            var values = [Float](repeating: 0, count: stride * 8)
            for row in 0..<8 { for column in 10..<stride { values[row * stride + column] = 1 } }
            for (column, row, value) in covered { values[row * stride + column] = value }
            return values.withUnsafeBufferPointer { YapLiftMask.bounds(of: $0, width: 10, height: 8, rowStride: stride) }
        }
        XCTAssertNil(bounds([]), "the padding covers nothing")
        XCTAssertNil(bounds([(3, 3, 0.01)]))
        XCTAssertEqual(bounds([(3, 2, 1)]), CGRect(x: 3, y: 2, width: 1, height: 1))
        XCTAssertEqual(bounds([(7, 1, 0.5), (2, 4, 1), (5, 6, 0.1)]), CGRect(x: 2, y: 1, width: 6, height: 6))
        XCTAssertEqual(bounds([(0, 0, 1), (9, 7, 1)]), CGRect(x: 0, y: 0, width: 10, height: 8))
        XCTAssertEqual(bounds([(0, 0, 1), (9, 7, 1)], stride: 10), CGRect(x: 0, y: 0, width: 10, height: 8))
    }

    // MARK: - Privacy Lock

    private final class Switch: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool
        init(_ value: Bool) { self.value = value }
        func set(_ value: Bool) { lock.withLock { self.value = value } }
        func isOn() -> Bool { lock.withLock { value } }
    }

    private struct Segmenter: YapPointObjectSegmenter {
        let mask: YapInstanceMaskHitTester<UInt8>
        var during: @Sendable () -> Void = {}
        func cutout(for mode: YapLiftSelectionMode) async throws -> IndexSet? {
            during()
            return mode.instances(in: mask)
        }
    }

    private func error(_ work: () async throws -> some Any) async -> YapStickerLiftError? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? YapStickerLiftError
        }
    }

    func testNothingIsLookedForUnderTheLock() async throws {
        let looked = Switch(false)
        let found = await error { try await YapStickerLift.whileUnlocked({ true }) { looked.set(true) } }
        XCTAssertEqual(found, .privacyLocked)
        XCTAssertFalse(looked.isOn())
    }

    func testALockThatComesOnWhileObjectsAreFoundLeavesNoSticker() async throws {
        let mask = try XCTUnwrap(YapInstanceMaskHitTester(labels: labels(), width: 200, height: 200))
        let vault = YapStickerCutoutVault(containerURL: root)
        let picture = try png()
        for comesOn in [false, true] {
            let lock = Switch(false)
            let segmenter = Segmenter(mask: mask) { lock.set(comesOn) }
            let found = await error {
                let cutout = try await YapStickerLift.whileUnlocked(lock.isOn) { try await segmenter.cutout(for: .singleObject(at: self.at(40, 40))) }
                XCTAssertEqual(cutout, IndexSet(integer: 1))
                return try YapStickerLift.keep(picture, in: vault, isPrivacyLocked: lock.isOn)
            }
            XCTAssertEqual(found, comesOn ? .privacyLocked : nil)
            let kept = vault.stickers(privacyLockEnabled: false)
            XCTAssertEqual(kept.count, comesOn ? 0 : 1)
            kept.forEach { vault.delete($0.id) }
        }
    }

    func testWhatWentWrongIsSaidAndUnderTheLockOnlyThatItIsOn() async {
        let lock = Switch(false)
        let missed = await error { try await YapStickerLift.whileUnlocked(lock.isOn) { throw YapStickerLiftError.nothingThere } }
        XCTAssertEqual(missed, .nothingThere)
        let locked = await error {
            try await YapStickerLift.whileUnlocked(lock.isOn) {
                lock.set(true)
                throw YapStickerLiftError.nothingThere
            }
        }
        XCTAssertEqual(locked, .privacyLocked)
        XCTAssertEqual(YapStickerLiftError.nothingThere.message, "Nothing to lift there")
    }

    private func png() throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.fillEllipse(in: CGRect(x: 4, y: 4, width: 32, height: 32))
        let data = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return data as Data
    }

    // MARK: - In the App

    private func source(_ path: String) throws -> String {
        let ios = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheAppAsksTheSavedLockAroundEverythingAndKeepsOffTheNeuralEngine() throws {
        let service = try source("Yap/Services/YapStickerCutoutService.swift")
        XCTAssertTrue(service.contains("try await YapStickerLift.whileUnlocked(mustStop) { try await make(mustStop) }"))
        XCTAssertEqual(service.components(separatedBy: "try await run(isPrivacyLocked)").count - 1, 3, "open, preview and lift")
        XCTAssertTrue(service.contains("YapVisionCompute.keepOffNeuralEngine(request)"))
        XCTAssertTrue(service.contains("YapVisionCompute.keptOffNeuralEngine("))
        XCTAssertFalse(service.contains(".downloadAssets("), "nothing is fetched for this")
        let model = try source("Yap/Services/YapMediaViewerModel.swift")
        XCTAssertTrue(model.contains("unlocked == nil || store.confirmedUnlockedGeneration != unlocked"))
        let evict = try XCTUnwrap(model.components(separatedBy: "    private func letGoOfSticker() {").last?.components(separatedBy: "\n    }").first)
        for part in ["opening?.cancel()", "saving?.cancel()", "lift = nil"] { XCTAssertTrue(evict.contains(part), part) }
    }
}
