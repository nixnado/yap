import ARKit
import AVFoundation
import Combine
import CoreImage
import CoreMotion
import SwiftUI
import UIKit
import YapCore
import YapSpaces
import YapVision

// What the camera makes of the scene while it is open: whether the page in it is private, which room this is,
// whether a photo was taken from here before, whether something is held close, and how the iPhone is turned. What
// follows from any of it is decided in YapCore (`YapCameraUnderstandingPolicy` and beside it), where it is tested.
//
// It looks at one frame at a time, small, and lets go of it at once. Words are matched and forgotten; they are
// neither kept nor logged. All of Vision here is on the CPU or the GPU. The saved Privacy Lock is read before every
// look and again before anything is made of it.

@MainActor
final class YapCameraSense: ObservableObject {
    @Published private(set) var understanding = YapCameraUnderstanding.nothing
    /// What the shutter shows. It stands still while a finger is on it.
    @Published private(set) var shutter = YapCameraShutterShape.circle
    /// Something is held close, and is lifted out of the photo as it is taken.
    @Published private(set) var isPickingUp = false
    /// The lens is focused on something near, and there is little light: for the scene's name at the top. Looked at
    /// here a few times a second, and only said when it changes.
    @Published private(set) var isFocusedClose = false
    @Published private(set) var isDark = false
    @Published private(set) var byHand = YapCameraByHand()

    /// The photo that was taken from here before.
    private(set) var earlier: YapSameWindowPolicy.Match?
    /// The Space of the user's that this is.
    private(set) var room: (id: String, name: String)?
    /// Where this is, for the photo that is taken here (`YapPhotoPlace.token`).
    private(set) var placeToken: String?

    /// The scene as whoever has the camera sees it: whether something nearby is in Ghost Mode, a page, a code.
    var scene = YapCameraScene() { didSet { if scene != oldValue { settle() } } }

    private weak var camera: YapCameraController?
    private weak var spaces: YapSpacesModel?
    private var latch = YapCameraShutterLatch()
    private var paper = YapSensitivePaperWatch()
    private var pickUp = YapPickItUpDetector()
    private var sweep = YapRoomSweepDetector()
    private var still = YapDarkAndStillDetector()
    private var isRoomOffered = false
    private var isLookingClosely = false
    private var pageSince: TimeInterval?
    private var pageGoneSince: TimeInterval?
    private var lastRead: TimeInterval = 0
    private var lastPrint: TimeInterval = 0
    private var lastGhostSync: TimeInterval = 0
    private var lastKnownGhost = false
    private var timer: Timer?
    private let motion = CMMotionManager()
    private var turn = 0.0
    private var generation = 0
    private let look = Look()
    private static let frameKey = "sense"
    private static let hasLiDAR = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var isLocked: Bool { !YapSharedStore.shared.isPrivacyLockConfirmedOff() }

    // MARK: Beginning and Ending

    func begin(_ camera: YapCameraController, spaces: YapSpacesModel) {
        guard timer == nil, !isLocked else { return }
        self.camera = camera
        self.spaces = spaces
        look.isLocked = { !YapSharedStore.shared.isPrivacyLockConfirmedOff() }
        camera.frames.listen(Self.frameKey) { [look] in look.see($0) }
        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 0.25
            motion.startDeviceMotionUpdates()
        }
        YapTraceService.shared.fetchCurrentPlaceTokensIfAuthorized { [weak self] in self?.placeToken = $0?.first }
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Something is over the viewfinder, a clip runs, or the camera is closed. What is known of the place stays until
    /// `forget`.
    func pause() {
        timer?.invalidate()
        timer = nil
        motion.stopDeviceMotionUpdates()
        camera?.frames.listen(Self.frameKey, nil)
        generation += 1
        pageSince = nil
        pickUp.reset()
        if isPickingUp { isPickingUp = false }
    }

    /// Privacy Lock came on, or the camera is closed. Nothing of what was seen is left.
    func forget() {
        pause()
        look.forget()
        (earlier, room, placeToken) = (nil, nil, nil)
        (paper, sweep, still) = (YapSensitivePaperWatch(), YapRoomSweepDetector(), YapDarkAndStillDetector())
        isRoomOffered = false
        if isFocusedClose { isFocusedClose = false }
        if isDark { isDark = false }
        byHand = YapCameraByHand()
        latch.reset()
        shutter = .circle
        scene = YapCameraScene()
        understanding = .nothing
    }

    // MARK: The User's Word

    func setMode(_ mode: YapCameraByHand.Mode) {
        byHand.mode = mode
        settle()
    }

    /// The line was tapped.
    func refuse(_ tap: YapCameraStatusLine.Tap) {
        switch tap {
        case .refuseLock: byHand.refusesLock = true
        case .takePageAsItIs: byHand.keepsPageAsItIs = true
        case .keepRoom: isRoomOffered = false
        case .openRoom, .startLongExposure: break
        }
        settle()
    }

