import Foundation

/// Equal ratios travel equal distances, with zero velocity at both ends.
public struct YapLensTransitionCurve: Sendable {
    public let start: Double
    public let target: Double
    public let duration: TimeInterval

    public init(start: Double, target: Double) {
        let start = start.isFinite && start > 0 ? start : 1
        self.start = start
        self.target = target.isFinite && target > 0 ? target : start
        let distance = abs(log(self.target) - log(start))
        duration = distance == 0 ? 0 : min(0.28, 0.19 + 0.09 * (distance - log(2.0)) / log(5.0))
    }

    public func value(at elapsed: TimeInterval) -> Double {
        guard elapsed > 0 else { return start }
        guard elapsed < duration else { return target }
        let t = elapsed / duration
        let progress = t * t * (3 - 2 * t)
        let raw = exp(log(start) + (log(target) - log(start)) * progress)
        return min(max(start, target), max(min(start, target), raw))
    }
}

/// Keep the device on its current side of the boundary through small pinch
/// reversals. Taps bypass the band so an exact prime is always reachable.
public struct YapLensSwitchoverHysteresis: Sendable {
    private let boundaries: [Double]
    public private(set) var zoom: Double

    public init(switchOvers: [Double], initialZoom: Double) {
        boundaries = Array(Set(switchOvers.filter { $0.isFinite && $0 > 0 })).sorted()
        zoom = initialZoom
    }

    public mutating func move(to requested: Double, pinching: Bool) -> Bool {
        guard requested.isFinite, requested > 0 else { return false }
        let old = zoom
        var next = requested
        if pinching {
            for boundary in boundaries {
                if old < boundary, next >= boundary, next < boundary * 1.05 {
                    next = max(old, boundary * 0.9999)
                } else if old >= boundary, next < boundary, next > boundary * 0.95 {
                    next = boundary
                }
            }
        }
        zoom = next
        return boundaries.contains { (old < $0) != (next < $0) }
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

/// Monotonic time only. The preview owns the single frame for the dissolve.
public struct YapLensTransitionVeilPolicy: Sendable {
    public static let veilDuration = 0.045
    public static let exposureHoldDuration = 0.180
    private var crossing: TimeInterval?
    public var holdUntil: TimeInterval? { crossing.map { $0 + Self.exposureHoldDuration } }

    public init() {}

    public mutating func crossedSwitchover(at time: TimeInterval) {
        crossing = time
    }

    public mutating func update(at time: TimeInterval, privacyConfirmedOff: Bool) -> (opacity: Double, hold: Bool) {
        guard privacyConfirmedOff, let crossing, time >= crossing,
              time < crossing + Self.exposureHoldDuration else {
            self.crossing = nil
            return (0, false)
        }
        return (max(0, 1 - (time - crossing) / Self.veilDuration), true)
    }
}
