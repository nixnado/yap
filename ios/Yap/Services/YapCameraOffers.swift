import AVFoundation
import Combine
import CoreImage
import SwiftUI
import UIKit
import VideoToolbox
import YapCore
import YapSpaces
import YapVision

// What is offered about the photo that was just taken, for as long as its pill is up: the sentence that was said as
// it was taken, what was said to it, the picture right after it, another page, and a photo for a photo across the
// table. Each is one tap, and nothing is done without it. When to offer what is decided in YapCore
// (`YapLiveCameraPolicies`), where it is unit tested.

@MainActor
final class YapCameraOffers: ObservableObject {
    /// In the place of "Saved to Ambient".
    enum Words: Equatable {
        case sentence(String, turn: UUID)
        case saidToIt(String, turn: UUID)

        var text: String {
            switch self {
            case .sentence(let text, _), .saidToIt(let text, _): return text
            }
        }

        var turn: UUID {
            switch self {
            case .sentence(_, let turn), .saidToIt(_, let turn): return turn
            }
        }
    }

    /// One captured take from alo's RAM-only Pre-Roll + Shutter + Post-Roll Moment Stack.
    struct MomentTake: Identifiable, Equatable {
        let id: UUID
        /// Seconds relative to shutter click (`< 0` pre-roll, `0` primary shutter, `> 0` post-roll).
        let offset: TimeInterval
        let thumbnail: UIImage
        let isPrimary: Bool
        var isSaved: Bool

        var offsetLabel: String {
            if isPrimary { return "Click" }
            return String(format: "%+.1fs", offset)
        }
    }

    @Published private(set) var words: Words?
    @Published private(set) var isCaptioned = false
    /// The picture right after the photo, which came out better.
    @Published private(set) var after: UIImage?
    /// All distinct good takes captured around the shutter click (primary + pre-roll + post-roll).
    @Published private(set) var momentTakes: [MomentTake] = []
    /// Live pre-roll RAM depth (`0...3`) reflected as subtle segments on the Pure Porcelain shutter.
    @Published private(set) var preRollDepth: Int = 0
    @Published private(set) var page: YapCameraUnderstandingPolicy.PageOffer?
    /// Who took a photo across the table at the same time.
    @Published private(set) var swapWith: String?

    private(set) var momentID: UUID?
    private var shutter = Date.distantPast
    private var afterFile: Data?
    private var takeFiles: [UUID: Data] = [:]
    private var preRollSnapshot: [YapPreRollRing.Frame] = []
    private var ticking: Task<Void, Never>?
    private var subscription: AnyCancellable?
    private let frames = YapAfterFrames()
    private let preRoll = YapPreRollRing()
    private var visual: YapVisualCaptureService { .shared }

    // MARK: Pre-Roll RAM Buffer (Fail-Closed)

    /// Keeps a tiny `-0.45s` RAM-only pre-roll ring while the viewfinder is open.
    /// Purges instantaneously when Privacy Lock, Ghost Mode, or Private Shutter is active.
    func updatePreRoll(camera: YapCameraController, isPrivateShutter: Bool, isActive: Bool) {
        let allowed = isActive && YapPreRollMomentStackPolicy.mayBufferInRAM(
            isPrivacyLocked: visual.isLockedNow(),
            isGhostNearby: visual.isGhostNearby,
            isPrivateShutter: isPrivateShutter
        )
        guard allowed else {
            preRoll.purge()
            if preRollDepth != 0 { preRollDepth = 0 }
            return
        }
        preRoll.setAllowed(true)
        preRoll.start(
            camera.frames,
            mayBuffer: {
                YapSharedStore.shared.isPrivacyLockConfirmedOff() && !isPrivateShutter
            },
            onDepthChange: { [weak self] depth in
                Task { @MainActor in
                    let scaled = min(3, depth)
                    if self?.preRollDepth != scaled { self?.preRollDepth = scaled }
                }
            }
        )
    }

