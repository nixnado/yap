import AVFoundation
import CoreImage
import Foundation
import YapCore

/// Makes a clip anew with its covers in the pixels of every frame.
///
/// Black and opaque, and never a blur or a mosaic: what is under a cover is not in the new clip. A frame
/// that is black from edge to edge is made of nothing else, and one there is no plan for is one of those.
public enum YapVideoRedactionRenderer {
    /// One frame. The covers are in whole pixels, rounded outward.
    static func paint(_ mask: YapVideoRedactionFrameMask, over frame: CIImage) -> CIImage {
        let extent = frame.extent
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
        guard case .covers(let rects) = mask else { return black.cropped(to: extent) }
        return rects.reduce(frame) { painted, rect in
            guard let block = rect.pixels(width: Int(extent.width), height: Int(extent.height)) else {
                return black.cropped(to: extent)
            }
            // Core Image counts from the bottom.
            return black.cropped(to: CGRect(
                x: extent.minX + CGFloat(block.x), y: extent.maxY - CGFloat(block.y + block.height),
                width: CGFloat(block.width), height: CGFloat(block.height)
            )).composited(over: painted)
        }.cropped(to: extent)
    }

    /// Writes the clip at `source` to `destination` as `plan` has it.
    ///
    /// Privacy Lock is asked for every frame. Whatever this throws, there is nothing at `destination`.
    public static func render(
        _ plan: YapVideoRedactionPlan, movieAt source: URL, removeAudio: Bool, to destination: URL,
        isAllowed: @escaping @Sendable () -> Bool, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        do {
            try await write(plan, source, removeAudio, destination, isAllowed, progress)
            try Task.checkCancellation()
            guard isAllowed() else { throw YapVideoRedactionError.locked }
            guard await isWhole(destination, plan: plan, hasNoSound: removeAudio) else { throw YapVideoRedactionError.notRendered }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            // It is the reason, whatever the movie writer made of it.
            if !isAllowed() { throw YapVideoRedactionError.locked }
            throw error
        }
    }

    private static func write(
        _ plan: YapVideoRedactionPlan, _ source: URL, _ removeAudio: Bool, _ destination: URL,
        _ isAllowed: @escaping @Sendable () -> Bool, _ progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard isAllowed() else { throw YapVideoRedactionError.locked }
        let frames = try await YapClipFrames(movieAt: source, removeAudio: removeAudio)
        // Another clip than the one that was followed.
        guard frames.grid == plan.grid else { throw YapVideoRedactionError.unreadable }
        let duration = plan.grid.duration
        let painting = try await frames.drawing { seconds, frame in
            guard isAllowed() else { throw YapVideoRedactionError.locked }
            progress(min(1, seconds / duration))
            return paint(plan.mask(at: seconds), over: frame)
        }
        let preset = frames.isHEVC ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: frames.composition, presetName: preset) else {
            throw YapVideoRedactionError.notRendered
        }
        session.videoComposition = painting
        session.outputURL = destination
        session.outputFileType = .mov
        session.metadata = []
        session.metadataItemFilter = .forSharing()
        let export = Export(session: session)
        await withTaskCancellationHandler { await export.session.export() } onCancel: { export.session.cancelExport() }
        try Task.checkCancellation()
        guard session.status == .completed else { throw YapVideoRedactionError.notRendered }
    }

    private struct Export: @unchecked Sendable { let session: AVAssetExportSession }

    /// The new clip can be read, is as long as it was, and has no sound when it is to have none.
    private static func isWhole(_ url: URL, plan: YapVideoRedactionPlan, hasNoSound: Bool) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let pictures = try? await asset.loadTracks(withMediaType: .video), pictures.count == 1,
              let sounds = try? await asset.loadTracks(withMediaType: .audio), !hasNoSound || sounds.isEmpty,
              let duration = try? await asset.load(.duration).seconds else { return false }
        return abs(duration - plan.grid.duration) < 0.5
    }
}
