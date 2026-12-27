import AVFoundation
import CoreML
import CoreVideo
import Foundation
import Vision
import YapCore

/// Follows faces and things through a clip with Apple Vision, on this iPhone.
///
/// It says what it saw and how sure it was, frame by frame, and decides nothing: where it saw nothing
/// there is nothing in its answer, and `YapVideoRedactionPlanner` makes that frame black.
///
/// It keeps off the Neural Engine, which is dictation's.
public struct YapVisionMaskTracker: YapVideoMaskTrackingProvider {
    /// The longest side of the frames that are looked at.
    private static let longEdge: CGFloat = 960
    /// How often faces are looked for.
    private static let faceInterval = 0.1
    /// A face that is followed for longer than this with no face found there is not taken for one any
    /// more: what follows it may be on the wall behind by now.
    private static let unconfirmedLimit = 1.5
    /// How often what was not chosen is gone after, when every face is to be covered.
    private static let rounds = 4

    public init() {}

    // MARK: Choosing

    public func faces(inMovieAt url: URL, isAllowed: @escaping @Sendable () -> Bool) async throws -> [YapVideoFaceSighting] {
        guard isAllowed() else { throw YapVideoRedactionError.locked }
        let pictures = try await YapClipPictures(movieAt: url, longEdge: Self.longEdge)
        var sightings: [YapVideoFaceSighting] = []
        for time in YapCoverFaces.keyTimes(duration: pictures.grid.duration) {
            try Task.checkCancellation()
            guard isAllowed() else { throw YapVideoRedactionError.locked }
            guard let index = pictures.grid.nearestIndex(to: time), let picture = await pictures.picture(at: time) else { continue }
            let faces = try Self.faces(with: VNImageRequestHandler(cgImage: picture, orientation: .up))
            sightings.append(YapVideoFaceSighting(time: pictures.grid.time(of: index), faces: faces))
        }
        guard isAllowed() else { throw YapVideoRedactionError.locked }
        return sightings
    }

    public func target(at point: YapPagePoint, seconds: Double, inMovieAt url: URL) async throws -> YapVideoRedactionTarget {
        let pictures = try await YapClipPictures(movieAt: url, longEdge: Self.longEdge)
        guard let index = pictures.grid.nearestIndex(to: seconds), let picture = await pictures.picture(at: seconds) else {
            throw YapVideoRedactionError.unreadable
        }
        return Self.target(at: point, in: picture, time: pictures.grid.time(of: index))
    }

    /// A face, or else a screen or a card, or else a person. A square round the finger when it is none of
    /// them. Of screens in screens it is the outermost: covering a window alone would leave the rest of the
    /// screen it is on.
    static func target(at point: YapPagePoint, in picture: CGImage, time: Double) -> YapVideoRedactionTarget {
        let handler = VNImageRequestHandler(cgImage: picture, orientation: .up)
        // Hair and chin are the face's too.
        if let faces = try? faces(with: handler), let face = faces.filter({ $0.padded(by: 0.25)?.contains(point) == true })
            .min(by: { $0.area < $1.area }) {
            return YapVideoRedactionTarget(kind: .face, rect: face, time: time)
        }
        let screens = VNDetectRectanglesRequest()
        screens.maximumObservations = 12
        screens.minimumAspectRatio = 0.2
        screens.minimumSize = 0.05
        screens.minimumConfidence = 0.6
        screens.quadratureTolerance = 35
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        for request in [screens, people] as [VNImageBasedRequest] {
            Self.keepOffNeuralEngine(request)
            try? handler.perform([request])
            let boxes = (request.results as? [VNDetectedObjectObservation] ?? []).map { rect($0.boundingBox) }
                .filter { $0.contains(point) && $0.area < 0.7 }.sorted { $0.area < $1.area }
            if let box = request === screens ? boxes.last : boxes.first {
                return YapVideoRedactionTarget(kind: .object, rect: box, time: time)
            }
        }
        return YapVideoRedactionTarget(tappedAt: point, aspect: Double(picture.width) / Double(max(1, picture.height)), time: time)
    }