    func purgePreRoll() {
        preRoll.purge()
        preRollSnapshot = []
        if preRollDepth != 0 { preRollDepth = 0 }
    }

    // MARK: The Shutter

    /// The camera has taken the photo on. Captures any RAM pre-roll snapshot + post-shutter frames.
    func shutterWasPressed(_ camera: YapCameraController, keepsFrames: Bool) {
        let angle = camera.captureRotationAngle() ?? camera.previewOrientation.angle
        let snapped = keepsFrames && YapPreRollMomentStackPolicy.mayBufferInRAM(
            isPrivacyLocked: visual.isLockedNow(),
            isGhostNearby: visual.isGhostNearby,
            isPrivateShutter: false
        ) ? preRoll.snapshotAndClear(at: ProcessInfo.processInfo.systemUptime, angle: angle) : []
        clear()
        guard keepsFrames, !visual.isLockedNow() else { return }
        preRollSnapshot = snapped
        frames.begin(camera.frames, angle: angle)
    }

    /// The photo is kept, and its pill is up.
    func show(for moment: YapVisualMoment, takenAt date: Date, page: YapCameraUnderstandingPolicy.PageOffer?, roomName: String? = nil) {
        guard !moment.isLocked, !visual.isLockedNow() else { return clear() }
        momentID = moment.id
        shutter = date
        self.page = page
        bindAmbientRoomContext(roomName, to: moment)
        lookAfter(moment)
        YapTableSwapDesk.shared.took(moment)
        subscription = visual.app?.$turns.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.listen() }
        ticking?.cancel()
        ticking = Task { [weak self] in
            // The words are made out a little after they were said, and Ghost Mode may be being looked into.
            while !Task.isCancelled {
                self?.listen()
                guard await YapPolling.pause(0.6) else { return }
            }
        }
    }

    /// Binds local-only room/Space context into the moment's searchable `YapSnapContext` when open.
    private func bindAmbientRoomContext(_ roomName: String?, to moment: YapVisualMoment) {
        guard let room = roomName?.trimmingCharacters(in: .whitespacesAndNewlines), !room.isEmpty else { return }
        let gate = YapCameraWordsGate(isPrivacyLocked: visual.isLockedNow(), isPhotoLocked: moment.isLocked, isGhostNearby: visual.isGhostNearby)
        guard gate.isOpen else { return }
        visual.setAmbientTopic(moment.id, room)
    }

    /// The pill is gone, the photo is locked, or Privacy Lock came on. No frame is left either.
    func clear() {
        frames.drop()
        ticking?.cancel()
        subscription = nil
        momentID = nil
        afterFile = nil
        takeFiles = [:]
        preRollSnapshot = []
        if words != nil { words = nil }
        if isCaptioned { isCaptioned = false }
        if after != nil { after = nil }
        if !momentTakes.isEmpty { momentTakes = [] }
        if page != nil { page = nil }
        if swapWith != nil { swapWith = nil }
    }

    private var moment: YapVisualMoment? { visual.moment(momentID) }

    // MARK: Words

    private func listen() {
        guard let app = visual.app, let moment, !moment.isLocked else { return clear() }
        let gate = YapCameraWordsGate(isPrivacyLocked: visual.isLockedNow(), isPhotoLocked: moment.isLocked, isGhostNearby: visual.isGhostNearby)
        guard gate.isOpen else {
            if words != nil { words = nil }
            return
        }
        let swap = YapTableSwapDesk.shared.partner(for: moment.id)
        if swapWith != swap { swapWith = swap }
        // A caption the user gave it is not offered another.
        guard !isCaptioned, moment.trimmedCaption == nil else { return }
        let isQuarantined: (Date) -> Bool = { app.speechService.isQuarantined($0) }
        let since = app.turns.filter { $0.timestamp >= shutter.addingTimeInterval(-YapPhotoBackPolicy.before) }
        for turn in since where !isQuarantined(turn.timestamp) && turn.duplicateOfTurnID == nil {
            let offset = turn.timestamp.timeIntervalSince(shutter)
            if let caption = YapTalkToItPolicy.caption(from: turn.text, offset: offset, gate: gate) {
                return set(.saidToIt(caption, turn: turn.id))
            }
        }
        guard let sentence = YapPhotoBackPolicy.sentence(for: shutter, turns: since, gate: gate, isQuarantined: isQuarantined),
              let turn = since.first(where: { $0.text.contains(sentence.trimmingCharacters(in: CharacterSet(charactersIn: "…"))) || YapPhotoBackPolicy.quotes($0, sentence) }) else {
            if words != nil { words = nil }
            return
        }
        set(.sentence(sentence, turn: turn.id))
    }

    private func set(_ next: Words) { if words != next { words = next } }

    /// The words were tapped: they are the photo's caption.
    func takeWords() {
        guard let words, let moment, !visual.isLockedNow(), !visual.isGhostNearby else { return }
        visual.setCaption(moment.id, words.text, madeOf: words.turn)
        if case .saidToIt(let text, let turn) = words, let said = visual.app?.turns.first(where: { $0.id == turn })?.timestamp { visual.reel?.said(text, at: said) }
        isCaptioned = true
        YapHaptics.success()
        AccessibilityNotification.Announcement("Caption added").post()
    }

    // MARK: The One After & Multi-Version Pre-Roll / Post-Roll Stack

    private func lookAfter(_ moment: YapVisualMoment) {
        guard !moment.isVideo, moment.page == nil, let photo = visual.store.visualMomentImageData(for: moment) else { return frames.drop() }
        let id = moment.id, start = shutter
        let preFrames = preRollSnapshot
        preRollSnapshot = []
        Task { [weak self] in
            // Until the last of them is in.
            guard await YapPolling.pause(YapOneAfterPolicy.window), let self, self.momentID == id else { return }
            let postFrames = self.frames.take()
            guard (!postFrames.isEmpty || !preFrames.isEmpty), !self.visual.isLockedNow() else { return }
            let ghost = self.visual.isGhostNearby
            let laughed = self.visual.app?.turns.contains {
                $0.soundTags.contains(.laughter) && abs($0.timestamp.timeIntervalSince(start)) < 3
            } ?? false

            struct EvaluatedResult: Sendable {
                let bestAfter: Data?
                let primaryThumb: Data
                let alternates: [(id: UUID, offset: TimeInterval, file: Data)]
            }

            let evaluated = await Task.detached(priority: .utility) { () -> EvaluatedResult? in
                guard YapSharedStore.shared.isPrivacyLockConfirmedOff(),
                      let primaryCG = YapVisualImageProcessor.decode(photo, maxPixel: 960) else { return nil }
                let beforeFaces = YapCameraVision.faceQualities(in: primaryCG) ?? []
                let primaryQuality: Double = beforeFaces.isEmpty ? 0.65 : (beforeFaces.min() ?? 0.5) * 0.7 + (beforeFaces.reduce(0, +) / Double(beforeFaces.count)) * 0.3

                // 1. Legacy best single post-shutter frame ("The One After")
                var bestAfter: Data?
                if !beforeFaces.isEmpty && !postFrames.isEmpty {
                    let looked = postFrames.map { frame in
                        YapOneAfterPolicy.Frame(
                            offset: frame.offset,
                            faceQualities: YapVisualImageProcessor.decode(frame.file, maxPixel: 960).flatMap(YapCameraVision.faceQualities) ?? [],
                            hasLaughter: laughed
                        )
                    }
                    let place = YapOneAfterPolicy.choice(
                        photo: beforeFaces,
                        frames: looked,
                        isPrivacyLocked: !YapSharedStore.shared.isPrivacyLockConfirmedOff()
                    )
                    bestAfter = place.map { postFrames[$0].file }
                }

                // 2. Multi-version Pre-Roll + Post-Roll Moment Stack (keeps primary + all good distinct takes)
                var candidateList: [YapPreRollMomentStackPolicy.Candidate] = []
                var filesByID: [UUID: Data] = [:]

                let context = CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: true])
                for pre in preFrames {
                    // Made into pictures here, the lock read again for each.
                    guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return nil }
                    guard let file = pre.file(in: context) else { continue }
                    let cid = UUID()
                    let faces = YapVisualImageProcessor.decode(file, maxPixel: 640).flatMap(YapCameraVision.faceQualities) ?? []
                    let q: Double = faces.isEmpty ? 0.68 : (faces.min() ?? 0.5) * 0.7 + (faces.reduce(0, +) / Double(faces.count)) * 0.3
                    candidateList.append(.init(id: cid, offset: pre.offset, quality: q, faceCount: faces.count, hasLaughter: laughed))
                    filesByID[cid] = file
                }
                for post in postFrames {
                    let cid = UUID()
                    let faces = YapVisualImageProcessor.decode(post.file, maxPixel: 640).flatMap(YapCameraVision.faceQualities) ?? []
                    let q: Double = faces.isEmpty ? 0.68 : (faces.min() ?? 0.5) * 0.7 + (faces.reduce(0, +) / Double(faces.count)) * 0.3
                    candidateList.append(.init(id: cid, offset: post.offset, quality: q, faceCount: faces.count, hasLaughter: laughed))
                    filesByID[cid] = post.file
                }

                let selected = YapPreRollMomentStackPolicy.selectAlternates(
                    primaryQuality: primaryQuality,
                    primaryFaceCount: beforeFaces.count,
                    candidates: candidateList,
                    isPrivacyLocked: !YapSharedStore.shared.isPrivacyLockConfirmedOff(),
                    isGhostNearby: ghost
                )
                let alternates = selected.compactMap { c -> (id: UUID, offset: TimeInterval, file: Data)? in
                    guard let file = filesByID[c.id] else { return nil }
                    return (c.id, c.offset, file)
                }
                return EvaluatedResult(bestAfter: bestAfter, primaryThumb: photo, alternates: alternates)
            }.value

            guard let evaluated, self.momentID == id, !self.visual.isLockedNow() else { return }
            if let bestAfter = evaluated.bestAfter {
                self.afterFile = bestAfter
                self.after = YapVisualImageProcessor.decode(bestAfter, maxPixel: 320).map { UIImage(cgImage: $0) }
            }
            if !evaluated.alternates.isEmpty {
                var takes: [MomentTake] = []
                var files: [UUID: Data] = [:]
                for alt in evaluated.alternates where alt.offset < 0 {
                    if let img = YapVisualImageProcessor.decode(alt.file, maxPixel: 240).map({ UIImage(cgImage: $0) }) {
                        takes.append(MomentTake(id: alt.id, offset: alt.offset, thumbnail: img, isPrimary: false, isSaved: false))
                        files[alt.id] = alt.file
                    }
                }
                if let primaryImg = YapVisualImageProcessor.decode(evaluated.primaryThumb, maxPixel: 240).map({ UIImage(cgImage: $0) }) {
                    takes.append(MomentTake(id: id, offset: 0, thumbnail: primaryImg, isPrimary: true, isSaved: true))
                }
                for alt in evaluated.alternates where alt.offset > 0 {
                    if let img = YapVisualImageProcessor.decode(alt.file, maxPixel: 240).map({ UIImage(cgImage: $0) }) {
                        takes.append(MomentTake(id: alt.id, offset: alt.offset, thumbnail: img, isPrimary: false, isSaved: false))
                        files[alt.id] = alt.file
                    }
                }
                if takes.count > 1 {
                    self.takeFiles = files
                    self.momentTakes = takes
                }
            }
        }
    }

    /// Saves a single alternate take alongside the original shutter photo (never overwrites the original!).
    func keepTake(_ takeID: UUID) async -> Bool {
        guard !visual.isLockedNow(), let file = takeFiles[takeID], let moment else { return false }
        guard let index = momentTakes.firstIndex(where: { $0.id == takeID }), !momentTakes[index].isSaved else { return false }
        let takeOffset = momentTakes[index].offset
        let saved = await visual.capture(
            photoData: file,
            kind: moment.kind,
            capturedAt: moment.capturedAt.addingTimeInterval(takeOffset),
            look: .unattested,
            session: moment.cameraSessionID,
            locks: moment.isLocked,
            checksPaper: false
        )
        guard saved != nil else { return false }
        if let idx = momentTakes.firstIndex(where: { $0.id == takeID }) {
            momentTakes[idx].isSaved = true
        }
        YapHaptics.cameraCue(.preRollMomentRipple)
        return true
    }

    /// Saves all unsaved good versions from the Pre-Roll / Post-Roll stack beside the original shutter photo.
    func keepAllTakes() async -> Int {
        guard !visual.isLockedNow() else { return 0 }
        let unsaved = momentTakes.filter { !$0.isSaved && !$0.isPrimary }.map(\.id)
        var count = 0
        for tid in unsaved {
            if await keepTake(tid) { count += 1 }
        }
        return count
    }

    /// The one after takes the photo's place.
    func takeAfter(undoFor seconds: TimeInterval) async -> YapVisualMoment? {
        guard let file = afterFile, let moment else { return nil }
        afterFile = nil
        after = nil
        return await visual.replace(moment, with: file, flattensPage: false, undoFor: seconds)
    }

    func dropPage() { page = nil }
}

