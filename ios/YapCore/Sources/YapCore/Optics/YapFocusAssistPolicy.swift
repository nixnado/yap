import Foundation

// What is drawn over the viewfinder to judge a photo by before it is taken: the edges that are sharp
// (peaking), the parts that are burnt out (zebras), and the middle of the picture, larger, while the
// focus is being turned (the loupe). None of it is ever in a photo.

public struct YapFocusAssist: Equatable, Sendable {
    public var showsPeaks: Bool
    public var showsZebras: Bool
    public var thresholds: YapFocusAssistThresholds

    public init(showsPeaks: Bool = false, showsZebras: Bool = false, thresholds: YapFocusAssistThresholds = .standard) {
        self.showsPeaks = showsPeaks
        self.showsZebras = showsZebras
        self.thresholds = thresholds
    }

    public var isAnything: Bool { showsPeaks || showsZebras }
}

/// Both in parts of the brightest there is, as it is written in a picture.
public struct YapFocusAssistThresholds: Equatable, Sendable {
    public static let edgeBounds = 0.04...0.6
    public static let clipBounds = 0.8...1.0

    /// How much has to change from one pixel to the next for an edge to be sharp.
    public let edge: Double
    /// As bright as this, and there is nothing more to be seen in it.
    public let clip: Double

    public static let standard = YapFocusAssistThresholds(edge: 0.16, clip: 0.96)

    public init(edge: Double, clip: Double) {
        func kept(_ value: Double, in bounds: ClosedRange<Double>, or usual: Double) -> Double {
            value.isFinite ? min(bounds.upperBound, max(bounds.lowerBound, value)) : usual
        }
        self.edge = kept(edge, in: Self.edgeBounds, or: 0.16)
        self.clip = kept(clip, in: Self.clipBounds, or: 0.96)
    }
}

public enum YapFocusAssistPolicy {
    /// The longer side of what is looked at.
    public static let longEdge = 960

    /// How long to wait between two frames. `nil`: too warm for any of it.
    public static func interval(for pressure: YapCameraPressure) -> TimeInterval? {
        switch pressure {
        case .nominal: return 1.0 / 20
        case .fair: return 1.0 / 12
        case .serious, .critical, .shutdown: return nil
        }
    }
}

public enum YapFocusLoupe {
    /// In points. It shows the middle of the viewfinder, wherever it is.
    public static let diameter = 152.0
    /// More than this, and all there is to see are the pixels of the viewfinder's own small frames.
    public static let magnification = 3.0
    /// It stays this long after the wheel is let go of.
    public static let linger: TimeInterval = 1.2

    /// The side of the square in the middle of a frame that the loupe shows, in the frame's pixels.
    ///
    /// By the long and the short sides, as the framelines: the frame lies as the sensor does, and not as
    /// the screen. `nil` without a frame or a screen.
    public static func side(
        frameWidth: Double, frameHeight: Double, viewportWidth: Double, viewportHeight: Double,
        diameter: Double = diameter, magnification: Double = magnification
    ) -> Double? {
        guard [frameWidth, frameHeight, viewportWidth, viewportHeight, diameter, magnification].allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        // The frame fills the screen: so many points to one of its pixels.
        let scale = max(
            max(viewportWidth, viewportHeight) / max(frameWidth, frameHeight), min(viewportWidth, viewportHeight) / min(frameWidth, frameHeight))
        return min(frameWidth, frameHeight, max(8, diameter / magnification / scale))
    }
}

/// Maps an upright rendered frame into a Core Image (bottom-left origin) drawable canvas so it lines up
/// pixel-for-pixel with `AVCaptureVideoPreviewLayer`.
public enum YapViewfinderPlacement {
    /// Computes the destination rectangle in Core Image coordinates (origin at bottom-left, units in drawable
    /// pixels) for an upright image of `imageSize` inside a drawable of `canvasSize`.
    ///
    /// When `normalizedPreviewRect` is provided (UIKit top-left origin, normalized to `previewLayer.bounds`,
    /// from `layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))`), the frame
    /// is placed into that exact rectangle as long as its aspect ratio matches the image (preventing distortion
    /// from a stale pre-rotation or uninitialized preview rect). Otherwise it falls back to centered aspect-fill.
    public static func destinationRect(
        imageSize: CGSize,
        canvasSize: CGSize,
        normalizedPreviewRect: CGRect?
    ) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              canvasSize.width > 0, canvasSize.height > 0,
              imageSize.width.isFinite, imageSize.height.isFinite,
              canvasSize.width.isFinite, canvasSize.height.isFinite else {
            return .zero
        }
        if let raw = normalizedPreviewRect {
            let rect = raw.standardized
            if rect.width > 0, rect.height > 0,
               rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite {
                let dst = CGRect(
                    x: rect.minX * canvasSize.width,
                    y: (1 - rect.minY - rect.height) * canvasSize.height,
                    width: rect.width * canvasSize.width,
                    height: rect.height * canvasSize.height
                )
                let imageAspect = imageSize.width / imageSize.height
                let dstAspect = dst.width / dst.height
                if abs(dstAspect - imageAspect) / imageAspect <= 0.03 {
                    return dst
                }
            }
        }
        let scale = max(canvasSize.width / imageSize.width, canvasSize.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(
            x: (canvasSize.width - width) / 2,
            y: (canvasSize.height - height) / 2,
            width: width,
            height: height
        )
    }
}
