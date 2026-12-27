import Foundation

// Cover It: opaque covers over what moves in a clip.
//
// A cover is black in the pixels of every frame, as a block over a photo is, and never a blur or a
// mosaic. What is under it is in nothing that leaves the clip's page: the clip that is played, shared
// and saved is a new movie, its picture is a frame of that movie, and the clip as it was filmed goes to
// the vault (`YapVisualProtection.originalClip`).
//
// It fails closed. Where Yap cannot say where something is that was to be covered, the whole frame is
// black, until it is found again or the user has looked and says that there is nothing to cover. That
// goes for the frames before the one it was chosen in as well: a clip is covered from its beginning.
//
// Nothing here knows how things are followed (`YapVideoMaskTrackingProvider`). Coordinates run from 0 to
// 1 with the origin at the top left of the upright picture, and times are seconds from its first frame.

// MARK: - What Is to Be Covered

public struct YapVideoRedactionTarget: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case face
        /// Anything else that is followed: a screen, a card, a person.
        case object
        /// A part of the picture, whatever is in it. It stays where it is.
        case manualRegion
    }

    public let id: UUID
    public var kind: Kind
    /// Where it is at `time`.
    public var rect: YapRedactionRect
    public var time: Double

    public init(id: UUID = UUID(), kind: Kind, rect: YapRedactionRect, time: Double) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.time = time.isFinite ? max(0, time) : 0
    }

    /// The cover for it where it is at `rect`. The box of a face ends at the brow, and gets more above and
    /// below.
    public func cover(at rect: YapRedactionRect, padding: Double) -> YapRedactionRect? {
        rect.padded(by: padding, tall: kind == .face ? 1.5 : 1)
    }

    /// A square on the screen round a tap, for something whose outline could not be found.
    ///
    /// - Parameter aspect: the width of the picture divided by its height.
    public init(id: UUID = UUID(), tappedAt point: YapPagePoint, aspect: Double, time: Double) {
        let aspect = aspect.isFinite && aspect > 0 ? aspect : 1
        let side = 0.22
        let width = aspect >= 1 ? side / aspect : side, height = aspect >= 1 ? side : side * aspect
        let box = YapRedactionRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        self.init(id: id, kind: .object, rect: box.clamped ?? box, time: time)
    }
}

public struct YapVideoRedactionOptions: Codable, Equatable, Sendable {
    /// How much wider a cover is on each side than what it covers. Never less than a tenth: a box ends
    /// where the thing does, and the next pixel still shows it.
    public static let paddingRange = 0.10...0.50
    public static let defaultPadding = 0.12

    /// "Remove Sound". A voice says who somebody is as well as a face does.
    public var removeAudio: Bool
    public var paddingFraction: Double {
        didSet { paddingFraction = Self.padding(paddingFraction) }
    }
    /// Off, a cover that lost what it was on stays where it last was, larger. Nothing in Yap turns it off.
    public var failClosedOnLostTrack: Bool
    /// Every other face that is seen is a target too (`YapVideoRedactionTracks.found`).
    public var coversEveryFace: Bool

    public init(
        removeAudio: Bool = false, paddingFraction: Double = YapVideoRedactionOptions.defaultPadding,
        failClosedOnLostTrack: Bool = true, coversEveryFace: Bool = false
    ) {
        self.removeAudio = removeAudio
        self.paddingFraction = Self.padding(paddingFraction)
        self.failClosedOnLostTrack = failClosedOnLostTrack
        self.coversEveryFace = coversEveryFace
    }