extension YapPhotoBackPolicy {
    /// Whether a sentence is the beginning of what was said in a turn.
    static func quotes(_ turn: YapTranscriptTurn, _ sentence: String) -> Bool {
        let words = turn.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.hasPrefix(sentence.trimmingCharacters(in: CharacterSet(charactersIn: "…")))
    }
}

/// The frames of the second and a half after the shutter. In memory, a few of them, and gone once one is chosen or
/// none is. There are never any from before it.
private final class YapAfterFrames: @unchecked Sendable {
    struct Frame: Sendable {
        let offset: TimeInterval
        let file: Data
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.yap-dictate.ios.camera.after", qos: .utility)
    private var kept: [Frame] = []
    private var generation = 0
    private weak var tap: YapCameraFrameTap?
    private lazy var context = CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: true])
    private static let key = "one-after"

    func begin(_ frames: YapCameraFrameTap, angle: CGFloat) {
        drop()
        let pressed = ProcessInfo.processInfo.systemUptime
        let mine = lock.withLock { () -> Int in
            tap = frames
            return generation
        }
        let spacing = YapOneAfterPolicy.window / Double(YapOneAfterPolicy.maximumFrames)
        frames.listen(Self.key) { [weak self, weak frames] sample in
            guard let self, let frame = CMSampleBufferGetImageBuffer(sample) else { return }
            let offset = ProcessInfo.processInfo.systemUptime - pressed
            guard offset <= YapOneAfterPolicy.window else {
                frames?.listen(Self.key, nil)
                return
            }
            let isDue = self.lock.withLock {
                self.generation == mine && !self.isBusy && offset - (self.kept.last?.offset ?? 0) >= spacing * 0.9
                    && YapOneAfterPolicy.accepts(offset: offset, kept: self.kept.count)
            }
            guard isDue else { return }
            self.lock.withLock { self.isBusy = true }
            nonisolated(unsafe) let picture = frame
            self.queue.async {
                defer { self.lock.withLock { self.isBusy = false } }
                guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return self.drop() }
                let file: Data? = autoreleasepool {
                    let image = CIImage(cvPixelBuffer: picture).yapTurned(clockwise: angle)
                    return self.context.createCGImage(image, from: image.extent).flatMap { YapVisualImageProcessor.jpegData($0, quality: 0.92) }
                }
                guard let file else { return }
                self.lock.withLock { if self.generation == mine { self.kept.append(Frame(offset: offset, file: file)) } }
            }
        }
    }

    private var isBusy = false

    func take() -> [Frame] {
        let frames = lock.withLock { kept }
        drop()
        return frames
    }

    func drop() {
        let tap = lock.withLock { () -> YapCameraFrameTap? in
            generation += 1
            kept = []
            defer { self.tap = nil }
            return self.tap
        }
        tap?.listen(Self.key, nil)
    }
}