    // MARK: Following

    public func track(
        _ targets: [YapVideoRedactionTarget], coversEveryFace: Bool, inMovieAt url: URL,
        isAllowed: @escaping @Sendable () -> Bool, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> YapVideoRedactionTracks {
        guard isAllowed() else { throw YapVideoRedactionError.locked }
        let frames = try await YapClipFrames(movieAt: url, removeAudio: true)
        let small = try await frames.small(longEdge: Self.longEdge)
        let grid = frames.grid
        let film = Film(frames: frames, small: small, isAllowed: isAllowed)
        var next = targets.filter { $0.kind != .manualRegion }
        var tracks = YapVideoRedactionTracks(grid: grid, tracks: [])
        guard !next.isEmpty || coversEveryFace else { return tracks }

        // Every face in every frame that was looked at. Whoever is in it and nobody's yet is followed in
        // the next round.
        var seen: [Int: [YapRedactionRect]] = [:]
        for round in 0..<Self.rounds {
            let done = Double(round) / Double(Self.rounds)
            let found = try film.follow(next, coversEveryFace: coversEveryFace, seen: &seen) { part in
                // Most clips need one round.
                progress(coversEveryFace ? done + part / Double(Self.rounds) : part)
            }
            tracks.tracks += found
            guard coversEveryFace else { break }
            let left = Self.uncovered(seen, by: tracks.tracks)
            guard let first = left.keys.min(), let faces = left[first] else { break }
            guard round + 1 < Self.rounds, tracks.tracks.count + faces.count <= YapVideoRedactionRecipe.limit else {
                let hold = Int((0.5 / grid.frameDuration).rounded(.up))
                for index in left.keys { tracks.unfollowed.formUnion(max(0, index - hold)..<min(grid.count, index + hold + 1)) }
                break
            }
            next = faces.map { YapVideoRedactionTarget(kind: .face, rect: $0, time: grid.time(of: first)) }
            tracks.found += next
        }
        guard isAllowed() else { throw YapVideoRedactionError.locked }
        progress(1)
        return tracks
    }

    /// The faces no track is on in their frame.
    static func uncovered(_ seen: [Int: [YapRedactionRect]], by tracks: [YapVideoRedactionTrack]) -> [Int: [YapRedactionRect]] {
        var left: [Int: [YapRedactionRect]] = [:]
        for (index, faces) in seen {
            let places = tracks.compactMap { $0.observations[index]?.rect }
            let bare = faces.filter { face in !places.contains { $0.overlap(with: face) >= face.area * 0.6 } }
            if !bare.isEmpty { left[index] = bare }
        }
        return left
    }

    static func rect(_ box: CGRect) -> YapRedactionRect {
        YapRedactionRect(x: Double(box.minX), y: 1 - Double(box.maxY), width: Double(box.width), height: Double(box.height))
    }

    static func box(_ rect: YapRedactionRect) -> CGRect {
        CGRect(x: rect.x, y: 1 - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func faces(with handler: VNImageRequestHandler) throws -> [YapRedactionRect] {
        let request = VNDetectFaceRectanglesRequest()
        #if targetEnvironment(simulator)
        // The newest one has nothing to run on there, and finds nobody without saying so.
        request.revision = VNDetectFaceRectanglesRequestRevision2
        #endif
        keepOffNeuralEngine(request)
        try handler.perform([request])
        return (request.results ?? []).compactMap { rect($0.boundingBox).clamped }
    }

    /// The GPU, or the CPU where there is none for it.
    static func keepOffNeuralEngine(_ request: VNRequest) {
        guard let stages = try? request.supportedComputeStageDevices else { return }
        for (stage, devices) in stages {
            func device(_ isWanted: (MLComputeDevice) -> Bool) -> MLComputeDevice? { devices.first(where: isWanted) }
            let cpu = device { if case .cpu = $0 { true } else { false } }
            #if targetEnvironment(simulator)
            let chosen = cpu
            #else
            let chosen = device { if case .gpu = $0 { true } else { false } } ?? cpu
            #endif
            if let chosen { request.setComputeDevice(chosen, for: stage) }
        }
    }

    // MARK: - One Way Through the Clip

    private struct Film {
        let frames: YapClipFrames
        let small: AVVideoComposition
        let isAllowed: @Sendable () -> Bool

        private var grid: YapVideoFrameGrid { frames.grid }

        /// From where each was chosen to the end, and then back to the beginning.
        func follow(
            _ targets: [YapVideoRedactionTarget], coversEveryFace: Bool, seen: inout [Int: [YapRedactionRect]],
            progress: (Double) -> Void
        ) throws -> [YapVideoRedactionTrack] {
            var tracks = targets.map { YapVideoRedactionTrack(targetID: $0.id) }
            let anchors = targets.map { grid.nearestIndex(to: $0.time) ?? 0 }
            let looksForFaces = coversEveryFace && seen.isEmpty
            let start = looksForFaces ? 0 : anchors.min() ?? grid.count, back = (anchors.max() ?? -1) + 1
            let total = Double(max(1, grid.count - start + back))
            var done = 0
            func step() throws {
                done += 1
                guard done % 4 == 1 else { return }
                try Task.checkCancellation()
                guard isAllowed() else { throw YapVideoRedactionError.locked }
                progress(min(1, Double(done) / total))
            }

            var forward = Run(targets, anchors, grid: grid, coversEveryFace: coversEveryFace, isForward: true)
            if start < grid.count {
                try frames.read(start..<grid.count, through: small) { index, buffer in
                    try step()
                    forward.look(at: buffer, index: index, into: &tracks, seen: &seen)
                }
            }
            // A movie is only read forward: a second of it at a time, and that from its end.
            var backward = Run(targets, anchors, grid: grid, coversEveryFace: coversEveryFace, isForward: false)
            let second = max(1, min(30, Int((1 / grid.frameDuration).rounded())))
            var end = back
            while end > 0 {
                let first = max(0, end - second)
                var held: [(Int, CVPixelBuffer)] = []
                try frames.read(first..<end, through: small) { held.append(($0, $1)) }
                for (index, buffer) in held.reversed() {
                    try step()
                    autoreleasepool { backward.look(at: buffer, index: index, into: &tracks, seen: &seen) }
                }
                end = first
            }
            return tracks
        }
    }

    /// Everything that is followed, in one direction.
    private struct Run {
        private struct Follower {
            let target: YapVideoRedactionTarget
            let anchor: Int
            var handler = VNSequenceRequestHandler()
            var request: VNTrackObjectRequest?
            var rect: YapRedactionRect
            var hasBegun = false
            var isLost = false
            /// The frame it was last seen in, and the one a face was last found in where it is.
            var lastSeen: Int
            var confirmed: Int
        }

        private var followers: [Follower]
        private let coversEveryFace: Bool
        private let isForward: Bool
        private let faceStride: Int
        private let unconfirmedLimit: Int
        private let returnLimit: Int
        private var looked = 0

        init(
            _ targets: [YapVideoRedactionTarget], _ anchors: [Int], grid: YapVideoFrameGrid, coversEveryFace: Bool, isForward: Bool
        ) {
            followers = zip(targets, anchors).map {
                Follower(target: $0, anchor: $1, rect: $0.rect.clamped ?? $0.rect, lastSeen: $1, confirmed: $1)
            }
            self.coversEveryFace = coversEveryFace
            self.isForward = isForward
            faceStride = max(1, Int((faceInterval / grid.frameDuration).rounded()))
            unconfirmedLimit = Int((YapVisionMaskTracker.unconfirmedLimit / grid.frameDuration).rounded())
            returnLimit = Int((YapVideoFaceMatcher.reacquisitionSeconds / grid.frameDuration).rounded())
        }

        mutating func look(
            at buffer: CVPixelBuffer, index: Int, into tracks: inout [YapVideoRedactionTrack], seen: inout [Int: [YapRedactionRect]]
        ) {
            for place in followers.indices {
                if followers[place].hasBegun {
                    follow(place, buffer, index, into: &tracks)
                } else if isForward ? index >= followers[place].anchor : index <= followers[place].anchor {
                    // As it was chosen, in this very frame.
                    followers[place].hasBegun = true
                    guard index == followers[place].anchor else {
                        followers[place].isLost = true
                        continue
                    }
                    begin(place, at: followers[place].rect, buffer)
                    tracks[place].observations[index] = YapVideoRedactionObservation(
                        rect: followers[place].rect, confidence: 1, isConfirmed: true
                    )
                }
            }
            defer { looked += 1 }
            let begun = followers.indices.filter { followers[$0].hasBegun && followers[$0].target.kind == .face }
            guard looked % faceStride == 0, coversEveryFace || !begun.isEmpty else { return }
            guard let faces = try? YapVisionMaskTracker.faces(with: VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)) else { return }
            if coversEveryFace { seen[index] = faces }
            let seekers = begun.map { place in
                YapVideoFaceMatcher.Seeker(
                    rect: followers[place].rect, isLost: followers[place].isLost,
                    mayReturn: abs(index - followers[place].lastSeen) <= returnLimit
                )
            }
            for (place, face) in zip(begun, YapVideoFaceMatcher.match(seekers, to: faces, coversEveryFace: coversEveryFace)) {
                guard let face, index != followers[place].anchor else { continue }
                followers[place].confirmed = index
                followers[place].lastSeen = index
                begin(place, at: faces[face], buffer)
                tracks[place].observations[index] = YapVideoRedactionObservation(rect: faces[face], confidence: 1, isConfirmed: true)
            }
        }

        /// Vision is shown where it is, and goes on from there.
        private mutating func begin(_ place: Int, at rect: YapRedactionRect, _ buffer: CVPixelBuffer) {
            let request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: YapVisionMaskTracker.box(rect)))
            request.trackingLevel = .accurate
            YapVisionMaskTracker.keepOffNeuralEngine(request)
            followers[place].handler = VNSequenceRequestHandler()
            followers[place].request = request
            followers[place].rect = rect
            followers[place].isLost = false
            do { try followers[place].handler.perform([request], on: buffer, orientation: .up) } catch { lose(place) }
        }

        private mutating func follow(
            _ place: Int, _ buffer: CVPixelBuffer, _ index: Int, into tracks: inout [YapVideoRedactionTrack]
        ) {
            guard !followers[place].isLost, let request = followers[place].request else { return }
            let isFace = followers[place].target.kind == .face
            guard !isFace || abs(index - followers[place].confirmed) <= unconfirmedLimit,
                  (try? followers[place].handler.perform([request], on: buffer, orientation: .up)) != nil,
                  let result = request.results?.first as? VNDetectedObjectObservation,
                  let rect = YapVisionMaskTracker.rect(result.boundingBox).clamped else { return lose(place) }
            tracks[place].observations[index] = YapVideoRedactionObservation(rect: rect, confidence: Double(result.confidence))
            guard Double(result.confidence) >= YapVideoRedactionPlanner.lostBelow else {
                // A thing is waited for where it was: only Vision knows it. A face is looked for anew.
                if isFace { lose(place) }
                return
            }
            request.inputObservation = result
            followers[place].rect = rect
            followers[place].lastSeen = index
        }

        private mutating func lose(_ place: Int) {
            followers[place].isLost = true
            followers[place].request = nil
        }
    }
}