    /// What is missing or unreadable is as strict as it can be.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            removeAudio: (try? c.decodeIfPresent(Bool.self, forKey: .removeAudio)) ?? false,
            paddingFraction: (try? c.decodeIfPresent(Double.self, forKey: .paddingFraction)) ?? Self.defaultPadding,
            failClosedOnLostTrack: (try? c.decodeIfPresent(Bool.self, forKey: .failClosedOnLostTrack)) ?? true,
            coversEveryFace: (try? c.decodeIfPresent(Bool.self, forKey: .coversEveryFace)) ?? false
        )
    }

    private static func padding(_ fraction: Double) -> Double {
        fraction.isFinite ? min(max(fraction, paddingRange.lowerBound), paddingRange.upperBound) : defaultPadding
    }
}

/// The user looked at a stretch where one target was lost, and says that there is nothing to cover.
public struct YapVideoRedactionClearance: Codable, Equatable, Sendable {
    public var targetID: UUID
    public var start: Double
    public var end: Double

    public init(targetID: UUID, start: Double, end: Double) {
        self.targetID = targetID
        self.start = start
        self.end = end
    }

    public init(_ gap: YapVideoRedactionGap) {
        self.init(targetID: gap.targetID, start: gap.start, end: gap.end)
    }
}

/// What was covered in a clip, as its record has it: where and when, and nothing of what is under it.
public struct YapVideoRedactionRecipe: Codable, Equatable, Sendable {
    /// More than this are not followed at once.
    public static let limit = 12

    public private(set) var targets: [YapVideoRedactionTarget]
    public var options: YapVideoRedactionOptions
    public var clearances: [YapVideoRedactionClearance]
    /// How much of the clip is black from edge to edge. Known once it was made.
    public var blackoutSeconds: Double

    public init(
        targets: [YapVideoRedactionTarget] = [], options: YapVideoRedactionOptions = YapVideoRedactionOptions(),
        clearances: [YapVideoRedactionClearance] = [], blackoutSeconds: Double = 0
    ) {
        self.targets = Array(targets.filter { $0.rect.clamped != nil }.prefix(Self.limit))
        self.options = options
        self.clearances = clearances
        self.blackoutSeconds = blackoutSeconds.isFinite ? max(0, blackoutSeconds) : 0
    }

    /// Blocks placed as on a photo: they stay where they are for the whole clip.
    public init(_ recipe: YapRedactionRecipe, options: YapVideoRedactionOptions = YapVideoRedactionOptions()) {
        self.init(targets: recipe.rects.map { YapVideoRedactionTarget(kind: .manualRegion, rect: $0, time: 0) }, options: options)
    }

    /// Nothing to cover. Sound that is to go is something to do.
    public var isEmpty: Bool { targets.isEmpty && !options.removeAudio }
}

// MARK: - Where It Was Seen

/// The frames a clip is made anew from: evenly spaced, the first one at 0. The one that follows things
/// and the one that paints go by the same, so that a cover is never a frame off.
public struct YapVideoFrameGrid: Equatable, Sendable {
    public let frameDuration: Double
    public let count: Int

    public init(frameDuration: Double, count: Int) {
        self.frameDuration = frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30
        self.count = max(0, count)
    }

    /// `nil` for a time that has no frame.
    public func index(at seconds: Double) -> Int? {
        guard seconds.isFinite else { return nil }
        // A time is a frame's from the moment it is shown until the next one is. Half a millionth of a
        // second is what a time loses on its way through whole ticks.
        let place = (seconds / frameDuration + 5e-4).rounded(.down)
        guard place >= 0, place < Double(count) else { return nil }
        return Int(place)
    }

    /// The nearest frame there is. `nil` without any.
    public func nearestIndex(to seconds: Double) -> Int? {
        guard count > 0, seconds.isFinite else { return nil }
        return Int(min(max(0, (seconds / frameDuration + 5e-4).rounded(.down)), Double(count - 1)))
    }

    public func time(of index: Int) -> Double { Double(index) * frameDuration }
    public var duration: Double { Double(count) * frameDuration }
}

/// One target in one frame, as whoever follows it has it.
public struct YapVideoRedactionObservation: Equatable, Sendable {
    public var rect: YapRedactionRect
    /// From 0 to 1.
    public var confidence: Double
    /// Found in this very frame by something that knows what it is looking for, such as a face
    /// detector, and not only carried over from the frame before.
    public var isConfirmed: Bool