/// Tiny `-0.45 s` RAM-only pre-roll ring buffer active while the live viewfinder is open.
/// Never touches disk while previewing and purges instantaneously on Privacy Lock, Ghost Mode, or stop.
///
/// It keeps the frames as the camera gave them, each copied into a buffer of its own that is used again: the camera
/// wants its own back. They are made into pictures after the shutter, and only those of them that are left then: as
/// they come that would be eight JPEGs a second for as long as the camera is open, and nearly all of them for nothing.
private final class YapPreRollRing: @unchecked Sendable {
    /// One frame from before the shutter, not worked on yet.
    struct Frame: @unchecked Sendable {
        let offset: TimeInterval
        fileprivate let picture: CVPixelBuffer
        /// Clockwise, to be upright.
        let angle: CGFloat

        /// The picture as a file. Takes a while: never on the main thread.
        func file(in context: CIContext) -> Data? {
            autoreleasepool {
                let image = CIImage(cvPixelBuffer: picture).yapTurned(clockwise: angle)
                return context.createCGImage(image, from: image.extent).flatMap { YapVisualImageProcessor.jpegData($0, quality: 0.88) }
            }
        }
    }

    /// How far two frames are apart.
    private static let spacing: TimeInterval = 0.13
    private static let key = "pre-roll-ring"

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.yap-dictate.ios.camera.preroll", qos: .utility)
    private var entries: [(timestamp: TimeInterval, value: CVPixelBuffer)] = []
    private var generation = 0
    private var isBusy = false
    private var isAllowed = false
    private var lastCapturedAt: TimeInterval = 0
    private weak var tap: YapCameraFrameTap?
    // Only touched on `queue`.
    private var copier: VTPixelTransferSession?
    private var pool: (buffers: CVPixelBufferPool, width: Int, height: Int, format: OSType)?

