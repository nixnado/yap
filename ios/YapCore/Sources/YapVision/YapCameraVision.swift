import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Vision
import YapCore

/// What the camera asks Vision while it is open. Every request is kept off the Neural Engine, and one that cannot
/// be is not performed: a dictation is worth more than a hint.
///
/// Faces are counted, and it is said how they came out. Nobody is recognized, and nothing of a face is kept.
public enum YapCameraVision {
    /// The words on a page, quickly and roughly: enough to tell a card number by its check digit. On the CPU, and
    /// never the accurate reading, which takes twenty times as long.
    ///
    /// - Parameter region: where the page is, from 0 to 1 with the origin at the bottom left, in the upright picture.
    public static func quickLines(
        in frame: CVPixelBuffer, orientation: CGImagePropertyOrientation, region: CGRect? = nil
    ) -> [String]? {
        quickLines(VNImageRequestHandler(cvPixelBuffer: frame, orientation: orientation, options: [:]), region)
    }

    public static func quickLines(in image: CGImage) -> [String]? {
        quickLines(VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]), nil)
    }

    private static func quickLines(_ handler: VNImageRequestHandler, _ region: CGRect?) -> [String]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        // It would make words out of a card number.
        request.usesLanguageCorrection = false
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        if let region = region?.intersection(whole), !region.isNull, region.width > 0.05, region.height > 0.05 { request.regionOfInterest = region }
        guard YapVisionCompute.keepOffNeuralEngine(request, preferring: .cpu), (try? handler.perform([request])) != nil else { return nil }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    /// What the picture looks like, as numbers of which each is as long as the next. For telling the same place
    /// again, and for nothing else.
    public static func fingerprint(of image: CGImage) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        guard YapVisionCompute.keepOffNeuralEngine(request),
              (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil,
              let print = request.results?.first, print.elementType == .float, print.elementCount > 0 else { return nil }
        return print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(print.elementCount)) }
    }

    /// How each face came out, from 0 to 1. `nil` when it could not be looked at.
    public static func faceQualities(in image: CGImage) -> [Double]? {
        let request = VNDetectFaceCaptureQualityRequest()
        guard YapVisionCompute.keepOffNeuralEngine(request),
              (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return nil }
        return (request.results ?? []).compactMap { $0.faceCaptureQuality.map(Double.init) }
    }

    /// Where the faces are, from 0 to 1 with the origin at the top left. `nil` when it could not be looked at,
    /// which is not the same as none.
    public static func faces(in image: CGImage) -> [YapRedactionRect]? {
        let request = VNDetectFaceRectanglesRequest()
        #if targetEnvironment(simulator)
        // The third one finds nothing here, and does not say so.
        request.revision = VNDetectFaceRectanglesRequestRevision2
        #endif
        guard YapVisionCompute.keepOffNeuralEngine(request),
              (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return nil }
        return (request.results ?? []).map { face in
            let box = face.boundingBox
            // With the hair and the chin, which say as much.
            let wide = box.insetBy(dx: -box.width * 0.12, dy: -box.height * 0.18)
            return YapRedactionRect(x: Double(wide.minX), y: 1 - Double(wide.maxY), width: Double(wide.width), height: Double(wide.height))
        }.compactMap(\.clamped)
    }
}