    public init(rect: YapRedactionRect, confidence: Double, isConfirmed: Bool = false) {
        self.rect = rect
        self.confidence = confidence
        self.isConfirmed = isConfirmed
    }
}

/// One target over all frames. A frame without an observation is one it was not seen in, for whatever
/// reason: it was not there, the frame could not be read, or nobody looked.
public struct YapVideoRedactionTrack: Equatable, Sendable {
    public let targetID: UUID
    public var observations: [Int: YapVideoRedactionObservation]

    public init(targetID: UUID, observations: [Int: YapVideoRedactionObservation] = [:]) {
        self.targetID = targetID
        self.observations = observations
    }
}

public struct YapVideoRedactionTracks: Equatable, Sendable {
    public let grid: YapVideoFrameGrid
    public var tracks: [YapVideoRedactionTrack]
    /// Targets nobody chose: the other faces, when every face is to be covered. Each has its track.
    public var found: [YapVideoRedactionTarget]
    /// Frames with something in them that is to be covered and that there was no following. All black.
    public var unfollowed: Set<Int>

    public init(
        grid: YapVideoFrameGrid, tracks: [YapVideoRedactionTrack], found: [YapVideoRedactionTarget] = [],
        unfollowed: Set<Int> = []
    ) {
        self.grid = grid
        self.tracks = tracks
        self.found = found
        self.unfollowed = unfollowed
    }
}

/// Finds things in a clip and follows them. Apple Vision does now (`YapVisionMaskTracker`); a model that
/// gives masks, such as EdgeTAM, takes its place by answering these three.
///
/// None of them decides what is shown: `YapVideoRedactionPlanner` does, from what they saw.
public protocol YapVideoMaskTrackingProvider: Sendable {
    /// The faces in a few frames from all over the clip.
    func faces(inMovieAt url: URL, isAllowed: @escaping @Sendable () -> Bool) async throws -> [YapVideoFaceSighting]
    /// What was tapped, with a box round it.
    func target(at point: YapPagePoint, seconds: Double, inMovieAt url: URL) async throws -> YapVideoRedactionTarget
    /// Follows `targets` from where they were chosen to the end of the clip, and back to its beginning.
    ///
    /// - Parameter isAllowed: Privacy Lock, asked all the time. Once it says no this throws, and nothing
    ///   that was seen is returned.
    func track(
        _ targets: [YapVideoRedactionTarget], coversEveryFace: Bool, inMovieAt url: URL,
        isAllowed: @escaping @Sendable () -> Bool, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> YapVideoRedactionTracks
}

public enum YapVideoRedactionError: Error, Equatable, Sendable {
    /// Privacy Lock came on, or there is no telling.
    case locked
    case unreadable
    case notRendered
}

// MARK: - Every Face

/// The faces in one frame.
public struct YapVideoFaceSighting: Equatable, Sendable {
    public var time: Double
    public var faces: [YapRedactionRect]

    public init(time: Double, faces: [YapRedactionRect]) {
        self.time = time
        self.faces = faces
    }
}

/// "Cover N Faces".
public enum YapCoverFaces {
    /// Offered on a clip that was just filmed. "Cover It" is in the menu of every other.
    public static let offeredFor: TimeInterval = 10 * 60

    public static func isOffered(for moment: YapVisualMoment, isPrivacyLocked: Bool, now: Date = Date()) -> Bool {
        !isPrivacyLocked && moment.isVideo && !moment.isLocked && !moment.isRedacted
            && abs(now.timeIntervalSince(moment.capturedAt)) < offeredFor
    }

    /// Where to look for them: at the beginning, and four more times.
    public static func keyTimes(duration: Double) -> [Double] {
        guard duration.isFinite, duration > 0 else { return [0] }
        return [0, 0.2, 0.4, 0.6, 0.8].map { $0 * duration }
    }

