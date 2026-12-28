import Foundation

/// How a tap on a lens gets there: one glide the camera makes by itself (`AVCaptureDevice.ramp`), at a pace that
/// looks the same from every lens.
///
/// The camera scales its zoom by `pow(2, rate * time)`, so equal ratios take equal time and the picture grows
/// evenly. It moves with the camera's own frames, through the change from one lens to the next, and nothing has to
/// be told to it on the way. Set step by step from the screen's clock instead, each step waits for the camera to be
/// free, and it is not while it changes lenses: that is where the way to 5× stood still.
public struct YapLensRamp: Equatable, Sendable {
    /// Doublings a second, as the camera counts them. 0 when it is there already.
    public let rate: Float
    /// About how long it takes, without the moment the camera takes to get going and to come to rest.
    public let duration: TimeInterval

    /// One doubling, such as 1× to 2×, and what each further one adds: a longer way is a little longer, and faster.
    static let firstDoubling = 0.26
    static let furtherDoubling = 0.07
    static let shortest = 0.16
    static let longest = 0.46
    /// By then the camera has come to rest, and what it says its zoom is counts again.
    public static let settleTime: TimeInterval = 0.5

    public init(from start: Double, to target: Double) {
        guard start.isFinite, start > 0, target.isFinite, target > 0, abs(target - start) > start * 0.001 else {
            (rate, duration) = (0, 0)
            return
        }
        let doublings = abs(log2(target / start))
        let time = min(Self.longest, max(Self.shortest, Self.firstDoubling + Self.furtherDoubling * (doublings - 1)))
        rate = Float(doublings / time)
        duration = time
    }
}

/// Arrival counts once. A stop re-arms after leaving its five percent band.
public struct YapLensDetentTracker: Sendable {
    private let stops: [Double]
    private var last: Double
    private var muted: Set<Double> = []

    public init(stops: [Double], initialZoom: Double) {
        self.stops = Array(Set(stops)).sorted()
        last = initialZoom
        muted.insert(initialZoom)
    }

    public mutating func crossed(to zoom: Double) -> [Double] {
        guard zoom.isFinite, zoom > 0 else { return [] }
        let rising = zoom > last
        let crossed = stops.filter {
            !muted.contains($0) && (rising ? last < $0 && $0 <= zoom : last > $0 && $0 >= zoom)
        }
        muted.formUnion(crossed)
        muted = muted.filter { abs(zoom - $0) < $0 * 0.05 }
        last = zoom
        return rising ? crossed : crossed.reversed()
    }
}