    func setAllowed(_ allowed: Bool) {
        lock.withLock { isAllowed = allowed }
    }

    func start(
        _ frames: YapCameraFrameTap,
        mayBuffer: @escaping @Sendable () -> Bool,
        onDepthChange: @escaping @Sendable (Int) -> Void
    ) {
        let alreadyActive = lock.withLock { tap === frames }
        if alreadyActive { return }
        purge()
        let mine = lock.withLock { () -> Int in
            isAllowed = true
            tap = frames
            return generation
        }
        frames.listen(Self.key) { [weak self] sample in
            guard let self, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let isDue = self.lock.withLock { () -> Bool in
                guard self.isAllowed, self.generation == mine, !self.isBusy, now - self.lastCapturedAt >= Self.spacing else { return false }
                self.isBusy = true
                self.lastCapturedAt = now
                return true
            }
            guard isDue else { return }
            nonisolated(unsafe) let picture = buffer
            self.queue.async {
                defer { self.lock.withLock { self.isBusy = false } }
                // The lock is read before anything is made of the frame, and again before it is kept.
                guard mayBuffer() else {
                    self.purge()
                    return onDepthChange(0)
                }
                guard let copy = self.copy(of: picture) else { return }
                guard mayBuffer() else {
                    self.purge()
                    return onDepthChange(0)
                }
                let depth = self.lock.withLock { () -> Int? in
                    guard self.isAllowed, self.generation == mine else { return nil }
                    self.entries = YapPreRollMomentStackPolicy.prunePreRoll(
                        self.entries + [(timestamp: now, value: copy)], now: now, mayBuffer: true)
                    return self.entries.count
                }
                if let depth { onDepthChange(depth) }
            }
        }
    }