    /// The faces to follow: those of the frame that has the most at once, the first such frame. The same
    /// person in two frames cannot be told from two people, and is not counted twice. Whoever is only in
    /// another frame is covered all the same (`coversEveryFace`).
    public static func targets(in sightings: [YapVideoFaceSighting]) -> [YapVideoRedactionTarget] {
        var best: (time: Double, faces: [YapRedactionRect]) = (0, [])
        for sighting in sightings.sorted(by: { $0.time < $1.time }) {
            var faces: [YapRedactionRect] = []
            for face in sighting.faces.compactMap(\.clamped) where !faces.contains(where: { $0.likeness(to: face) > 0.5 }) {
                faces.append(face)
            }
            if faces.count > best.faces.count { best = (sighting.time, faces) }
        }
        return best.faces.prefix(YapVideoRedactionRecipe.limit).map {
            YapVideoRedactionTarget(kind: .face, rect: $0, time: best.time)
        }
    }

    public static func recipe(for targets: [YapVideoRedactionTarget], removeAudio: Bool = false) -> YapVideoRedactionRecipe {
        YapVideoRedactionRecipe(
            targets: targets, options: YapVideoRedactionOptions(removeAudio: removeAudio, coversEveryFace: true)
        )
    }

    public static func title(_ count: Int) -> String { count == 1 ? "Cover 1 Face" : "Cover \(count) Faces" }
}

/// Which of the faces found in a frame is which target's.
public enum YapVideoFaceMatcher {
    /// How long somebody can be gone and still be taken for the same person in the same place.
    public static let reacquisitionSeconds = 2.0

    public struct Seeker: Equatable, Sendable {
        /// Where it was last.
        public var rect: YapRedactionRect
        /// It is not being followed any more.
        public var isLost: Bool
        /// One that has been gone for too long is not looked for.
        public var mayReturn: Bool

        public init(rect: YapRedactionRect, isLost: Bool = false, mayReturn: Bool = true) {
            self.rect = rect
            self.isLost = isLost
            self.mayReturn = mayReturn
        }
    }

    /// For each seeker the place of its face. No face is two seekers': one person's cover never stands in
    /// for another's.
    ///
    /// - Parameter coversEveryFace: whose face it is makes no difference, as all are covered.
    public static func match(_ seekers: [Seeker], to faces: [YapRedactionRect], coversEveryFace: Bool = false) -> [Int?] {
        var found = [Int?](repeating: nil, count: seekers.count)
        var free = Set(faces.indices)
        let pairs = seekers.indices.filter { !seekers[$0].isLost }.flatMap { seeker in
            faces.indices.map { (seeker, $0, seekers[seeker].rect.likeness(to: faces[$0])) }
        }
        for (seeker, face, likeness) in pairs.sorted(by: { ($0.2, $1.0, $1.1) > ($1.2, $0.0, $0.1) }) where likeness > 0.25 {
            guard found[seeker] == nil, free.contains(face) else { continue }
            found[seeker] = face
            free.remove(face)
        }
        for index in seekers.indices where seekers[index].isLost && (seekers[index].mayReturn || coversEveryFace) {
            let near = free.filter { coversEveryFace || seekers[index].rect.mayHaveBecome(faces[$0]) }.sorted()
            // Two that it could be are none.
            guard let face = near.first, near.count == 1 || coversEveryFace else { continue }
            found[index] = face
            free.remove(face)
        }
        return found
    }
}

extension YapRedactionRect {
    /// What two have in common, of what they cover together: 1 for the same, 0 for two apart.
    func likeness(to other: YapRedactionRect) -> Double {
        let common = overlap(with: other), all = area + other.area - common
        return all > 0 ? common / all : 0
    }

