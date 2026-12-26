import Foundation

// "Lift Sticker", one object at a time: which of the things that stand out in a photo a tap is about.
//
// Only the choosing is here. The app finds the objects and cuts them out (`YapStickerCutoutService`):
// nothing in YapCore, which the extensions link, has Vision in it.

// MARK: - Where

/// A tap on a photo, from 0 to 1 along each side.
///
/// SwiftUI, UIKit and the rows of a pixel buffer count from the top left. The points of Vision and
/// Core Image count from the bottom left. This has both, so that nobody turns one over by hand.
public struct YapLiftTapPoint: Equatable, Sendable {
    /// From the left.
    public let x: Double
    /// From the top.
    public let y: Double

    /// Anything beside the photo is moved to its edge.
    public init(x: Double, y: Double) {
        self.x = Self.clamped(x)
        self.y = Self.clamped(y)
    }

    /// As SwiftUI and UIKit count.
    public init(topLeft point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    /// As Vision and Core Image count.
    public init(bottomLeft point: CGPoint) {
        self.init(x: Double(point.x), y: 1 - Double(point.y))
    }

    /// A tap at `location` in a view of `size` that the photo fills.
    public init?(location: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        self.init(x: Double(location.x / size.width), y: Double(location.y / size.height))
    }

    public var topLeft: CGPoint { CGPoint(x: x, y: y) }
    public var bottomLeft: CGPoint { CGPoint(x: x, y: 1 - y) }

    private static func clamped(_ value: Double) -> Double {
        value.isNaN ? 0 : min(1, max(0, value))
    }
}

// MARK: - What

public enum YapLiftSelectionMode: Equatable, Sendable {
    /// The one object that was tapped.
    case singleObject(at: YapLiftTapPoint)
    /// Everything in front, together.
    case allForeground

    /// - Parameter point: counted from the top left. Without one it is everything.
    public init(tappedAt point: CGPoint?) {
        self = point.map { .singleObject(at: YapLiftTapPoint(topLeft: $0)) } ?? .allForeground
    }

    /// The objects this is about. `nil` when there is none, or none near the tap.
    public func instances<Label>(in mask: YapInstanceMaskHitTester<Label>) -> IndexSet? {
        switch self {
        case .singleObject(let point): return mask.instance(at: point).map { IndexSet(integer: $0) }
        case .allForeground: return mask.objects.isEmpty ? nil : IndexSet(mask.objects.map(\.id))
        }
    }
}

/// Cuts what was chosen out of one photo. Whatever finds the objects is behind this: the foreground
/// instances of iOS 17, the request of iOS 27 that is given a point, or a model of our own.
public protocol YapPointObjectSegmenter: Sendable {
    associatedtype Cutout: Sendable
    /// `nil` when there is nothing to cut there.
    func cutout(for mode: YapLiftSelectionMode) async throws -> Cutout?
}

// MARK: - Which

/// One of the things that stand out in a photo.
public struct YapLiftObject: Equatable, Identifiable, Sendable {
    /// Its label in the mask.
    public let id: Int
    /// Around it, from 0 to 1 along each side and from the top left.
    public let frame: CGRect
    /// A place that is on it, as near to its middle as there is one. The middle of a ring is not.
    public let anchor: YapLiftTapPoint
}

/// The first and the last column and row a label is in.
private struct YapLabelBox {
    var left: Int, right: Int, top: Int, bottom: Int
}

/// Finds the object under a tap in a map of labels: 0 for what is behind, 1 and up for each object.
///
/// The map need not have the shape of the photo. Vision's is a square whatever was photographed, so
/// what is near is measured in the photo's own pixels.
public struct YapInstanceMaskHitTester<Label: FixedWidthInteger & Sendable>: Sendable {
    /// How far beside an object a tap still means it, as a part of the photo's shorter side.
    public static var tolerance: Double { 0.025 }

    /// By their labels.
    public let objects: [YapLiftObject]
    private let labels: [Label]
    private let width: Int, height: Int, rowStride: Int
    /// How many of the photo's pixels one label is across and down.
    private let scaleX: Double, scaleY: Double

    /// - Parameters:
    ///   - labels: row by row from the top.
    ///   - rowStride: labels from one row to the next, when there is padding after each.
    ///   - imageSize: the photo's. Without it the map is taken to have the photo's shape.
    public init?(labels: [Label], width: Int, height: Int, rowStride: Int? = nil, imageSize: CGSize? = nil) {
        let stride = rowStride ?? width
        // The last row may come without its padding.
        guard width > 0, height > 0, stride >= width, labels.count >= stride * (height - 1) + width else { return nil }
        let size = imageSize ?? CGSize(width: width, height: height)
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        self.labels = labels
        self.width = width
        self.height = height
        self.rowStride = stride
        scaleX = Double(size.width) / Double(width)
        scaleY = Double(size.height) / Double(height)
        objects = Self.objects(in: labels, width: width, height: height, rowStride: stride)
    }

