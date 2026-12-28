import AVFoundation
import Combine
import CoreImage
import SwiftUI
import UIKit
import YapCore
import YapVision

// "Behind the Shot", as it rolls. It takes the frames the viewfinder has anyway, Yap's own controls as they are
// drawn over them, and where the finger is, and puts them together small (`YapSessionReelCompositor`). The screen
// is not recorded: a notification, a call or another app is never in it, and nothing of Yap that lies over the
// viewfinder is either, since nothing is taken while something does.
//
// Words are never in its picture. What was said or read is drawn on the screen in places that are left out of it
// (`yapReelPrivate`), and is under it as captions, where it can still be taken out.
//
// The saved Privacy Lock is read before every frame. Once it is on, all there is of the reel is deleted.

@MainActor
final class YapCameraSessionReelRecorder: ObservableObject {
    /// Frames are being kept. The light in the camera goes by this and nothing else.
    @Published private(set) var isRolling = false
    /// What Yap hears goes into it.
    @Published private(set) var hasSound = false
    /// The user tapped the light: nothing more is filmed until the camera is opened again.
    @Published private(set) var wasStopped = false

    /// One opening of the camera, also when nothing of it is filmed: its photos belong together.
    struct Session {
        let id = UUID()
        let startedAt = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        /// A private paper was in the picture.
        var hasPrivatePaper = false
        /// What became a caption by being said to a photo.
        var notes: [(seconds: TimeInterval, text: String)] = []
        var place: String?

        var now: TimeInterval { ProcessInfo.processInfo.systemUptime - uptime }
    }

    private(set) var session: Session?
    private(set) var log = YapCameraActionLog()

    private var roller: Roller?
    private weak var frames: YapCameraFrameTap?
    private var snapshots: Timer?
    /// When the controls first changed since they were last drawn, and when they last did. `nil`: they are as drawn.
    private var changed: (first: TimeInterval, last: TimeInterval)?
    private var lastTouch: TimeInterval = 0
    /// A clip runs, and its clock with it, which tells nobody that it changes.
    var isClockRunning = false { didSet { touchChrome() } }
    private var chromeHidden: [String: CGRect] = [:]
    private var isEnabled: () -> Bool = { false }
    private var isPaperPrivate = false
    private var hasCode = false
    private static let key = "session-reel"
    /// In seconds: how long the finger and the controls have to be still before they are drawn, and how long that is
    /// waited for.
    private static let stillness = 0.4, longestWait = 2.5

    /// The view Yap's controls are in, and nothing else is.
    weak var chrome: UIView? { didSet { touchChrome() } }

    // MARK: Beginning and Ending

    /// The camera was opened, or is back from behind Privacy Lock.
    func begin(isEnabled: @escaping () -> Bool) {
        guard session == nil else { return }
        self.isEnabled = isEnabled
        session = Session()
        log = YapCameraActionLog()
        wasStopped = false
    }

    /// Whether the viewfinder is all there is to see. It only rolls then.
    func setClear(_ isClear: Bool, frames: YapCameraFrameTap, screen: CGSize) {
        guard isClear, let session, screen.width > 0,
              YapSessionReelPolicy.rolls(isEnabled: isEnabled(), isPrivacyLocked: !YapSharedStore.shared.isPrivacyLockConfirmedOff(), wasStoppedByUser: wasStopped) else {
            pause()
            return
        }
        if roller == nil {
            let size = YapSessionReelPolicy.size(screenWidth: screen.width, screenHeight: screen.height)
            guard let writer = YapSessionReelWriter(width: size.width, height: size.height) else { return }
            roller = Roller(writer: writer, uptime: session.uptime) { [weak self] isLocked in
                // Behind the lock nothing is left of it. With a full disk there is no reel, and the light is out.
                Task { @MainActor in if isLocked { self?.abort() } else { self?.stop() } }
            }
            settlePicture()
        }
        guard !isRolling, let roller else { return }
        self.frames = frames
        roller.setPaused(false)
        frames.listen(Self.key) { [weak roller] in roller?.see($0) }
        isRolling = true
        startSnapshots()
    }