    /// The user has said that this paper is not to be locked.
    var refusesLock: Bool { byHand.refusesLock }

    // MARK: The Press

    /// What the photo gets is what the shutter shows now.
    func press() -> YapCameraShutterShape { latch.press() }

    func release() { if latch.release() { showShape() } }

    // MARK: Now and Then

    private func tick() {
        guard let camera, camera.isOperable, !camera.isRecording, camera.exposure == nil else { return }
        guard !isLocked else { return forget() }
        let now = Self.now
        var needsSettle = false
        if watchPage(camera.hasPage, now) { needsSettle = true }
        let lens = camera.lensPosition, iso = camera.isoFraction ?? 0
        // Further off to stop being it, or the name would come and go.
        let isClose = (lens ?? 1) < (isFocusedClose ? 0.28 : 0.22), hasLittleLight = iso >= (isDark ? 0.62 : 0.72)
        if isFocusedClose != isClose { isFocusedClose = isClose }
        if isDark != hasLittleLight { isDark = hasLittleLight }
        // Not the user's own turning of it.
        if pickUp.see(lens: camera.isFocusedByHand ? nil : lens, at: now) {
            isPickingUp = pickUp.isHolding
            if isPickingUp { YapHaptics.selection() }
        }
        if let sample = motion.deviceMotion {
            let rate = sample.rotationRate, up = sample.gravity
            // Round the upright, however the iPhone is held.
            turn = rate.x * up.x + rate.y * up.y + rate.z * up.z
            let whole = (rate.x * rate.x + rate.y * rate.y + rate.z * rate.z).squareRoot()
            if sweep.see(turn: turn, at: now, hasLiDAR: Self.hasLiDAR, isKnownRoom: room != nil, isPrivacyLocked: false) {
                isRoomOffered = true
                needsSettle = true
            }
            if let part = camera.isoFraction, still.see(isoFraction: part, turn: whole, at: now) {
                needsSettle = true
            }
        }
        if now - lastGhostSync >= 0.7 {
            lastGhostSync = now
            let ghostNow = YapVisualCaptureService.shared.isGhostNearby
            if ghostNow != lastKnownGhost {
                lastKnownGhost = ghostNow
                needsSettle = true
            }
        }
        if needsSettle { settle(lockConfirmedOff: true) }
        if now - lastPrint >= 3, !camera.hasPage, wantsPlaces { comparePlaces(now) }
    }

    /// There is something to compare this place with. Without Spaces and without earlier photos nothing is looked at.
    private var wantsPlaces: Bool {
        if spaces?.contents.rooms.isEmpty == false { return true }
        return placeToken != nil && YapVisualCaptureService.shared.moments.contains { $0.place != nil }
    }

    // MARK: Paper That Locks Itself

    @discardableResult
    private func watchPage(_ hasPage: Bool, _ now: TimeInterval) -> Bool {
        guard hasPage else {
            pageSince = nil
            // A hand over the page takes its edge away for a moment.
            if pageGoneSince == nil { pageGoneSince = now }
            if let gone = pageGoneSince, now - gone > 0.8, paper.isSensitive || byHand != YapCameraByHand(mode: byHand.mode) {
                paper.pageLeft()
                byHand.paperLeft()
                return true
            }
            return false
        }
        pageGoneSince = nil
        if pageSince == nil { pageSince = now }
        guard let pageSince, now - pageSince >= YapSensitivePaperPolicy.settleTime, now - lastRead >= YapSensitivePaperPolicy.interval,
              !isLookingClosely, let camera else { return false }
        lastRead = now
        isLookingClosely = true
        let started = generation
        look.read(angle: camera.previewOrientation.angle) { [weak self] found in
            Task { @MainActor in
                guard let self else { return }
                self.isLookingClosely = false
                guard self.generation == started, let found, !self.isLocked else { return }
                self.paper.see(isSensitive: found)
                self.settle()
            }
        }
        return false
    }

    // MARK: Which Place This Is

    private func comparePlaces(_ now: TimeInterval) {
        lastPrint = now
        let started = generation
        look.fingerprint(angle: camera?.previewOrientation.angle ?? 0) { [weak self] vector in
            Task { @MainActor in
                guard let self, let vector, self.generation == started, !self.isLocked else { return }
                self.compare(vector)
            }
        }
    }