    /// - Parameter angle: how a photo taken now is turned to be upright.
    func snapshotAndClear(at shutterUptime: TimeInterval, angle: CGFloat) -> [Frame] {
        let items = lock.withLock { () -> [(timestamp: TimeInterval, value: CVPixelBuffer)] in
            defer { entries = [] }
            return isAllowed ? YapPreRollMomentStackPolicy.prunePreRoll(entries, now: shutterUptime, mayBuffer: true) : []
        }
        return items.map { Frame(offset: $0.timestamp - shutterUptime, picture: $0.value, angle: angle) }
    }

    func purge() {
        let currentTap = lock.withLock { () -> YapCameraFrameTap? in
            isAllowed = false
            generation += 1
            entries = []
            lastCapturedAt = 0
            defer { tap = nil }
            return tap
        }
        currentTap?.listen(Self.key, nil)
        // And the buffers they were in.
        queue.async { self.pool = nil }
    }

    /// On `queue`.
    private func copy(of frame: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(frame), height = CVPixelBufferGetHeight(frame), format = CVPixelBufferGetPixelFormatType(frame)
        if copier == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &copier) }
        if pool.map({ $0.width != width || $0.height != height || $0.format != format }) ?? true {
            var made: CVPixelBufferPool?
            let kind: [CFString: Any] = [
                kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height, kCVPixelBufferPixelFormatTypeKey: format,
                kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()
            ]
            CVPixelBufferPoolCreate(nil, nil, kind as CFDictionary, &made)
            pool = made.map { ($0, width, height, format) }
        }
        guard let copier, let pool else { return nil }
        var copy: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool.buffers, &copy) == kCVReturnSuccess, let copy,
              VTPixelTransferSessionTransferImage(copier, from: frame, to: copy) == noErr else { return nil }
        // Its colours are said beside it.
        CVBufferPropagateAttachments(frame, copy)
        return copy
    }
}