    private func pause() {
        frames?.listen(Self.key, nil)
        frames = nil
        roller?.setPaused(true)
        snapshots?.invalidate()
        snapshots = nil
        if isRolling { isRolling = false }
    }

    /// The light was tapped. What there is goes, and the photos stay together.
    func stop() {
        pause()
        wasStopped = true
        roller?.discard()
        roller = nil
    }

    /// Privacy Lock came on, the switch in Settings went off, or the disk is full. Nothing is left of it. The photos
    /// taken after this belong to another opening.
    func abort() {
        pause()
        roller?.discard()
        roller = nil
        session = nil
        log = YapCameraActionLog()
        chromeHidden = [:]
        if hasSound { hasSound = false }
    }

    /// The camera is closed. What is handed over is the caller's to finish, or to delete.
    func close() -> Take? {
        pause()
        defer {
            roller = nil
            session = nil
            log = YapCameraActionLog()
            chromeHidden = [:]
            if hasSound { hasSound = false }
        }
        guard let session else { return nil }
        return Take(session: session, log: log, roller: wasStopped ? nil : roller, endedAt: Date(), length: session.now)
    }

    /// An opening of the camera that is over.
    struct Take {
        let session: Session
        var log: YapCameraActionLog
        fileprivate let roller: Roller?
        let endedAt: Date
        let length: TimeInterval

        var hasReel: Bool { roller != nil }
        func discard() { roller?.discard() }

        func finish(isAllowed: @escaping @Sendable () -> Bool) async -> YapSessionReelWriter.Made? {
            await roller?.finish(shots: log.shots, now: length, isAllowed: isAllowed)
        }

        func strip() { roller?.sound.strip() }
        var isStripped: Bool { roller?.sound.isStripped ?? true }
    }

    // MARK: What Is Done

    /// Only what was changed to, and never a name the user gave something.
    func note(_ kind: YapCameraSessionActionEvent.Kind, _ label: String? = nil, moment: UUID? = nil, at seconds: TimeInterval? = nil) {
        guard let session else { return }
        log.note(kind, label, momentID: moment, at: seconds ?? session.now)
        roller?.setShots(log.shots)
        touchChrome()
    }

    func forget(_ moment: UUID) {
        log.forget(moment)
        roller?.setShots(log.shots)
    }

    func said(_ text: String, at date: Date) {
        guard let session else { return }
        self.session?.notes.append((date.timeIntervalSince(session.startedAt), text))
    }

    func at(_ place: String) { session?.place = place }

    /// The paper itself is left out of the picture, also of what was filmed before it was read, and the whole reel goes
    /// to the vault with it.
    func setPrivatePaper(_ isThere: Bool) {
        if isThere { session?.hasPrivatePaper = true }
        let isNew = isThere && !isPaperPrivate
        isPaperPrivate = isThere
        settlePicture()
        if isNew { roller?.forgetSighting() }
    }

    /// A code is read and never kept (`YapQRCodeWatcher`), and not by way of the reel either.
    func setCode(_ isThere: Bool) {
        guard hasCode != isThere else { return }
        hasCode = isThere
        settlePicture()
        if isThere { roller?.forgetSighting() }
    }

    private func settlePicture() {
        let hides = isPaperPrivate || hasCode
        roller?.change { $0.hidesPicture = hides }
    }

    // MARK: The Picture

    func show(angle: CGFloat, isMirrored: Bool, film: YapFilmStage?, look: YapLookRecipe?, frame: CGRect?) {
        let drawnLook = look.flatMap(YapLookRenderer.reelStage)
        roller?.change {
            $0.angle = angle
            $0.isMirrored = isMirrored
            $0.film = film.map { stage in { stage.draw($0) } }
            $0.look = drawnLook
            $0.frame = frame
        }
        touchChrome()
    }