    /// Near where this was, and about as large.
    func mayHaveBecome(_ other: YapRedactionRect) -> Bool {
        guard area > 0, other.area > 0 else { return false }
        let ratio = other.area / area
        return abs(other.x + other.width / 2 - x - width / 2) <= width && abs(other.y + other.height / 2 - y - height / 2) <= height
            && ratio > 0.4 && ratio < 2.5
    }

    /// Farther in one frame than anything goes: whatever follows it is on something else now.
    func isLeap(to other: YapRedactionRect) -> Bool {
        guard area > 0, other.area > 0 else { return true }
        let ratio = other.area / area
        return abs(other.x + other.width / 2 - x - width / 2) > width * 0.75
            || abs(other.y + other.height / 2 - y - height / 2) > height * 0.75 || ratio > 2 || ratio < 0.5
    }

    /// Larger by `fraction` of its size on every side, as far as the picture goes. `nil` for one that is
    /// not in the picture at all.
    public func padded(by fraction: Double, tall: Double = 1) -> YapRedactionRect? {
        guard [x, y, width, height, fraction].allSatisfy(\.isFinite), width > 0, height > 0 else { return nil }
        let dx = width * max(0, fraction), dy = height * max(0, fraction) * tall
        return YapRedactionRect(x: x - dx, y: y - dy, width: width + 2 * dx, height: height + 2 * dy).clamped
    }
}

// MARK: - The Plan

/// What is painted over one frame.
public enum YapVideoRedactionFrameMask: Equatable, Sendable {
    /// Black where these are. None is a frame that is left as it is.
    case covers([YapRedactionRect])
    /// Black from edge to edge.
    case fullFrameBlackout

    func with(_ other: YapVideoRedactionFrameMask) -> YapVideoRedactionFrameMask {
        guard case .covers(let mine) = self, case .covers(let theirs) = other else { return .fullFrameBlackout }
        return .covers(mine + theirs.filter { !mine.contains($0) })
    }
}

/// A stretch one target was lost in.
public struct YapVideoRedactionGap: Equatable, Hashable, Identifiable, Sendable {
    public var targetID: UUID
    public var start: Double
    public var end: Double

    public init(targetID: UUID, start: Double, end: Double) {
        self.targetID = targetID
        self.start = start
        self.end = end
    }

    public var id: Self { self }

    /// `4.3–6.0 s`.
    public var label: String {
        let tenths = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return "\(start.formatted(tenths))–\(end.formatted(tenths)) s"
    }
}

/// What is painted over every frame of a clip.
public struct YapVideoRedactionPlan: Equatable, Sendable {
    public let grid: YapVideoFrameGrid
    public let masks: [YapVideoRedactionFrameMask]
    /// Every stretch in which something was lost, those the user has cleared as well.
    public let gaps: [YapVideoRedactionGap]

    /// A time there is no plan for is black.
    public func mask(at seconds: Double) -> YapVideoRedactionFrameMask {
        guard let index = grid.index(at: seconds), masks.indices.contains(index) else { return .fullFrameBlackout }
        return masks[index]
    }

    public var blackoutFrames: Int { masks.filter { $0 == .fullFrameBlackout }.count }
    public var blackoutSeconds: Double { Double(blackoutFrames) * grid.frameDuration }

    /// Where the clip's picture is taken from: early on, and not of a black frame when there is another.
    public var posterTime: Double {
        let first = min(0.15, grid.duration / 2)
        return masks.indices.first { grid.time(of: $0) >= first && masks[$0] != .fullFrameBlackout }.map(grid.time) ?? first
    }

    /// What is covered at any time near `seconds`, for the text read in a picture taken there.
    /// `nil` when all of it is.
    public func covers(near seconds: Double, within reach: Double = 0.5) -> [YapRedactionRect]? {
        var all = YapVideoRedactionFrameMask.covers([])
        for index in masks.indices where abs(grid.time(of: index) - seconds) <= reach { all = all.with(masks[index]) }
        guard case .covers(let rects) = all else { return nil }
        return rects
    }

