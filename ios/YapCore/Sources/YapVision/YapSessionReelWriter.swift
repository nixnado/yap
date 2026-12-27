import AVFoundation
import Foundation
import YapCore

// The reel of an opening of the camera, as it is written. In pieces of a few seconds, each a movie of its own,
// so that what is not to be kept is deleted while the camera is still open and nothing ever has to be cut. As
// the camera closes the pieces that are left are put in a row, without being encoded again.
//
// The frames are drawn elsewhere (`YapSessionReelCompositor`). H.264, by the hardware encoder.

/// The sound Yap was hearing anyway, held in memory until the reel is made. Once somebody in Ghost Mode was near,
/// or Privacy Lock was on, there is none, and none is taken in any more.
public final class YapSessionReelSound: @unchecked Sendable {
    public static let sampleRate = 16_000.0

    private struct Stretch {
        var start: TimeInterval
        var samples: [Int16]
        var end: TimeInterval { start + Double(samples.count) / YapSessionReelSound.sampleRate }
    }

    private let lock = NSLock()
    private var stretches: [Stretch] = []
    private var stripped = false

    public init() {}

    public var isStripped: Bool { lock.withLock { stripped } }
    public var isEmpty: Bool { lock.withLock { stretches.isEmpty } }

    /// - Parameter end: when the last of them was heard, in seconds since the camera was opened.
    public func append(_ samples: UnsafeBufferPointer<Float>, endingAt end: TimeInterval) {
        guard !samples.isEmpty, end.isFinite else { return }
        let start = max(0, end - Double(samples.count) / Self.sampleRate)
        let quiet = samples.map { Int16(max(-1, min(1, $0.isFinite ? $0 : 0)) * 32_767) }
        lock.withLock {
            guard !stripped else { return }
            // They come a little early or late. What follows on is one stretch, without a click in it.
            if let last = stretches.last, abs(last.end - start) < 0.25, last.samples.count < 30 * Int(Self.sampleRate) {
                stretches[stretches.count - 1].samples += quiet
            } else {
                stretches.append(Stretch(start: start, samples: quiet))
            }
        }
    }

    /// For good.
    public func strip() {
        lock.withLock {
            stripped = true
            stretches = []
        }
    }

    /// Lets go of what is in no piece that is kept, but for the newest.
    func trim(to pieces: [YapSessionReelCut.Piece], now: TimeInterval) {
        lock.withLock {
            stretches.removeAll { stretch in
                stretch.end < now - 2 * YapSessionReelPolicy.pieceLength && !pieces.contains { $0.start < stretch.end && $0.end > stretch.start }
            }
        }
    }

    /// As it goes under the reel. `nil` when there is none.
    func laid(under cut: YapSessionReelCut) -> [Int16]? {
        lock.withLock {
            guard !stripped, !stretches.isEmpty else { return nil }
            let count = Int(cut.duration * Self.sampleRate)
            guard count > 0 else { return nil }
            var laid = [Int16](repeating: 0, count: count)
            var isAny = false
            var before = 0.0
            for piece in cut.pieces {
                for stretch in stretches where stretch.start < piece.end && stretch.end > piece.start {
                    let from = max(stretch.start, piece.start), to = min(stretch.end, piece.end)
                    let source = Int((from - stretch.start) * Self.sampleRate), target = Int((before + from - piece.start) * Self.sampleRate)
                    let length = min(Int((to - from) * Self.sampleRate), stretch.samples.count - source, count - target)
                    guard length > 0 else { continue }
                    laid.replaceSubrange(target..<(target + length), with: stretch.samples[source..<(source + length)])
                    isAny = true
                }
                before += piece.duration
            }
            return isAny ? laid : nil
        }
    }
}

/// Everything but `init` is on one queue, which is the caller's.
public final class YapSessionReelWriter: @unchecked Sendable {
    public struct Made: Sendable {
        /// In the temporary folder. Whoever gets it moves it or deletes it.
        public let movie: URL
        public let cut: YapSessionReelCut
        public let width: Int
        public let height: Int
        public let hasAudio: Bool
        public let byteCount: Int

        /// The same with the movie that was made of it without sound.
        public func silenced(_ movie: URL) -> Made {
            Made(movie: movie, cut: cut, width: width, height: height, hasAudio: false, byteCount: byteCount)
        }
    }

    public static let directoryName = "yap-camera-reel"

    private final class Piece {
        let index: Int
        let url: URL
        let start: TimeInterval
        var last: TimeInterval
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        var isOpen = true

        init(index: Int, url: URL, start: TimeInterval, writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor) {
            (self.index, self.url, self.start, self.last) = (index, url, start, start)
            (self.writer, self.input, self.adaptor) = (writer, input, adaptor)
        }

        var plan: YapSessionReelCut.Piece { .init(index: index, start: start, duration: last - start + YapSessionReelWriter.frame) }
    }

    static let frame = 1 / Double(YapSessionReelPolicy.framesPerSecond)
    private static let timescale: CMTimeScale = 600