    private func compare(_ vector: [Float]) {
        guard let unit = YapSpaceSignature.unitNormalize(vector) else { return }
        var found: (id: String, name: String)?
        if let spaces, !spaces.isLocked {
            let near = spaces.allSignatures().compactMap { id, signature in signature.minVisualDistance(to: unit).map { (id, $0) } }
                .filter { $0.1 <= YapSpaceSignature.matchThreshold }.min { $0.1 < $1.1 }
            found = near.flatMap { near in spaces.contents.rooms.first { $0.id == near.0 }.map { ($0.id, $0.space.name) } }
        }
        room = found
        if let token = placeToken {
            let tokens = Set(YapTraceService.shared.currentPlaceTokens ?? []).union([token])
            earlier = YapSameWindowPolicy.match(
                tokens: tokens, now: Date(), moments: YapVisualCaptureService.shared.moments, isPrivacyLocked: isLocked
            ) { YapSpaceSignature.cosineDistance(unit, to: $0.fingerprint).map(Double.init) }
        } else {
            earlier = nil
        }
        settle()
    }

    /// For a photo that was just taken, away from the main thread.
    nonisolated static func fingerprint(of photo: Data) -> Data? {
        YapVisualImageProcessor.decode(photo, maxPixel: 384).flatMap(YapCameraVision.fingerprint).flatMap(YapSpaceSignature.pack)
    }

    // MARK: What Is Shown

    /// What the lens watcher says, which has its own time.
    var lensHint: String? { didSet { if lensHint != oldValue { settle() } } }
    /// A long exposure is chosen already, or cannot be taken.
    var mayOfferLongExposure = false

    private func settle(lockConfirmedOff: Bool = false) {
        var seen = scene
        seen.isPrivacyLocked = scene.isPrivacyLocked || (lockConfirmedOff ? false : isLocked)
        // Also when it was switched on from Control Center, which nobody here is told of.
        let ghostNow = YapVisualCaptureService.shared.isGhostNearby
        lastKnownGhost = ghostNow
        seen.isGhostNearby = scene.isGhostNearby || ghostNow
        seen.hasSensitivePaper = paper.isSensitive
        seen.knownRoom = room?.name
        seen.remarks = [
            isRoomOffered && room == nil ? .keepRoom : nil, earlier.map { .sameWindow(YapSameWindowPolicy.line(for: $0, now: Date())) },
            still.isDarkAndStill && mayOfferLongExposure ? .longExposure : nil, lensHint.map { .wipeLens($0) }
        ].compactMap { $0 }
        let next = YapCameraUnderstandingPolicy.understanding(of: seen, byHand: byHand)
        if next != understanding { understanding = next }
        if latch.see(next.shutter) { showShape() }
    }

    /// One soft tick, and VoiceOver is told what the shutter does now.
    private func showShape() {
        shutter = latch.shape
        YapHaptics.selection()
        AccessibilityNotification.Announcement(shutter.spoken).post()
    }
}

// MARK: - Looking

/// The last frame, and what is looked at in it. One look at a time.
private final class Look: @unchecked Sendable {
    var isLocked: @Sendable () -> Bool = { true }

    private let queue = DispatchQueue(label: "com.yap-dictate.ios.camera.sense", qos: .utility)
    private let lock = NSLock()
    /// What the next frame is wanted for.
    private var wants: [(CVPixelBuffer) -> Void] = []
    /// Only touched on `queue`.
    private lazy var context = CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: true])

    /// On the camera's queue. Nothing is done with a frame that nobody waits for.
    func see(_ sample: CMSampleBuffer) {
        let waiting = lock.withLock { () -> [(CVPixelBuffer) -> Void] in
            defer { wants = [] }
            return wants
        }
        guard !waiting.isEmpty, let frame = CMSampleBufferGetImageBuffer(sample) else { return }
        waiting.forEach { $0(frame) }
    }

    func forget() { lock.withLock { wants = [] } }

    private func next(_ use: @escaping (CVPixelBuffer) -> Void) { lock.withLock { wants.append(use) } }

    /// Whether the page in the next frame is private. `nil` when it could not be told.
    func read(angle: CGFloat, _ done: @escaping @Sendable (Bool?) -> Void) {
        next { [self] frame in
            nonisolated(unsafe) let frame = frame
            queue.async { [self] in
                guard !isLocked() else { return done(nil) }
                let lines = autoreleasepool { YapCameraVision.quickLines(in: frame, orientation: Self.orientation(angle)) }
                done(lines.map(YapSensitivePaperPolicy.isSensitive))
            }
        }
    }

    func fingerprint(angle: CGFloat, _ done: @escaping @Sendable ([Float]?) -> Void) {
        next { [self] frame in
            nonisolated(unsafe) let frame = frame
            queue.async { [self] in
                guard !isLocked(), ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return done(nil) }
                done(autoreleasepool {
                    let whole = CIImage(cvPixelBuffer: frame).yapTurned(clockwise: angle), long = max(whole.extent.width, whole.extent.height)
                    let small = whole.transformed(by: CGAffineTransform(scaleX: 384 / long, y: 384 / long))
                    return context.createCGImage(small, from: small.extent.integral).flatMap(YapCameraVision.fingerprint)
                })
            }
        }
    }

    private static func orientation(_ angle: CGFloat) -> CGImagePropertyOrientation {
        switch Int(angle.rounded()) {
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return .up
        }
    }
}