    /// A finger is on the screen, from 0 to 1.
    func touched(x: Double, y: Double) {
        guard isRolling, let session else { return }
        lastTouch = ProcessInfo.processInfo.systemUptime
        roller?.touch(YapReelTouch(x: x, y: y, time: session.now))
        touchChrome()
    }

    // MARK: Sound

    /// Follows what Ambient Listening and a meeting hear. The microphone is never switched on for this.
    func setListening(_ isListening: Bool, isGhostNearby: Bool) {
        if isGhostNearby { somebodyIsOut() }
        let hears = roller.map {
            YapSessionReelPolicy.hearsSound(
                isListening: isListening, isPrivacyLocked: !YapSharedStore.shared.isPrivacyLockConfirmedOff(), wasGhostNearby: $0.sound.isStripped)
        } ?? false
        YapSessionReelTap.shared.set(hears ? roller : nil)
        if hasSound != hears { hasSound = hears }
    }

    /// Somebody nearby is in Ghost Mode, or this iPhone is. There is no sound in this reel, from its beginning on.
    func somebodyIsOut() {
        roller?.sound.strip()
        YapSessionReelTap.shared.set(nil)
        if hasSound { hasSound = false }
    }

    // MARK: Controls

    /// The controls have changed, or are about to. They are drawn again, once, when whatever moves in them has settled.
    func touchChrome() {
        let now = ProcessInfo.processInfo.systemUptime
        changed = (changed?.first ?? now, now)
    }

    /// A place on the screen that has words or somebody's photo in it. `nil` when it is gone.
    func hide(_ rect: CGRect?, key: String) {
        guard chromeHidden[key] != rect else { return }
        chromeHidden[key] = rect
        touchChrome()
    }

    private func startSnapshots() {
        guard snapshots == nil else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.takeSnapshot() } }
        timer.tolerance = 0.05
        // Not in `.common`: the main thread draws the controls for this, and has none to spare while a row scrolls.
        RunLoop.main.add(timer, forMode: .default)
        snapshots = timer
        touchChrome()
    }

    /// Yap's own controls, small, with the private places cleared: once after each change, and never while nothing
    /// does. Drawing them takes the main thread longer than a frame of the screen. Under a finger that is a stutter, so
    /// it waits until all is still, or for `longestWait`. What the reel shows meanwhile is older, and has nothing private
    /// in it either.
    private func takeSnapshot() {
        let now = ProcessInfo.processInfo.systemUptime
        guard isRolling, let roller, let changed,
              now - max(changed.last, lastTouch) >= Self.stillness || now - changed.first >= Self.longestWait,
              let chrome, let window = chrome.window, chrome.bounds.width > 0 else { return }
        self.changed = isClockRunning ? (now, now + 1 - Self.stillness) : nil
        let screen = window.bounds, scale = CGFloat(roller.width) / screen.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let size = CGSize(width: CGFloat(roller.width), height: (screen.height * scale).rounded())
        let place = chrome.convert(chrome.bounds, to: window)
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.scaleBy(x: scale, y: scale)
            context.cgContext.translateBy(x: place.minX, y: place.minY)
            chrome.drawHierarchy(in: CGRect(origin: .zero, size: place.size), afterScreenUpdates: false)
            context.cgContext.translateBy(x: -place.minX, y: -place.minY)
            for rect in chromeHidden.values { context.cgContext.clear(rect.insetBy(dx: -2, dy: -2)) }
        }
        roller.change { $0.chrome = picture.cgImage }
    }
}

// MARK: - The Queue

/// Everything about a reel that is not on the main thread. One frame at a time: what comes meanwhile is left out, and
/// the camera waits for nothing.
final class YapSessionReelRoller: @unchecked Sendable {
    let sound = YapSessionReelSound()
    var width: Int { writer.width }