    /// Said once it is made, and before. `nil` when no frame is.
    public static func blackoutNotice(seconds: Double) -> String? {
        guard seconds > 0 else { return nil }
        return "\(max(0.1, seconds).formatted(.number.precision(.fractionLength(1)))) s fully black, where a cover was lost"
    }
}

public enum YapVideoRedactionPlanner {
    /// Below this it is lost. Apple Vision is at 0.75 to 0.85 for a thing it has, and still at 0.45 for the
    /// empty place where one was.
    public static let lostBelow = 0.6
    /// Lost, it is only found again at this, for so many frames on end, and where it was.
    public static let foundAt = 0.7
    public static let framesToBeFound = 3
    /// A frame has the covers of the ones beside it as well, and is black when one of them is: what
    /// follows a thing is a little behind it, and notices a little late that it has lost it.
    public static let spread = 2

    public static func plan(_ recipe: YapVideoRedactionRecipe, from tracks: YapVideoRedactionTracks) -> YapVideoRedactionPlan {
        let grid = tracks.grid, options = recipe.options
        var masks = [YapVideoRedactionFrameMask](repeating: .covers([]), count: grid.count)
        var gaps: [YapVideoRedactionGap] = []
        for target in recipe.targets + tracks.found {
            guard target.kind != .manualRegion else {
                let cover = target.rect.padded(by: options.paddingFraction)
                for index in masks.indices { masks[index] = masks[index].with(cover.map { .covers([$0]) } ?? .fullFrameBlackout) }
                continue
            }
            // One nobody followed was seen nowhere.
            let track = tracks.tracks.first { $0.targetID == target.id } ?? YapVideoRedactionTrack(targetID: target.id)
            let places = places(of: target, on: track, grid: grid)
            gaps += Self.gaps(in: places, of: target.id, grid: grid)
            for index in masks.indices {
                let place = places[index]
                if place.isSeen, let cover = target.cover(at: place.rect, padding: options.paddingFraction) {
                    masks[index] = masks[index].with(.covers([cover]))
                } else if recipe.clearances.contains(where: { clears($0, target.id, grid.time(of: index) + grid.frameDuration / 2) }) {
                    continue
                } else if options.failClosedOnLostTrack {
                    masks[index] = .fullFrameBlackout
                } else {
                    let cover = place.rect.padded(by: max(0.5, options.paddingFraction))
                    masks[index] = masks[index].with(cover.map { .covers([$0]) } ?? .fullFrameBlackout)
                }
            }
        }
        for index in tracks.unfollowed where masks.indices.contains(index) { masks[index] = .fullFrameBlackout }
        let spreadOut = masks.indices.map { index in
            masks[max(0, index - spread)...min(masks.count - 1, index + spread)].reduce(masks[index]) { $0.with($1) }
        }
        return YapVideoRedactionPlan(grid: grid, masks: spreadOut, gaps: gaps.sorted { ($0.start, $0.end) < ($1.start, $1.end) })
    }

    private struct Place {
        /// Where it is, or was last.
        var rect: YapRedactionRect
        var isSeen: Bool
    }

    /// From the frame it was chosen in to the end, and from there back to the beginning.
    private static func places(
        of target: YapVideoRedactionTarget, on track: YapVideoRedactionTrack, grid: YapVideoFrameGrid
    ) -> [Place] {
        var places = [Place](repeating: Place(rect: target.rect, isSeen: false), count: grid.count)
        guard let anchor = grid.nearestIndex(to: target.time) else { return places }
        walk(Array(anchor..<grid.count), from: target.rect, along: track, into: &places)
        walk(Array((0...anchor).reversed()), from: target.rect, along: track, into: &places)
        return places
    }

