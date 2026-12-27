import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import YapCore

/// A clip as "Cover It" reads it and makes it anew. What follows a thing, what is shown while choosing
/// it and what paints over it all go by this one, so that they mean the same frame by the same time and
/// the same place by the same coordinates: upright, however the camera was held.
struct YapClipFrames {
    let composition: AVMutableComposition
    let grid: YapVideoFrameGrid
    let frameDuration: CMTime
    /// Upright.
    let size: CGSize
    let hasAudio: Bool
    let isHEVC: Bool

    /// The picture and, unless it is to go, the sound. Nothing else of the file: no place, no device, no
    /// other track. Sound that is to go is not in here at all.
    ///
    /// Throws `unreadable` for a file with no picture in it.
    init(movieAt url: URL, removeAudio: Bool) async throws {
        let asset = AVURLAsset(url: url)
        guard let source = try? await asset.loadTracks(withMediaType: .video).first,
              let (range, natural, transform, rate, formats) = try? await source.load(
                  .timeRange, .naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions
              ),
              range.duration.seconds.isFinite, range.duration.seconds > 0 else { throw YapVideoRedactionError.unreadable }
        let composition = AVMutableComposition()
        guard let picture = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw YapVideoRedactionError.unreadable
        }
        try picture.insertTimeRange(range, of: source, at: .zero)
        picture.preferredTransform = transform
        var hasAudio = false
        if !removeAudio, let sound = try? await asset.loadTracks(withMediaType: .audio).first {
            let heard = try await sound.load(.timeRange).intersection(range)
            if heard.duration > .zero,
               let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try track.insertTimeRange(heard, of: sound, at: heard.start - range.start)
                hasAudio = true
            }
        }
        let frames = rate.isFinite && rate > 0 ? min(60, max(1, Int32((rate - 0.01).rounded(.up)))) : 30
        let shown = natural.applying(transform)
        self.composition = composition
        self.hasAudio = hasAudio
        frameDuration = CMTime(value: 1, timescale: frames)
        grid = YapVideoFrameGrid(
            frameDuration: frameDuration.seconds, count: Int((range.duration.seconds * Double(frames) - 1e-3).rounded(.up))
        )
        size = CGSize(width: abs(shown.width), height: abs(shown.height))
        isHEVC = formats.contains { $0.mediaSubType == .hevc }
        guard size.width >= 1, size.height >= 1, grid.count > 0 else { throw YapVideoRedactionError.unreadable }
    }

    /// Draws every frame of the grid with `draw`, which is given the time and the upright frame.
    func drawing(
        longEdge: CGFloat? = nil, _ draw: @escaping @Sendable (Double, CIImage) throws -> CIImage
    ) async throws -> AVMutableVideoComposition {
        let made = try await AVMutableVideoComposition.videoComposition(with: composition) { request in
            do {
                request.finish(with: try draw(request.compositionTime.seconds, request.sourceImage), context: nil)
            } catch {
                request.finish(with: error)
            }
        }
        made.frameDuration = frameDuration
        if let longEdge { made.renderSize = Self.fit(size, longEdge: longEdge) }
        return made
    }

    /// As it is, only smaller.
    func small(longEdge: CGFloat) async throws -> AVMutableVideoComposition {
        let to = Self.fit(size, longEdge: longEdge)
        return try await drawing(longEdge: longEdge) { _, frame in
            let from = frame.extent
            return frame
                .transformed(by: CGAffineTransform(translationX: -from.minX, y: -from.minY))
                .transformed(by: CGAffineTransform(scaleX: to.width / from.width, y: to.height / from.height))
        }
    }

    private static func fit(_ size: CGSize, longEdge: CGFloat) -> CGSize {
        let scale = min(1, longEdge / max(size.width, size.height))
        // Even, as what makes frames wants them.
        return CGSize(width: max(2, (size.width * scale / 2).rounded() * 2), height: max(2, (size.height * scale / 2).rounded() * 2))
    }

    /// The frames from `first` up to `end`, in order. One that cannot be read is not among them.
    func read(
        _ frames: Range<Int>, through small: AVVideoComposition, _ body: (Int, CVPixelBuffer) throws -> Void
    ) throws {
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.videoComposition = small
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw YapVideoRedactionError.unreadable }
        reader.add(output)
        reader.timeRange = CMTimeRange(
            start: CMTimeMultiply(frameDuration, multiplier: Int32(frames.lowerBound)),
            duration: CMTimeMultiply(frameDuration, multiplier: Int32(frames.count))
        )
        guard reader.startReading() else { throw YapVideoRedactionError.unreadable }
        defer { reader.cancelReading() }
        while true {
            let isMore = try autoreleasepool { () -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return false }
                if let index = grid.index(at: sample.presentationTimeStamp.seconds), frames.contains(index),
                   let buffer = sample.imageBuffer { try body(index, buffer) }
                return true
            }
            guard isMore else { return }
        }
    }
}

/// Pictures of a clip to choose things in, by the same frames it is covered in.
public struct YapClipPictures: Sendable {
    public let grid: YapVideoFrameGrid
    public let hasAudio: Bool
    private let generator: Generator

    /// One that is only ever asked for pictures, which it can be from anywhere.
    private struct Generator: @unchecked Sendable { let maker: AVAssetImageGenerator }

    public init(movieAt url: URL, longEdge: CGFloat = 1_280) async throws {
        let frames = try await YapClipFrames(movieAt: url, removeAudio: false)
        let maker = AVAssetImageGenerator(asset: frames.composition)
        maker.videoComposition = try await frames.small(longEdge: longEdge)
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = .zero
        grid = frames.grid
        hasAudio = frames.hasAudio
        generator = Generator(maker: maker)
    }

    /// The frame shown at `seconds`, or the nearest there is.
    public func picture(at seconds: Double) async -> CGImage? {
        guard let index = grid.nearestIndex(to: seconds) else { return nil }
        // The middle of the frame: its first moment can be the last of the one before.
        let time = CMTime(seconds: grid.time(of: index) + grid.frameDuration / 2, preferredTimescale: 60_000)
        return try? await generator.maker.image(at: time).image
    }
}
