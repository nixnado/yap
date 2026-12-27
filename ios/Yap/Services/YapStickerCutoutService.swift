import CoreGraphics
import CoreImage
import CoreML
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
import YapCore
import YapVision

/// "Lift Sticker": Apple Vision finds what stands out in a photo, and the object that is tapped, or all
/// of them, is cut out and drawn on a sticker with a clear edge. All of it on this iPhone, in the app,
/// with no Mac and no network. Yap Keyboard only ever gets the finished picture.
///
/// Every `isPrivacyLocked` here is asked before, in between and after.
enum YapStickerCutoutService {
    /// Finds the objects in `picture`, once for all the taps on it.
    ///
    /// - Parameter picture: the photo as it is shown. Blocks are in its pixels, and stay black.
    static func open(_ picture: CGImage, isPrivacyLocked: @escaping @Sendable () -> Bool) async throws -> YapLiftPhoto {
        try await run(isPrivacyLocked) { _ in YapLiftPhoto(picture) }
    }

    /// The object at a tap, cut out to be looked at. Nothing is kept.
    ///
    /// - Parameter normalizedPoint: from 0 to 1 along each side, from the top left as SwiftUI counts.
    static func previewSingleObjectCutout(
        in photo: YapLiftPhoto, at normalizedPoint: CGPoint, isPrivacyLocked: @escaping @Sendable () -> Bool
    ) async throws -> YapObjectCutout {
        try await run(isPrivacyLocked) { _ in try await cutout(photo, at: normalizedPoint) }
    }

    /// The same for a photo that is only tapped once.
    static func previewSingleObjectCutout(
        in image: CGImage, at normalizedPoint: CGPoint, isPrivacyLocked: @escaping @Sendable () -> Bool
    ) async throws -> YapObjectCutout {
        let photo = try await open(image, isPrivacyLocked: isPrivacyLocked)
        return try await previewSingleObjectCutout(in: photo, at: normalizedPoint, isPrivacyLocked: isPrivacyLocked)
    }

    /// Cuts the tapped object out, keeps it in the vault, and gives Yap Keyboard a copy.
    ///
    /// Cancelled, it keeps nothing: the page was closed or turned, or the photo got a lock of its own.
    ///
    /// - Parameter normalizedPoint: as for the preview. Without one it is everything in front.
    static func liftSticker(
        from photo: YapLiftPhoto, at normalizedPoint: CGPoint?, caption: String?, store: YapSharedStore,
        isPrivacyLocked: @escaping @Sendable () -> Bool
    ) async throws -> YapStickerLift.Kept {
        try await run(isPrivacyLocked) { mustStop in
            let subject = try await YapStickerLift.whileUnlocked(mustStop) { try await cutout(photo, at: normalizedPoint).sticker }
            guard let png = sticker(of: subject, side: YapStickerCanvasSpec.maxSide) else { throw YapStickerLiftError.notSaved }
            return try YapStickerLift.keep(
                png, caption: caption, in: YapStickerCutoutVault(containerURL: store.containerURL),
                keyboard: YapCustomStickerStore(containerURL: store.containerURL, isPrivacyLocked: mustStop),
                isPrivacyLocked: mustStop
            ) {
                [384, 256].lazy.compactMap { sticker(of: subject, side: $0) }
                    .first { $0.count <= YapCustomStickerStore.maximumImageBytes }
            }
        }
    }

    /// The same for a photo whose foreground subject is lifted in one step (e.g. close-up camera capture).
    static func lift(
        _ picture: CGImage, caption: String?, store: YapSharedStore,
        isPrivacyLocked: @escaping @Sendable () -> Bool
    ) async throws -> YapStickerLift.Kept {
        let photo = try await open(picture, isPrivacyLocked: isPrivacyLocked)
        return try await liftSticker(from: photo, at: nil, caption: caption, store: store, isPrivacyLocked: isPrivacyLocked)
    }