    public let width: Int
    public let height: Int
    private let folder: URL
    private var pieces: [Piece] = []
    private var closing = DispatchGroup()
    private var count = 0
    public private(set) var isOver = false

    public init?(width: Int, height: Int, inTemporary temporary: URL = FileManager.default.temporaryDirectory) {
        self.width = width
        self.height = height
        folder = temporary.appendingPathComponent(Self.directoryName, isDirectory: true).appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var url = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            #if os(iOS)
            // Nobody reads it while the iPhone is locked, Yap included. What is open stays open.
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: folder.path)
            #endif
        } catch { return nil }
    }

    /// Deletes what an earlier run of Yap was ended in the middle of. Only at launch.
    public static func removeLeftovers(inTemporary temporary: URL = FileManager.default.temporaryDirectory) {
        try? FileManager.default.removeItem(at: temporary.appendingPathComponent(directoryName, isDirectory: true))
    }

    /// Whether the next frame is due at `time`.
    public func isDue(at time: TimeInterval) -> Bool {
        guard !isOver, let last = pieces.last?.last else { return !isOver }
        return time - last >= Self.frame * 0.92
    }

    /// Writes one frame. `draw` is handed the picture to draw into.
    ///
    /// Returns whether it was written. When the disk will take no more, nothing is: there is no reel then, and
    /// the camera goes on as ever.
    @discardableResult
    public func append(at time: TimeInterval, shots: [TimeInterval], draw: (CVPixelBuffer) -> Bool) -> Bool {
        guard !isOver, time.isFinite, time >= 0 else { return false }
        if let open = pieces.last, open.isOpen,
           time - open.start >= YapSessionReelPolicy.pieceLength || time - open.last > 1 || time <= open.last || open.writer.status == .failed {
            // Never back in time, whatever the clock does.
            guard time > open.last else { return false }
            close(open)
            prune(shots: shots, now: time)
        }
        if pieces.last?.isOpen != true {
            guard let next = begin(at: time) else {
                discard()
                return false
            }
            pieces.append(next)
        }
        guard let piece = pieces.last, piece.input.isReadyForMoreMediaData, let pool = piece.adaptor.pixelBufferPool else { return false }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let made, draw(made), piece.adaptor.append(made, withPresentationTime: CMTime(seconds: time, preferredTimescale: Self.timescale)) else { return false }
        piece.last = time
        return true
    }

    private func begin(at time: TimeInterval) -> Piece? {
        count += 1
        let url = folder.appendingPathComponent("\(count).mov")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: YapSessionReelPolicy.bitRate, AVVideoExpectedSourceFrameRateKey: YapSessionReelPolicy.framesPerSecond,
                AVVideoMaxKeyFrameIntervalDurationKey: 2, AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel
            ] as [String: Any]
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        writer.startSession(atSourceTime: CMTime(seconds: time, preferredTimescale: Self.timescale))
        return Piece(index: count, url: url, start: time, writer: writer, input: input, adaptor: adaptor)
    }

    private func close(_ piece: Piece) {
        guard piece.isOpen else { return }
        piece.isOpen = false
        guard piece.writer.status == .writing else { return }
        piece.input.markAsFinished()
        piece.writer.endSession(atSourceTime: CMTime(seconds: piece.last + Self.frame, preferredTimescale: Self.timescale))
        closing.enter()
        piece.writer.finishWriting { [closing] in closing.leave() }
    }

    /// Deletes the pieces that are not to be kept, as things stand.
    private func prune(shots: [TimeInterval], now: TimeInterval) {
        let kept = Set(YapSessionReelCut(pieces.map(\.plan), shots: shots, now: now).pieces.map(\.index))
        let gone = pieces.filter { !kept.contains($0.index) && !$0.isOpen }
        guard !gone.isEmpty else { return }
        pieces.removeAll { piece in gone.contains { $0 === piece } }
        for piece in gone {
            // One that is still being finished is deleted once it is.
            closing.notify(queue: .global(qos: .utility)) { try? FileManager.default.removeItem(at: piece.url) }
        }
    }

    /// What was filmed since `time` is not to be in the reel. The pieces that have any of it go whole, and with their
    /// files: what is only cut out of a movie is still in it.
    public func forget(since time: TimeInterval) {
        guard !isOver else { return }
        let gone = pieces.filter { $0.plan.end > time }
        pieces.removeAll { piece in gone.contains { $0 === piece } }
        for piece in gone {
            if piece.isOpen {
                piece.isOpen = false
                piece.writer.cancelWriting()
            }
            try? FileManager.default.removeItem(at: piece.url)
            closing.notify(queue: .global(qos: .utility)) { try? FileManager.default.removeItem(at: piece.url) }
        }
    }

    /// The pieces there are, for the sound to be trimmed to.
    public func trim(_ sound: YapSessionReelSound, now: TimeInterval) { sound.trim(to: pieces.map(\.plan), now: now) }

    /// Nothing is written any more, and every file of it is gone.
    public func discard() {
        isOver = true
        let left = pieces
        pieces = []
        for piece in left where piece.isOpen { piece.writer.cancelWriting() }
        let folder = folder
        // On the disk nothing is left now. One that is being finished writes into a file without a name.
        try? FileManager.default.removeItem(at: folder)
        closing.notify(queue: .global(qos: .utility)) { try? FileManager.default.removeItem(at: folder) }
    }

    /// The reel, or `nil` when there is nothing to make one of. Either way the pieces are gone afterwards.
    ///
    /// - Parameter isAllowed: Privacy Lock is off, as it is saved. Asked before each step.
    public func finish(
        shots: [TimeInterval], now: TimeInterval, sound: YapSessionReelSound, isAllowed: @escaping @Sendable () -> Bool
    ) async -> Made? {
        guard !isOver else { return nil }
        isOver = true
        let folder = folder
        defer { try? FileManager.default.removeItem(at: folder) }
        if let open = pieces.last { close(open) }
        let all = pieces
        pieces = []
        let closing = closing
        await withCheckedContinuation { done in closing.notify(queue: .global(qos: .userInitiated)) { done.resume() } }
        guard isAllowed() else { return nil }
        let whole = all.filter { $0.writer.status == .completed }
        let cut = YapSessionReelCut(whole.map(\.plan), shots: shots, now: now)
        guard !cut.pieces.isEmpty else { return nil }
        let files = Dictionary(uniqueKeysWithValues: whole.map { ($0.index, $0.url) })
        var track: URL?
        if let samples = sound.laid(under: cut) { track = Self.write(samples, to: folder.appendingPathComponent("sound.m4a")) }
        guard let movie = await Self.join(cut, files, sound: track, to: folder.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString.lowercased()).mov")) else { return nil }
        // Ghost Mode may have come on while it was made: then it is made once more, without.
        if track != nil, sound.isStripped {
            try? FileManager.default.removeItem(at: movie)
            guard let silent = await Self.join(cut, files, sound: nil, to: movie) else { return nil }
            return made(silent, cut, hasAudio: false, isAllowed)
        }
        return made(movie, cut, hasAudio: track != nil, isAllowed)
    }

    private func made(_ movie: URL, _ cut: YapSessionReelCut, hasAudio: Bool, _ isAllowed: () -> Bool) -> Made? {
        guard isAllowed() else {
            try? FileManager.default.removeItem(at: movie)
            return nil
        }
        let bytes = (try? movie.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return Made(movie: movie, cut: cut, width: width, height: height, hasAudio: hasAudio, byteCount: bytes)
    }

    // MARK: Making One of Them

    private static func write(_ samples: [Int16], to url: URL) -> URL? {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: YapSessionReelSound.sampleRate, channels: 1, interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let data = buffer.int16ChannelData else { return nil }
        samples.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        do {
            // Closed, and with that whole, as it goes out of scope.
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: YapSessionReelSound.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000
            ], commonFormat: .pcmFormatInt16, interleaved: true)
            try file.write(from: buffer)
        } catch { return nil }
        return url
    }

    private static func join(_ cut: YapSessionReelCut, _ files: [Int: URL], sound: URL?, to url: URL) async -> URL? {
        let composition = AVMutableComposition()
        guard let picture = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        // A track does not hold on to the movie it is of, and cannot be read without it.
        var movies: [AVURLAsset] = []
        defer { withExtendedLifetime(movies) {} }
        do {
            var at = CMTime.zero
            for piece in cut.pieces {
                guard let file = files[piece.index] else { return nil }
                movies.append(AVURLAsset(url: file))
                guard let track = try await movies[movies.count - 1].loadTracks(withMediaType: .video).first else { return nil }
                let length = CMTime(seconds: piece.duration, preferredTimescale: timescale)
                try picture.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: track, at: at)
                at = at + length
            }
            if let sound {
                movies.append(AVURLAsset(url: sound))
                if let track = try await movies[movies.count - 1].loadTracks(withMediaType: .audio).first,
                   let voice = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    let length = CMTimeMinimum(at, try await track.load(.timeRange).duration)
                    try voice.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: track, at: .zero)
                }
            }
        } catch { return nil }
        return await export(composition, to: url)
    }

    /// A copy of a reel without its sound. `nil` when it could not be made.
    public static func silent(_ movie: URL, inTemporary temporary: URL = FileManager.default.temporaryDirectory) async -> URL? {
        let composition = AVMutableComposition(), whole = AVURLAsset(url: movie)
        defer { withExtendedLifetime(whole) {} }
        guard let track = try? await whole.loadTracks(withMediaType: .video).first, let range = try? await track.load(.timeRange),
              let picture = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? picture.insertTimeRange(range, of: track, at: .zero)) != nil else { return nil }
        return await export(composition, to: temporary.appendingPathComponent("yap-reel-\(UUID().uuidString.lowercased()).mov"))
    }

    private static func export(_ composition: AVComposition, to url: URL) async -> URL? {
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { return nil }
        session.outputURL = url
        session.outputFileType = .mov
        // Nothing of the iPhone, nor of when and where.
        session.metadata = []
        nonisolated(unsafe) let work = session
        await withCheckedContinuation { done in work.exportAsynchronously { done.resume() } }
        guard work.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }
}