// MARK: - The Other Side of the Table

/// A photo for a photo, between two who sit at one table. The others hear that a photo was taken, and when. Which
/// one goes, and that it goes, is said for each by whoever took it.
@MainActor
final class YapTableSwapDesk {
    static let shared = YapTableSwapDesk()

    private weak var app: YapAppModel?
    private var mine: [UUID: YapTableSwap.Shot] = [:]
    /// By the name a photo has at the table, which is not the one it has here.
    private var photos: [UUID: UUID] = [:]
    private var theirs: [UUID: YapTableSwap.Shot] = [:]
    private var swaps: [UUID: YapTableSwap] = [:]
    var onSwapped: (String) -> Void = { _ in }

    private var session: YapTableSession? { app?.spaces.table.session }
    private var visual: YapVisualCaptureService { .shared }

    func attach(to app: YapAppModel) {
        guard self.app !== app else { return }
        self.app = app
        let session = app.spaces.table.session
        session.onSnapped = { [weak self] photo, author, date in
            MainActor.assumeIsolated { self?.heard(photo, author, date) }
        }
        session.onSwapOffered = { [weak self] mine, theirs in
            MainActor.assumeIsolated { self?.offered(mine, theirs) }
        }
        session.onSwapped = { [weak self] photo, _ in
            MainActor.assumeIsolated { self?.received(photo) }
        }
    }

    private func settle() {
        guard let session, session.isSeated, !visual.isLockedNow() else {
            (mine, photos, theirs, swaps) = ([:], [:], [:], [:])
            return
        }
    }