    /// Off the main thread, with the lock asked around it. It stops when whoever asked for it does.
    private static func run<Made: Sendable>(
        _ isPrivacyLocked: @escaping @Sendable () -> Bool,
        _ make: @escaping @Sendable (_ mustStop: @escaping @Sendable () -> Bool) async throws -> Made
    ) async throws -> Made {
        let work = Task.detached(priority: .userInitiated) { () async throws -> Made in
            let mustStop: @Sendable () -> Bool = { Task.isCancelled || isPrivacyLocked() }
            return try await YapStickerLift.whileUnlocked(mustStop) { try await make(mustStop) }
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static func cutout(_ photo: YapLiftPhoto, at point: CGPoint?) async throws -> YapObjectCutout {
        if let cutout = try await photo.cutout(for: YapLiftSelectionMode(tappedAt: point)) { return cutout }
        throw point == nil || photo.objects.isEmpty ? YapStickerLiftError.nothingToLift : .nothingThere
    }

    private static func sticker(of subject: CGImage, side: Int) -> Data? {
        guard let layout = YapStickerCanvasSpec(side: side)
            .layout(subjectWidth: Double(subject.width), subjectHeight: Double(subject.height)),
            let canvas = CGContext(
                data: nil, width: layout.canvasWidth, height: layout.canvasHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
        canvas.interpolationQuality = .high
        // The margin is the same on every side, so it does not matter that this counts from the bottom.
        canvas.draw(subject, in: CGRect(
            x: layout.contentX, y: layout.contentY, width: layout.contentWidth, height: layout.contentHeight
        ))
        let data = NSMutableData()
        guard let drawn = canvas.makeImage(),
              let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, drawn, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}

/// What was cut out of a photo.
struct YapObjectCutout: @unchecked Sendable {
    /// Cut close, with nothing behind it.
    let sticker: CGImage
    /// Where it was in the photo: its pixels, from the top left.
    let frame: CGRect
    /// As large as the photo, 1 where the object is and 0 elsewhere, for `YapLookRenderer`.
    let mask: CIImage
    /// Its label among the photo's objects. `nil` for several of them, or for one Vision had to be
    /// shown the place of.
    let instance: Int?
}

// MARK: - Segmenting

/// A photo with the objects Vision found in it. It is asked for one of them after another, so what
/// Vision needs for that is held on to for as long as the page is up.
actor YapLiftPhoto: YapPointObjectSegmenter {
    nonisolated let picture: CGImage
    nonisolated let objects: [YapLiftObject]
    private let handler: VNImageRequestHandler
    private let found: VNInstanceMaskObservation?
    private let hits: YapInstanceMaskHitTester<UInt8>?
    /// The last one: it is looked at first and kept after.
    private var last: (instances: IndexSet, cutout: YapObjectCutout)?

    /// Slow: this is where the objects are found.
    init(_ picture: CGImage) {
        self.picture = picture
        handler = VNImageRequestHandler(cgImage: picture, orientation: .up, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        YapVisionCompute.keepOffNeuralEngine(request)
        try? handler.perform([request])
        found = request.results?.first
        hits = found.flatMap { Self.hits($0.instanceMask, imageSize: CGSize(width: picture.width, height: picture.height)) }
        objects = hits?.objects ?? []
    }

    func cutout(for mode: YapLiftSelectionMode) async throws -> YapObjectCutout? {
        guard let found, let hits, let instances = mode.instances(in: hits) else {
            guard case .singleObject(let point) = mode else { return nil }
            return await cutoutByPoint(point)
        }
        if let last, last.instances == instances { return last.cutout }
        let mask = try found.generateScaledMaskForImage(forInstances: instances, from: handler)
        guard let cutout = YapObjectCutter.cut(picture, mask: mask, instance: instances.count == 1 ? instances.first : nil) else { return nil }
        last = (instances, cutout)
        return cutout
    }

    /// Where nothing stands out, iOS 27 can still be told which place is meant. A Core ML model of our
    /// own would go here as well.
    private func cutoutByPoint(_ point: YapLiftTapPoint) async -> YapObjectCutout? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, macOS 27.0, *) {
            return try? await YapIterativeSegmenter(picture: picture).cutout(for: .singleObject(at: point))
        }
        #endif
        return nil
    }

    private static func hits(_ mask: CVPixelBuffer, imageSize: CGSize) -> YapInstanceMaskHitTester<UInt8>? {
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let height = CVPixelBufferGetHeight(mask), stride = CVPixelBufferGetBytesPerRow(mask)
        return YapInstanceMaskHitTester(
            labels: [UInt8](UnsafeRawBufferPointer(start: base, count: stride * height)),
            width: CVPixelBufferGetWidth(mask), height: height, rowStride: stride, imageSize: imageSize
        )
    }
}

#if compiler(>=6.4)
/// Is told a place, and finds what is there whether or not it stands out. Its model is Apple's and comes
/// over the network: it is used where iOS has it already, and never sent for.
@available(iOS 27.0, macOS 27.0, *)
private struct YapIterativeSegmenter: YapPointObjectSegmenter, @unchecked Sendable {
    let picture: CGImage

    func cutout(for mode: YapLiftSelectionMode) async throws -> YapObjectCutout? {
        guard case .singleObject(let point) = mode else { return nil }
        guard let request = YapVisionCompute.keptOffNeuralEngine(
            GenerateIterativeSegmentationRequest(seedPoint: NormalizedPoint(normalizedPoint: point.bottomLeft))
        ) else { return nil }
        guard await request.assetStatus == .ready, let found = try await request.perform(on: picture) else { return nil }
        return YapObjectCutter.cut(picture, mask: CIImage(cgImage: try found.cgImage, options: [.colorSpace: NSNull()]), instance: nil)
    }
}
#endif

private enum YapObjectCutter {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// - Parameter mask: from 0 to 1, as large as the picture.
    static func cut(_ picture: CGImage, mask: CVPixelBuffer, instance: Int?) -> YapObjectCutout? {
        // Not a colour: its values are not to be changed as one.
        cut(picture, mask: CIImage(cvPixelBuffer: mask, options: [.colorSpace: NSNull()]), instance: instance)
    }

    static func cut(_ picture: CGImage, mask: CIImage, instance: Int?) -> YapObjectCutout? {
        let width = picture.width, height = picture.height
        guard mask.extent.width > 0, mask.extent.height > 0, !mask.extent.isInfinite else { return nil }
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        let mask = mask
            .transformed(by: CGAffineTransform(
                scaleX: CGFloat(width) / mask.extent.width, y: CGFloat(height) / mask.extent.height
            ))
            .cropped(to: whole)
        var coverage = [Float](repeating: 0, count: width * height)
        coverage.withUnsafeMutableBytes {
            guard let base = $0.baseAddress else { return }
            context.render(mask, toBitmap: base, rowBytes: width * MemoryLayout<Float>.stride, bounds: whole, format: .Rf, colorSpace: nil)
        }
        let bounds = coverage.withUnsafeBufferPointer { YapLiftMask.bounds(of: $0, width: width, height: height, rowStride: width) }
        guard let frame = bounds else { return nil }
        let cut = CIImage(cgImage: picture).applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask
        ])
        // Core Image counts from the bottom.
        let place = CGRect(x: frame.minX, y: CGFloat(height) - frame.maxY, width: frame.width, height: frame.height)
        let space = picture.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let sticker = context.createCGImage(cut, from: place, format: .RGBA8, colorSpace: space) else { return nil }
        return YapObjectCutout(sticker: sticker, frame: frame, mask: mask, instance: instance)
    }
}
