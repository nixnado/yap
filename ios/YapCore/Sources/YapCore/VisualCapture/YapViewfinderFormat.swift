import Foundation

// Which of a camera's formats the viewfinder runs in, and how fast. Plain values, so all of it is
// tested without a camera: `YapCameraController` describes the formats and sets the one that comes back.

/// One of a camera's formats, as far as choosing between them goes.
public struct YapViewfinderFormat: Equatable, Sendable {
    public struct Size: Equatable, Sendable {
        public var width: Int
        public var height: Int

        public init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }

        public var pixels: Int { width * height }
        public var longEdge: Int { max(width, height) }
        public var shortEdge: Int { min(width, height) }
    }

    public enum Colour: Int, Sendable {
        /// Ten bits, HDR or Log: a clip and a photo would come out other than they do now.
        case other
        case videoRange
        case fullRange
    }

    /// The frames of the viewfinder and of a clip.
    public var frame: Size
    public var frameRates: [ClosedRange<Double>]
    /// The photos that can be taken while it runs.
    public var photos: [Size]
    /// Photos are worked on as in Camera, and not only cut out of the video.
    public var hasHighPhotoQuality: Bool
    public var supportsP3: Bool
    /// Pixels are combined on the sensor: less heat, and more light for each.
    public var isBinned: Bool
    /// How wide the lens sees, in degrees. 0 when it is not known.
    public var fieldOfView: Double
    /// How many zooms past 1× the sensor has pixels of its own for, such as 2× on 48 megapixels.
    public var nativeZooms: Int
    public var colour: Colour

    public init(
        frame: Size, frameRates: [ClosedRange<Double>], photos: [Size], hasHighPhotoQuality: Bool, supportsP3: Bool = false,
        isBinned: Bool = false, fieldOfView: Double = 0, nativeZooms: Int = 0, colour: Colour = .fullRange
    ) {
        self.frame = frame
        self.frameRates = frameRates
        self.photos = photos
        self.hasHighPhotoQuality = hasHighPhotoQuality
        self.supportsP3 = supportsP3
        self.isBinned = isBinned
        self.fieldOfView = fieldOfView
        self.nativeZooms = nativeZooms
        self.colour = colour
    }

    func runs(at rate: Double) -> Bool {
        // 59.94 is 60.
        frameRates.contains { $0.lowerBound <= rate && $0.upperBound >= rate - 0.5 }
    }

    /// What clips are filmed in, and what the page's edge and the frame's lines are worked out for.
    var isWidescreen: Bool {
        frame.shortEdge > 0 && abs(Double(frame.longEdge) / Double(frame.shortEdge) - 16.0 / 9.0) < 0.02
    }

    var photo: Size? { YapViewfinderFormatPolicy.photoSize(from: photos) }
}

public enum YapViewfinderFormatPolicy {
    public static let smoothRate = 60.0
    public static let darkRate = 30.0
    /// About twelve megapixels, which is more than Yap keeps (`YapPhotoNegative.maxLongEdge`). A 48 MP
    /// photo is slower, gets less light for each pixel, and rules out what the sensor saw for Natural.
    /// iOS only gives 24 MP as a deferred proxy.
    public static let longestPhotoEdge = YapNaturalOpticsPlan.maximumLongEdge
    /// The largest a clip is filmed in: 4K.
    static let longestClipEdge = 3_840

    /// The photo to ask for: the largest that Yap has a use for, or else the smallest there is.
    public static func photoSize(from sizes: [YapViewfinderFormat.Size]) -> YapViewfinderFormat.Size? {
        sizes.filter { $0.longEdge <= longestPhotoEdge }.max { $0.pixels < $1.pixels } ?? sizes.min { $0.pixels < $1.pixels }
    }

    /// The same format drives photos, clips and page detection. Only high-photo-quality formats
    /// let .quality engage still stabilization. Prefer these even when they only run at 30 fps.
    /// The session automatically selects wide color when the chosen format offers it.
    public static func smoothFormat(in formats: [YapViewfinderFormat]) -> Int? {
        let usable = formats.enumerated().filter { _, format in
            format.isWidescreen && format.frame.shortEdge >= 1_080 && format.colour != .other
                && format.runs(at: darkRate) && format.photo != nil
        }
        let highQuality = usable.filter { $0.element.hasHighPhotoQuality }
        let candidates = highQuality.isEmpty ? usable : highQuality
        let widest = candidates.map { $0.element.fieldOfView }.max() ?? 0
        return candidates.filter { $0.element.fieldOfView >= widest * 0.98 }
            .min { isBetter($0.element, than: $1.element) ?? ($0.offset < $1.offset) }?.offset
    }

    private static func isBetter(_ one: YapViewfinderFormat, than other: YapViewfinderFormat) -> Bool? {
        let pixels = one.photo?.pixels ?? 0, otherPixels = other.photo?.pixels ?? 0
        if pixels != otherPixels { return pixels > otherPixels }
        if one.supportsP3 != other.supportsP3 { return one.supportsP3 }
        // Keep 60 when it costs no still detail and can slow to 30 in low light.
        if one.runs(at: smoothRate) != other.runs(at: smoothRate) { return one.runs(at: smoothRate) }
        if one.frame.pixels != other.frame.pixels {
            // At 60, more pixels than the screen has are only heat. At 30 there is room for clips in 4K.
            let isLarger = one.frame.pixels > other.frame.pixels
            let larger = isLarger ? one : other
            let prefersLarger = !one.runs(at: smoothRate) && larger.frame.longEdge <= longestClipEdge
            return isLarger == prefersLarger
        }
        if one.nativeZooms != other.nativeZooms { return one.nativeZooms > other.nativeZooms }
        if one.isBinned != other.isBinned { return one.isBinned }
        if one.colour != other.colour { return one.colour.rawValue > other.colour.rawValue }
        return nil
    }

    /// The slowest the camera may go while it runs at `rate` at best. At 60 it has room to slow down
    /// in the dark. One that is held to 30 or less stays there.
    public static func slowestRate(for rate: Double) -> Double { min(rate, darkRate) }
}

/// How often the viewfinder's frames are looked at for a page. The picture on the screen is never
/// waited for, nor does it wait: this is only how much work there is beside it.
public enum YapViewfinderAnalysis {
    /// Four looks a second.
    public static let interval: TimeInterval = 0.25
    /// While the camera is warm. Below `YapPageStability.graceTime`, or no page would ever settle.
    public static let warmInterval: TimeInterval = 0.45

    /// With no page in sight for `idleAfter`. The first look that finds one brings the others back.
    public static let idleInterval: TimeInterval = 0.5
    public static let idleAfter: TimeInterval = 3

    /// - Parameter lastSighting: when there last was a page, or when looking began.
    public static func isDue(at now: TimeInterval, last: TimeInterval, isWarm: Bool, lastSighting: TimeInterval? = nil) -> Bool {
        let isIdle = lastSighting.map { now - $0 >= idleAfter } ?? false
        return now - last >= (isIdle ? idleInterval : isWarm ? warmInterval : interval)
    }
}