    private static func walk(
        _ frames: [Int], from start: YapRedactionRect, along track: YapVideoRedactionTrack, into places: inout [Place]
    ) {
        // `last` is where the follower had it, and `shown` what was made of that.
        var last = start, shown = start, isLost = false, inARow = 0
        var size = Size(start)
        for index in frames {
            let seen = track.observations[index].flatMap { observation in
                observation.confidence.isFinite ? observation.rect.clamped.map { (observation, $0) } : nil
            }
            if isLost {
                guard let (observation, rect) = seen else {
                    inARow = 0
                    places[index] = Place(rect: shown, isSeen: false)
                    continue
                }
                let isBack = observation.confidence >= foundAt && last.mayHaveBecome(rect)
                inARow = isBack ? inARow + 1 : 0
                isLost = !(observation.isConfirmed && observation.confidence >= lostBelow) && inARow < framesToBeFound
            } else if let (observation, rect) = seen {
                isLost = observation.confidence < lostBelow || (!observation.isConfirmed && last.isLeap(to: rect))
            } else {
                isLost = true
            }
            if !isLost, let (observation, rect) = seen {
                last = rect
                inARow = 0
                if observation.isConfirmed { size = Size(rect) }
                shown = observation.isConfirmed ? rect : size.fitted(to: rect)
            }
            places[index] = Place(rect: shown, isSeen: !isLost)
        }
    }

    /// What carries a box from frame to frame lets it shrink onto the middle of the thing, a little at a
    /// time and sure of itself. So a cover is never smaller than the thing was when it was last known, and
    /// as much larger than the box as it was then.
    private struct Size {
        private let known: YapRedactionRect
        private var first: YapRedactionRect?

        init(_ known: YapRedactionRect) { self.known = known }

        mutating func fitted(to box: YapRedactionRect) -> YapRedactionRect {
            let first = first ?? box
            self.first = first
            let width = max(known.width, box.width * min(1.6, max(1, known.width / first.width)))
            let height = max(known.height, box.height * min(1.6, max(1, known.height / first.height)))
            return YapRedactionRect(x: box.x + (box.width - width) / 2, y: box.y + (box.height - height) / 2, width: width, height: height)
                .union(box)
        }
    }

    private static func gaps(in places: [Place], of id: UUID, grid: YapVideoFrameGrid) -> [YapVideoRedactionGap] {
        var gaps: [YapVideoRedactionGap] = [], first: Int?
        for index in 0...places.count {
            let isLost = index < places.count && !places[index].isSeen
            if isLost, first == nil { first = index }
            if !isLost, let start = first {
                gaps.append(YapVideoRedactionGap(targetID: id, start: grid.time(of: start), end: grid.time(of: index)))
                first = nil
            }
        }
        return gaps
    }

    private static func clears(_ clearance: YapVideoRedactionClearance, _ id: UUID, _ time: Double) -> Bool {
        clearance.targetID == id && time > clearance.start && time < clearance.end
    }
}

// MARK: - Privacy Lock

/// Leave to work on a clip: the saved settings say that Privacy Lock is off, and it has not been on since
/// this was made. Read again each time, from any thread.
public final class YapVideoRedactionGate: @unchecked Sendable {
    private let store: YapSharedStore
    private let generation: UInt64
    private let lock = NSLock()
    private var isClosed = false

    /// `nil` under Privacy Lock, and when there is no telling.
    public init?(_ store: YapSharedStore) {
        guard !store.loadPrivacyLockEnabled(), let generation = store.confirmedUnlockedGeneration else { return nil }
        self.store = store
        self.generation = generation
    }

    /// The app saw the lock go on, saved or not, or whoever asked is gone. For good.
    public func close() { lock.withLock { isClosed = true } }

    public var isOpen: Bool {
        !lock.withLock({ isClosed }) && !store.loadPrivacyLockEnabled() && store.confirmedUnlockedGeneration == generation
    }

    public func check() throws {
        try Task.checkCancellation()
        guard isOpen else { throw YapVideoRedactionError.locked }
    }
}
