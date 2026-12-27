import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation
import YapCore

// One frame of the reel: what the camera sees, as the viewfinder shows it, with Yap's own controls over it and
// a ring where the finger is. Drawn from Yap's own camera and Yap's own views. The screen is not recorded, so
// nothing that lies over Yap can be in it.

/// Where a finger came down, on the screen from 0 to 1 with the origin at the top left, and when.
public struct YapReelTouch: Equatable, Sendable {
    /// How long its ring is there.
    public static let life: TimeInterval = 0.55

    public var x: Double
    public var y: Double
    public var time: TimeInterval

    public init(x: Double, y: Double, time: TimeInterval) {
        self.x = x
        self.y = y
        self.time = time
    }

    /// How far along its ring is, from 0 to 1. `nil` before it and after it.
    public func age(at now: TimeInterval) -> Double? {
        let age = (now - time) / Self.life
        return age >= 0 && age <= 1 ? age : nil
    }
}

/// How a frame is shown.
public struct YapReelScene: @unchecked Sendable {
    /// How the camera's frame is turned to be upright, clockwise, and whether it is a mirror's.
    public var angle: CGFloat
    public var isMirrored: Bool
    /// The film over the picture.
    public var film: ((CIImage) -> CIImage)?
    /// The day's look, over the film.
    public var look: ((CIImage) -> CIImage)?
    /// What is inside the shape's lines, on the screen from 0 to 1, from the top left.
    public var frame: CGRect?
    /// Yap's controls, clear where there are none, as large as the screen.
    public var chrome: CGImage?
    public var touches: [YapReelTouch]
    /// Something private is in the picture. There is nothing of it then, and the controls are there still.
    public var hidesPicture: Bool

    public init(
        angle: CGFloat = 0, isMirrored: Bool = false, film: ((CIImage) -> CIImage)? = nil, look: ((CIImage) -> CIImage)? = nil,
        frame: CGRect? = nil, chrome: CGImage? = nil, touches: [YapReelTouch] = [], hidesPicture: Bool = false
    ) {
        self.angle = angle
        self.isMirrored = isMirrored
        self.film = film
        self.look = look
        self.frame = frame
        self.chrome = chrome
        self.touches = touches
        self.hidesPicture = hidesPicture
    }
}

/// On one queue, which is the caller's.
public final class YapSessionReelCompositor: @unchecked Sendable {
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private let context: CIContext
    /// What was made of the controls last, for as long as they are the same.
    private var chrome: (image: CGImage, drawn: CIImage)?
    private let ring: CIImage?

    public init() {
        // Behind the viewfinder in line for the GPU.
        context = CIContext(options: [.workingColorSpace: space, .cacheIntermediates: false, .priorityRequestLow: true])
        ring = Self.makeRing()
    }

    /// Draws into `target`, which is as large as the reel.
    public func draw(_ frame: CVPixelBuffer, _ scene: YapReelScene, at time: TimeInterval, into target: CVPixelBuffer) {
        let size = CGSize(width: CVPixelBufferGetWidth(target), height: CVPixelBufferGetHeight(target))
        let whole = CGRect(origin: .zero, size: size)
        var picture = CIImage(color: CIColor(red: 0.08, green: 0.08, blue: 0.08)).cropped(to: whole)
        if !scene.hidesPicture { picture = placed(CIImage(cvPixelBuffer: frame), scene, in: size).composited(over: picture) }
        if let inside = scene.frame.map({ CGRect(x: $0.minX * size.width, y: (1 - $0.maxY) * size.height, width: $0.width * size.width, height: $0.height * size.height) }),
           !scene.hidesPicture {
            let shade = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.72)).cropped(to: whole)
            picture = picture.cropped(to: inside).composited(over: shade.composited(over: picture))
        }
        if let controls = controls(scene.chrome, in: size) { picture = controls.composited(over: picture) }
        for touch in scene.touches {
            guard let age = touch.age(at: time), let ring else { continue }
            let across = size.width * (0.09 + 0.13 * age), scale = across / ring.extent.width
            let mark = ring
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: touch.x * size.width - across / 2, y: (1 - touch.y) * size.height - across / 2))
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1 - age)])
            picture = mark.composited(over: picture)
        }
        context.render(picture.cropped(to: whole), to: target, bounds: whole, colorSpace: space)
    }

    /// Upright, as large as it takes to fill the screen, with the film and the look.
    private func placed(_ frame: CIImage, _ scene: YapReelScene, in size: CGSize) -> CIImage {
        var image = frame.yapTurned(clockwise: scene.angle)
        if scene.isMirrored { image = image.oriented(.upMirrored) }
        let from = image.extent
        guard from.width > 0, from.height > 0 else { return image }
        // Made small first: the film costs by the pixel.
        let scale = max(size.width / from.width, size.height / from.height)
        image = image
            .transformed(by: CGAffineTransform(translationX: -from.midX, y: -from.midY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
            .cropped(to: CGRect(origin: .zero, size: size))
        if let film = scene.film { image = film(image) }
        if let look = scene.look { image = look(image) }
        return image
    }

    private func controls(_ image: CGImage?, in size: CGSize) -> CIImage? {
        guard let image else {
            chrome = nil
            return nil
        }
        if let chrome, chrome.image === image { return chrome.drawn }
        let drawn = CIImage(cgImage: image).transformed(by: CGAffineTransform(
            scaleX: size.width / CGFloat(image.width), y: size.height / CGFloat(image.height)))
        chrome = (image, drawn)
        return drawn
    }

    private static func makeRing() -> CIImage? {
        let side = 128
        guard let canvas = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let circle = CGRect(x: 6, y: 6, width: side - 12, height: side - 12)
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        canvas.fillEllipse(in: circle)
        canvas.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
        canvas.setLineWidth(6)
        canvas.strokeEllipse(in: circle)
        return canvas.makeImage().map { CIImage(cgImage: $0) }
    }
}