    /// Something was taken here.
    func took(_ moment: YapVisualMoment) {
        settle()
        guard let session, session.isSeated, let table = session.id, let me = session.myID, !moment.isLocked, !moment.isVideo else { return }
        let name = UUID()
        photos[name] = moment.id
        mine[name] = YapTableSwap.Shot(id: moment.id, table: table, seat: Data(me.utf8), takenAt: moment.capturedAt)
        session.snapped(name, at: moment.capturedAt)
    }

    private func heard(_ photo: UUID, _ author: String, _ date: Date) {
        settle()
        guard let table = session?.id else { return }
        theirs[photo] = YapTableSwap.Shot(id: photo, table: table, seat: Data(author.utf8), takenAt: date)
    }

    private func name(of moment: UUID) -> UUID? { photos.first { $0.value == moment }?.key }

    private func swap(for name: UUID) -> YapTableSwap? {
        if let known = swaps[name] { return known }
        guard let shot = mine[name], let moment = visual.moment(shot.id) else { return nil }
        return YapTableSwap.offer(for: shot, among: Array(theirs.values), isPrivacyLocked: visual.isLockedNow(), isPhotoLocked: moment.isLocked)
    }

    /// The first name of whoever took one at the same time, for the key.
    func partner(for moment: UUID) -> String? {
        settle()
        guard let name = name(of: moment), let swap = swap(for: name), !swap.isMineApproved,
              let author = String(data: swap.theirs.seat, encoding: .utf8), let seats = session?.seats else { return nil }
        guard let seat = seats.first(where: { $0.id == author && $0.state == .here }) else { return nil }
        return YapSpaceWords.firstNames([seat.name])
    }

    /// The user gives this photo for theirs. Asked at the door first, as for every photo that goes.
    func approve(_ moment: YapVisualMoment, from presenter: () -> UIViewController?) async -> Bool {
        guard let name = name(of: moment.id), var swap = swap(for: name) else { return false }
        guard let ready = await YapPhotoDoor.shared.ask([moment], from: presenter), !ready.isEmpty, !visual.isLockedNow() else { return false }
        swap.approveMine()
        swaps[name] = swap
        session?.offerSwap(mine: name, theirs: swap.theirs.id)
        send(name)
        return true
    }

    private func offered(_ name: UUID, _ photo: UUID) {
        guard var swap = swap(for: name), swap.theirs.id == photo || swaps[name] == nil else { return }
        if swap.theirs.id != photo {
            guard let shot = mine[name], let other = theirs[photo], let next = YapTableSwap(mine: shot, theirs: other) else { return }
            swap = next
        }
        swap.theyApproved()
        swaps[name] = swap
        send(name)
    }

    /// Goes once both have said so, and only as it is by now.
    private func send(_ name: UUID) {
        guard let swap = swaps[name], let session else { return }
        let moment = visual.moment(swap.mine.id)
        guard swap.sendsMine(moment: moment, isPrivacyLocked: visual.isLockedNow(), isGhostNearby: visual.isGhostNearby), let moment,
              let data = visual.store.visualMomentImageData(for: moment) else { return }
        Task { [weak self] in
            let copy = await Task.detached(priority: .userInitiated) { YapSpacePicture.displayCopy(data) }.value
            guard let self, let copy,
                  swap.sendsMine(moment: self.visual.moment(moment.id), isPrivacyLocked: self.visual.isLockedNow(), isGhostNearby: self.visual.isGhostNearby) else { return }
            try? session.swap(mine: name, theirs: swap.theirs.id, jpeg: copy, takenAt: moment.capturedAt)
        }
    }

    private func received(_ photo: YapTablePhoto) {
        guard !visual.isLockedNow(), let seat = session?.seats.first(where: { $0.id == photo.author }) else { return }
        let name = seat.name
        Task { [weak self] in
            guard let self, await self.visual.capture(
                photoData: photo.jpeg, kind: .ambientPhoto, capturedAt: photo.takenAt, look: .unattested, isFromLibrary: true, sharedBy: name) != nil else { return }
            self.onSwapped(YapSpaceWords.firstNames([name]))
        }
    }
}