    private let writer: YapSessionReelWriter
    private let uptime: TimeInterval
    private let onOver: @Sendable (_ isLocked: Bool) -> Void
    private let compositor = YapSessionReelCompositor()
    /// Behind everything the user waits for.
    private let queue = DispatchQueue(label: "com.yap-dictate.ios.camera.reel", qos: .utility)
    private let lock = NSLock()
    private var scene = YapReelScene()
    private var shots: [TimeInterval] = []
    private var isDrawing = false
    private var isPaused = true
    private var isOver = false
    private var lastSeen: TimeInterval = -1

    init(writer: YapSessionReelWriter, uptime: TimeInterval, onOver: @escaping @Sendable (_ isLocked: Bool) -> Void) {
        self.writer = writer
        self.uptime = uptime
        self.onOver = onOver
    }

    deinit { if !writer.isOver { writer.discard() } }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime - uptime }

    func setPaused(_ paused: Bool) { lock.withLock { isPaused = paused } }
    func setShots(_ next: [TimeInterval]) { lock.withLock { shots = next } }
    func change(_ change: (inout YapReelScene) -> Void) { lock.withLock { change(&scene) } }

    /// Something is in the picture that is not to be in a reel, and was already a moment ago. The picture is hidden by
    /// now: a frame that is drawn after this has none of it.
    func forgetSighting() {
        let time = now
        queue.async { [self] in writer.forget(since: time - YapSessionReelPolicy.sightingReach) }
    }

    func touch(_ touch: YapReelTouch) {
        lock.withLock {
            // A finger that moves draws a trail, and not a cloud.
            if let last = scene.touches.last, touch.time - last.time < 0.09 { return }
            scene.touches.removeAll { touch.time - $0.time > YapReelTouch.life }
            scene.touches.append(touch)
        }
    }

    /// On the camera's own queue.
    func see(_ sample: CMSampleBuffer) {
        guard let frame = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = now
        let isDue = lock.withLock { () -> Bool in
            guard !isOver, !isPaused, !isDrawing, time - lastSeen >= 0.92 / Double(YapSessionReelPolicy.framesPerSecond) else { return false }
            // A hot iPhone has the photos to think of. A warm one, or one that saves its battery, takes every second.
            let heat = ProcessInfo.processInfo.thermalState
            guard heat.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return false }
            if heat != .nominal || ProcessInfo.processInfo.isLowPowerModeEnabled,
               time - lastSeen < 1.84 / Double(YapSessionReelPolicy.framesPerSecond) { return false }
            lastSeen = time
            isDrawing = true
            return true
        }
        guard isDue else { return }
        nonisolated(unsafe) let picture = frame
        queue.async { [self] in
            defer { lock.withLock { isDrawing = false } }
            guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else {
                end()
                writer.discard()
                sound.strip()
                onOver(true)
                return
            }
            let (scene, shots) = lock.withLock { (self.scene, self.shots) }
            autoreleasepool {
                _ = writer.append(at: time, shots: shots) { target in
                    compositor.draw(picture, scene, at: time, into: target)
                    return true
                }
            }
            guard !writer.isOver else {
                end()
                onOver(false)
                return
            }
            writer.trim(sound, now: time)
        }
    }

    /// What Yap heard, at 16 kHz, on whichever queue it comes.
    func hear(_ samples: UnsafeBufferPointer<Float>) {
        guard lock.withLock({ !isOver && !isPaused }) else { return }
        sound.append(samples, endingAt: now)
    }

    private func end() {
        lock.withLock {
            isOver = true
            scene = YapReelScene()
        }
    }

    func discard() {
        end()
        sound.strip()
        queue.async { [self] in writer.discard() }
    }

    func finish(shots: [TimeInterval], now: TimeInterval, isAllowed: @escaping @Sendable () -> Bool) async -> YapSessionReelWriter.Made? {
        end()
        // Whatever is being drawn is done first.
        await withCheckedContinuation { done in queue.async { done.resume() } }
        return await writer.finish(shots: shots, now: now, sound: sound, isAllowed: isAllowed)
    }
}