    /// The object at the tap, or the nearest one when it landed just beside it: the handle of a cup is
    /// thinner than a finger. `nil` when there is none that near.
    public func instance(at point: YapLiftTapPoint) -> Int? {
        let x = point.x * Double(width), y = point.y * Double(height)
        let column = min(width - 1, Int(x)), row = min(height - 1, Int(y))
        if let hit = label(column, row) { return hit }

        let reach = Self.tolerance * min(scaleX * Double(width), scaleY * Double(height))
        let across = Int((reach / scaleX).rounded(.up)), down = Int((reach / scaleY).rounded(.up))
        var nearest: (id: Int, distance: Double)?
        for row in max(0, row - down)...min(height - 1, row + down) {
            for column in max(0, column - across)...min(width - 1, column + across) {
                guard let id = label(column, row) else { continue }
                // To the edge of the label's square, and not to its middle.
                let dx = max(0, abs(Double(column) + 0.5 - x) - 0.5) * scaleX
                let dy = max(0, abs(Double(row) + 0.5 - y) - 0.5) * scaleY
                let distance = (dx * dx + dy * dy).squareRoot()
                if distance <= reach, distance < nearest?.distance ?? .infinity { nearest = (id, distance) }
            }
        }
        return nearest?.id
    }

    private func label(_ column: Int, _ row: Int) -> Int? {
        let label = labels[row * rowStride + column]
        return label > 0 ? Int(label) : nil
    }

    private static func objects(in labels: [Label], width: Int, height: Int, rowStride: Int) -> [YapLiftObject] {
        var boxes: [Label: YapLabelBox] = [:]
        // A run of the same label at a time: there are far fewer of those than labels.
        func eachRun(_ body: (Label, _ row: Int, _ columns: ClosedRange<Int>) -> Void) {
            for row in 0..<height {
                var start = 0
                while start < width {
                    let label = labels[row * rowStride + start]
                    var end = start
                    while end + 1 < width, labels[row * rowStride + end + 1] == label { end += 1 }
                    if label > 0 { body(label, row, start...end) }
                    start = end + 1
                }
            }
        }
        eachRun { label, row, columns in
            var box = boxes[label] ?? YapLabelBox(left: columns.lowerBound, right: columns.upperBound, top: row, bottom: row)
            box.left = min(box.left, columns.lowerBound)
            box.right = max(box.right, columns.upperBound)
            box.bottom = row
            boxes[label] = box
        }
        var anchors: [Label: (x: Double, y: Double, distance: Double)] = [:]
        eachRun { label, row, columns in
            guard let box = boxes[label] else { return }
            let column = min(columns.upperBound, max(columns.lowerBound, (box.left + box.right) / 2))
            // As parts of the photo's sides, which is near enough for this.
            let x = (Double(column) + 0.5) / Double(width), y = (Double(row) + 0.5) / Double(height)
            let dx = x - Double(box.left + box.right + 1) / 2 / Double(width)
            let dy = y - Double(box.top + box.bottom + 1) / 2 / Double(height)
            let distance = dx * dx + dy * dy
            if distance < anchors[label]?.distance ?? .infinity { anchors[label] = (x, y, distance) }
        }
        return boxes.keys.sorted().compactMap { label in
            guard let box = boxes[label], let anchor = anchors[label] else { return nil }
            return YapLiftObject(
                id: Int(label),
                frame: CGRect(
                    x: Double(box.left) / Double(width), y: Double(box.top) / Double(height),
                    width: Double(box.right - box.left + 1) / Double(width), height: Double(box.bottom - box.top + 1) / Double(height)
                ),
                anchor: YapLiftTapPoint(x: anchor.x, y: anchor.y)
            )
        }
    }
}

// MARK: - Around It

public enum YapLiftMask {
    /// Less of an object than this cannot be seen.
    public static let visible: Float = 0.02

    /// The pixels around what a mask covers, from the top left. `nil` when it covers nothing.
    ///
    /// - Parameter coverage: from 0 to 1, row by row from the top.
    public static func bounds(of coverage: UnsafeBufferPointer<Float>, width: Int, height: Int, rowStride: Int) -> CGRect? {
        guard width > 0, height > 0, rowStride >= width, coverage.count >= rowStride * (height - 1) + width else { return nil }
        func covers(_ row: Int) -> Bool {
            (0..<width).contains { coverage[row * rowStride + $0] > visible }
        }
        guard let top = (0..<height).first(where: covers), let bottom = (0..<height).last(where: covers) else { return nil }
        var left = width, right = -1
        for row in top...bottom {
            let start = row * rowStride
            // Only what is outside of what is known already.
            if let first = (0..<left).first(where: { coverage[start + $0] > visible }) { left = first }
            if let last = ((right + 1)..<width).last(where: { coverage[start + $0] > visible }) { right = last }
        }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }
}

// MARK: - Privacy Lock

public extension YapStickerLift {
    /// Runs `work` only with Privacy Lock off, and hands over what it made only if it is off still.
    static func whileUnlocked<Made>(_ isPrivacyLocked: () -> Bool, _ work: () async throws -> Made) async throws -> Made {
        guard !isPrivacyLocked() else { throw YapStickerLiftError.privacyLocked }
        let made: Made
        do {
            made = try await work()
        } catch {
            throw isPrivacyLocked() ? YapStickerLiftError.privacyLocked : error
        }
        guard !isPrivacyLocked() else { throw YapStickerLiftError.privacyLocked }
        return made
    }
}