private typealias Roller = YapSessionReelRoller

/// Where Ambient Listening hands what it has taken in to a reel, when there is one that may have it. Only copied
/// here, as for a meeting's audio (`YapMeetingAudioRecorder`).
final class YapSessionReelTap: @unchecked Sendable {
    static let shared = YapSessionReelTap()

    private let lock = NSLock()
    private weak var roller: YapSessionReelRoller?

    func set(_ roller: YapSessionReelRoller?) { lock.withLock { self.roller = roller } }

    func pass(_ samples: UnsafeBufferPointer<Float>) {
        lock.withLock { roller }?.hear(samples)
    }
}

// MARK: - The Controls, as They Are Drawn

/// Has the camera's controls in a view of their own, so that they can be drawn without anything that is over or under
/// them. They look and work as they did.
struct YapReelChrome<Content: View>: UIViewControllerRepresentable {
    let recorder: YapCameraSessionReelRecorder
    @ViewBuilder let content: Content

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let host = YapReelChromeHost(rootView: content)
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        recorder.chrome = host.view
        return host
    }

    func updateUIViewController(_ host: UIHostingController<Content>, context: Context) {
        host.rootView = content
        recorder.touchChrome()
    }
}

private final class YapReelChromeHost<Content: View>: UIHostingController<Content> {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}

/// Where the finger is. It takes no touch away from anything, and never recognizes one.
private final class YapTouchEcho: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onTouch: (CGPoint) -> Void = { _ in }

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    private func tell(_ touches: Set<UITouch>) {
        guard let view, view.bounds.width > 0 else { return }
        for touch in touches {
            let point = touch.location(in: view)
            onTouch(CGPoint(x: point.x / view.bounds.width, y: point.y / view.bounds.height))
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { tell(touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { tell(touches) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Tells the reel of every touch on the camera's window, for as long as the camera is up.
struct YapReelTouches: UIViewRepresentable {
    let recorder: YapCameraSessionReelRecorder

    func makeUIView(context: Context) -> Anchor { Anchor(recorder: recorder) }
    func updateUIView(_ view: Anchor, context: Context) {}
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.leave() }

    final class Anchor: UIView {
        private let recorder: YapCameraSessionReelRecorder
        private let echo = YapTouchEcho()

        init(recorder: YapCameraSessionReelRecorder) {
            self.recorder = recorder
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            echo.onTouch = { [weak recorder] point in recorder?.touched(x: point.x, y: point.y) }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            leave()
            window?.addGestureRecognizer(echo)
        }

        func leave() { echo.view?.removeGestureRecognizer(echo) }
    }
}

private struct YapReelRecorderKey: EnvironmentKey {
    static let defaultValue: YapCameraSessionReelRecorder? = nil
}

extension EnvironmentValues {
    var yapReelRecorder: YapCameraSessionReelRecorder? {
        get { self[YapReelRecorderKey.self] }
        set { self[YapReelRecorderKey.self] = newValue }
    }
}

extension View {
    /// Words that were said or read, or somebody's photo: on the screen, and not in the reel's picture.
    func yapReelPrivate(_ key: String) -> some View { modifier(YapReelPrivate(key: key)) }
}

private struct YapReelPrivate: ViewModifier {
    let key: String
    @Environment(\.yapReelRecorder) private var recorder

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geo in
                    let frame = geo.frame(in: .global)
                    Color.clear
                        // Before it can be drawn, and not after.
                        .onAppear { recorder?.hide(frame, key: key) }
                        .onChange(of: frame) { _, frame in recorder?.hide(frame, key: key) }
                }
            }
            .onDisappear { recorder?.hide(nil, key: key) }
    }
}
