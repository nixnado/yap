import AVFoundation
import AVKit
import Combine
import PhotosUI
import QuartzCore
import SwiftUI
import UIKit
import YapCore
import YapSpaces
import YapVision
import os

// Yap's camera. The shutter shows what it understood.
//
// A tap on the shutter is a photo, a hold is a clip, and a finger that slides up while it holds
// leaves the clip running by itself: the on-screen shutter, both volume buttons and the Camera
// Control (`AVCaptureEventInteraction`) alike (`YapShutterPress`). There is no mode to choose first:
// the shutter takes the shape of what is in front of it, and one line above it says what that is
// (`YapCameraUnderstandingPolicy`, fed by `YapCameraSense`). A page gets a quiet white edge once it
// holds still, and is laid flat as it is taken; the photo it was found in is kept beside it. By hand,
// from the rail, it is whatever the user says it is.
//
// The picture itself is touched: a tap focuses there, a tap and a hold turn the focus by hand, a hold
// reads the words without keeping anything, and a pinch past the widest lens closes the bars of a
// panorama (`YapCameraTouchLayer`).
//
// A clip is silent unless the switch on the shutter's ring says Sound, and always while a
// meeting or Ambient is being recorded: that recording keeps the microphone.
//
// Whatever is taken is saved at once and the viewfinder stays clear for the next one. A small
// pill says "Saved to Ambient" for a few seconds, with Undo and Lock, and until it is gone the
// photo goes neither to the Mac nor to Photos (`YapCaptureHold`). Its thumbnail opens the photo.
// Under Privacy Lock the camera is off, and nothing that is stored is shown: no picture, no
// shutter and no thumbnail. A clip that is running as the lock comes on is thrown away, and so is the reel.
//
// A QR code in the picture gets four corners round it, and a pill above the deck that opens it: a
// payment in the user's own UPI app, a link in the app it belongs to. Nothing of it is kept
// (`YapQRCodeWatcher`).
//
// Every control is on the rail over the shutter (`YapCameraControlRail`): the film, the shape a photo is
// cut to, its border, focus, exposure, how long the shutter stays open, the light and the kits. Film,
// shape and border are `YapCameraCraft`'s and are put into the photo before it is saved
// (`YapFilmDeveloper`), with the photo as the lens saw it kept beside it, to be developed again
// (`YapPhotoNegative`). Not into a page or a clip, or anything of Scan's.
//
// While the camera is open a small film of it being used is made, with a light that says so, and is only
// kept with a photo or a clip (`YapCameraSessionReelRecorder`).
//
// Scan reads and keeps nothing: `YapScanSurfaceView`.
//
// The back camera is all of its lenses at once. Its stops (0.5×, 1×, 2×, 3× or 5×) are on
// the deck, a pinch zooms between them, and the camera always opens on 1×
// (`YapCameraLensPlanner`).
//
// Everything under the viewfinder is the deck, in glass (`YapCameraDeck`): the lens stops, the shutter, the
// last capture and Flip.

// MARK: - Capture Session

/// Owns the `AVCaptureSession`. Everything that touches the session happens on one serial
/// queue; what the views read is published on the main thread.
///
/// The session is told to leave the app's audio session alone and has no microphone input
/// of its own, so taking a photo cannot interrupt or reconfigure the `AVAudioEngine` that
/// Ambient Listening or a meeting is recording with.
///
/// It is set up once for photos and clips together, so holding the shutter begins a clip
/// without anything being taken apart first. Clips are `YapClipRecorder`'s, which has the movie
/// output and is the only thing that ever gives this session a microphone: for a clip's sound,
/// when that is switched on, and only while nothing else in Yap is using the microphone.
///
/// Whether the session may start at all is `YapCameraLifecycle`'s to say: the viewfinder can
/// be dismissed while iOS is still asking for camera access.
///
/// iOS takes the camera away for a call, another app or the heat, and now and then it fails.
/// The session comes back by itself, on the lens and the zoom it had, and a camera that is
/// getting hot takes fewer frames first (`YapCameraResiliencePolicy`).
///
/// The preview layer is the controller's and not the view's, because the layer is part of the
/// session. Attaching it, detaching it, or only letting go of it while it is attached
/// reconfigures the session, on the thread that does it, and waits for whatever the session is
/// in the middle of: starting, or stopping as the viewfinder closes. On the main thread that
/// froze Yap for as long as it took. So it is attached here, before the session has anything to
/// do, and detached when the controller is gone and its session has stopped
/// (`YapCameraSessionShutdown`). Views come and go in between without touching the session.
final class YapCameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    enum State: Equatable {
        case starting
        case running
        /// Camera access is off for Yap.
        case denied
        /// No camera here: the Simulator.
        case unavailable
        case failed
    }

    @Published private(set) var state: State = .starting
    @Published private(set) var isCapturing = false
    @Published private(set) var position: AVCaptureDevice.Position = .back
    /// The camera in use. The preview makes its rotation coordinator from it.
    @Published private(set) var device: AVCaptureDevice?
    /// The stops of the lens picker. Empty on the front camera, which has no picker.
    @Published private(set) var lensOptions: [YapCameraLensOption] = []
    /// The camera's zoom right now, as the device counts it (`videoZoomFactor`). Not the camera's to
    /// announce: a pinch would have the whole screen drawn again with every frame.
    let zoom = YapCameraZoomLevel()
    private(set) var currentRawZoom: CGFloat {
        get { zoom.raw }
        set { zoom.raw = newValue }
    }
    /// The device zoom factor that is 1× to the user: 2.0 on a camera with an ultra-wide.
    @Published private(set) var wideRawZoom: CGFloat = 1.0
    /// As far as a pinch zooms in: ten times the main lens.
    @Published private(set) var maxPinchRawZoom: CGFloat = 1.0
    @Published private(set) var minRawZoom: CGFloat = 1.0
    /// The stops and limits of the camera in use, as one value.
    @Published private(set) var zoomSetup: YapCameraZoomSetup = .none
    /// The microphone is being added for the clips to come, or let go of.
    @Published private(set) var isSwitchingSound = false
    /// The page the viewfinder has settled on, in the preview layer's own points. Where it is, `page`
    /// says to the edge that is drawn round it; the camera only announces that there is one.
    private(set) var pageOutline: YapPageQuad? {
        get { page.outline }
        set {
            if page.outline != newValue { page.outline = newValue }
            if hasPage != (newValue != nil) { hasPage = newValue != nil }
        }
    }
    let page = YapPageOutline()
    @Published private(set) var hasPage = false
    /// A clip is being recorded, or is about to be.
    @Published private(set) var isRecording = false
    /// When the clip that is recording began. `nil` until the camera says it has.
    @Published private(set) var recordingStartedAt: Date?
    /// What a clip is recorded as: 4K where the camera does it.
    @Published private(set) var videoQuality: YapCameraReadout.VideoQuality = .hd1080
    /// Whether a clip taken now has sound, and why not when it has none.
    @Published private(set) var clipAudio: YapClipAudio.Track = .pictureOnly(.chosen)
    /// Why iOS has paused the camera. `nil` while it has not.
    @Published private(set) var interruption: YapCameraInterruption?
    /// The camera failed and is being started again.
    @Published private(set) var isRecovering = false
    /// How often the camera was about to start, or to come back, and did not: Privacy Lock was on
    /// in the saved settings by then.
    @Published private(set) var lockRefusals = 0
    /// No camera here, and a made-up one in its place: the Simulator, in a Debug build.
    @Published private(set) var isSimulated = false

    /// How hard the camera is on the iPhone.
    @Published private(set) var pressure = YapCameraPressure.nominal
    /// The lens can be put where the user wants it: this camera's own, or the main one of its lenses.
    @Published private(set) var canFocusByHand = false
    /// The lens is where the user put it, and not where the camera would.
    @Published private(set) var isFocusedByHand = false
    /// Manual EV compensation in stops (−2.0 ... +2.0), adjusted via vertical viewfinder drag.
    @Published private(set) var exposureBias: Double = 0
    /// The long exposure that is being taken.
    @Published private(set) var exposure: YapLongExposureShot?
    /// A word to the user about the shutter: why there was no long exposure.
    let notes = PassthroughSubject<String, Never>()

    /// Records the clips, and decides whether one has sound.
    let clips = YapClipRecorder()
    /// The QR code in view.
    let codes = YapLiveQRCode()

    /// The shutter, the lenses and Flip have something to work.
    var isOperable: Bool {
        lifecycle.isWanted && ((state == .running && interruption == nil && !isRecovering) || isSimulated)
    }

    /// What the chip says while the camera is away, and coming back without the user.
    var pauseText: String? {
        if let interruption { return interruption.statusText }
        return isRecovering ? "Restarting camera" : nil
    }

    /// Set up before anything else touches it: with this off, starting the session does
    /// not change the audio session's category, mode or route, and does not interrupt it.
    let session: AVCaptureSession = {
        let session = AVCaptureSession()
        session.automaticallyConfiguresApplicationAudioSession = false
        return session
    }()

    /// The picture, for the viewfinder to show. Its `session` is nobody else's to set.
    let previewLayer: AVCaptureVideoPreviewLayer

    private let lifecycle = YapCameraLifecycle()
    private let queue = DispatchQueue(label: "com.yap-dictate.ios.camera", qos: .userInitiated)
    private let output = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    /// Looks for a page in what the viewfinder shows.
    private let pages = YapPageWatcher()
    /// The frames the viewfinder shows.
    var frames: YapCameraFrameTap { pages.frames }
    /// The user wants clips with sound. Main thread.
    private var wantsClipSound = false
    /// What the session is set up to record with a clip. Only touched on the session queue.
    private var sessionTrack: YapClipAudio.Track = .pictureOnly(.chosen)
    /// The shutter was let go of before the camera had begun to record. Main thread.
    private var stopsOnceStarted = false
    /// The camera has taken the photo on: the viewfinder may blink. Only touched on the session
    /// queue.
    private var onAccepted: (() -> Void)?
    private var isConfigured = false
    private var completion: ((YapTakenPhoto?) -> Void)?
    /// The light the photo is taken in. Only touched on the session queue.
    private var light: (kelvin: Double?, iso: Double?) = (nil, nil)
    /// What the next photo is to become. Set right before `capturePhoto`. Main thread.
    var craft: YapFilmOrder?
    /// How long the shutter stays open for it. Main thread, as the rest of these.
    var exposureLength = YapLongExposureLength.off
    /// The last photo was called off, and did not fail.
    private(set) var isShotCalledOff = false
    /// The camera gives frames beside photos and clips.
    private var givesFrames = false
    private static let exposureKey = "long-exposure"
    /// What a long exposure has locked. Only touched on the session queue, as is the next one.
    private var stillDevice: AVCaptureDevice?
    /// Where the user has the lens. `nil` while the camera focuses.
    private var heldFocus: Float?
    /// The main lens would not start by itself, and is not tried again.
    private var isMainLensBroken = false
    /// The same for the photo that is being taken, and what there is of it. Only touched on the
    /// session queue.
    private var order: YapFilmOrder?
    private var taken: (file: Data?, sensor: Data?) = (nil, nil)
    /// Which photo that is, as the camera counts them.
    private var takenID: Int64?
    /// One photo at a time: the shutter is down until it is developed.
    private let darkroom = DispatchQueue(label: "com.yap-dictate.ios.camera.develop", qos: .userInitiated)
    /// Set by the preview: the angle a photo taken now has to be turned by to be upright.
    var captureRotationAngle: () -> CGFloat? = { nil }
    /// Follows the device's zoom, so the picker is right when the Camera Control's own
    /// slider zooms as well. Only touched on the session queue.
    private var zoomObservation: NSKeyValueObservation?
    // Display link and policy are main-thread only. The ticket also invalidates
    // obsolete writes already waiting behind a camera configuration.
    private var opticalCurve: YapLensTransitionCurve?
    private var opticalRampStartedAt: TimeInterval = 0
    private var opticalDisplayLink: CADisplayLink?
    private let zoomTicket = OSAllocatedUnfairLock(initialState: 0)
    private var pendingZoom: Int?
    private var opticalVeilPolicy = YapLensTransitionVeilPolicy()
    private var opticalHysteresis = YapLensSwitchoverHysteresis(switchOvers: [], initialZoom: 1)
    private var opticalDetents = YapLensDetentTracker(stops: [], initialZoom: 1)
    private var veilZoom: CGFloat = 1
    fileprivate weak var previewView: YapCameraPreviewUIView?
    private var previewFrame: YapLensFrame?
    // Session queue only. Restore only modes that this transition locked.
    private var settling: (device: AVCaptureDevice, ae: Bool, awb: Bool)?
    /// The zoom to come back to while the camera is away. Main thread.
    private var heldZoom: CGFloat?

    // Coming back. Only touched on the session queue.
    /// The start the session is running for.
    private var activeTicket: Int?
    /// The side the user has the camera on, also while the session has no camera.
    private var wantedPosition: AVCaptureDevice.Position = .back
    private var retries = YapCameraRetryBudget()
    private var isRetryPending = false
    /// The latest way back. One that was waiting when another began is not taken.
    private var returnNumber = 0
    /// Starting the session is not enough: its camera has to be taken out and put back.
    private var needsRebuild = false
    private var pressureObservation: NSKeyValueObservation?
    /// What the camera was set to for the viewfinder. `nil`: whatever the session picks.
    private var smoothFormat: AVCaptureDevice.Format?
    /// The frame rate the format runs at when nothing is wrong, and the one it is held to.
    private var baseFrameRate: Double = 0
    private var frameRate: Double = 0

    override init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        super.init()
        pages.onChange = { [weak self] quad in
            DispatchQueue.main.async { self?.pageChanged(to: quad) }
        }
        codes.frameInViewfinder = { [weak self] bounds in self?.frameInViewfinder(of: bounds) ?? .null }
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(sessionWasInterrupted(_:)),
            name: AVCaptureSession.wasInterruptedNotification, object: session
        )
        center.addObserver(
            self, selector: #selector(sessionInterruptionEnded(_:)),
            name: AVCaptureSession.interruptionEndedNotification, object: session
        )
        center.addObserver(
            self, selector: #selector(sessionFailed(_:)),
            name: AVCaptureSession.runtimeErrorNotification, object: session
        )
        center.addObserver(
            self, selector: #selector(subjectMoved(_:)), name: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil
        )
        center.addObserver(
            self, selector: #selector(memoryIsShort), name: UIApplication.didReceiveMemoryWarningNotification, object: nil
        )
    }

    /// On whichever thread let go last. Nothing is waited for here.
    deinit {
        YapCameraSessionShutdown(session: session, preview: previewLayer).run(
            on: queue,
            stop: { $0.stopRunning() },
            detach: { $0.session = nil }
        )
    }

    /// The back camera with the most lenses, as one device: all three, the wide with the
    /// ultra-wide, the wide with a telephoto, or the wide alone.
    private static let backCameras: [AVCaptureDevice.DeviceType] = [
        .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera
    ]

    private static func camera(at position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = position == .back ? backCameras : [.builtInWideAngleCamera]
        for type in types {
            if let device = AVCaptureDevice.default(type, for: .video, position: position) {
                return device
            }
        }
        return nil
    }

    /// The main lens by itself. The cameras that are several lenses at once take no lens position, and
    /// the same one would be another distance on each of them.
    private static func mainLens(at position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position).flatMap { takesFocus($0) ? $0 : nil }
    }

    private static func takesFocus(_ device: AVCaptureDevice) -> Bool {
        !device.isVirtualDevice && device.isFocusModeSupported(.locked) && device.isLockingFocusWithCustomLensPositionSupported
    }

    /// The stops and limits of `device`. The front camera gets no picker.
    private static func zoomSetup(for device: AVCaptureDevice, position: AVCaptureDevice.Position) -> YapCameraZoomSetup {
        let hasUltraWide = device.isVirtualDevice
            && device.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
        return YapCameraZoomSetup(
            hasUltraWide: hasUltraWide,
            switchOverZoomFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue),
            minZoom: Double(device.minAvailableVideoZoomFactor),
            maxZoom: Double(device.maxAvailableVideoZoomFactor),
            showsLensPicker: position == .back
        )
    }

    /// The viewfinder is on screen. Called on the main thread.
    func start() {
        let ticket = lifecycle.start()
        state = .starting
        // Left over from before the viewfinder was closed.
        if interruption != nil { interruption = nil }
        if isRecovering { isRecovering = false }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun(ticket)
        case .notDetermined:
            // iOS answers whenever the user taps, on a queue of its own. By then the
            // viewfinder may be gone.
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                switch self.lifecycle.afterPermission(granted: granted, ticket: ticket) {
                case .run: self.configureAndRun(ticket)
                case .showDenied: self.publish(.denied, for: ticket)
                case .ignore: break
                }
            }
        default:
            publish(.denied, for: ticket)
        }
    }

    /// The viewfinder is gone. Called on the main thread. From this line on no start that
    /// is still under way may turn the camera on, and the shutter does nothing.
    ///
    /// Nothing is published but that the QR code is gone: the screen is on its way out and has
    /// nothing left to draw.
    func stop() {
        lifecycle.stop()
        cancelOpticalRamp()
        heldZoom = nil
        zoomAtPinchStart = nil
        if isFocusedByHand { isFocusedByHand = false }
        if exposureBias != 0 { exposureBias = 0 }
        codes.purge()
        cancelExposure()
        frames.removeAll()
        // Holds on to the controller, whose last reference SwiftUI may drop before this runs:
        // the microphone is still to be let go of.
        queue.async { [self] in
            // Also when it is not running: paused by a call, iOS would start it again
            // afterwards unless it has been told to stop. A clip that is still recording ends
            // here, and is handed over.
            session.stopRunning()
            // The microphone, if a clip had it, is let go of with the viewfinder.
            clips.releaseMicrophone(from: session)
            sessionTrack = .pictureOnly(.chosen)
            pages.isPaused = true
            zoomObservation?.invalidate()
            zoomObservation = nil
            pressureObservation?.invalidate()
            pressureObservation = nil
            // It opens with all its lenses, and focusing by itself.
            if heldFocus != nil { needsRebuild = true }
            letGoOfFocus()
        }
    }

    /// Publishes what became of the start `ticket` was for, unless it was stopped since.
    private func publish(_ state: State, for ticket: Int) {
        DispatchQueue.main.async {
            guard self.lifecycle.isCurrent(ticket) else { return }
            self.state = state
        }
    }

    private func configureAndRun(_ ticket: Int) {
        queue.async { [weak self] in
            guard let self, self.lifecycle.isCurrent(ticket) else { return }
            self.activeTicket = ticket
            self.releaseOpticalHold()
            // Opened, or "Try Again": all the tries there are.
            self.retries.reset()
            self.isRetryPending = false
            if !self.isConfigured || self.needsRebuild || self.hasLostFormat {
                if let problem = self.configure(position: self.wantedPosition) {
                    #if DEBUG && targetEnvironment(simulator)
                    if problem == .unavailable {
                        self.adoptSimulatedCamera(for: ticket)
                    }
                    #endif
                    self.publish(problem, for: ticket)
                    return
                }
                self.isConfigured = true
                self.needsRebuild = false
            } else if self.zoomObservation == nil, let device = self.input?.device {
                // Opened again: `stop()` had stopped listening to the camera.
                self.observeZoom(of: device)
                self.observePressure(of: device)
            }
            guard self.lifecycle.isCurrent(ticket) else { return }
            // Asked here and not only as the viewfinder came up: iOS may have been waiting for the
            // user to allow the camera since.
            guard !self.isRefusedByPrivacyLock(ticket) else { return }
            self.pages.isPaused = false
            if !self.session.isRunning {
                self.session.startRunning()
                // Still on 1×, should starting have put the zoom back.
                self.restoreZoomAfterStart()
            }
            // `startRunning()` takes a while. Stopped meanwhile: `stop()` has queued its own
            // `stopRunning()` behind this block, and this makes sure of it.
            guard self.lifecycle.isCurrent(ticket) else {
                self.session.stopRunning()
                return
            }
            // Opened during a call, say: it starts when iOS gives the camera back.
            if !self.session.isRunning, self.session.isInterrupted {
                DispatchQueue.main.async {
                    guard self.lifecycle.isCurrent(ticket) else { return }
                    // First, so that the shutter is at no point one that works.
                    self.interruption = self.interruption ?? .other
                    self.state = .running
                }
                return
            }
            self.publish(self.session.isRunning ? .running : .failed, for: ticket)
            // "Try Again" after the camera gave up: back on the zoom it had.
            DispatchQueue.main.async {
                guard self.lifecycle.isCurrent(ticket), self.state == .running, let zoom = self.heldZoom else { return }
                self.heldZoom = nil
                self.setPinchZoom(rawFactor: zoom)
            }
        }
    }

    /// Whether Privacy Lock keeps the camera off, as the settings are saved now, whichever process
    /// saved them. Settings that cannot be read count as locked. The session is stopped then, also
    /// one that iOS has started again by itself, and the viewfinder hears of it. On the session queue.
    private func isRefusedByPrivacyLock(_ ticket: Int) -> Bool {
        guard !YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return false }
        session.stopRunning()
        DispatchQueue.main.async {
            guard self.lifecycle.isCurrent(ticket) else { return }
            self.cancelOpticalRamp()
            self.lockRefusals += 1
        }
        return true
    }

    /// The same for whatever is about to be done to the camera that runs now. On the session queue.
    private func isRefusedByPrivacyLock() -> Bool {
        guard let activeTicket else { return !YapSharedStore.shared.isPrivacyLockConfirmedOff() }
        return isRefusedByPrivacyLock(activeTicket)
    }

    /// Points the session at the camera on `position`: one video input, the photo output, the
    /// movie output, and the frames the page is looked for in. On the session queue. Returns
    /// what went wrong, or `nil` when the session is ready.
    private func configure(position: AVCaptureDevice.Position) -> State? {
        guard let device = heldFocus.flatMap({ _ in Self.mainLens(at: position) }) ?? Self.camera(at: position) else {
            return .unavailable
        }
        if let problem = connect(device) {
            return problem
        }
        settlePhotoPipeline(for: device)
        // The session has settled on a format by now, and with it on how far the camera
        // zooms. The back camera opens on 1×, its main lens: on a device with an
        // ultra-wide the zoom would otherwise start at the ultra-wide, 0.5×.
        let setup = Self.zoomSetup(for: device, position: position)
        let zoom = CGFloat(setup.defaultRawFactor)
        setZoom(zoom, on: device)
        prepareForPhotos()
        observeZoom(of: device)
        observePressure(of: device)
        holdFocus()
        wantedPosition = position
        let canFocus = !isMainLensBroken && Self.mainLens(at: position) != nil
        DispatchQueue.main.async {
            self.canFocusByHand = canFocus
            // The other camera counts its zoom its own way.
            if self.heldZoom != nil, self.device != device {
                self.heldZoom = zoom
            }
            self.position = position
            self.device = device
            self.cancelOpticalRamp()
            self.zoomSetup = setup
            self.lensOptions = setup.options
            self.wideRawZoom = CGFloat(setup.wideRawFactor)
            self.minRawZoom = CGFloat(setup.minRawFactor)
            self.maxPinchRawZoom = CGFloat(setup.maxPinchRawFactor)
            self.currentRawZoom = zoom
            self.resetZoomTracking()
        }
        return nil
    }

    /// Makes `device` the session's one input, beside the photo output. On the session
    /// queue. Returns what went wrong, or `nil`.
    private func connect(_ device: AVCaptureDevice) -> State? {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if let input {
            session.removeInput(input)
            self.input = nil
        }
        // Something every camera can be set to, so that this one is taken. What it can really do
        // is only known once it is the session's input.
        session.sessionPreset = .high
        guard let newInput = try? AVCaptureDeviceInput(device: device), session.canAddInput(newInput) else {
            return .failed
        }
        session.addInput(newInput)
        input = newInput

        if !session.outputs.contains(output) {
            guard session.canAddOutput(output) else {
                return .failed
            }
            session.addOutput(output)
        }
        // One set-up for photos and clips: a format that films, whose photos are taken at the
        // sensor's size all the same (`settlePhotoSize`). The photo preset does not record.
        smoothFormat = nil
        let quality = applySmoothFormat(to: device) ?? applyVideoPreset()
        // Stabilize movies in YapClipRecorder. Video stabilization on the preview or analysis
        // stream can crop the shot and delay the framing guides. Still OIS follows .quality.
        if let sounds = clips.attach(to: session, track: sessionTrack) {
            sessionTrack = sounds
        }
        // After the movie output: a camera that cannot do both films, and shows no page's edge.
        pages.attach(to: session)
        // And last of all: the least of what the camera is for.
        codes.watcher.attach(to: session)
        let givesFrames = pages.isAttached(to: session)
        DispatchQueue.main.async {
            self.givesFrames = givesFrames
            self.videoQuality = quality
            self.pageOutline = nil
        }
        if #available(iOS 18.0, *) {
            configureCameraControl(for: device)
        }
        return nil
    }

    /// How photos are taken, for the format the camera has now. In a configuration after the one that
    /// connected it: what a preset picks, and with it what the output supports, is only known once that
    /// one is committed. Before the zoom, which a commit can put back.
    private func settlePhotoPipeline(for device: AVCaptureDevice) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        configurePhotoPipeline(device: device)
        settlePhotoSize(for: device)
    }

    /// Recheck capabilities after every camera or format change. Responsive capture depends on
    /// zero shutter lag, and fast capture depends on responsive capture. Deferred delivery stays
    /// off because the delegate needs a finished file, not a Photos library proxy. So does smooth
    /// autofocus: it is slower, for movies, and a photo would be taken before the lens is there.
    private func configurePhotoPipeline(device: AVCaptureDevice) {
        output.maxPhotoQualityPrioritization = .quality
        if output.isZeroShutterLagSupported { output.isZeroShutterLagEnabled = true }
        if output.isResponsiveCaptureSupported { output.isResponsiveCaptureEnabled = true }
        if output.isFastCapturePrioritizationSupported { output.isFastCapturePrioritizationEnabled = true }
        if output.isContentAwareDistortionCorrectionSupported { output.isContentAwareDistortionCorrectionEnabled = true }

        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isGeometricDistortionCorrectionSupported { device.isGeometricDistortionCorrectionEnabled = true }
        if device.isLowLightBoostSupported { device.automaticallyEnablesLowLightBoostWhenAvailable = true }
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
    }

    // MARK: One Set-Up for Both

    /// Select the best still-capable video format. The frame rate is clamped to its supported
    /// range below, including on formats that top out at 30 fps.
    private func applySmoothFormat(to device: AVCaptureDevice) -> YapCameraReadout.VideoQuality? {
        let formats = device.formats
        let described = formats.map(YapViewfinderFormat.init)
        guard let index = YapViewfinderFormatPolicy.smoothFormat(in: described),
              // Whoever has Center Stage on keeps it.
              !AVCaptureDevice.isCenterStageEnabled || formats[index].isCenterStageSupported
                || !formats.contains(where: \.isCenterStageSupported),
              (try? device.lockForConfiguration()) != nil else { return nil }
        defer { device.unlockForConfiguration() }
        // The session leaves the format alone from here on, until it is given a preset again.
        device.activeFormat = formats[index]
        smoothFormat = formats[index]
        setFrameRate(YapViewfinderFormatPolicy.smoothRate, on: device, in: formats[index])
        return YapCameraReadout.VideoQuality(shortSide: described[index].frame.shortEdge)
    }

    /// Scan and the page scanner have sessions of their own on the same camera, and leave it in the format
    /// they had. A session with a preset puts its own back as it starts. This one has none.
    private var hasLostFormat: Bool {
        guard let smoothFormat, let device = input?.device else { return false }
        return device.activeFormat != smoothFormat
    }

    /// The sharpest a clip can be on a camera without that: 4K, then 1080p, then what there
    /// is. Inside a configuration, on the session queue.
    private func applyVideoPreset() -> YapCameraReadout.VideoQuality {
        if session.canSetSessionPreset(.hd4K3840x2160) {
            session.sessionPreset = .hd4K3840x2160
            return .uhd4K
        }
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
            return .hd1080
        }
        session.sessionPreset = .high
        return .hd720
    }

    /// Photos larger than the frames of a clip: about twelve megapixels, which is more than Yap
    /// keeps and enough to lay a page flat from. One of the format's own sizes: iOS ends Yap for another.
    private func settlePhotoSize(for device: AVCaptureDevice) {
        if let best = YapViewfinderFormatPolicy.photoSize(from: device.activeFormat.supportedMaxPhotoDimensions.map(YapViewfinderFormat.Size.init)) {
            output.maxPhotoDimensions = CMVideoDimensions(width: Int32(best.width), height: Int32(best.height))
        }
    }

    /// What the first photo needs is made ready before the shutter, and not under it.
    private func prepareForPhotos() {
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .quality
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        if output.isContentAwareDistortionCorrectionEnabled { settings.isAutoContentAwareDistortionCorrectionEnabled = true }
        output.setPreparedPhotoSettingsArray([settings], completionHandler: nil)
    }

    // MARK: Sound

    /// What a clip taken now would have.
    private func plannedClipTrack() -> YapClipAudio.Track {
        wantsClipSound ? clips.plannedTrack() : .pictureOnly(.chosen)
    }

    /// The switch on the shutter's ring. Settled before a clip begins, so that the hold itself
    /// has nothing to set up. Asked for sound while Yap is listening, it stays silent, and
    /// neither the microphone nor the audio session is touched.
    func setClipSound(_ wanted: Bool) {
        wantsClipSound = wanted
        guard isOperable, !isRecording, !isSwitchingSound else { return }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            clipAudio = plannedClipTrack()
            return
        }
        #endif
        guard wanted else {
            applySound(.pictureOnly(.chosen))
            return
        }
        // Asks for the microphone when Yap never has.
        clips.resolveTrack { [weak self] track in
            guard let self, self.wantsClipSound else { return }
            self.applySound(track)
        }
    }

    private func applySound(_ track: YapClipAudio.Track) {
        isSwitchingSound = true
        queue.async { [weak self] in
            guard let self else { return }
            var sounds = track
            if track != .sound {
                self.clips.releaseMicrophone(from: self.session)
            } else if self.isConfigured, self.session.isRunning, !self.clips.isRecording {
                self.session.beginConfiguration()
                sounds = self.clips.attach(to: self.session, track: track) ?? .pictureOnly(.microphoneDenied)
                self.session.commitConfiguration()
            } else {
                sounds = .pictureOnly(.chosen)
            }
            self.sessionTrack = sounds
            DispatchQueue.main.async {
                self.clipAudio = sounds
                self.isSwitchingSound = false
            }
        }
    }

    // MARK: The Page

    /// Corners in the frame's own terms, put where the preview shows them. Main thread.
    private func pageChanged(to quad: YapPageQuad?) {
        guard lifecycle.isWanted, !isRecording, let quad else {
            if pageOutline != nil { pageOutline = nil }
            return
        }
        pageOutline = YapPageQuad(anyOrder: quad.corners.map { corner in
            let point = previewLayer.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: corner.x, y: corner.y))
            return YapPagePoint(x: Double(point.x), y: Double(point.y))
        })
    }

    /// No page is looked for while something else needs the picture to itself.
    func holdPageWatch(_ isHeld: Bool) { pages.isHeld = isHeld }

    /// Sets something on the camera in use, on the session queue. Not without one.
    func configureDevice(_ change: @escaping (AVCaptureDevice) -> Void) {
        queue.async { [weak self] in
            guard let device = self?.input?.device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            change(device)
        }
    }

    @Published private(set) var isProAELocked = false

    /// Sets hardware exposure target bias (EV compensation), clamped cleanly to both policy and device bounds.
    func setExposureBias(_ ev: Double) {
        guard isOperable, !isRecording, YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            exposureBias = YapExposureCompensationPolicy.clamped(ev)
            return
        }
        #endif
        let clampedPreview = YapExposureCompensationPolicy.clamped(ev)
        if exposureBias != clampedPreview { exposureBias = clampedPreview }
        queue.async { [weak self] in
            guard let self, self.isConfigured, !self.isRefusedByPrivacyLock(),
                  let device = self.input?.device,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let clamped = YapExposureCompensationPolicy.clamped(
                ev,
                deviceMin: Double(device.minExposureTargetBias),
                deviceMax: Double(device.maxExposureTargetBias)
            )
            device.setExposureTargetBias(Float(clamped), completionHandler: nil)
            DispatchQueue.main.async {
                if self.exposureBias != clamped { self.exposureBias = clamped }
            }
        }
    }

    /// Sets custom manual shutter duration and/or ISO in Pro Mode; `nil` for both returns cleanly to continuous AE.
    func setProExposure(durationSeconds: Double?, iso: Double?) {
        guard isOperable, exposure == nil, YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            isProAELocked = (durationSeconds != nil || iso != nil)
            return
        }
        #endif
        queue.async { [weak self] in
            self?.releaseOpticalHold()
            guard let self, self.isConfigured, !self.isRefusedByPrivacyLock(),
                  let device = self.input?.device,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            guard durationSeconds != nil || iso != nil else {
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                DispatchQueue.main.async { self.isProAELocked = false }
                return
            }
            guard device.isExposureModeSupported(.custom) else { return }
            let format = device.activeFormat
            let clampedDuration: CMTime
            if let durationSeconds, durationSeconds.isFinite, durationSeconds > 0 {
                let target = CMTime(seconds: durationSeconds, preferredTimescale: 1_000_000)
                clampedDuration = min(max(target, format.minExposureDuration), format.maxExposureDuration)
            } else {
                clampedDuration = AVCaptureDevice.currentExposureDuration
            }
            let clampedISO: Float
            if let iso, iso.isFinite, iso > 0 {
                clampedISO = min(max(Float(iso), format.minISO), format.maxISO)
            } else {
                clampedISO = AVCaptureDevice.currentISO
            }
            device.setExposureModeCustom(duration: clampedDuration, iso: clampedISO, completionHandler: nil)
            DispatchQueue.main.async { self.isProAELocked = true }
        }
    }

    /// Locks white balance to a manual Kelvin temperature in Pro Mode, or returns to continuous AWB when `nil`.
    func setProWhiteBalance(kelvin: Double?) {
        guard isOperable, exposure == nil, YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated { return }
        #endif
        queue.async { [weak self] in
            self?.releaseOpticalHold()
            guard let self, self.isConfigured, !self.isRefusedByPrivacyLock(),
                  let device = self.input?.device,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            guard let kelvin, kelvin.isFinite else {
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                return
            }
            guard device.isWhiteBalanceModeSupported(.locked) else { return }
            let rawGains = device.deviceWhiteBalanceGains(for: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                temperature: Float(min(max(kelvin, 2000), 10000)), tint: 0
            ))
            let maxGain = max(1.0, device.maxWhiteBalanceGain)
            let safeGains = AVCaptureDevice.WhiteBalanceGains(
                redGain: min(max(rawGains.redGain, 1.0), maxGain),
                greenGain: min(max(rawGains.greenGain, 1.0), maxGain),
                blueGain: min(max(rawGains.blueGain, 1.0), maxGain)
            )
            device.setWhiteBalanceModeLocked(with: safeGains, completionHandler: nil)
        }
    }

    /// Toggles hardware AE Lock in Pro Mode.
    func toggleProAELock() {
        guard isOperable, exposure == nil, YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        let nextLocked = !isProAELocked
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            isProAELocked = nextLocked
            return
        }
        #endif
        queue.async { [weak self] in
            self?.releaseOpticalHold()
            guard let self, self.isConfigured, !self.isRefusedByPrivacyLock(),
                  let device = self.input?.device,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let mode: AVCaptureDevice.ExposureMode = nextLocked ? .locked : .continuousAutoExposure
            guard device.isExposureModeSupported(mode) else { return }
            device.exposureMode = mode
            DispatchQueue.main.async { self.isProAELocked = nextLocked }
        }
    }

    /// Returns exposure and white balance cleanly to automatic modes (Privacy Lock, flip, Pro exit).
    func resetProManualControls() {
        isProAELocked = false
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated { return }
        #endif
        queue.async { [weak self] in
            guard let self, self.isConfigured, YapSharedStore.shared.isPrivacyLockConfirmedOff(), let device = self.input?.device,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        }
    }

    // MARK: Focusing Where a Finger Is

    /// Focuses and exposes for what is at `point` of the viewfinder. It stays there until the picture changes. A lens
    /// the user has turned by hand stays where it is, and only the exposure goes by the point.
    func focus(at point: CGPoint) {
        guard isOperable, !isRecording, exposure == nil, YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated { return }
        #endif
        guard previewLayer.connection != nil else { return }
        let place = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
        guard (0...1).contains(place.x), (0...1).contains(place.y) else { return }
        queue.async { [weak self] in
            guard let self, self.isConfigured, !self.isRefusedByPrivacyLock(), let device = self.input?.device,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            // The point first: it only counts once the mode is set.
            if self.heldFocus == nil, device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = place
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = place
                device.exposureMode = .continuousAutoExposure
            }
            device.isSubjectAreaChangeMonitoringEnabled = true
        }
    }

    /// What was focused on is gone: the camera goes by the middle again.
    @objc private func subjectMoved(_ notification: Notification) {
        queue.async { [weak self] in
            guard let self, let device = self.input?.device, device == notification.object as? AVCaptureDevice, self.stillDevice == nil,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            self.lookAtMiddle(device)
        }
    }

    /// With the camera locked for configuration, on the session queue.
    private func lookAtMiddle(_ device: AVCaptureDevice) {
        let middle = CGPoint(x: 0.5, y: 0.5)
        if heldFocus == nil, device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusPointOfInterest = middle
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposurePointOfInterest = middle
            device.exposureMode = .continuousAutoExposure
        }
        device.isSubjectAreaChangeMonitoringEnabled = false
    }

    /// How far up the sensor is, of as far as it goes.
    var isoFraction: Double? {
        guard let device, device.activeFormat.maxISO > device.activeFormat.minISO else { return nil }
        return Double((device.iso - device.activeFormat.minISO) / (device.activeFormat.maxISO - device.activeFormat.minISO))
    }

    /// The light, as the camera is set for it. On the session queue.
    private static func light(on device: AVCaptureDevice) -> (kelvin: Double?, iso: Double?) {
        let gains = device.deviceWhiteBalanceGains, most = device.maxWhiteBalanceGain
        // Asked for gains it does not have, iOS ends Yap.
        guard [gains.redGain, gains.greenGain, gains.blueGain].allSatisfy({ $0 >= 1 && $0 <= most }) else { return (nil, Double(device.iso)) }
        return (Double(device.temperatureAndTintValues(for: gains).temperature), Double(device.iso))
    }

    // MARK: Focusing by Hand

    /// Where the lens is, from near to far. `nil` when another lens than the main one has the picture:
    /// its place means nothing to that one.
    var lensPosition: Double? {
        // A camera of several lenses has no place of its own to tell: the lens it uses now has.
        guard let device, let lens = device.isVirtualDevice ? device.activePrimaryConstituent : device,
              lens.deviceType == .builtInWideAngleCamera else { return nil }
        return Double(lens.lensPosition)
    }

    /// The lens goes where the user has it, or back to the camera. A camera of several lenses is changed for
    /// its main one meanwhile, with the picture as large as it was.
    func setFocus(_ command: YapFocusControl.Command) {
        let isByHand = command != .auto
        if isFocusedByHand != isByHand { isFocusedByHand = isByHand }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated { return }
        #endif
        queue.async { [weak self] in
            guard let self, self.isConfigured, !self.isRefusedByPrivacyLock(), let device = self.input?.device else { return }
            switch command {
            case .auto:
                guard self.heldFocus != nil else { return }
                self.heldFocus = nil
                self.focusByItself(device)
            case .lock(let position):
                self.heldFocus = position
            }
            let wanted = self.heldFocus == nil ? Self.camera(at: device.position) : Self.mainLens(at: device.position)
            guard let wanted, wanted.uniqueID != device.uniqueID, !self.clips.isRecording else { return self.holdFocus() }
            self.changeCamera(from: device)
        }
    }

    /// To the camera that goes with how it is focused, on the same side and zoomed the same to the user.
    /// On the session queue.
    private func changeCamera(from device: AVCaptureDevice) {
        let position = device.position, old = Self.zoomSetup(for: device, position: position)
        let factor = YapCameraLensPlanner.displayFactor(forRawZoom: Double(device.videoZoomFactor), wideRawFactor: old.wideRawFactor)
        if configure(position: position) != nil {
            // It would not start: back to the one that did.
            if heldFocus != nil { isMainLensBroken = true }
            heldFocus = nil
            guard configure(position: position) == nil else {
                isConfigured = false
                DispatchQueue.main.async { if self.state == .running { self.state = .failed } }
                return
            }
        }
        guard let next = input?.device else { return }
        let setup = Self.zoomSetup(for: next, position: position)
        setZoom(CGFloat(setup.clamped(factor * setup.wideRawFactor)), on: next)
    }

    /// On the session queue, each time the camera was away or is another one.
    private func holdFocus() {
        guard let heldFocus, let device = input?.device, Self.takesFocus(device), (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        device.setFocusModeLocked(lensPosition: min(1, max(0, heldFocus)), completionHandler: nil)
    }

    private func focusByItself(_ device: AVCaptureDevice) {
        guard device.isFocusModeSupported(.continuousAutoFocus), (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        device.focusMode = .continuousAutoFocus
    }

    /// The viewfinder is closed or turned round. The next camera is all the lenses again. On the session queue.
    private func letGoOfFocus() {
        guard heldFocus != nil else { return }
        heldFocus = nil
        guard let device = input?.device else { return }
        focusByItself(device)
    }

    /// How the preview shows the camera's frames, for whoever draws them again. Main thread.
    var previewOrientation: (angle: CGFloat, isMirrored: Bool) {
        previewLayer.connection.map { ($0.videoRotationAngle, $0.isVideoMirrored) } ?? (0, false)
    }

    /// From the camera's terms to the preview layer's own points. Main thread.
    private func frameInViewfinder(of bounds: CGRect) -> CGRect {
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            let screen = UIScreen.main.bounds.size
            return CGRect(
                x: bounds.minX * screen.width, y: bounds.minY * screen.height,
                width: bounds.width * screen.width, height: bounds.height * screen.height
            )
        }
        #endif
        guard previewLayer.connection != nil else { return .null }
        return previewLayer.layerRectConverted(fromMetadataOutputRect: bounds)
    }

    /// Off the main thread nothing is waited for: true once the session has stopped, for
    /// whoever wants the camera next.
    func whenIdle(_ then: @escaping () -> Void) {
        queue.async {
            DispatchQueue.main.async(execute: then)
        }
    }

    // MARK: Recording a Clip

    /// Starts a clip. `completion` gets it on the main thread once it has been stopped,
    /// or `nil` when nothing was recorded.
    func startRecording(_ completion: @escaping (YapRecordedClip?) -> Void) {
        guard isOperable, !isRecording, !isCapturing, !isSwitchingSound else {
            completion(nil)
            return
        }
        isRecording = true
        stopsOnceStarted = false
        clips.discardsClip = false
        pageOutline = nil
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            recordingStartedAt = Date()
            simulatedClipCompletion = completion
            return
        }
        #endif
        let angle = captureRotationAngle()
        // Looked at again as the clip begins: a meeting may have been started, from the
        // Live Activity say, since sound was switched on. The microphone is its.
        let track = clips.plannedTrack()
        let isSilent = !wantsClipSound || track != .sound
        if isSilent {
            clipAudio = wantsClipSound ? track : .pictureOnly(.chosen)
        }
        queue.async { [weak self] in
            guard let self else { return }
            self.pages.isPaused = true
            if isSilent {
                self.clips.releaseMicrophone(from: self.session)
                self.sessionTrack = .pictureOnly(.chosen)
            }
            let started = !self.isRefusedByPrivacyLock() && self.session.isRunning && self.clips.start(
                rotationAngle: angle,
                onStart: { [weak self] in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.recordingStartedAt = Date()
                        // Let go of already: the clip is as short as it was held.
                        if self.stopsOnceStarted {
                            self.queue.async { [weak self] in self?.clips.stop() }
                        }
                    }
                },
                completion: { [weak self] clip in
                    // On the main thread.
                    self?.isRecording = false
                    self?.recordingStartedAt = nil
                    self?.queue.async { [weak self] in
                        // What the clip was held to may be let go of now.
                        self?.adaptFrameRate()
                        self?.pages.isPaused = false
                    }
                    completion(clip)
                }
            )
            if !started {
                self.pages.isPaused = false
                DispatchQueue.main.async {
                    self.isRecording = false
                    completion(nil)
                }
            }
        }
    }

    /// Ends the clip. Its `completion` is called once the file is whole.
    func stopRecording() {
        guard isRecording else { return }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            finishSimulatedClip()
            return
        }
        #endif
        // The camera takes a moment to begin, and a clip that has not begun cannot be ended.
        stopsOnceStarted = true
        queue.async { [weak self] in
            self?.clips.stop()
        }
    }

    /// Ends the clip and keeps nothing of it: the file is deleted, and `completion` gets `nil`.
    func discardRecording() {
        guard isRecording else { return }
        clips.discardsClip = true
        stopRecording()
    }

    #if DEBUG && targetEnvironment(simulator)
    // MARK: Simulator

    private var simulatedClipCompletion: ((YapRecordedClip?) -> Void)?

    /// The Simulator has no camera. In a Debug build the deck still has a camera's worth
    /// to work: the lens stops of an iPhone with three lenses, a shutter that takes a
    /// drawn whiteboard, and clips of it. Everything a photo or a clip goes through after
    /// the camera is the real thing.
    private func adoptSimulatedCamera(for ticket: Int) {
        DispatchQueue.main.async {
            guard self.lifecycle.isCurrent(ticket) else { return }
            self.isSimulated = true
            self.canFocusByHand = true
            self.videoQuality = .hd1080
            self.adoptSimulatedLenses(for: .back)
            // The frames of the drawn camera are not looked at for a page. `-YapSamplePaper` lays one there.
            if YapCameraSample.paper != nil {
                let screen = UIScreen.main.bounds
                self.pageOutline = YapPageQuad(anyOrder: [(0.13, 0.27), (0.9, 0.3), (0.89, 0.5), (0.14, 0.53)].map { YapPagePoint(x: $0.0 * screen.width, y: $0.1 * screen.height) })
            }
        }
    }

    private func adoptSimulatedLenses(for position: AVCaptureDevice.Position) {
        let setup = position == .back
            ? YapCameraZoomSetup(hasUltraWide: true, switchOverZoomFactors: [2, 10], minZoom: 1, maxZoom: 189)
            : YapCameraZoomSetup(hasUltraWide: false, switchOverZoomFactors: [], minZoom: 1, maxZoom: 4, showsLensPicker: false)
        self.position = position
        zoomSetup = setup
        lensOptions = setup.options
        wideRawZoom = CGFloat(setup.wideRawFactor)
        minRawZoom = CGFloat(setup.minRawFactor)
        maxPinchRawZoom = CGFloat(setup.maxPinchRawFactor)
        currentRawZoom = CGFloat(setup.defaultRawFactor)
        resetZoomTracking()
    }

    private func finishSimulatedClip() {
        let startedAt = recordingStartedAt ?? Date()
        let completion = simulatedClipCompletion
        let hasSound = clipAudio == .sound
        simulatedClipCompletion = nil
        let seconds = min(max(Date().timeIntervalSince(startedAt), 1), 20)
        Task { @MainActor in
            var url = await YapCameraSample.clip(seconds: seconds)
            if self.clips.discardsClip, let discarded = url {
                try? FileManager.default.removeItem(at: discarded)
                url = nil
            }
            self.isRecording = false
            self.recordingStartedAt = nil
            completion?(url.map { YapRecordedClip(url: $0, startedAt: startedAt, hasAudio: hasSound) })
        }
    }
    #endif

    // MARK: Zoom

    private func resetZoomTracking() {
        let raw = Double(currentRawZoom)
        opticalHysteresis = YapLensSwitchoverHysteresis(switchOvers: zoomSetup.switchOverRawFactors, initialZoom: raw)
        opticalDetents = YapLensDetentTracker(stops: lensOptions.map(\.rawZoomFactor), initialZoom: raw)
    }

    func cancelOpticalRamp() {
        zoomTicket.withLock { $0 &+= 1 }
        pendingZoom = nil
        zoomAtPinchStart = nil
        opticalCurve = nil
        opticalDisplayLink?.invalidate()
        opticalDisplayLink = nil
        _ = opticalVeilPolicy.update(at: CACurrentMediaTime(), privacyConfirmedOff: false)
        stopSampling()
        previewView?.purgeVeil()
        queue.async { [weak self] in self?.releaseOpticalHold() }
    }

    private func sampleWhileMoving() {
        guard !isSimulated, previewFrame == nil, !zoomSetup.switchOverRawFactors.isEmpty else { return }
        let frame = YapLensFrame()
        previewFrame = frame
        frames.listen("lens-switch") { [weak frame] sample in frame?.receive(sample) }
    }

    private func stopSampling() {
        frames.listen("lens-switch", nil)
        previewFrame?.purge()
        previewFrame = nil
    }

    private func startDisplayLink() {
        guard opticalDisplayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(advanceOpticalRamp(_:)))
        opticalDisplayLink = link
        link.add(to: .main, forMode: .common)
    }

    private func startOpticalRamp(to target: CGFloat) {
        let curve = YapLensTransitionCurve(start: Double(currentRawZoom), target: Double(target))
        cancelOpticalRamp()
        guard curve.duration > 0 else { return }
        resetZoomTracking()
        sampleWhileMoving()
        opticalCurve = curve
        opticalRampStartedAt = CACurrentMediaTime()
        startDisplayLink()
    }

    @objc private func advanceOpticalRamp(_ link: CADisplayLink) {
        guard link === opticalDisplayLink else { return }
        guard isOperable, exposure == nil, UIApplication.shared.applicationState == .active,
              YapSharedStore.shared.isPrivacyLockConfirmedOff() else {
            cancelOpticalRamp()
            return
        }
        let now = CACurrentMediaTime()
        if let curve = opticalCurve {
            let elapsed = now - opticalRampStartedAt
            applyZoom(curve.value(at: elapsed), pinching: false, at: now)
            if elapsed >= curve.duration {
                opticalCurve = nil
                stopSampling()
            }
        }
        let veil = opticalVeilPolicy.update(at: now, privacyConfirmedOff: true)
        previewView?.updateVeil(opacity: veil.opacity, scale: currentRawZoom / veilZoom)
        if !veil.hold && opticalCurve == nil {
            link.invalidate()
            opticalDisplayLink = nil
        }
    }

    private func applyZoom(_ requested: Double, pinching: Bool, at now: TimeInterval) {
        let crossed = opticalHysteresis.move(to: requested, pinching: pinching)
        let raw = CGFloat(opticalHysteresis.zoom)
        guard raw != currentRawZoom else { return }
        if crossed {
            opticalVeilPolicy.crossedSwitchover(at: now)
            veilZoom = currentRawZoom
            if let sample = previewFrame?.take() {
                previewView?.showVeil(sample, angle: previewOrientation.angle)
            }
            startDisplayLink()
        }
        if !opticalDetents.crossed(to: Double(raw)).isEmpty { YapHaptics.light() }
        currentRawZoom = raw
        guard let device else { return }
        let ticket = zoomTicket.withLock { $0 &+= 1; return $0 }
        pendingZoom = ticket
        let holdUntil = opticalVeilPolicy.holdUntil
        queue.async { [weak self] in
            guard let self, self.lifecycle.isWanted, self.input?.device === device,
                  self.zoomTicket.withLock({ $0 }) == ticket, !self.isRefusedByPrivacyLock() else { return }
            if let holdUntil { self.holdOptics(on: device, until: holdUntil) }
            guard self.zoomTicket.withLock({ $0 }) == ticket else { return }
            self.setZoom(raw, on: device)
            let applied = device.videoZoomFactor
            DispatchQueue.main.async {
                guard self.pendingZoom == ticket else { return }
                self.pendingZoom = nil
                self.zoomChanged(to: applied, on: device)
            }
        }
    }

    /// The session queue owns the lock and its deadline. Manual exposure and
    /// white balance, including a change during the hold, belong to the user.
    private var opticalRelease: DispatchWorkItem?
    private var opticalDeadline: TimeInterval?

    private func holdOptics(on device: AVCaptureDevice, until deadline: TimeInterval) {
        let remaining = deadline - CACurrentMediaTime()
        guard remaining > 0, deadline != opticalDeadline else { return }
        if settling == nil {
            guard (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let ae = device.exposureMode == .continuousAutoExposure && device.isExposureModeSupported(.locked)
            let awb = device.whiteBalanceMode == .continuousAutoWhiteBalance && device.isWhiteBalanceModeSupported(.locked)
            if ae { device.exposureMode = .locked }
            if awb { device.whiteBalanceMode = .locked }
            settling = (device, ae, awb)
        }
        opticalRelease?.cancel()
        let release = DispatchWorkItem { [weak self] in self?.releaseOpticalHold() }
        opticalRelease = release
        opticalDeadline = deadline
        queue.asyncAfter(deadline: .now() + remaining, execute: release)
    }

    private func releaseOpticalHold() {
        opticalRelease?.cancel()
        opticalRelease = nil
        guard let (device, ae, awb) = settling, YapSharedStore.shared.isPrivacyLockConfirmedOff(),
              (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        settling = nil
        if ae, device.exposureMode == .locked, device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        if awb, device.whiteBalanceMode == .locked, device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            device.whiteBalanceMode = .continuousAutoWhiteBalance
        }
    }

    /// Sets the zoom at once, inside what the device allows. On the session queue.
    private func setZoom(_ zoom: CGFloat, on device: AVCaptureDevice) {
        guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isRampingVideoZoom {
            device.cancelVideoZoomRamp()
        }
        device.videoZoomFactor = min(max(zoom, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
    }

    /// The session has just started. A zoom set before that is kept, and this makes sure
    /// of it: opening on the ultra-wide is the one thing the camera must not do.
    private func restoreZoomAfterStart() {
        guard let device = input?.device else { return }
        let setup = Self.zoomSetup(for: device, position: device.position)
        let wanted = CGFloat(setup.defaultRawFactor)
        // Only when the zoom fell back to the widest lens. Any other zoom is the user's.
        guard wanted > device.minAvailableVideoZoomFactor,
              abs(device.videoZoomFactor - device.minAvailableVideoZoomFactor) < 0.01 else { return }
        setZoom(wanted, on: device)
    }

    private func observeZoom(of device: AVCaptureDevice) {
        zoomObservation?.invalidate()
        zoomObservation = device.observe(\.videoZoomFactor, options: [.new]) { [weak self] device, _ in
            let zoom = device.videoZoomFactor
            DispatchQueue.main.async {
                self?.zoomChanged(to: zoom, on: device)
            }
        }
    }

    /// The device says its zoom changed: a ramp on its way, a pinch, or the Camera
    /// Control's slider. Main thread.
    private func zoomChanged(to zoom: CGFloat, on device: AVCaptureDevice) {
        // While the camera is away its zoom is not one the user chose.
        guard device == self.device, heldZoom == nil, pendingZoom == nil, opticalCurve == nil,
              lifecycle.isWanted, zoom == device.videoZoomFactor, abs(zoom - currentRawZoom) > 0.001 else { return }
        currentRawZoom = zoom
        resetZoomTracking()
    }

    /// A tap on a stop in the lens picker: the camera glides there.
    func selectLens(_ option: YapCameraLensOption) {
        guard isOperable, exposure == nil, lensOptions.contains(option) else { return }
        guard UIApplication.shared.applicationState == .active, YapSharedStore.shared.isPrivacyLockConfirmedOff() else {
            cancelOpticalRamp()
            return
        }
        let target = CGFloat(zoomSetup.clamped(option.rawZoomFactor))
        startOpticalRamp(to: target)
    }

    /// Where the zoom was as two fingers came down. Main thread.
    private var zoomAtPinchStart: CGFloat?
    var isPinched: Bool { zoomAtPinchStart != nil }

    /// Two fingers zoom from where the zoom was. Returns where they want it, of the widest there is: below 1 it is wider
    /// than any lens.
    func pinch(by scale: CGFloat) -> Double {
        if zoomAtPinchStart == nil { cancelOpticalRamp() }
        let start = zoomAtPinchStart ?? currentRawZoom
        zoomAtPinchStart = start
        setPinchZoom(rawFactor: start * scale)
        return Double(start * scale / max(0.01, minRawZoom))
    }

    func endPinch() {
        zoomAtPinchStart = nil
        stopSampling()
    }

    /// `1.4×`, as the user counts it.
    var zoomLabel: String {
        YapCameraLensPlanner.formattedZoom(
            YapCameraLensPlanner.displayFactor(forRawZoom: Double(currentRawZoom), wideRawFactor: Double(wideRawZoom)), isSelected: true)
    }

    /// A pinch on the viewfinder: the zoom follows the fingers, between the widest lens
    /// and ten times the main one.
    func setPinchZoom(rawFactor: CGFloat) {
        guard isOperable, exposure == nil, rawFactor.isFinite, UIApplication.shared.applicationState == .active,
              YapSharedStore.shared.isPrivacyLockConfirmedOff() else {
            cancelOpticalRamp()
            return
        }
        if opticalCurve != nil { cancelOpticalRamp() }
        if isPinched { sampleWhileMoving() }
        let clamped = min(max(rawFactor, minRawZoom), max(minRawZoom, maxPinchRawZoom))
        applyZoom(Double(clamped), pinching: isPinched, at: CACurrentMediaTime())
    }

    // MARK: Coming Back

    /// iOS has taken the camera: a call, another app, the heat. On whatever thread.
    @objc private func sessionWasInterrupted(_ notification: Notification) {
        let code = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
        yapLog(.app, "camera.interrupted", ["reason": code])
        holdZoomNow()
        queue.async { [weak self] in
            guard let self, let ticket = self.activeTicket, self.lifecycle.isCurrent(ticket) else { return }
            // A clip that iOS has not ended itself ends here, and is saved.
            self.clips.stop()
            DispatchQueue.main.async {
                self.cancelExposure()
                guard self.lifecycle.isCurrent(ticket) else { return }
                self.holdZoom()
                self.interruption = YapCameraInterruption(reasonCode: code)
            }
        }
    }

    @objc private func sessionInterruptionEnded(_ notification: Notification) {
        yapLog(.app, "camera.interruption_ended")
        queue.async { [weak self] in
            guard let self else { return }
            guard let ticket = self.activeTicket, self.lifecycle.isCurrent(ticket) else {
                // Nothing on screen: whatever iOS has just given back is not wanted.
                self.session.stopRunning()
                return
            }
            self.bringBack(ticket, after: 0)
        }
    }

    @objc private func sessionFailed(_ notification: Notification) {
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
        let wasReset = error?.domain == AVFoundationErrorDomain
            && error?.code == AVError.Code.mediaServicesWereReset.rawValue
        yapLog(.app, "camera.runtime_error", ["code": error?.code, "reset": wasReset])
        holdZoomNow()
        queue.async { [weak self] in
            guard let self, let ticket = self.activeTicket, self.lifecycle.isCurrent(ticket) else { return }
            self.failPendingPhoto()
            DispatchQueue.main.async { self.cancelExposure() }
            self.retry(ticket, mediaServicesWereReset: wasReset)
        }
    }

    /// The next try, after its wait, or "Camera Unavailable" when there have been enough. On
    /// the session queue.
    private func retry(_ ticket: Int, mediaServicesWereReset: Bool) {
        #if DEBUG && targetEnvironment(simulator)
        // The session without a camera fails after a few seconds. The made-up one is not its.
        if isSimulated {
            DispatchQueue.main.async { self.isRecovering = false }
            return
        }
        #endif
        if mediaServicesWereReset {
            needsRebuild = true
        }
        // One failure can be told more than once. It is one try.
        guard !isRetryPending else { return }
        guard let attempt = retries.next(
            now: ProcessInfo.processInfo.systemUptime, mediaServicesWereReset: mediaServicesWereReset
        ) else {
            yapLog(.app, "camera.gave_up", ["tries": retries.used])
            // "Try Again" sets the camera up from the start.
            isConfigured = false
            session.stopRunning()
            DispatchQueue.main.async {
                guard self.lifecycle.isCurrent(ticket) else { return }
                self.isRecovering = false
                self.interruption = nil
                self.state = .failed
            }
            return
        }
        isRetryPending = true
        if attempt.rebuilds {
            needsRebuild = true
        }
        DispatchQueue.main.async {
            guard self.lifecycle.isCurrent(ticket) else { return }
            self.holdZoom()
            self.isRecovering = true
            if self.state == .failed {
                self.state = .starting
            }
        }
        bringBack(ticket, after: attempt.delay)
    }

    /// Runs the session again as the user had it: the same camera, zoom, and clips with or
    /// without sound.
    /// On the session queue.
    private func bringBack(_ ticket: Int, after delay: TimeInterval) {
        returnNumber += 1
        let number = returnNumber
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.returnNumber == number, self.lifecycle.isCurrent(ticket) else { return }
            self.prepareReturn(ticket, number: number)
        }
    }

    /// The camera is in the session again, and then the main thread is asked for the zoom and
    /// for who has the microphone: as late as can be, a meeting may have been started.
    private func prepareReturn(_ ticket: Int, number: Int) {
        isRetryPending = false
        failPendingPhoto()
        // Taken away (again) meanwhile: the end of that brings it back.
        guard !session.isInterrupted else {
            DispatchQueue.main.async {
                guard self.lifecycle.isCurrent(ticket) else { return }
                self.isRecovering = false
                if self.interruption == nil {
                    self.interruption = .other
                }
            }
            return
        }
        if needsRebuild || !isConfigured || hasLostFormat {
            guard configure(position: wantedPosition) == nil else {
                retry(ticket, mediaServicesWereReset: false)
                return
            }
            needsRebuild = false
            isConfigured = true
        }
        DispatchQueue.main.async {
            guard self.lifecycle.isCurrent(ticket) else { return }
            let zoom = self.heldZoom ?? self.currentRawZoom
            let track = self.plannedClipTrack()
            self.queue.async {
                guard self.returnNumber == number, self.lifecycle.isCurrent(ticket) else { return }
                self.resume(ticket, zoom: zoom, track: track)
            }
        }
    }

    private func resume(_ ticket: Int, zoom: CGFloat, track: YapClipAudio.Track) {
        var sounds: YapClipAudio.Track?
        // A clip that is recording has the camera back already.
        if !clips.isRecording {
            session.beginConfiguration()
            sounds = clips.reattach(to: session, track: track)
            session.commitConfiguration()
            sessionTrack = sounds ?? .pictureOnly(.chosen)
        }
        // The camera can have been away for as long as a call.
        guard !isRefusedByPrivacyLock(ticket) else { return }
        pages.isPaused = false
        if !session.isRunning {
            session.startRunning()
        }
        guard lifecycle.isCurrent(ticket) else {
            // Closed while it was starting, as in `configureAndRun`.
            session.stopRunning()
            return
        }
        guard session.isRunning else {
            if !session.isInterrupted {
                retry(ticket, mediaServicesWereReset: false)
            }
            return
        }
        var restored = zoom
        if let device = input?.device {
            let setup = Self.zoomSetup(for: device, position: device.position)
            restored = CGFloat(setup.clamped(Double(zoom)))
            setZoom(restored, on: device)
            holdFocus()
            adaptFrameRate()
        }
        DispatchQueue.main.async {
            guard self.lifecycle.isCurrent(ticket) else { return }
            self.heldZoom = nil
            self.cancelOpticalRamp()
            self.currentRawZoom = restored
            self.resetZoomTracking()
            if let sounds {
                self.clipAudio = sounds
            }
            self.interruption = nil
            self.isRecovering = false
            self.state = .running
            if track == .sound, let sounds, sounds != .sound {
                self.restoreSound(ticket, tries: 3)
            }
        }
    }

    /// The call that has just ended can keep the microphone for a moment longer than the
    /// camera. Asked for again, so that the clips after it are not all silent. Main thread.
    private func restoreSound(_ ticket: Int, tries: Int) {
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.lifecycle.isCurrent(ticket), self.isOperable,
                  !self.isRecording, !self.isSwitchingSound, self.plannedClipTrack() == .sound else { return }
            self.queue.async { [weak self] in
                guard let self, self.lifecycle.isCurrent(ticket), self.session.isRunning,
                      !self.clips.isRecording else { return }
                self.session.beginConfiguration()
                let sounds = self.clips.reattach(to: self.session, track: .sound)
                self.session.commitConfiguration()
                self.sessionTrack = sounds ?? .pictureOnly(.chosen)
                DispatchQueue.main.async {
                    guard self.lifecycle.isCurrent(ticket) else { return }
                    if sounds == .sound {
                        self.clipAudio = .sound
                    } else {
                        self.restoreSound(ticket, tries: tries - 1)
                    }
                }
            }
        }
    }

    /// Ahead of what the camera itself says its zoom is once it has been taken away.
    private func holdZoomNow() {
        DispatchQueue.main.async {
            guard self.state == .running else { return }
            self.holdZoom()
        }
    }

    /// Main thread. The first one counts: what the camera says after that is not the user's.
    private func holdZoom() {
        cancelOpticalRamp()
        if heldZoom == nil {
            heldZoom = currentRawZoom
        }
    }

    /// A photo the camera failed under will not come any more. On the session queue.
    private func failPendingPhoto() {
        takenID = nil
        taken = (nil, nil)
        order = nil
        guard let completion else { return }
        self.completion = nil
        onAccepted = nil
        DispatchQueue.main.async {
            self.isCapturing = false
            completion(nil)
        }
    }

    // MARK: Heat

    /// Fewer frames as the camera heats up, before iOS switches it off. On the session queue.
    private func observePressure(of device: AVCaptureDevice) {
        pressureObservation?.invalidate()
        settleFrameRate(of: device)
        tellPressure(of: device)
        pressureObservation = device.observe(\.systemPressureState) { [weak self] device, _ in
            self?.queue.async {
                self?.adaptFrameRate()
                self?.tellPressure(of: device)
            }
        }
    }

    /// What is drawn over the viewfinder goes by it, and a long exposure ends before iOS ends the camera.
    private func tellPressure(of device: AVCaptureDevice) {
        let next = Self.pressure(of: device)
        DispatchQueue.main.async {
            if self.pressure != next { self.pressure = next }
            if next >= .critical { self.cancelExposure("Too warm. The long exposure was stopped.") }
        }
    }

    /// The camera or its format has changed: how fast it runs by itself is read again.
    private func settleFrameRate(of device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        if smoothFormat != nil, let rate = setFrameRate(YapViewfinderFormatPolicy.smoothRate, on: device, in: device.activeFormat) {
            baseFrameRate = rate
        } else {
            device.activeVideoMinFrameDuration = .invalid
            device.activeVideoMaxFrameDuration = .invalid
            let shortest = device.activeVideoMinFrameDuration.seconds
            baseFrameRate = shortest.isFinite && shortest > 0 ? 1 / shortest : 0
        }
        device.unlockForConfiguration()
        frameRate = baseFrameRate
        let frame = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        yapLog(.app, "camera.format", [
            "width": Int(frame.width), "height": Int(frame.height), "fps": Int(baseFrameRate.rounded()),
            "photo_width": Int(output.maxPhotoDimensions.width), "photo_height": Int(output.maxPhotoDimensions.height),
            "is_smooth": smoothFormat != nil
        ])
        adaptFrameRate()
    }

    /// Holds the camera, which is locked for it, to `rate`, or to the nearest it can be set to: in the
    /// dark it may still go down to `YapViewfinderFormatPolicy.slowestRate`, for a picture that can be
    /// seen. Returns what it was set to, or `nil` when it was left as it is.
    @discardableResult
    private func setFrameRate(_ rate: Double, on device: AVCaptureDevice, in format: AVCaptureDevice.Format) -> Double? {
        let ranges = format.videoSupportedFrameRateRanges.map { $0.minFrameRate...$0.maxFrameRate }
        let limits = Self.effectLimits(of: device, in: format)
        guard let fastest = YapCameraResiliencePolicy.supportedFrameRate(rate, ranges: ranges, limits: limits),
              let slowest = YapCameraResiliencePolicy.supportedFrameRate(
                YapViewfinderFormatPolicy.slowestRate(for: fastest), ranges: ranges, limits: limits) else { return nil }
        let shortest = CMTime(value: 1, timescale: CMTimeScale(fastest))
        let longest = CMTime(value: 1, timescale: CMTimeScale(min(slowest, fastest)))
        // Neither may be on the wrong side of the other at any time.
        if device.activeVideoMaxFrameDuration < shortest { device.activeVideoMaxFrameDuration = longest }
        device.activeVideoMinFrameDuration = shortest
        device.activeVideoMaxFrameDuration = longest
        return fastest
    }

    private func adaptFrameRate() {
        guard let device = input?.device, baseFrameRate > 0 else { return }
        let pressure = Self.pressure(of: device)
        // A page's edge is the first thing to go without when the camera is hot.
        pages.isSlowedDown = pressure != .nominal
        let wanted = YapCameraResiliencePolicy.frameRate(
            base: baseFrameRate, pressure: pressure, current: frameRate, isRecording: clips.isRecording
        )
        guard abs(wanted - frameRate) > 0.5 else { return }
        if wanted >= baseFrameRate {
            guard (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if smoothFormat == nil || setFrameRate(baseFrameRate, on: device, in: device.activeFormat) == nil {
                device.activeVideoMinFrameDuration = .invalid
                device.activeVideoMaxFrameDuration = .invalid
            }
            frameRate = baseFrameRate
        } else {
            guard let rate = YapCameraResiliencePolicy.supportedFrameRate(
                wanted,
                ranges: device.activeFormat.videoSupportedFrameRateRanges.map { $0.minFrameRate...$0.maxFrameRate },
                limits: Self.effectLimits(of: device, in: device.activeFormat)
            ), rate < frameRate || !clips.isRecording, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let duration = CMTime(value: 1, timescale: CMTimeScale(rate))
            // The longest first: the shortest may not be over it.
            if device.activeVideoMaxFrameDuration < duration {
                device.activeVideoMaxFrameDuration = duration
            }
            device.activeVideoMinFrameDuration = duration
            frameRate = rate
        }
        yapLog(.app, "camera.frame_rate", ["fps": Int(frameRate.rounded()), "pressure": pressure.rawValue])
    }

    private static func pressure(of device: AVCaptureDevice) -> YapCameraPressure {
        switch device.systemPressureState.level {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        case .shutdown: return .shutdown
        default: return .nominal
        }
    }

    /// The frame rates the video effects that are on in Control Center allow.
    private static func effectLimits(of device: AVCaptureDevice, in format: AVCaptureDevice.Format) -> [ClosedRange<Double>] {
        var limits: [AVFrameRateRange?] = []
        if device.isCenterStageActive { limits.append(format.videoFrameRateRangeForCenterStage) }
        if device.isPortraitEffectActive { limits.append(format.videoFrameRateRangeForPortraitEffect) }
        if device.isStudioLightActive { limits.append(format.videoFrameRateRangeForStudioLight) }
        if #available(iOS 18.0, *), device.isBackgroundReplacementActive {
            limits.append(format.videoFrameRateRangeForBackgroundReplacement)
        }
        return limits.compactMap { $0 }.map { $0.minFrameRate...$0.maxFrameRate }
    }

    /// The Camera Control's own zoom and exposure sliders, on iPhones that have it. A light
    /// press shows them; a full press is the shutter (`AVCaptureEventInteraction`).
    @available(iOS 18.0, *)
    private func configureCameraControl(for device: AVCaptureDevice) {
        guard session.supportsControls else { return }
        for control in session.controls {
            session.removeControl(control)
        }
        let controls: [AVCaptureControl] = [
            AVCaptureSystemZoomSlider(device: device),
            AVCaptureSystemExposureBiasSlider(device: device)
        ]
        for control in controls where session.canAddControl(control) {
            session.addControl(control)
        }
        session.setControlsDelegate(self, queue: queue)
    }

    func flip() {
        // Not in the middle of a clip: the camera would change under it.
        guard isOperable, !isRecording, !isSwitchingSound, YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        cancelOpticalRamp()
        cancelExposure()
        if exposureBias != 0 { exposureBias = 0 }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            adoptSimulatedLenses(for: position == .back ? .front : .back)
            return
        }
        #endif
        queue.async { [weak self] in
            guard let self, self.isConfigured, !self.isRefusedByPrivacyLock() else { return }
            let current = self.input?.device.position ?? .back
            let next: AVCaptureDevice.Position = current == .back ? .front : .back
            self.letGoOfFocus()
            guard self.configure(position: next) != nil else { return }
            // No such camera, or it would not start: go back to the one that works.
            if let problem = self.configure(position: current) {
                // "Try Again" sets it up from the start.
                self.isConfigured = false
                DispatchQueue.main.async {
                    // Only while the viewfinder is still up.
                    if self.state == .running {
                        self.state = problem
                    }
                }
            }
        }
    }

    /// Takes one photo. `accepted` is called on the main thread once the camera has taken the
    /// request on and is about to expose, which is when the viewfinder may blink: a blink for a
    /// photo that is never taken would be a lie. `completion` gets the camera's file (HEIC or
    /// JPEG) on the main thread, or `nil` when nothing was taken.
    func capturePhoto(accepted: @escaping () -> Void, _ completion: @escaping (YapTakenPhoto?) -> Void) {
        guard isOperable, !isCapturing, !isRecording else { return }
        isCapturing = true
        isShotCalledOff = false
        let craft = craft
        guard !expose(craft, accepted, completion) else { return }
        #if DEBUG && targetEnvironment(simulator)
        if isSimulated {
            accepted()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self.develop((YapCameraSample.whiteboardPhoto(), nil), craft, completion)
            }
            return
        }
        #endif
        let angle = captureRotationAngle()
        queue.async { [weak self] in
            guard let self else { return }
            guard !self.isRefusedByPrivacyLock(), self.session.isRunning, let connection = self.output.connection(with: .video) else {
                DispatchQueue.main.async {
                    self.isCapturing = false
                    completion(nil)
                }
                return
            }
            if let angle, connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            self.completion = completion
            self.onAccepted = accepted
            self.order = craft
            self.taken = (nil, nil)
            self.light = self.input.map { Self.light(on: $0.device) } ?? (nil, nil)
            let settings = self.photoSettings(isNatural: craft?.isNatural == true, through: connection)
            settings.maxPhotoDimensions = self.output.maxPhotoDimensions
            if self.output.isContentAwareDistortionCorrectionEnabled, settings.rawPhotoPixelFormatType == 0 {
                settings.isAutoContentAwareDistortionCorrectionEnabled = true
            }
            settings.flashMode = .off
            self.takenID = settings.uniqueID
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    // MARK: Long Exposure

    /// Keeps the shutter open for `exposureLength`. `false` when it is not to be, or cannot be now, and the
    /// photo is an ordinary one. What comes of it goes the way of any photo: it is developed, and whoever
    /// took it asks Privacy Lock again before it is kept.
    private func expose(_ order: YapFilmOrder?, _ accepted: @escaping () -> Void, _ completion: @escaping (YapTakenPhoto?) -> Void) -> Bool {
        guard exposureLength != .off else { return false }
        // Not an ordinary photo either.
        guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else {
            isShotCalledOff = true
            isCapturing = false
            completion(nil)
            return true
        }
        if let refusal = YapLongExposurePolicy.refusal(
            givesFrames: givesFrames || isSimulated, pressure: pressure,
            // The Simulator has no limit, and says 0.
            freeBytes: isSimulated ? nil : UInt64(os_proc_available_memory())
        ) {
            notes.send(refusal.hint)
            return false
        }
        let shot = YapLongExposureShot(engine: YapLongExposureEngine(
            length: exposureLength, pressure: pressure, angle: isSimulated ? 0 : captureRotationAngle() ?? previewOrientation.angle,
            isLocked: { !YapSharedStore.shared.isPrivacyLockConfirmedOff() }
        ) { [weak self] ending in
            DispatchQueue.main.async {
                guard let self else { return completion(nil) }
                self.exposureEnded(ending, order, accepted, completion)
            }
        }, length: exposureLength)
        cancelOpticalRamp()
        exposure = shot
        holdPageWatch(true)
        queue.async { [weak self] in
            // Refused, the viewfinder closes, and the exposure with it.
            guard let self, !self.isRefusedByPrivacyLock(), let device = self.input?.device,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            self.stillDevice = device
            YapCameraStillness.hold(device)
        }
        frames.listen(Self.exposureKey) { [engine = shot.engine] sample in
            if let frame = CMSampleBufferGetImageBuffer(sample) { engine.see(frame) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + shot.deadline) { [weak engine = shot.engine] in engine?.finish() }
        // The blink is for the photo, once there is one.
        YapHaptics.light()
        AccessibilityNotification.Announcement("Long exposure. Hold still.").post()
        return true
    }

    /// The shutter was pressed again: it ends with what there is.
    func finishExposure() { exposure?.engine.finish() }

    /// Nothing is kept of it. The picture is gone from the viewfinder and from memory.
    func cancelExposure(_ note: String? = nil) {
        guard let exposure else { return }
        frames.listen(Self.exposureKey, nil)
        exposure.engine.cancel()
        if let note { notes.send(note) }
    }

    @objc private func memoryIsShort() {
        DispatchQueue.main.async { self.cancelExposure("Not enough memory. The long exposure was stopped.") }
    }

    /// Main thread, once for each.
    private func exposureEnded(
        _ ending: YapLongExposureEngine.Ending, _ order: YapFilmOrder?, _ accepted: () -> Void, _ completion: @escaping (YapTakenPhoto?) -> Void
    ) {
        frames.listen(Self.exposureKey, nil)
        exposure = nil
        holdPageWatch(false)
        // The one that was locked, which after Flip is not the one in use.
        queue.async {
            guard let device = self.stillDevice else { return }
            self.stillDevice = nil
            guard (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            YapCameraStillness.release(device, keepsFocus: self.heldFocus != nil)
        }
        // The lock can have come on since the photo was made. Then there is no blink, and nothing to develop.
        let ending = YapSharedStore.shared.isPrivacyLockConfirmedOff() ? ending : .cancelled
        switch ending {
        case .photo(let data, let isShort):
            if isShort { notes.send("Moved too much. Hold steadier for a longer trail.") }
            accepted()
            develop((data, nil), order, completion)
        case .nothing, .cancelled:
            isShotCalledOff = ending == .cancelled
            isCapturing = false
            completion(nil)
        }
    }

    /// As ever, or for Natural. What the sensor saw is asked for only as `YapNaturalOpticsPlan` allows
    /// it, and with the camera's own file beside it. On the session queue.
    private func photoSettings(isNatural: Bool, through connection: AVCaptureConnection) -> AVCapturePhotoSettings {
        let size = output.maxPhotoDimensions
        let plan = YapNaturalOpticsPlan.plan(isOn: isNatural, YapNaturalOpticsConditions(
            bayerFormats: output.availablePhotoCodecTypes.contains(.jpeg)
                ? output.availableRawPhotoPixelFormatTypes.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) } : [],
            rawZoom: Double(input?.device.videoZoomFactor ?? 0), scaleAndCrop: Double(connection.videoScaleAndCropFactor),
            isZooming: input?.device.isRampingVideoZoom ?? true, freeBytes: UInt64(os_proc_available_memory()),
            photoLongEdge: Int(max(size.width, size.height))
        ))
        let settings: AVCapturePhotoSettings
        switch plan {
        case .standard, .processed:
            settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .quality
        case .sensor(let format):
            settings = AVCapturePhotoSettings(rawPixelFormatType: format, processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            // AVFoundation rejects any other priority for Bayer RAW, even with a JPEG companion.
            settings.photoQualityPrioritization = .speed
        }
        return settings
    }

    /// The photo as it was ordered, off the main thread, and then to whoever took it, with the camera's own file
    /// for its negative. One that was not ordered to be anything is that file.
    private func develop(
        _ taken: (file: Data?, sensor: Data?), _ order: YapFilmOrder?, _ completion: @escaping (YapTakenPhoto?) -> Void,
        light: (kelvin: Double?, iso: Double?) = (nil, nil)
    ) {
        func hand(over data: Data?) {
            let original = order.flatMap { order in
                taken.file.map { YapCameraOriginal(file: $0, recipe: order.kept, kelvin: light.kelvin, iso: light.iso) }
            }
            DispatchQueue.main.async {
                self.isCapturing = false
                completion(data.map { YapTakenPhoto(photo: $0, original: original) })
            }
        }
        guard let order, let any = taken.file ?? taken.sensor else {
            hand(over: taken.file)
            return
        }
        darkroom.async {
            // The lock can have come on since the shutter. Then it is not developed, and not kept either.
            guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else {
                hand(over: nil)
                return
            }
            hand(over: autoreleasepool { YapFilmDeveloper.develop(any, sensor: taken.sensor, order) } ?? any)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, willBeginCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        queue.async {
            guard let accepted = self.onAccepted else { return }
            self.onAccepted = nil
            DispatchQueue.main.async(execute: accepted)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let id = photo.resolvedSettings.uniqueID, isSensor = photo.isRawPhoto, isLast = photo.photoCount >= photo.resolvedSettings.expectedPhotoCount
        // `completion` is only ever touched on the session queue.
        queue.async {
            guard self.takenID == id else { return }
            if isSensor { self.taken.sensor = data } else { self.taken.file = data }
            if isLast { self.finishPhoto() }
        }
    }

    /// Nothing more comes of it: also when it failed before there was a photo.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let id = resolvedSettings.uniqueID
        queue.async { if self.takenID == id { self.finishPhoto() } }
    }

    /// On the session queue. Whatever else is heard of this photo is not about the next one.
    private func finishPhoto() {
        takenID = nil
        guard let completion else { return }
        self.completion = nil
        onAccepted = nil
        develop(taken, order, completion, light: light)
        taken = (nil, nil)
        order = nil
    }
}

/// A photo as it comes out of the camera: as it is kept, and as the camera took it.
struct YapTakenPhoto {
    var photo: Data
    var original: YapCameraOriginal?
}

@available(iOS 18.0, *)
extension YapCameraController: AVCaptureSessionControlsDelegate {
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}

// MARK: - Formats

private extension YapViewfinderFormat.Size {
    init(_ size: CMVideoDimensions) {
        self.init(width: Int(size.width), height: Int(size.height))
    }
}

private extension YapViewfinderFormat {
    init(_ format: AVCaptureDevice.Format) {
        let colour: Colour
        switch format.formatDescription.mediaSubType.rawValue {
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: colour = .fullRange
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: colour = .videoRange
        default: colour = .other
        }
        self.init(
            frame: Size(CMVideoFormatDescriptionGetDimensions(format.formatDescription)),
            frameRates: format.videoSupportedFrameRateRanges.map { $0.minFrameRate...$0.maxFrameRate },
            photos: format.supportedMaxPhotoDimensions.map(Size.init),
            hasHighPhotoQuality: format.isHighPhotoQualitySupported,
            supportsP3: format.supportedColorSpaces.contains(.P3_D65),
            isBinned: format.isVideoBinned,
            fieldOfView: Double(format.videoFieldOfView), nativeZooms: format.secondaryNativeResolutionZoomFactors.count,
            colour: colour
        )
    }
}

// MARK: - The Page in the Viewfinder

/// Looks for a page in the camera's frames, a few times a second and small, and says when one
/// has held still (`YapPageStability`).
///
/// Frames come on one queue and are looked at on another. The first has nothing to do but pass them
/// on, so the drawn viewfinder gets every frame, and the second is behind everything else there is
/// to do. A frame that comes while the last is still being looked at is not looked at.
final class YapPageWatcher: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// The settled page, in the frame's own terms, or `nil` once there is none. On a queue of
    /// its own, and only when it has changed.
    var onChange: ((YapPageQuad?) -> Void)?
    /// The same frames, for whoever else wants them: a camera gives them once.
    let frames = YapCameraFrameTap()

    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "com.yap-dictate.ios.camera.frames", qos: .userInteractive)
    private let looking = DispatchQueue(label: "com.yap-dictate.ios.camera.page", qos: .utility)
    private let lock = NSLock()
    private var isLooking = false
    private var paused = true
    private var held = false
    private var slowedDown = false
    /// Only touched on `queue`.
    private var lastLook: TimeInterval = 0
    // Only touched on `looking`.
    private var stability = YapPageStability()
    private var shown: YapPageQuad?

    /// Nothing is looked for: a clip is being recorded, or the viewfinder is gone.
    var isPaused: Bool {
        get { lock.withLock { paused || held } }
        set {
            lock.withLock { paused = newValue }
            if newValue { forget() }
        }
    }

    /// Nor while this is on, whatever else begins and ends meanwhile.
    var isHeld: Bool {
        get { lock.withLock { held } }
        set {
            lock.withLock { held = newValue }
            if newValue { forget() }
        }
    }

    private func forget() {
        looking.async {
            self.stability.reset()
            self.show(nil)
        }
    }

    /// The camera is getting warm: looked for less often.
    var isSlowedDown: Bool {
        get { lock.withLock { slowedDown } }
        set { lock.withLock { slowedDown = newValue } }
    }

    /// Inside a configuration, on the session queue. A camera that will not give frames beside
    /// a movie is left as it is.
    func attach(to session: AVCaptureSession) {
        // Each time: another camera comes with a connection of its own.
        defer { leaveFramesAsTheyLie() }
        guard !session.outputs.contains(output) else { return }
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        // No larger than the screen: a page is as easy to find, at a fraction of the work.
        output.automaticallyConfiguresOutputBufferDimensions = false
        output.deliversPreviewSizedOutputBuffers = true
    }

    /// On the session queue.
    func isAttached(to session: AVCaptureSession) -> Bool {
        session.outputs.contains(output) && output.connection(with: .video) != nil
    }

    /// The front camera of an iPad from 2024 on turns its frames by 180° unless it is told not to. The
    /// page's corners and the drawn viewfinder both count on a frame that lies as the sensor does.
    private func leaveFramesAsTheyLie() {
        guard let connection = output.connection(with: .video), connection.videoRotationAngle != 0,
              connection.isVideoRotationAngleSupported(0) else { return }
        connection.videoRotationAngle = 0
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frames.pass(sampleBuffer)
        let now = ProcessInfo.processInfo.systemUptime
        guard YapViewfinderAnalysis.isDue(at: now, last: lastLook, isWarm: isSlowedDown), !isPaused,
              let frame = CMSampleBufferGetImageBuffer(sampleBuffer),
              lock.withLock({ () -> Bool in
                  defer { isLooking = true }
                  return !isLooking
              }) else { return }
        lastLook = now
        looking.async { [self] in
            // The one frame is let go of as soon as it has been looked at.
            autoreleasepool { look(at: frame, taken: now) }
            lock.withLock { isLooking = false }
        }
    }

    private func look(at frame: CVPixelBuffer, taken: TimeInterval) {
        guard !isPaused else { return }
        let settled = stability.see(YapPageVision.page(inFrame: frame), at: taken)
        // A clip may have begun while this was looking.
        guard !isPaused else { return }
        show(settled)
    }

    private func show(_ quad: YapPageQuad?) {
        guard quad != shown else { return }
        shown = quad
        onChange?(quad)
    }
}

/// One replaceable frame during manual or animated zoom. No image is
/// dispatched to main, where it could outlive cancellation.
private final class YapLensFrame: @unchecked Sendable {
    private let lock = NSLock()
    private var sample: CMSampleBuffer?
    private var closed = false

    func receive(_ frame: CMSampleBuffer) {
        guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return purge() }
        lock.withLock { if !closed { sample = frame } }
    }

    func take() -> CMSampleBuffer? {
        lock.withLock {
            defer { sample = nil }
            return sample
        }
    }

    func purge() {
        lock.withLock {
            closed = true
            sample = nil
        }
    }
}

// MARK: - Preview

/// The viewfinder. It also carries the interaction that makes the hardware buttons a shutter.
///
/// It shows the controller's preview layer and leaves the layer's session alone, also as it is
/// taken down: see `YapCameraController`.
private final class YapCameraPreviewUIView: UIView {
    private let previewLayer: AVCaptureVideoPreviewLayer
    private var veil: AVSampleBufferDisplayLayer?

    var onShutter: ((YapShutterEvent) -> Void)?
    /// The hardware buttons are the shutter's. Off as soon as anything covers the viewfinder, and
    /// they are the volume again.
    var isShutterEnabled = false {
        didSet {
            guard isShutterEnabled != oldValue, #available(iOS 17.2, *) else { return }
            (captureInteraction as? AVCaptureEventInteraction)?.isEnabled = isShutterEnabled
        }
    }
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var captureInteraction: UIInteraction?

    init(previewLayer: AVCaptureVideoPreviewLayer) {
        self.previewLayer = previewLayer
        super.init(frame: .zero)
        backgroundColor = .black
        layer.addSublayer(previewLayer)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// The interaction is on the view exactly as long as the view is in a window.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            purgeVeil()
            removeCaptureInteraction()
        } else {
            installCaptureInteraction()
        }
    }

    /// The Camera Control and both volume buttons are the shutter and nothing else: a click is
    /// a photo, on release, and a hold is a clip, exactly as in Camera. Both of iOS's kinds of
    /// press come to the one handler, so neither changes a mode.
    private func installCaptureInteraction() {
        guard captureInteraction == nil, #available(iOS 17.2, *) else { return }
        let interaction = AVCaptureEventInteraction { [weak self] event in
            // A press that arrives after the viewfinder went away takes nothing.
            guard let self, self.window != nil else { return }
            switch event.phase {
            case .began: self.onShutter?(.began)
            case .ended: self.onShutter?(.ended)
            case .cancelled: self.onShutter?(.cancelled)
            @unknown default: self.onShutter?(.cancelled)
            }
        }
        interaction.isEnabled = isShutterEnabled
        addInteraction(interaction)
        captureInteraction = interaction
    }

    private func removeCaptureInteraction() {
        guard let captureInteraction else { return }
        removeInteraction(captureInteraction)
        self.captureInteraction = nil
    }

    /// The viewfinder is being taken down: the hardware buttons stop being a shutter here
    /// and now. The session is stopping on its own queue meanwhile, and nothing here may wait
    /// for it.
    func tearDown() {
        removeCaptureInteraction()
        onShutter = nil
        rotation = nil
        purgeVeil()
    }

    // AVCaptureVideoPreviewLayer renders out of process. Use a copy of the
    // preview-sized sample so changing display timing cannot affect recording.
    func showVeil(_ sample: CMSampleBuffer, angle: CGFloat) {
        purgeVeil()
        guard window != nil, !bounds.isEmpty, YapSharedStore.shared.isPrivacyLockConfirmedOff(),
              let copy = try? CMSampleBuffer(copying: sample) else { return }
        guard copy.numSamples > 0 else { return }
        copy.sampleAttachments[0][.displayImmediately] = true
        let overlay = AVSampleBufferDisplayLayer()
        overlay.videoGravity = .resizeAspectFill
        overlay.position = CGPoint(x: bounds.midX, y: bounds.midY)
        overlay.bounds.size = abs(sin(angle * .pi / 180)) > 0.5 ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        overlay.setAffineTransform(CGAffineTransform(rotationAngle: angle * .pi / 180))
        layer.addSublayer(overlay)
        overlay.sampleBufferRenderer.enqueue(copy)
        veil = overlay
    }

    func updateVeil(opacity: Double, scale: CGFloat) {
        guard let veil else { return }
        guard opacity > 0 else { return purgeVeil() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        veil.opacity = Float(opacity)
        veil.setValue(scale, forKeyPath: "transform.scale")
        CATransaction.commit()
    }

    func purgeVeil() {
        veil?.removeFromSuperlayer()
        veil?.sampleBufferRenderer.flush(removingDisplayedImage: true)
        veil = nil
    }

    func setDevice(_ device: AVCaptureDevice?) {
        guard rotation?.device != device else {
            // The same camera, put back into the session, comes with a connection of its own.
            applyPreviewRotation()
            return
        }
        rotation = device.map { AVCaptureDevice.RotationCoordinator(device: $0, previewLayer: previewLayer) }
        applyPreviewRotation()
    }

    /// The angle that makes a photo taken now upright, however the iPhone is held.
    var captureRotationAngle: CGFloat? {
        rotation?.videoRotationAngleForHorizonLevelCapture
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layOutPreview()
        applyPreviewRotation()
    }

    /// The picture fills the view: at once, or along with the rotation that is resizing it.
    private func layOutPreview() {
        guard previewLayer.superlayer === layer, previewLayer.frame != bounds else { return }
        CATransaction.begin()
        let duration = UIView.inheritedAnimationDuration
        if duration > 0 {
            CATransaction.setAnimationDuration(duration)
        } else {
            CATransaction.setDisableActions(true)
        }
        previewLayer.frame = bounds
        CATransaction.commit()
    }

    private func applyPreviewRotation() {
        guard let rotation, let connection = previewLayer.connection else { return }
        let angle = rotation.videoRotationAngleForHorizonLevelPreview
        if connection.videoRotationAngle != angle, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }
}

private struct YapCameraPreview: UIViewRepresentable {
    @ObservedObject var camera: YapCameraController
    /// Nothing covers the viewfinder.
    let isShutterEnabled: Bool
    let onShutter: (YapShutterEvent) -> Void

    func makeUIView(context: Context) -> YapCameraPreviewUIView {
        let view = YapCameraPreviewUIView(previewLayer: camera.previewLayer)
        view.onShutter = onShutter
        view.isShutterEnabled = isShutterEnabled
        camera.captureRotationAngle = { [weak view] in view?.captureRotationAngle }
        return view
    }

    func updateUIView(_ view: YapCameraPreviewUIView, context: Context) {
        view.onShutter = onShutter
        view.isShutterEnabled = isShutterEnabled
        view.setDevice(camera.device)
        camera.previewView = view
    }

    static func dismantleUIView(_ view: YapCameraPreviewUIView, coordinator: ()) {
        view.tearDown()
    }
}

// MARK: - Camera Screen

struct YapCameraCaptureView: View {
    @EnvironmentObject private var model: YapAppModel
    @ObservedObject private var visual = YapVisualCaptureService.shared
    /// The microphone's level while Yap is listening. The decks show it, and are told of it by
    /// themselves (`YapCameraLevels`).
    private let meter = YapDeckMeter.shared
    @StateObject private var camera = YapCameraController()
    @StateObject private var scan = YapScanModel()
    /// Natural, the shape and the film recipe.
    @StateObject private var craft = YapCameraCraft()
    /// The focus by hand, peaking and zebras, and the long exposure.
    @StateObject private var assist = YapCameraAssist()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Clips with sound. Off until the user switches it on, and then until they switch it off.
    @AppStorage("yap.camera.clipSound") private var wantsClipSound = false
    @State private var surface = YapVisualCaptureService.shared.requestedSurface
    /// The shutter, whichever of its buttons is down.
    @State private var press = YapShutterPress()
    /// Runs while the shutter is down, until it has been down for long enough to be a hold.
    @State private var holdTimer: Task<Void, Never>?
    /// What the pill above the deck says: the photo just saved, or that it was undone.
    @State private var notice: YapCaptureNotice?
    /// The clip that could not be locked.
    @State private var lockFailedID: UUID?
    /// Takes the pill away again after a few seconds. Cancelled by Undo and by the next photo.
    @State private var noticeDismissal: Task<Void, Never>?
    @State private var viewing: YapVisualMoment?
    @State private var shutterFlash = false
    @State private var isSaving = false
    @State private var failureMessage: String?
    /// A word about the shutter: why a clip has no sound, or how one is taken.
    @State private var hint: String?
    @State private var hintDismissal: Task<Void, Never>?
    /// "Wipe your lens", for a few seconds.
    @StateObject private var lens = YapLensSmudgeWatcher()
    /// Live 16-bin luminance histogram active while the Exposure panel or Pro Mode is open.
    @StateObject private var histogram = YapCameraHistogramWatcher()
    /// Live horizon & flat-lay level watcher (silent within ±3.5° or flat-lay in normal mode; always visible in Pro Mode).
    @StateObject private var horizon = YapCameraHorizonWatcher()
    @State private var isProMode = false
    @State private var proParam: YapCameraProParam = .ss
    @State private var proShutterIndex = 0
    @State private var proCinemaAngleIndex = 2
    @State private var proISOIndex = 0
    @State private var proKelvinIndex = 0
    /// Cyclable Auto Scene Mode (`Auto → Photo → Portrait → Night → Macro → Page`).
    @State private var sceneMode: YapCameraSceneMode = .auto
    /// Physical Privacy Curtain armed via two-finger downward pull or shutter flick-left.
    @State private var isPrivacyCurtainArmed = false
    @State private var privacyCurtainFlash = false
    /// Multi-Version Moment Stack burst arming via shutter flick-right.
    @State private var isBurstArmed = false
    /// Brief completion glow on the Pure Porcelain shutter immediately after local save.
    @State private var isJustSavedFlash = false
    @State private var justSavedFlashTask: Task<Void, Never>?
    /// Live horizontal Film-Stock Roll swipe state.
    @State private var filmSwipeAppliedDelta = 0
    @State private var filmWipeProgress: Double = 0
    @State private var isFilmSwiping = false
    @State private var filmStamp: (code: String, name: String)?
    @State private var filmStampHideTask: Task<Void, Never>?
    /// Left-edge Film Strength / Halation Breath slide state.
    @State private var filmStrengthDragStart: Double?
    @State private var showFilmStrengthRail = false
    @State private var filmStrengthHideTask: Task<Void, Never>?
    /// Center knurled optical rotation ring state (Not Boring Camera-inspired).
    @State private var isOpticalRingVisible = false
    @State private var opticalRingHideTask: Task<Void, Never>?
    @State private var opticalRingAccumulated: Double = 0
    @State private var lastRingTickStep = -1
    /// Periodic subtle heartbeat haptic + live progress sweep during active long exposure.
    @State private var longExposureHeartbeatTask: Task<Void, Never>?
    @State private var longExposureProgress: Double?
    @State private var longExposureProgressTask: Task<Void, Never>?
    /// Fallback share sheet presenter when Snapchat is unavailable.
    @State private var quickSharer = YapMomentSharer()
    /// Snap Creative Kit bridge for sending freshly captured live camera/AR moments directly to Snapchat Preview.
    @State private var snapBridge = YapSnapCreativeBridge()
    @State private var evDragStart: Double?
    @State private var lastEVHapticStep = 0
    @State private var showEVHud = false
    @State private var evHideTask: Task<Void, Never>?
    /// What the camera makes of the scene, and with it the shutter's shape.
    @StateObject private var sense = YapCameraSense()
    /// Films the camera being used, and marks when each photo was taken.
    @StateObject private var reel = YapCameraSessionReelRecorder()
    /// What is offered about the photo that was just taken.
    @StateObject private var offers = YapCameraOffers()
    /// The words under a finger that is held on the picture.
    @StateObject private var reader = YapViewfinderReader()
    /// The key of the rail that is open.
    @State private var rail: YapCameraRailKey?
    @State private var focusPlace: YapFocusMark.Place?
    @State private var focusStart: Double?
    @State private var matte = YapPinchMatte()
    /// The line that says a photo was taken from here is held down.
    @State private var showsEarlier = false
    /// What the shutter showed as it was pressed.
    @State private var pressed = YapCameraShutterShape.circle
    @State private var whisperEnded = Date.distantPast
    /// The user said yes to "Keep this room?".
    @State private var isScanningRoom = false
    /// The user's photo library is up.
    @State private var isPickingPhotos = false
    /// The system's own scanner for several pages is up.
    @State private var isScanningPages = false
    /// Where the page was as the shutter was pressed.
    @State private var takenOutline: YapPageQuad?
    /// The page on its way from where it was into the pill, laid flat.
    @State private var flattening: YapFlatteningPage?
    @State private var pillThumbnailFrame: CGRect = .zero
    /// Close was pressed in the middle of a clip: the camera goes once the clip is saved.
    @State private var closesAfterClip = false
    /// The row of looks under the lamp is open.
    @State private var isChoosingLook = false
    /// The camera was opened for a clip and has said how one is taken. Once.
    @State private var hasExplainedClips = false
    /// Privacy Lock is why the camera is off: it is started again as the lock goes off.
    @State private var isHeldByPrivacyLock = false
    /// What was just taken, on its way to people.
    @State private var sendingTo: YapVisualMoment?
    /// The Dimension opened from the camera's Spaces button.
    @State private var openedSpaceDimension: SpaceDimensionTarget?
    @State private var lookMemo = YapCameraLookMemo()
    @State private var upiAutoOpenGate = YapUPIAutoOpenGate()

    private struct SpaceDimensionTarget: Identifiable, Equatable {
        let spaceID: String
        let dimensionID: UUID
        var id: String { "\(spaceID)-\(dimensionID.uuidString)" }
    }

    /// The lock as the app has it, or as the saved settings do: either is enough.
    private var isPrivacyLocked: Bool {
        model.settings.privacyLockEnabled || visual.isPrivacyLocked
    }

    /// The same, with the saved settings read again now: before the camera starts, before a clip
    /// begins and before one is saved. Settings that cannot be read count as locked.
    private func isLockedNow() -> Bool {
        visual.refreshPrivacyLock()
        return isPrivacyLocked
    }

    /// The photo "Saved · Undo · Lock" is about, while it is still there.
    private var savedNotice: (moment: YapVisualMoment, destination: String)? {
        guard case .saved(let id, let destination) = notice, let moment = visual.moment(id) else { return nil }
        return (moment, destination)
    }

    /// The pill is up: either "Saved" for a photo that still exists, or what became of it.
    private var isShowingNotice: Bool {
        if case .imported = notice { return true }
        return notice == .undone || notice == .locked || savedNotice != nil
    }

    /// The photo the pill is about was to be locked, and is not. The pill stays for Undo and
    /// another try, and the photo goes nowhere.
    private var hasLockFailed: Bool {
        guard let moment = savedNotice?.moment else { return false }
        // A clip goes nowhere in any case, and is not held.
        return visual.hold.reason(moment.id) == .lockFailed || (moment.isVideo && lockFailedID == moment.id)
    }

    /// Whether the next clip has sound, as the shutter's ring says it.
    private var clipSound: YapClipSound {
        YapClipSound(
            wantsSound: wantsClipSound,
            isMeetingActive: model.activeMeeting != nil,
            isMicrophoneInUse: visual.isMicrophoneInUse,
            isMicrophoneDenied: visual.isMicrophoneDenied,
            isGhostNearby: isGhostNearby
        )
    }

    /// Somebody nearby is in Ghost Mode, or this iPhone is.
    private var isGhostNearby: Bool { model.isGhostPaused || model.ghost.isOn }

    /// Nothing is over the viewfinder. Only then are the volume buttons and the Camera Control
    /// a shutter.
    private var isViewfinderClear: Bool {
        !isPrivacyLocked && viewing == nil && !isScanningPages && !isPickingPhotos && !isScanningRoom && reader.page == nil && sendingTo == nil
            && openedSpaceDimension == nil && surface == .capture && scenePhase == .active && !craft.isShowingRecipes
    }

    /// The lens is looked at for a smudge: while the viewfinder is clear, and not during a clip.
    private var isWatchingLens: Bool {
        isViewfinderClear && camera.isOperable && !camera.isRecording && camera.exposure == nil
    }

    /// The histogram samples frames while the exposure panel or Pro Mode is open.
    private var isWatchingHistogram: Bool {
        (rail == .exposure || isProMode) && isWatchingLens
    }

    private var isWatchingHorizon: Bool {
        isWatchingLens && !camera.isRecording && !isPrivacyLocked
    }

    /// Whether the RAM-only pre-roll ring buffer is permitted right now (strictly fail-closed).
    private var isPreRollEligible: Bool {
        isWatchingLens && !isPrivacyLocked && !isGhostNearby
            && !isPrivacyCurtainArmed && sense.understanding.shutter != .closedLock
    }

    /// Auto-detected or manually selected scene mode shown in the quiet top pill and shutter face.
    private var resolvedScene: YapCameraResolvedScene {
        let isMacro = sense.isPickingUp || ((camera.lensPosition ?? 1.0) < 0.22 && camera.position == .back)
        let isDark = (camera.isoFraction ?? 0) >= 0.72 || assist.exposure != .off
        return YapCameraSceneModePolicy.resolve(
            selected: sceneMode,
            signals: YapCameraSceneSignals(
                isPrivacyLocked: isPrivacyLocked || surface != .capture,
                hasSettledPage: camera.hasPage && isSensing,
                hasSensitivePaper: sense.understanding.shutter == .closedLock,
                isMacroFocus: isMacro,
                isDarkScene: isDark,
                detectedFaceCount: 0,
                isFrontCamera: camera.position == .front
            )
        )
    }

    /// Multi-state physical appearance of alo's Pure Porcelain shutter.
    private var shutterVisualState: YapCameraShutterVisualState {
        let exposureProgress: Double? = longExposureProgress ?? camera.exposure.map { exp in
            min(1, max(0, Date().timeIntervalSince(exp.startedAt) / max(0.2, exp.duration)))
        }
        return YapCameraShutterVisualState.resolve(
            baseShape: understandingShown.shutter,
            scene: resolvedScene.effective,
            isNatural: craft.isNatural,
            isPrivacyLocked: isPrivacyLocked,
            isPrivacyCurtainArmed: isPrivacyCurtainArmed,
            isRecording: camera.isRecording,
            isHandsFree: press.isLocked,
            isDeveloping: isSaving || camera.isCapturing,
            isJustSaved: isJustSavedFlash,
            longExposureProgress: exposureProgress,
            burstCount: isBurstArmed ? 3 : 1,
            preRollDepth: offers.preRollDepth
        )
    }

    /// The scene is looked at: nothing is over the picture, and no clip runs.
    private var isSensing: Bool { isWatchingLens }

    /// What the camera knows of the scene without looking.
    private var sceneNow: YapCameraScene {
        YapCameraScene(
            isPrivacyLocked: isPrivacyLocked || surface != .capture, isGhostNearby: isGhostNearby,
            isAmbientListening: model.isAmbientListening && !model.isGhostPaused, hasSettledPage: camera.hasPage && isSensing,
            hasPaymentCode: camera.codes.offer.map { if case .upi = $0.action { true } else { false } } ?? false)
    }

    /// A QR code in the picture is offered: not during a clip, and not under anything else.
    private var isReadingCodes: Bool {
        model.settings.cameraLiveQREnabled && isViewfinderClear && !camera.isRecording && !isChoosingLook
            && camera.exposure == nil
    }

    var body: some View { sensing(reeling(screenBody)) }

    /// What the reel is told as the screen changes.
    private func reeling(_ content: some View) -> some View {
        content
        .onChange(of: reelPicture, initial: true) { _, _ in showReelPicture() }
        // A paper that is nobody else's to see is not in the reel, and neither is a code.
        .onChange(of: sense.understanding.shutter == .closedLock) { _, isPrivate in reel.setPrivatePaper(isPrivate) }
        .onReceive(camera.codes.$offer) { offer in
            reel.setCode(offer != nil)
            maybeAutoOpenUPI(offer)
        }
        .onChange(of: YapEars(isListening: model.isAmbientListening || model.activeMeeting != nil, isGhostNearby: isGhostNearby), initial: true) { before, now in
            reel.setListening(now.isListening, isGhostNearby: now.isGhostNearby)
            // The next clip is silent, or has its sound again.
            if before.isGhostNearby != now.isGhostNearby { camera.setClipSound(wantsClipSound) }
        }
        .onChange(of: reel.isRolling) { _, isRolling in
            reel.setListening(isRolling && (model.isAmbientListening || model.activeMeeting != nil), isGhostNearby: isGhostNearby)
        }
        // This iPhone's own Ghost Mode, from Control Center or a shortcut.
        .onReceive(model.ghost.$state.map { $0.isOn(at: Date()) }.removeDuplicates().dropFirst()) { isOn in
            if isOn { reel.somebodyIsOut() }
            camera.setClipSound(wantsClipSound)
        }
    }

    /// What the scene is told, and what follows from it.
    private func sensing(_ content: some View) -> some View {
        content
        .onChange(of: sceneNow, initial: true) { _, scene in sense.scene = scene }
        .onChange(of: isSensing, initial: true) { _, isOn in
            if isOn, !isLockedNow() { sense.begin(camera, spaces: model.spaces) } else { sense.pause() }
        }
        .onChange(of: lens.isShowing) { _, isShowing in sense.lensHint = isShowing ? YapLensSmudgePolicy.hint : nil }
        .onChange(of: assist.exposure == .off, initial: true) { _, isOff in sense.mayOfferLongExposure = isOff }
        .onChange(of: wantsClipSound, initial: true) { _, isOn in model.cameraWantsSound = isOn }
    }

    private var screenBody: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let screen = CGSize(
                width: geo.size.width + insets.leading + insets.trailing, height: geo.size.height + insets.top + insets.bottom)
            ZStack {
                // The picture fills the screen and never sizes it: whatever is wider than
                // the screen is cut off, and the deck keeps the screen's width.
                Color.black
                    .overlay {
                        Color.black
                            .overlay { viewfinder }
                            .frame(width: screen.width, height: screen.height)
                            .clipped()
                    }
                    .ignoresSafeArea()
                    .onChange(of: screen, initial: true) { _, size in craft.viewport = Self.viewport(size) }

                Color.white
                    .opacity(shutterFlash ? 0.55 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                Color(red: 0.96, green: 0.95, blue: 0.92)
                    .opacity(privacyCurtainFlash ? 0.34 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                // In a view of its own, for the reel to be drawn from (`YapCameraSessionReelRecorder`). A finger on the
                // picture is told there too: that view is over it.
                YapReelChrome(recorder: reel) {
                    controls(width: geo.size.width, bottomInset: insets.bottom)
                        .environmentObject(model)
                        .environmentObject(model.sync)
                        .environmentObject(offers)
                        .environment(\.yapReelRecorder, reel)
                        .environment(\.colorScheme, .dark)
                        .environment(\.scenePhase, scenePhase)
                        .tint(.white)
                }
                .ignoresSafeArea()

                if let flattening {
                    YapPageFlattenOverlay(page: flattening, target: pillThumbnailFrame) {
                        self.flattening = nil
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .background { YapReelTouches(recorder: reel) }
            .onChange(of: isViewfinderClear && camera.isOperable, initial: true) { _, isClear in
                reel.setClear(isClear, frames: camera.frames, screen: screen)
                if isClear { showReelPicture() }
            }
            // The switch in Settings, and the lock, are read again as each of them changes.
            .onChange(of: model.settings.cameraSessionReelEnabled) { _, isOn in
                if isOn { reel.setClear(isViewfinderClear && camera.isOperable, frames: camera.frames, screen: screen) }
            }
        }
        .sheet(item: $sendingTo) { moment in
            YapChatSendToSheet(chats: model.chats, title: "Send To", isInAmbient: true) {
                moment.isVideo ? await $0.draft(clip: moment) : await $0.draft(visual: moment)
            }
            .environment(\.colorScheme, .dark)
        }
        .onChange(of: isPrivacyLocked) { _, isLocked in if isLocked { sendingTo = nil } }
        .sheet(isPresented: $craft.isShowingRecipes) {
            YapFilmRecipePage(craft: craft, store: craft.store, isPrivacyLocked: isPrivacyLocked)
        }
        // A camera is dark whatever the rest of the app is set to.
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            visual.refreshPrivacyLock()
            YapCameraHapticsEngine.shared.prepare()
            // A clip only ever takes the microphone when nothing else in Yap has it.
            camera.clips.isMicrophoneInUse = { YapVisualCaptureService.shared.isMicrophoneInUse }
            camera.clips.isGhostNearby = { YapVisualCaptureService.shared.isGhostNearby }
            // Whoever is near and asks not to be recorded is listened for as long as the camera is up.
            model.isCameraUp = true
            visual.reel = reel
            visual.clipRecorder = camera.clips
            YapTableSwapDesk.shared.attach(to: model)
            YapTableSwapDesk.shared.onSwapped = { show(hint: "\($0)’s photo is in Ambient") }
            camera.clips.activateAudioSession = { [speech = model.speechService] in try speech.activateClipAudioSession($0, switchOn: $1) }
            camera.clips.deactivateAudioSession = { [speech = model.speechService] in speech.releaseAudioSession($0) }
            meter.watch()
            camera.codes.watcher.isEnabled = model.settings.cameraLiveQREnabled
            camera.codes.setActive(isReadingCodes)
            // A link can have asked for the other surface while this was being put up.
            surface = visual.requestedSurface
            guard surface == .capture else {
                scan.begin()
                return
            }
            startCamera()
        }
        .onDisappear {
            meter.unwatch()
            model.isCameraUp = false
            sense.pause()
            reader.close()
            lens.purge()
            histogram.purge()
            exitProMode()
            resetWave2TactileState()
            offers.purgePreRoll()
            quickSharer.dismiss()
            snapBridge.clearSession()
            evHideTask?.cancel()
            showEVHud = false
            camera.codes.setActive(false)
            upiAutoOpenGate.reset()
            isHeldByPrivacyLock = false
            assist.close()
            camera.stop()
            scan.end()
            holdTimer?.cancel()
            hintDismissal?.cancel()
            // Under a photo's own page this is only covered, and the photo is still held for it.
            guard viewing == nil || !visual.isCameraPresented else { return }
            sense.forget()
            dropNotice()
            // With a photo it is kept, and without one nothing of it is.
            if let take = reel.close() { visual.finish(take) }
            if let viewing { visual.releaseCapture(viewing.id) }
            visual.cancelVoiceCaption()
            // What was just taken goes to the Mac now, with whatever was added to it.
            visual.mediaSync.uploadPendingSoon(after: 0.5, reason: .afterCapture)
        }
        // Each time there is a camera: it opens silent, and the microphone is let go of with it.
        .onChange(of: camera.isOperable, initial: true) { _, isOperable in
            guard isOperable else { return }
            if wantsClipSound { camera.setClipSound(true) }
            if visual.requestedMedia == .video, !hasExplainedClips {
                hasExplainedClips = true
                show(hint: "Hold the shutter for a clip")
            }
        }
        // The clip ended without the shutter: it reached its longest, or iOS took the camera.
        .onChange(of: camera.isRecording) { _, isRecording in
            if !isRecording { press.clipEnded() }
            YapHaptics.cameraCue(isRecording ? .videoRecordStart : .videoRecordStop)
        }
        .onChange(of: isReadingCodes, initial: true) { _, isReading in
            camera.codes.setActive(isReading)
        }
        .onChange(of: model.settings.cameraAutoOpenUPIQR) { _, isEnabled in
            if !isEnabled { upiAutoOpenGate.reset() }
        }
        .onChange(of: isWatchingLens, initial: true) { _, isWatching in
            // Asked again for every frame, and not on the main thread.
            lens.watch(isWatching && !isLockedNow() ? camera.frames : nil) { [store = visual.store] in !store.isPrivacyLockConfirmedOff() }
        }
        .onChange(of: isWatchingHistogram, initial: true) { _, isWatching in
            histogram.attach(to: isWatching && !isLockedNow() ? camera.frames : nil) { [store = visual.store] in !store.isPrivacyLockConfirmedOff() }
        }
        .onChange(of: isWatchingHorizon, initial: true) { _, isWatching in
            horizon.setActive(isWatching && !isLockedNow(), alwaysShowHorizon: isProMode)
        }
        .onChange(of: isProMode) { _, pro in
            horizon.setActive(isWatchingHorizon && !isLockedNow(), alwaysShowHorizon: pro)
        }
        .onChange(of: isPreRollEligible, initial: true) { _, eligible in
            offers.updatePreRoll(
                camera: camera,
                isPrivateShutter: isPrivacyCurtainArmed || sense.understanding.shutter == .closedLock,
                isActive: eligible
            )
        }
        .onChange(of: camera.exposure != nil) { _, isLongExposing in
            longExposureHeartbeatTask?.cancel()
            longExposureProgressTask?.cancel()
            guard isLongExposing, !isPrivacyLocked else {
                longExposureProgress = nil
                return
            }
            longExposureProgress = 0.04
            longExposureHeartbeatTask = Task { @MainActor in
                while !Task.isCancelled, camera.exposure != nil, !isLockedNow() {
                    YapHaptics.cameraCue(.longExposureHeartbeat)
                    try? await Task.sleep(for: .milliseconds(820))
                }
            }
            longExposureProgressTask = Task { @MainActor in
                while !Task.isCancelled, let exp = camera.exposure, !isLockedNow() {
                    longExposureProgress = min(1, max(0.04, Date().timeIntervalSince(exp.startedAt) / max(0.2, exp.duration)))
                    try? await Task.sleep(for: .milliseconds(50))
                }
                longExposureProgress = nil
            }
        }
        .onChange(of: isViewfinderClear) { _, isClear in
            if !isClear { shutter(.cancelled) }
            if !isClear { camera.cancelExposure() }
        }
        .onReceive(camera.notes) { show(hint: $0) }
        // A camera without a lens to turn, or one that would not start for it.
        .onChange(of: camera.canFocusByHand) { _, canFocus in
            if !canFocus { assist.forgetFocus() }
        }
        // The locked camera opens as this one was left.
        .onChange(of: craft.isNatural) { visual.cameraChanged() }
        .onChange(of: craft.ratio) { visual.cameraChanged() }
        // `yap://camera/scan`, with the camera open already.
        .onChange(of: visual.requestedSurface) { _, wanted in
            show(surface: wanted)
        }
        // Shows nothing of it under Privacy Lock, should the lock come on while it is up.
        .yapMediaViewer($viewing.viewerRequest("camera") { .single($0.id) }, model: model)
        // Over the housing, which is dark or not as the theme has it. The pill is not.
        .overlay(alignment: .bottom) { YapUndoDeletionPill(isInViewer: true).environment(\.colorScheme, .dark).padding(.bottom, 300) }
        .onChange(of: viewing) { closed, moment in
            // The page the pill opened is closed. What was done there is done, and the photo goes,
            // once the page is back in the pill it came out of.
            guard moment == nil else { return }
            if let closed, savedNotice?.moment.id != closed.id {
                // Another photo's pill took its place meanwhile, or it is locked now.
                visual.releaseCapture(closed.id)
            }
            guard savedNotice != nil, !hasLockFailed else { return }
            dismissNotice(after: 0.9)
        }
        // Back from the background with the pill still up. Its photo has not gone anywhere, and
        // Undo and Lock get their time again.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard let saved = savedNotice, viewing == nil, !hasLockFailed else { return }
            let seconds = YapCaptureUndo.savedDuration(voiceOverRunning: UIAccessibility.isVoiceOverRunning)
            if visual.hold.isHeld(saved.moment.id) { visual.holdCapture(saved.moment.id, for: seconds) }
            dismissNotice(after: seconds)
        }
        .onChange(of: isPrivacyLocked, initial: true) { _, locked in
            if locked { camera.cancelOpticalRamp() }
            if locked { viewing = nil }
            if locked { flattening = nil }
            if locked { isChoosingLook = false }
            if locked { openedSpaceDimension = nil }
            if locked { camera.codes.purge() }
            if locked { upiAutoOpenGate.reset() }
            if locked { craft.close() }
            if locked { assist.close() }
            if locked { sense.forget() }
            if locked { offers.clear() }
            if locked { reader.close() }
            if locked { rail = nil }
            if locked { lens.purge() }
            if locked { histogram.purge() }
            if locked { exitProMode() }
            if locked { resetWave2TactileState() }
            if locked { offers.purgePreRoll() }
            if locked {
                quickSharer.dismiss()
                snapBridge.clearSession()
            }
            if locked { showEVHud = false }
            if locked { closeForPrivacyLock() } else { reopenAfterPrivacyLock() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                camera.cancelOpticalRamp()
                offers.purgePreRoll()
                longExposureHeartbeatTask?.cancel()
                longExposureProgressTask?.cancel()
                longExposureProgress = nil
            }
        }
        // The camera found the lock on before anybody here had. Held until it goes off, which it may
        // have done already.
        .onChange(of: camera.lockRefusals) {
            camera.codes.purge()
            upiAutoOpenGate.reset()
            craft.close()
            assist.close()
            sense.forget()
            offers.clear()
            offers.purgePreRoll()
            reader.close()
            lens.purge()
            histogram.purge()
            exitProMode()
            resetWave2TactileState()
            quickSharer.dismiss()
            snapBridge.clearSession()
            showEVHud = false
            closeForPrivacyLock()
            reopenAfterPrivacyLock()
        }
        .fullScreenCover(isPresented: $isScanningPages) {
            YapDocumentCamera { pages in
                isScanningPages = false
                save(pages: pages)
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $openedSpaceDimension) { target in
            if let room = model.spaces.room(target.spaceID) {
                YapSpaceCameraView(
                    spaces: model.spaces,
                    room: room,
                    dimension: target.dimensionID,
                    onSwitchSpace: { nextSpaceID in
                        guard !isLockedNow(), let nextRoom = model.spaces.room(nextSpaceID) else { return }
                        model.spaces.remember(space: nextSpaceID)
                        let nextDim = model.spaces.openPreferredDimension(in: nextRoom)
                        openedSpaceDimension = nil
                        if let nextDim {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                guard !isLockedNow() else { return }
                                openedSpaceDimension = SpaceDimensionTarget(spaceID: nextSpaceID, dimensionID: nextDim.id)
                            }
                        }
                    }
                )
                // One cover right after another keeps the state of the first.
                .id(target.id)
            } else {
                Color.black.ignoresSafeArea().onAppear { openedSpaceDimension = nil }
            }
        }
        // ARKit has the camera to itself, and is started for this and not before.
        .fullScreenCover(isPresented: $isScanningRoom) { YapSpaceRoomScannerView(spaces: model.spaces).environmentObject(model) }
        .onChange(of: isScanningRoom) { _, isScanning in
            guard surface == .capture, !isScanning, !isLockedNow() else { return }
            startCamera()
        }
        .yapLibraryPicker(isPresented: $isPickingPhotos, onPicked: bringIn)
        // The system's scanner and Space AR camera each own the camera hardware while presented.
        .onChange(of: isScanningPages) { _, isScanning in
            guard surface == .capture else { return }
            if isScanning { assist.forgetFocus() }
            if isScanning { camera.stop() } else if openedSpaceDimension == nil { startCamera() }
        }
        .onChange(of: openedSpaceDimension) { _, target in
            guard surface == .capture else { return }
            if target != nil {
                assist.forgetFocus()
                camera.stop()
            } else if !isScanningPages, !isLockedNow() {
                startCamera()
            }
        }
        .yapScreenAwake(.init(
            isRecording: camera.isRecording || (model.activeMeeting != nil && !model.isMeetingPaused),
            isCamera: true,
            isFilming: camera.isRecording
        ))
        // A container, or its name would take the place of those of the keys in it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera_capture_view")
    }

    // MARK: Privacy Lock

    /// The only way the camera is started: not under Privacy Lock.
    private func startCamera() {
        isHeldByPrivacyLock = isLockedNow()
        guard !isHeldByPrivacyLock else { return }
        // The lock takes the recipe out of the viewfinder.
        craft.refreshStage()
        reel.begin { model.settings.cameraSessionReelEnabled }
        camera.start()
    }

    /// The lock came on. The clip goes first: stopping the camera hands over one that is running.
    private func closeForPrivacyLock() {
        holdTimer?.cancel()
        camera.cancelExposure()
        assist.close()
        camera.discardRecording()
        // Whatever was filmed of the camera is deleted, whoever saved the lock.
        reel.abort()
        takenOutline = nil
        hint = nil
        isHeldByPrivacyLock = true
        camera.stop()
    }

    /// The lock went off with the camera still up. Scan and the page scanner have the camera to
    /// themselves, and start this one as they are left.
    private func reopenAfterPrivacyLock() {
        guard isHeldByPrivacyLock, surface == .capture, !isScanningPages else { return }
        startCamera()
    }

    // MARK: Surfaces

    /// Capture and Scan each have a camera session of their own, and iOS gives the camera to
    /// one at a time: the next begins once the last has let go.
    private func show(surface wanted: YapCameraSurface) {
        guard wanted != surface, !camera.isRecording else { return }
        YapHaptics.camera(feel.key)
        shutter(.cancelled)
        surface = wanted
        visual.requestedSurface = wanted
        hint = nil
        isChoosingLook = false
        rail = nil
        if wanted == .scan {
            exitProMode()
            assist.forgetFocus()
            camera.stop()
            camera.whenIdle { if surface == .scan { scan.begin() } }
        } else {
            scan.end()
            startCamera()
        }
        AccessibilityNotification.Announcement(wanted.title).post()
    }

    // MARK: Deck

    private func deckState(width: CGFloat, bottomInset: CGFloat) -> YapCameraDeckState {
        YapCameraDeckState(
            theme: theme,
            deck: YapDeck(camera: theme, base: model.deck),
            surface: surface,
            sound: clipSound,
            isRecording: camera.isRecording,
            isHandsFree: press.isLocked,
            recordingStartedAt: camera.recordingStartedAt,
            isBusy: camera.isCapturing || isSaving || press.isPressed,
            isOperable: camera.isOperable && !camera.isSwitchingSound && !isPrivacyLocked,
            isBackCamera: camera.position == .back,
            lenses: camera.position == .back ? camera.lensOptions : [],
            zoomSetup: camera.zoomSetup,
            zoom: camera.zoom,
            last: YapPrivacyLock.storedMedia(visual.moments.first, isLocked: isPrivacyLocked),
            canScanPages: YapDocumentCamera.isSupported,
            isListening: visual.isMicrophoneInUse,
            videoQuality: camera.videoQuality,
            look: lookState,
            canImport: !isSaving,
            isPrivacyLocked: isPrivacyLocked,
            craft: isPrivacyLocked ? nil : craft.state(showsName: false),
            understanding: understandingShown,
            showsSurfaces: surface != .capture,
            showsEdgeGradient: surface == .capture && craft.ratio == .native,
            shutterVisualState: shutterVisualState,
            width: width,
            bottomInset: bottomInset
        )
    }

    private var deckActions: YapCameraDeckActions {
        YapCameraDeckActions(
            shutter: { shutter($0) },
            recordHandsFree: recordHandsFree,
            toggleSound: toggleSound,
            setSurface: { show(surface: $0) },
            selectLens: {
                camera.selectLens($0)
                reel.note(.zoom, "\($0.label)×")
            },
            zoom: { zoom(to: CGFloat($0)) },
            flip: {
                YapHaptics.camera(feel.key)
                flip()
            },
            openLast: {
                // The finger that comes up from saying something about it opens nothing.
                guard !camera.isRecording, visual.captioningID == nil, Date().timeIntervalSince(whisperEnded) > 0.6, let last = visual.moments.first else { return }
                open(last)
            },
            scanPages: {
                guard !camera.isRecording else { return }
                isScanningPages = true
            },
            toggleLook: toggleLook,
            chooseLook: chooseLook,
            pickLook: { visual.lookSelection = selection(of: $0) },
            importPhotos: importPhotos,
            craft: craftActions,
            tapLine: tapLine,
            holdLine: { showsEarlier = $0 && sense.earlier != nil && !isLockedNow() },
            byHand: {
                guard canCraftNow() else { return }
                YapHaptics.medium()
                rail = .focus
                if !assist.focus.isManual { toggleFocus() }
            },
            whisper: whisper,
            shutterFlickLeft: togglePrivacyCurtain,
            shutterFlickRight: toggleBurstArm
        )
    }

    // MARK: Glass

    /// The one the camera has. The others are in the locked camera's files still, and nothing leads to them.
    private var theme: YapCameraThemeID { .standard }

    /// What the theme's housing has on it, and what is left to the row at the top.
    private var themeSpec: YapCameraThemeSpec { .spec(for: theme, deck: model.deck.style) }
    private var feel: YapCameraThemeFeel { .feel(for: theme) }

    /// Opens a stored photo or clip over the viewfinder. None is under Privacy Lock.
    private func open(_ moment: YapVisualMoment) {
        viewing = YapPrivacyLock.storedMedia(moment, isLocked: isPrivacyLocked)
        guard viewing != nil, savedNotice?.moment.id == moment.id else { return }
        // Opened from its pill: it goes nowhere while it is being looked at, so that blocks and
        // the lock still come before anything is sent.
        noticeDismissal?.cancel()
        visual.holdOpenCapture(moment.id)
    }

    // MARK: Viewfinder

    @ViewBuilder
    private var viewfinder: some View {
        if surface == .scan {
            YapScanSurfaceView(
                scan: scan, isPrivacyLocked: isPrivacyLocked, isLensSmudged: lens.isShowing, keepPhoto: keepPhoto,
                capture: { show(surface: .capture) }
            )
            .environmentObject(model)
        } else if isPrivacyLocked {
            // Why is said over the housing (`viewfinderNotice`).
            Color.black
        } else {
            switch camera.state {
            case .starting, .running:
                YapCameraPreview(camera: camera, isShutterEnabled: isViewfinderClear, onShutter: { shutter($0) })
                    .overlay { craftPicture }
                    .modifier(YapViewfinderLook(look: viewfinderLook))
                    .overlay { assistPicture }
                    .overlay { framelines }
                    .overlay { YapPageGlow(page: camera.page) }
                    .overlay { YapQRCodeReticle(outline: camera.codes.outline) }
                    .overlay { overPicture }
            case .denied:
                Color.black
            case .unavailable:
                #if DEBUG && targetEnvironment(simulator)
                // The Simulator has no camera. A drawn whiteboard stands where the picture
                // would be, and the shutter takes it: a photo of it, or a clip, goes through
                // everything a real one does. Storing, reading the text, Catch-Up, Vibes, the Mac.
                YapCameraSampleScene(frames: wantsSampleFrames ? camera.frames : nil) {
                    (assist.focus.isManual ? assist.focus.position : nil,
                     max(0.01, Double(camera.currentRawZoom) / Double(max(camera.wideRawZoom, 0.01))),
                     camera.exposure != nil)
                }
                    .overlay { craftPicture }
                    .modifier(YapViewfinderLook(look: viewfinderLook))
                    .accessibilityIdentifier("camera_sample_scene")
                    .overlay { assistPicture }
                    .overlay { framelines }
                    .overlay { YapQRCodeReticle(outline: camera.codes.outline) }
                    .overlay { overPicture }
                #else
                Color.black
                #endif
            case .failed:
                Color.black
            }
        }
    }

    /// Why there is no picture, and what to do about it. The same notice the locked camera shows, in
    /// white on the viewfinder's black. Scan says its own.
    private var viewfinderNotice: YapCameraNotice? {
        guard surface == .capture else { return nil }
        if isPrivacyLocked {
            return YapCameraNotice(
                symbol: "lock.fill", title: "Camera Is Off",
                detail: "Privacy Lock is on. Turn it off to take photos and clips.",
                primary: .init(title: "Open Privacy Settings", identifier: "camera_open_privacy_settings", perform: openPrivacySettings),
                identifier: "camera_unavailable")
        }
        switch camera.state {
        case .starting, .running:
            return nil
        case .denied:
            return YapCameraNotice(
                symbol: "camera.fill", title: "Camera Access Is Off",
                detail: "Allow the camera for alo in Settings to snap whiteboards, slides and moments.",
                primary: .init(title: "Open Settings", identifier: "camera_open_settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                },
                identifier: "camera_unavailable")
        case .unavailable:
            #if DEBUG && targetEnvironment(simulator)
            return nil
            #else
            return YapCameraNotice(
                symbol: "camera.fill", title: "No Camera", detail: "This device has no camera alo can use.",
                identifier: "camera_unavailable")
            #endif
        case .failed:
            return YapCameraNotice(
                symbol: "exclamationmark.triangle.fill", title: "Camera Unavailable",
                detail: "The camera couldn't be started. Close other apps using it and try again.",
                primary: .init(title: "Try Again", identifier: "camera_try_again", perform: startCamera),
                identifier: "camera_unavailable")
        }
    }

    /// To the switch itself. The camera is closed first: it is over all of Yap.
    private func openPrivacySettings() {
        dismiss()
        model.openSettings(.privacy)
    }

    // MARK: Natural, Shape and Film

    /// The picture is drawn again only for a recipe, and only while a photo would be taken with it. A
    /// page and a clip are not, and are shown as they will be.
    private var viewfinderStage: YapFilmStage? {
        guard !camera.isRecording, camera.pageOutline == nil, !isScanningPages, camera.isOperable,
              !YapFilmRecipe.isBypassed(kind: visual.defaultKind, hasPage: false),
              // The saved settings are read last, and only when there is something to draw.
              let stage = craft.stage, !isPrivacyLocked, craft.store.isOpen() else { return nil }
        return stage
    }

    @ViewBuilder
    private var craftPicture: some View {
        if let exposure = camera.exposure, !isPrivacyLocked {
            rendered(YapExposureStage(engine: exposure.engine, film: viewfinderStage))
        } else if let stage = viewfinderStage {
            rendered(stage)
        }
    }

    private func rendered(_ stage: YapViewfinderStage) -> some View {
        YapRenderedViewfinder(frames: camera.frames, stage: stage, position: camera.position) { [camera] in camera.previewOrientation }
    }

    /// Outside the look: the lines are not part of the picture.
    @ViewBuilder
    private var framelines: some View {
        if !camera.isRecording, camera.pageOutline == nil {
            GeometryReader { geo in
                YapFramelineMatte(ratio: craft.ratio, viewport: Self.viewport(geo.size))
            }
        }
    }

    // MARK: Focus and Exposure

    /// Something may be drawn over the picture to focus by. Not in a clip or a long exposure, which need the
    /// iPhone to themselves, and not under Privacy Lock: the saved settings are read last, and only when
    /// there is something to draw.
    private var canAssist: Bool {
        !camera.isRecording && camera.exposure == nil && camera.isOperable && !isPrivacyLocked
            && visual.store.isPrivacyLockConfirmedOff()
    }

    /// Outside the look, as the lines: it is about the photo, and no part of it.
    @ViewBuilder
    private var assistPicture: some View {
        if assist.picture.isAnything, let interval = YapFocusAssistPolicy.interval(for: camera.pressure), canAssist {
            rendered(YapAssistStage(assist: assist.picture, interval: interval))
        }
    }

    /// The middle of the picture, right over the wheel, where neither the finger nor a tall housing covers it.
    @ViewBuilder
    private var loupe: some View {
        if assist.isLoupeUp, let interval = YapFocusAssistPolicy.interval(for: camera.pressure), canAssist {
            rendered(YapLoupeStage(viewport: craft.viewport, assist: YapFocusAssist(showsPeaks: assist.showsPeaks), interval: interval))
                .frame(width: YapFocusLoupe.diameter, height: YapFocusLoupe.diameter)
                .clipShape(Circle())
                .overlay { YapLoupeRim() }
                .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                .allowsHitTesting(false)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }

    /// Over the housing, and only while the lens is the user's.
    @ViewBuilder
    private var focusWheel: some View {
        if assist.focus.isManual, surface == .capture, !isPrivacyLocked {
            YapFocusWheel(
                theme: theme, deck: YapDeck(camera: theme, base: model.deck), position: assist.focus.position, usesLoupe: assist.usesLoupe,
                canRelease: !camera.isRecording,
                turn: turnFocus,
                rest: { assist.restFocus() }, release: toggleFocus,
                toggleLoupe: {
                    guard !isLockedNow() else { return }
                    YapHaptics.light()
                    assist.toggleLoupe()
                }
            )
            .disabled(!camera.isOperable || camera.exposure != nil)
            .overlay(alignment: .top) { loupe.offset(y: -YapFocusLoupe.diameter - 20) }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .transition(.opacity)
        }
    }

    /// Asked for each step of the drag: the lock can come on under the finger.
    private func turnFocus(to position: Double) {
        guard !isLockedNow(), let command = assist.turnFocus(to: position) else { return }
        camera.setFocus(command)
    }

    /// Not in the middle of a clip: giving the lens back can take another camera.
    private func toggleFocus() {
        guard !camera.isRecording, camera.exposure == nil, camera.isOperable, !isLockedNow(),
              let command = assist.toggleFocus(isAvailable: camera.canFocusByHand, lens: camera.lensPosition) else { return }
        YapHaptics.light()
        camera.setFocus(command)
        AccessibilityNotification.Announcement(assist.focus.isManual ? "Manual focus" : "Autofocus").post()
    }

    /// The other camera focuses by itself.
    private func flip() {
        guard camera.isOperable, !camera.isRecording, !camera.isSwitchingSound, !isLockedNow() else { return }
        assist.forgetFocus()
        if isProMode { resetProDials() }
        camera.flip()
    }

    private func exitProMode() {
        horizon.stop()
        if isProMode { isProMode = false }
        resetProDials()
    }

    private func resetProDials() {
        proShutterIndex = 0
        proCinemaAngleIndex = 2
        proISOIndex = 0
        proKelvinIndex = 0
        camera.resetProManualControls()
    }

    private func toggleProMode() {
        guard !isLockedNow(), surface == .capture else { return }
        YapHaptics.light()
        if isProMode {
            exitProMode()
        } else {
            rail = nil
            isChoosingLook = false
            isProMode = true
        }
    }

    private var proActions: YapCameraProActions {
        YapCameraProActions(
            isLockedNow: isLockedNow,
            selectShutterIndex: { idx in
                guard !isLockedNow(), camera.exposure == nil else { return }
                proShutterIndex = idx
                let ss = YapCameraProDial.shutterStops[idx].seconds
                let iso = YapCameraProDial.isoStops[proISOIndex].value
                camera.setProExposure(durationSeconds: ss, iso: iso)
            },
            selectCinemaAngleIndex: { idx in
                guard !isLockedNow(), camera.exposure == nil else { return }
                proCinemaAngleIndex = idx
                let seconds = YapCameraProDial.cinemaAngles[idx].seconds(fps: 24)
                let iso = YapCameraProDial.isoStops[proISOIndex].value
                camera.setProExposure(durationSeconds: seconds, iso: iso)
            },
            selectISOIndex: { idx in
                guard !isLockedNow(), camera.exposure == nil else { return }
                proISOIndex = idx
                let ss = camera.isRecording
                    ? YapCameraProDial.cinemaAngles[proCinemaAngleIndex].seconds(fps: 24)
                    : YapCameraProDial.shutterStops[proShutterIndex].seconds
                let iso = YapCameraProDial.isoStops[idx].value
                camera.setProExposure(durationSeconds: ss, iso: iso)
            },
            selectKelvinIndex: { idx in
                guard !isLockedNow(), camera.exposure == nil else { return }
                proKelvinIndex = idx
                camera.setProWhiteBalance(kelvin: YapCameraProDial.kelvinStops[idx].kelvin)
            },
            turnManualFocus: turnFocus,
            toggleManualFocus: toggleFocus,
            togglePeaking: {
                guard !isLockedNow() else { return }
                assist.showsPeaks.toggle()
                reel.note(.assist, assist.showsPeaks ? "Peaking" : nil)
            },
            toggleZebras: {
                guard !isLockedNow() else { return }
                assist.showsZebras.toggle()
                reel.note(.assist, assist.showsZebras ? "Zebras" : nil)
            },
            toggleLoupe: {
                guard !isLockedNow() else { return }
                assist.toggleLoupe()
            },
            cycleRatio: {
                set(ratio: craft.ratio.next)
            },
            toggleNatural: craftActions.toggleNatural
        )
    }

    #if DEBUG && targetEnvironment(simulator)
    private var wantsSampleFrames: Bool {
        // The reel, and whatever looks at the scene, have the frames for as long as the camera is up.
        true
    }
    #endif

    private static func viewport(_ size: CGSize) -> YapFramelineViewport {
        YapFramelineViewport(width: Double(size.width), height: Double(size.height), isLandscape: size.width > size.height)
    }

    // MARK: A Finger on the Picture

    private var touches: YapViewfinderTouchActions {
        YapViewfinderTouchActions(
            isAllowed: { isViewfinderClear && camera.isOperable && !camera.isRecording && camera.exposure == nil && !camera.isPinched && !isLockedNow() },
            hasActiveFilm: { craft.hasActiveFilm },
            focus: { point in
                if rail != nil { rail = nil }
                focusPlace = .init(point: point)
                camera.focus(at: point)
                reel.note(.focus)
            },
            exposure: turnExposure,
            manualFocus: dragFocus,
            read: { reader.read(camera) },
            filmSwipe: handleFilmSwipe,
            filmStrength: handleFilmStrength,
            centerRing: handleCenterRing,
            privacyCurtain: togglePrivacyCurtain
        )
    }

    // MARK: Tactile Camera Gestures & Auto Scene Modes

    private func cycleSceneMode() {
        guard canCraftNow(), surface == .capture else { return }
        sceneMode = sceneMode.next
        sense.setMode(sceneMode.byHandMode)
        YapHaptics.cameraCue(.modeCycleDetent)
        reel.note(.page, sceneMode.title)
        AccessibilityNotification.Announcement("Mode: \(sceneMode.title)").post()
    }

    private func togglePrivacyCurtain() {
        guard !camera.isRecording, surface == .capture, !isLockedNow() else { return }
        isPrivacyCurtainArmed.toggle()
        if isPrivacyCurtainArmed {
            offers.purgePreRoll()
        }
        YapHaptics.cameraCue(.vaultDoubleLatch)
        withAnimation(.easeOut(duration: 0.09)) { privacyCurtainFlash = true }
        withAnimation(.easeIn(duration: 0.16).delay(0.09)) { privacyCurtainFlash = false }
        show(hint: isPrivacyCurtainArmed ? "Privacy Curtain armed — next shot locked" : "Privacy Curtain off")
        AccessibilityNotification.Announcement(isPrivacyCurtainArmed ? "Privacy Curtain armed" : "Privacy Curtain off").post()
    }

    private func toggleBurstArm() {
        guard !camera.isRecording, surface == .capture, !isLockedNow() else { return }
        isBurstArmed.toggle()
        YapHaptics.cameraCue(.modeCycleDetent)
        show(hint: isBurstArmed ? "Moment Stack ×3 armed" : "Single shot")
        AccessibilityNotification.Announcement(isBurstArmed ? "Moment Stack armed" : "Single shot").post()
    }

    private func handleFilmSwipe(_ phase: YapViewfinderTouchActions.Phase, _ dx: Double, _ predictedEndDx: Double) {
        guard canCraftNow() else { return }
        switch phase {
        case .began:
            filmSwipeAppliedDelta = 0
            isFilmSwiping = true
            filmStampHideTask?.cancel()
            if rail != nil { rail = nil }
        case .changed:
            let step = YapViewfinderGestureGrammar.filmRollStep(dx: dx, predictedEndDx: dx)
            filmWipeProgress = step.progress
            let deltaToApply = step.delta - filmSwipeAppliedDelta
            if deltaToApply != 0 {
                filmSwipeAppliedDelta = step.delta
                if let stamp = craft.stepBuiltInFilm(by: deltaToApply) {
                    showFilmStamp(stamp)
                    YapHaptics.cameraCue(.filmAdvanceRatchet)
                    reel.note(.kit, stamp.name)
                }
            }
        case .ended:
            if filmSwipeAppliedDelta == 0 {
                let finalStep = YapViewfinderGestureGrammar.filmRollStep(dx: dx, predictedEndDx: predictedEndDx)
                if finalStep.delta != 0, let stamp = craft.stepBuiltInFilm(by: finalStep.delta) {
                    showFilmStamp(stamp)
                    YapHaptics.cameraCue(.filmAdvanceRatchet)
                    reel.note(.kit, stamp.name)
                }
            }
            isFilmSwiping = false
            filmSwipeAppliedDelta = 0
            filmWipeProgress = 0
            scheduleFilmStampHide()
        }
    }

    private func showFilmStamp(_ stamp: (code: String, name: String)) {
        filmStampHideTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) { filmStamp = stamp }
    }

    private func scheduleFilmStampHide() {
        filmStampHideTask?.cancel()
        filmStampHideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(950))
            guard !Task.isCancelled, !isFilmSwiping else { return }
            withAnimation(.easeOut(duration: 0.22)) { filmStamp = nil }
        }
    }

    private func handleFilmStrength(_ phase: YapViewfinderTouchActions.Phase, _ dy: Double) {
        guard canCraftNow(), craft.hasActiveFilm else { return }
        switch phase {
        case .began:
            filmStrengthDragStart = craft.liveStrength
            filmStrengthHideTask?.cancel()
            withAnimation(.easeOut(duration: 0.14)) { showFilmStrengthRail = true }
        case .changed:
            guard let start = filmStrengthDragStart else { return }
            let next = YapViewfinderGestureGrammar.filmStrength(from: start, verticalTranslation: dy)
            let beforeBucket = Int((craft.liveStrength * 10).rounded())
            let afterBucket = Int((next * 10).rounded())
            craft.setLiveStrength(next)
            if afterBucket != beforeBucket {
                YapHaptics.cameraCue(.focusRingTick(confidence: next))
            }
        case .ended:
            filmStrengthDragStart = nil
            filmStrengthHideTask?.cancel()
            filmStrengthHideTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, filmStrengthDragStart == nil else { return }
                withAnimation(.easeOut(duration: 0.22)) { showFilmStrengthRail = false }
            }
        }
    }

    private func handleCenterRing(_ phase: YapViewfinderTouchActions.Phase, _ deltaDegrees: Double, _ velocity: Double) {
        guard canCraftNow() else { return }
        switch phase {
        case .began:
            opticalRingHideTask?.cancel()
            opticalRingAccumulated = 0
            lastRingTickStep = -1
            if !isProMode || proParam == .mf {
                guard camera.canFocusByHand else { return show(hint: "This camera focuses by itself") }
                if !assist.focus.isManual { toggleFocus() }
                assist.isTurningFocus = true
            }
            withAnimation(.easeOut(duration: 0.14)) { isOpticalRingVisible = true }
        case .changed:
            let normDelta = YapViewfinderGestureGrammar.ringDelta(deltaDegrees: deltaDegrees, angularVelocityDegreesPerSec: velocity)
            if !isProMode || proParam == .mf {
                guard assist.focus.isManual else { return }
                let previous = assist.focus.position
                let next = min(1, max(0, previous + normDelta))
                turnFocus(to: next)
                let tick = Int((next * 36).rounded())
                if tick != lastRingTickStep {
                    lastRingTickStep = tick
                    if next <= 0.005 || next >= 0.995 {
                        YapHaptics.cameraCue(.focusRingLimit)
                    } else {
                        YapHaptics.cameraCue(.focusRingTick(confidence: 1.0 - abs(next - 0.5) * 0.6))
                    }
                }
            } else {
                opticalRingAccumulated += normDelta * 8
                let step = Int(opticalRingAccumulated.rounded(.towardZero))
                if step != 0 {
                    opticalRingAccumulated -= Double(step)
                    stepProParameter(by: step)
                    YapHaptics.cameraCue(.focusRingTick(confidence: 0.7))
                }
            }
        case .ended:
            if assist.isTurningFocus {
                assist.isTurningFocus = false
                assist.restFocus()
            }
            opticalRingHideTask?.cancel()
            opticalRingHideTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1_100))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.22)) { isOpticalRingVisible = false }
            }
        }
    }

    private func cycleOpticalRingParameter() {
        guard isProMode, !isLockedNow() else { return }
        let all = YapCameraProParam.allCases
        if let idx = all.firstIndex(of: proParam) {
            proParam = all[(idx + 1) % all.count]
            YapHaptics.cameraCue(.modeCycleDetent)
        }
    }

    private func stepProParameter(by delta: Int) {
        switch proParam {
        case .ss:
            let next = min(YapCameraProDial.shutterStops.count - 1, max(0, proShutterIndex + delta))
            if next != proShutterIndex { proActions.selectShutterIndex(next) }
        case .iso:
            let next = min(YapCameraProDial.isoStops.count - 1, max(0, proISOIndex + delta))
            if next != proISOIndex { proActions.selectISOIndex(next) }
        case .wb:
            let next = min(YapCameraProDial.kelvinStops.count - 1, max(0, proKelvinIndex + delta))
            if next != proKelvinIndex { proActions.selectKelvinIndex(next) }
        case .mf:
            break
        }
    }

    private var opticalRingReadout: (position: Double, title: String, value: String) {
        if !isProMode || proParam == .mf {
            return (assist.focus.position, "FOCUS", YapCameraProDial.focusLabel(isManual: assist.focus.isManual, position: assist.focus.position))
        }
        switch proParam {
        case .ss:
            let p = Double(proShutterIndex) / Double(max(1, YapCameraProDial.shutterStops.count - 1))
            return (p, "SHUTTER", YapCameraProDial.shutterStops[proShutterIndex].label)
        case .iso:
            let p = Double(proISOIndex) / Double(max(1, YapCameraProDial.isoStops.count - 1))
            return (p, "ISO", YapCameraProDial.isoStops[proISOIndex].label)
        case .wb:
            let p = Double(proKelvinIndex) / Double(max(1, YapCameraProDial.kelvinStops.count - 1))
            return (p, "WB", YapCameraProDial.kelvinStops[proKelvinIndex].label)
        case .mf:
            return (assist.focus.position, "FOCUS", YapCameraProDial.focusLabel(isManual: assist.focus.isManual, position: assist.focus.position))
        }
    }

    private func resetWave2TactileState() {
        isPrivacyCurtainArmed = false
        privacyCurtainFlash = false
        isBurstArmed = false
        isJustSavedFlash = false
        sceneMode = .auto
        justSavedFlashTask?.cancel()
        filmStampHideTask?.cancel()
        filmStrengthHideTask?.cancel()
        opticalRingHideTask?.cancel()
        longExposureHeartbeatTask?.cancel()
        longExposureProgressTask?.cancel()
        longExposureProgress = nil
        isFilmSwiping = false
        filmStamp = nil
        showFilmStrengthRail = false
        isOpticalRingVisible = false
        filmStrengthDragStart = nil
    }

    /// Up is brighter, from −2 to +2 stops. What is too bright is marked for as long.
    private func turnExposure(_ phase: YapViewfinderTouchActions.Phase, _ translation: Double) {
        switch phase {
        case .began:
            evDragStart = camera.exposureBias
            lastEVHapticStep = Int((camera.exposureBias / 0.3).rounded())
            assist.isTurningExposure = true
            evHideTask?.cancel()
            withAnimation(.easeOut(duration: 0.14)) { showEVHud = true }
        case .changed:
            guard let start = evDragStart else { return }
            setEV(YapExposureCompensationPolicy.adjusted(from: start, verticalTranslation: translation))
        case .ended:
            evDragStart = nil
            assist.isTurningExposure = false
            scheduleEVHudHide()
        }
    }

    private func setEV(_ next: Double) {
        guard canCraftNow() else { return }
        camera.setExposureBias(next)
        let step = Int((next / 0.3).rounded())
        if step != lastEVHapticStep {
            lastEVHapticStep = step
            YapHaptics.light()
        }
        reel.note(.exposure, YapExposureCompensationPolicy.label(for: next))
    }

    /// The lens goes with the finger, and what is sharp is marked for as long.
    private func dragFocus(_ phase: YapViewfinderTouchActions.Phase, _ translation: Double) {
        switch phase {
        case .began:
            guard camera.canFocusByHand else { return show(hint: "This camera focuses by itself") }
            if !assist.focus.isManual { toggleFocus() }
            guard assist.focus.isManual else { return }
            focusStart = assist.focus.position
            assist.isTurningFocus = true
        case .changed:
            guard let focusStart else { return }
            turnFocus(to: YapViewfinderTouch.focus(from: focusStart, moved: translation))
        case .ended:
            focusStart = nil
            assist.isTurningFocus = false
            assist.restFocus()
        }
    }

    /// Two fingers zoom from where the zoom was. Closed past the widest lens they close the bars to two frames of film.
    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard camera.isOperable, isViewfinderClear else { return }
                if !camera.isPinched { matte.began() }
                let wanted = camera.pinch(by: value.magnification)
                if !camera.isRecording, let next = matte.pinched(to: wanted, widest: 1, ratio: craft.ratio) { set(ratio: next) }
                reel.note(.zoom, camera.zoomLabel)
            }
            .onEnded { _ in camera.endPinch() }
    }

    private func zoom(to raw: CGFloat) {
        camera.setPinchZoom(rawFactor: raw)
        reel.note(.zoom, camera.zoomLabel)
    }

    private func scheduleEVHudHide() {
        evHideTask?.cancel()
        evHideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1_100))
            guard !Task.isCancelled, evDragStart == nil else { return }
            withAnimation(.easeOut(duration: 0.24)) { showEVHud = false }
        }
    }

    // MARK: The Controls

    /// Everything that is over the picture, as the reel shows it too.
    private func controls(width: CGFloat, bottomInset: CGFloat) -> some View {
        ZStack {
            if surface == .capture, !isPrivacyLocked {
                Color.clear
                    .modifier(YapViewfinderTouchLayer(actions: touches))
                    .simultaneousGesture(pinch)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            if surface == .capture, craft.ratio == .native, !isPrivacyLocked {
                VStack(spacing: 0) {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.62), location: 0),
                            .init(color: .black.opacity(0.28), location: 0.55),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 128)
                    Spacer(minLength: 0)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                topBar
                if let viewfinderNotice {
                    // In the middle of what the housing leaves of the screen, whichever housing it is.
                    viewfinderNotice
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.vertical, 12)
                } else {
                    Spacer(minLength: 12)
                }
                codeOffer.yapReelPrivate("code")
                if let page = reader.page, !isPrivacyLocked {
                    YapViewfinderReadingCard(page: page) { text in
                        guard !isLockedNow() else { return }
                        model.copyToClipboard(text)
                        reader.close()
                        show(hint: "Copied")
                    } close: { reader.close() }
                    .padding(.bottom, 10)
                } else {
                    message.padding(.bottom, 10)
                }
                if !isProMode { focusWheel }
                if isProMode, surface == .capture, camera.exposure == nil, reader.page == nil, !isPrivacyLocked {
                    YapCameraProInstrumentDock(
                        activeParam: $proParam,
                        craft: craft,
                        assist: assist,
                        meter: meter,
                        shutterIndex: proShutterIndex,
                        cinemaAngleIndex: proCinemaAngleIndex,
                        isoIndex: proISOIndex,
                        kelvinIndex: proKelvinIndex,
                        canFocus: camera.canFocusByHand,
                        isRecording: camera.isRecording,
                        isAudioMuted: !clipSound.hasSound || isGhostNearby,
                        isPrivacyLocked: isPrivacyLocked,
                        actions: proActions
                    )
                    .overlay(alignment: .top) { loupe.offset(y: -YapFocusLoupe.diameter - 16) }
                    .padding(.bottom, 4)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    if surface == .capture, !camera.isRecording, camera.exposure == nil, reader.page == nil { controlRail.padding(.bottom, 2) }
                }
                YapCameraDeckView(
                    state: deckState(width: width, bottomInset: bottomInset), actions: deckActions, scenePhase: scenePhase
                )
                .equatable()
            }
            // The deck goes down to the edge of the screen, under the home indicator.
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .overlay {
            if surface == .capture, !camera.isRecording, !isPrivacyLocked, viewfinderNotice == nil {
                YapCameraProHorizonLevel(watcher: horizon)
            }
        }
        .overlay {
            if isOpticalRingVisible, surface == .capture, !isPrivacyLocked, viewfinderNotice == nil {
                let readout = opticalRingReadout
                YapOpticalFocusBarrelOverlay(
                    position: readout.position,
                    parameterTitle: readout.title,
                    valueLabel: readout.value,
                    isProMode: isProMode,
                    onCycleParameter: cycleOpticalRingParameter
                )
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .overlay {
            if let stamp = filmStamp, surface == .capture, !isPrivacyLocked, viewfinderNotice == nil {
                YapFilmRollStampOverlay(
                    code: stamp.code,
                    name: stamp.name,
                    wipeProgress: filmWipeProgress,
                    isDragging: isFilmSwiping
                )
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .overlay(alignment: .leading) {
            if showFilmStrengthRail, surface == .capture, !isPrivacyLocked, viewfinderNotice == nil {
                YapFilmStrengthRailOverlay(
                    strength: craft.liveStrength,
                    filmCode: craft.activeFilmCode ?? "FILM"
                )
                .padding(.leading, 14)
                .transition(.opacity)
            }
        }
        .overlay(alignment: .trailing) {
            if showEVHud, surface == .capture, !isPrivacyLocked {
                YapCameraEVOverlay(ev: camera.exposureBias, isDragging: evDragStart != nil).padding(.trailing, 14).transition(.opacity)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: notice)
        .animation(.easeOut(duration: 0.18), value: hint)
        .animation(.easeOut(duration: 0.18), value: assist.focus.isManual)
        .animation(.easeOut(duration: 0.2), value: isProMode)
        .animation(.easeOut(duration: 0.16), value: isOpticalRingVisible)
        .animation(.easeOut(duration: 0.16), value: filmStamp?.code)
    }

    /// Every option there is, over the deck (`YapCameraControlRail`).
    private var controlRail: some View {
        YapCameraControlRail(
            open: $rail, craft: craft, assist: assist, histogram: histogram, mode: sense.byHand.mode, exposureBias: camera.exposureBias,
            canFocus: camera.canFocusByHand, canScanPages: YapDocumentCamera.isSupported, hasLooks: !visual.looks.isEmpty,
            isLookOn: visual.lookSelection.look(in: visual.looks, today: todayKey) != nil, isPrivacyLocked: isPrivacyLocked, actions: railActions
        ) { YapCameraSpacesMenu(spaces: model.spaces, onOpen: openSpace) }
    }

    private var railActions: YapCameraRailActions {
        YapCameraRailActions(
            isLockedNow: isLockedNow,
            setMode: { mode in
                sense.setMode(mode)
                reel.note(.page, mode.title)
            },
            readText: { show(surface: .scan) },
            scanPages: deckActions.scanPages,
            setBorder: { style in
                guard canCraftNow() else { return }
                craft.rebate = style
                reel.note(.border, style.label)
            },
            applyKit: { kit in
                guard canCraftNow() else { return }
                craft.applyKit(kit)
                reel.note(.kit, kit.name)
            },
            setEV: setEV,
            toggleFocus: toggleFocus,
            toggleLook: {
                toggleLook()
                reel.note(.look)
            },
            chooseLook: chooseLook,
            importPhotos: importPhotos,
            craft: craftActions,
            tuneFilm: openRecipes,
            note: { reel.note($0, $1) }
        )
    }

    private func set(ratio: YapCameraAspectRatio) {
        guard canCraftNow(), craft.ratio != ratio else { return }
        YapHaptics.camera(feel.key)
        craft.ratio = ratio
        reel.note(.ratio, YapFramelineMatte.name(ratio))
    }

    // MARK: What the Camera Understood

    /// The shape is the latch's: it stands still while a finger is on the shutter.
    private var understandingShown: YapCameraUnderstanding {
        guard surface == .capture, !isPrivacyLocked else { return .nothing }
        var shown = sense.understanding
        shown.shutter = sense.shutter
        return shown
    }

    /// Over the picture and no part of it: the focus, what is about to be lifted out, and the photo from before.
    @ViewBuilder
    private var overPicture: some View {
        if !isPrivacyLocked {
            ZStack {
                if showsEarlier, let earlier = sense.earlier { YapEarlierPhotoGhost(momentID: earlier.momentID).transition(.opacity) }
                if sense.isPickingUp, isSensing { YapPickUpVignette().transition(.opacity) }
                if let page = reader.page { Image(uiImage: page.picture).resizable().scaledToFill() }
                YapFocusMark(place: focusPlace)
            }
            .animation(.easeOut(duration: 0.2), value: sense.isPickingUp)
            .animation(.easeOut(duration: 0.15), value: showsEarlier)
        }
    }

    private func tapLine() {
        guard let tap = sense.understanding.line?.tap, canCraftNow() else { return }
        YapHaptics.light()
        sense.refuse(tap)
        switch tap {
        case .refuseLock: AccessibilityNotification.Announcement("It won't be locked").post()
        case .takePageAsItIs: break
        case .openRoom:
            guard let id = sense.room?.id, let room = model.spaces.room(id), let dimension = model.spaces.openPreferredDimension(in: room) else { return }
            openSpace(id, dimension.id)
        case .keepRoom:
            assist.forgetFocus()
            camera.stop()
            camera.whenIdle { if !isLockedNow() { isScanningRoom = true } }
        case .startLongExposure:
            assist.exposure = YapLongExposureLength.choices.first ?? .off
            rail = .long
            reel.note(.longExposure, assist.exposure.label)
        }
    }

    /// With Ambient off the last photo hears what is said while it is held down. With Ambient on it does already.
    private func whisper(_ isOn: Bool) {
        guard isOn else {
            guard visual.captioningID != nil else { return }
            whisperEnded = Date()
            return visual.finishVoiceCaption()
        }
        guard !camera.isRecording, !isLockedNow(), let last = visual.moments.first else { return }
        guard !isGhostNearby else { return show(hint: "Not just now") }
        guard !model.isAmbientListening, model.activeMeeting == nil else { return show(hint: "Just say it: “This is…”") }
        guard visual.canRecordCaption else { return }
        whisperEnded = Date()
        visual.toggleVoiceCaption(for: last)
    }

    // MARK: The Reel's Picture

    /// What the reel's picture is drawn by. It is told again when any of it changes.
    private struct ReelPicture: Equatable {
        var film: YapFilmStage?
        var look: YapLookRecipe?
        var ratio: YapCameraAspectRatio
        var viewport: YapFramelineViewport
        var position: AVCaptureDevice.Position
        var isOperable: Bool
        var isCut: Bool
    }

    private var reelPicture: ReelPicture {
        ReelPicture(
            film: viewfinderStage, look: viewfinderLook, ratio: craft.ratio, viewport: craft.viewport, position: camera.position, isOperable: camera.isOperable,
            isCut: !camera.isRecording && !camera.hasPage)
    }

    private func showReelPicture() {
        let now = reelPicture, (angle, isMirrored) = camera.previewOrientation
        let frame = now.isCut ? now.ratio.frame(in: now.viewport).map {
            CGRect(x: $0.x / now.viewport.width, y: $0.y / now.viewport.height, width: $0.width / now.viewport.width, height: $0.height / now.viewport.height)
        } : nil
        reel.show(angle: angle, isMirrored: isMirrored, film: now.film, look: now.look, frame: frame)
    }

    private struct YapEars: Equatable {
        var isListening: Bool
        var isGhostNearby: Bool
    }

    /// Nothing changes about a photo that is being taken, or in the middle of a clip. A housing is not
    /// hidden under Privacy Lock as the row at the top is, and the saved lock is read again for each.
    private func canCraftNow() -> Bool {
        !camera.isRecording && camera.exposure == nil && !isLockedNow()
    }

    private var craftActions: YapCameraCraftActions {
        YapCameraCraftActions(
            toggleNatural: {
                guard canCraftNow() else { return }
                YapHaptics.camera(feel.key)
                craft.isNatural.toggle()
                reel.note(.natural, craft.isNatural ? "On" : "Off")
            },
            setRatio: { set(ratio: $0) },
            openRecipes: openRecipes
        )
    }

    private func openRecipes() {
        guard !camera.isRecording, camera.exposure == nil, !isLockedNow() else { return }
        YapHaptics.camera(feel.key)
        hint = nil
        craft.isShowingRecipes = true
    }

    // MARK: Top Bar

    /// Close, and the light of the reel beside it for as long as it rolls.
    private var topBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .yapCameraTactile(in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Close Camera")
                .accessibilityIdentifier("camera_close_button")
                YapReelLight(recorder: reel) {
                    YapHaptics.light()
                    reel.stop()
                    show(hint: "Reel stopped and deleted")
                }
                Spacer(minLength: 0)
                if surface == .capture, !isPrivacyLocked {
                    HStack(spacing: 6) {
                        if isPrivacyCurtainArmed, !camera.isRecording {
                            Button(action: togglePrivacyCurtain) {
                                HStack(spacing: 4) {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 9, weight: .bold))
                                    Text("VAULT")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                }
                                .foregroundStyle(.black)
                                .padding(.horizontal, 9)
                                .frame(height: 28)
                                .background(Color(red: 0.98, green: 0.78, blue: 0.30), in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Privacy Curtain Armed, tap to turn off")
                            .accessibilityIdentifier("camera_vault_pill")
                        }
                        if !camera.isRecording, !isProMode {
                            Button(action: cycleSceneMode) {
                                HStack(spacing: 4) {
                                    Image(systemName: resolvedScene.effective.symbolName)
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(resolvedScene.pillLabel)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(resolvedScene.isAutoDetected ? Color.white.opacity(0.86) : Color.black)
                                .padding(.horizontal, 9)
                                .frame(height: 28)
                                .yapCameraTactile(in: Capsule(), isActive: !resolvedScene.isAutoDetected)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Scene Mode \(resolvedScene.pillLabel)")
                            .accessibilityHint("Tap to cycle Auto, Photo, Portrait, Night, Macro, and Page")
                            .accessibilityIdentifier("camera_scene_mode_pill")
                        }
                        if isProMode {
                            Button {
                                guard !isLockedNow() else { return }
                                YapHaptics.light()
                                camera.toggleProAELock()
                            } label: {
                                Text("AE·L")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(camera.isProAELocked ? Color(red: 0.98, green: 0.78, blue: 0.30) : .white.opacity(0.76))
                                    .padding(.horizontal, 8)
                                    .frame(height: 28)
                                    .background(Color.black.opacity(0.54), in: Capsule())
                                    .overlay(
                                        Capsule().strokeBorder(
                                            camera.isProAELocked ? Color(red: 0.98, green: 0.78, blue: 0.30).opacity(0.55) : Color.white.opacity(0.16),
                                            lineWidth: 0.75
                                        )
                                    )
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Exposure Lock")
                            .accessibilityAddTraits(camera.isProAELocked ? .isSelected : [])
                            .accessibilityIdentifier("camera_pro_ae_lock")
                        }
                        if isProMode, camera.isRecording {
                            Text(camera.videoQuality.rawValue)
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 9)
                                .frame(height: 28)
                                .background(Color(red: 0.97, green: 0.96, blue: 0.94), in: Capsule())
                        } else if !camera.isRecording {
                            Button(action: toggleProMode) {
                                Text("PRO")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(isProMode ? Color.black : Color.white.opacity(0.86))
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .yapCameraTactile(in: Capsule(), isActive: isProMode)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isProMode ? "Exit Pro Mode" : "Pro Mode")
                            .accessibilityAddTraits(isProMode ? .isSelected : [])
                            .accessibilityIdentifier("camera_pro_toggle")
                        }
                    }
                }
            }
            // A housing with a display has the clip's clock on it; in Pro Mode idle, show the live histogram centered.
            .overlay {
                if camera.isRecording, themeSpec.clipClock == .island {
                    islandHUD
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                } else if isProMode, surface == .capture, !isPrivacyLocked {
                    YapCameraProHistogram(histogram: histogram)
                        .transition(.opacity)
                }
            }
            if isChoosingLook, !camera.isRecording { lookStrip }
            if surface == .capture {
                pauseChip
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .animation(.easeOut(duration: 0.18), value: camera.isRecording)
        .animation(.easeOut(duration: 0.18), value: camera.pauseText)
        .animation(.easeOut(duration: 0.18), value: isChoosingLook)
    }

    /// The camera of a Space is another one, and iOS gives the camera to one at a time: it begins once this one has let go.
    private func openSpace(_ spaceID: String, _ dimensionID: UUID) {
        guard !isLockedNow(), !camera.isRecording else { return }
        YapHaptics.light()
        isChoosingLook = false
        rail = nil
        model.spaces.remember(space: spaceID, dimension: dimensionID)
        model.spaces.open(dimensionID)
        assist.forgetFocus()
        camera.stop()
        camera.whenIdle {
            guard !isLockedNow() else { return }
            openedSpaceDimension = SpaceDimensionTarget(spaceID: spaceID, dimensionID: dimensionID)
        }
    }

    /// Photos that were taken before, for Ambient.
    private func importPhotos() {
        guard !isSaving, !camera.isRecording else { return }
        YapHaptics.light()
        isChoosingLook = false
        isPickingPhotos = true
    }

    private func toggleLook() {
        let looks = visual.looks
        YapHaptics.light()
        if visual.lookSelection.look(in: looks, today: todayKey) != nil {
            visual.lookSelection = .original
        } else if looks.contains(where: { $0.day == todayKey }) {
            visual.lookSelection = .today
        } else {
            // Today has none yet. Which of the days before it is the user's to say.
            isChoosingLook = !looks.isEmpty
            rail = nil
        }
    }

    private func chooseLook() {
        guard !visual.looks.isEmpty else { return }
        YapHaptics.medium()
        rail = nil
        isChoosingLook.toggle()
    }

    /// What is kept for a day that was picked: today stays today as the days go by.
    private func selection(of day: String?) -> YapLookSelection {
        day.map { $0 == todayKey ? .today : .day($0) } ?? .original
    }

    /// The looks for a housing that has them on it. None under Privacy Lock, as in the row at the top.
    private var lookState: YapCameraLookState? {
        let looks = visual.looks
        let today = todayKey
        return lookMemo.state(
            looks: looks, current: visual.lookSelection.look(in: looks, today: today), today: today, palettes: { lookPalettes }
        )
    }

    private var lookPalettes: [String: YapVibesPalette] {
        Dictionary(
            model.vibes.snapshot.days.compactMap { day in day.palette.map { (day.date, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Today, the days of the last week that have a look, and Original. One tap, and it is gone.
    @ViewBuilder
    private var lookStrip: some View {
        let looks = visual.looks
        if !looks.isEmpty {
            YapLookStripView(
                looks: looks,
                palettes: lookPalettes,
                current: visual.lookSelection.look(in: looks, today: todayKey)
            ) { picked in
                YapHaptics.light()
                visual.lookSelection = selection(of: picked?.day)
                isChoosingLook = false
            }
            .yapCameraGlass(in: Capsule())
            .transition(.opacity)
        }
    }

    /// The look the picture is shown in. None while there is a page in it: that photo will be shown
    /// as it is, and so is the viewfinder.
    private var viewfinderLook: YapLookRecipe? {
        guard camera.pageOutline == nil || !model.settings.lookOffForDocuments else { return nil }
        return visual.lookSelection.look(in: visual.looks, today: todayKey)
    }

    private var todayKey: String {
        YapVibesDates.dayKey(for: Date(), calendar: .current)
    }

    /// Why the picture stands still, for as long as it does. It goes by itself: there is
    /// nothing for the user to do.
    @ViewBuilder
    private var pauseChip: some View {
        if let text = camera.pauseText {
            Label(text, systemImage: "pause.fill")
                .font(.footnote.weight(.medium))
                .imageScale(.small)
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Color.black.opacity(0.62), in: Capsule())
                .transition(.opacity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
                .accessibilityIdentifier("camera_pause_chip")
        }
    }

    /// The clip's clock, on Close's row and clear of Close, for the housings without one.
    private var islandHUD: some View {
        GeometryReader { geo in
            // The row is the screen's width without its margins.
            let widest = YapCameraIsland.maximumWidth(screenWidth: geo.size.width + 2 * YapCameraIsland.margin)
            YapCameraIslandHUD(state: deckState(width: geo.size.width, bottomInset: 0), actions: deckActions)
                .frame(maxWidth: widest)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Close. In the middle of a clip the clip is ended and saved first.
    private func close() {
        guard camera.isRecording else {
            dismiss()
            return
        }
        closesAfterClip = true
        camera.stopRecording()
    }

    // MARK: QR Codes

    /// The code in the picture, in a pill, or the payment apps for it once that is held down.
    @ViewBuilder
    private var codeOffer: some View {
        if surface == .capture {
            YapQRCodeOffer(
                live: camera.codes, defaultUPIApp: model.settings.defaultUPIApp,
                onOpen: { open($0, scanned: $1, upiApp: $2) },
                onSetDefault: { app in
                    YapHaptics.light()
                    model.settings.defaultUPIApp = app
                    model.saveSettings()
                },
                onCopyID: { address in
                    model.copyToClipboard(address)
                    show(hint: "UPI ID copied")
                }
            )
        }
    }

    /// Automatically launches the chosen UPI app as soon as a UPI QR code is scanned.
    /// Strictly UPI-only: links, Wi-Fi, contacts, and text always wait for an explicit tap.
    private func maybeAutoOpenUPI(_ offer: YapLiveQRCode.Offer?) {
        guard let offer,
              surface == .capture,
              isReadingCodes,
              camera.codes.choosing == nil,
              model.settings.cameraAutoOpenUPIQR,
              offer.action.kind == .upi,
              !isLockedNow()
        else { return }
        guard upiAutoOpenGate.shouldAutoOpen(
            action: offer.action,
            payload: offer.payload,
            isEnabled: model.settings.cameraAutoOpenUPIQR,
            at: YapQRCodeWatcher.now
        ) else { return }
        open(offer.action, scanned: offer.payload, upiApp: model.settings.defaultUPIApp)
    }

    /// The pill was tapped: out of Yap and into the app the code is for.
    private func open(_ action: YapQRCodeAction, scanned: String, upiApp: YapUPIApp) {
        YapHaptics.light()
        Task { @MainActor in
            switch await YapQRCodeLauncher.shared.perform(action, scanned: scanned, upiApp: upiApp) {
            case .copied(let text):
                show(hint: text)
                AccessibilityNotification.Announcement(text).post()
            case .failed(let text):
                YapHaptics.warning()
                show(hint: text)
                AccessibilityNotification.Announcement(text).post()
            case .opened, .ignored:
                break
            }
        }
    }

    // MARK: Message

    /// Above the deck, and only when there is something to say: what went wrong, "Saved" with
    /// Undo and Lock for a few seconds, how to let go of the shutter, or that a clip has no
    /// sound and why.
    @ViewBuilder
    private var message: some View {
        if let failureMessage {
            Text(failureMessage)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .yapCameraGlass(in: Capsule())
                .accessibilityIdentifier("camera_failure_message")
        } else if let exposure = camera.exposure {
            YapLongExposureProgress(shot: exposure)
                .transition(.opacity)
        } else if camera.isRecording {
            VStack(spacing: 6) {
                if let label = clipSound.label, !clipSound.hasSound {
                    word(label, symbol: "mic.slash.fill", identifier: "camera_silent_badge")
                }
                word(
                    press.isLocked ? "Tap to stop" : "Slide up to lock",
                    symbol: press.isLocked ? "lock.fill" : "chevron.up", identifier: "camera_hold_hint"
                )
            }
            .transition(.opacity)
        } else if isShowingNotice {
            VStack(spacing: 6) {
                // About the photo in the pill: why it is not the long exposure it was to be.
                if let hint, surface == .capture { word(hint, symbol: nil, identifier: "camera_exposure_note") }
                if let saved = savedNotice, !isPrivacyLocked {
                    YapSnapOfferChips(
                        moment: saved.moment,
                        takeAfter: takeAfter,
                        page: page,
                        swap: { swap(saved.moment) },
                        keepTake: { takeID in
                            Task { @MainActor in
                                if await offers.keepTake(takeID) {
                                    show(hint: "Kept both versions in Ambient")
                                }
                            }
                        },
                        keepAllTakes: {
                            Task { @MainActor in
                                let savedCount = await offers.keepAllTakes()
                                if savedCount > 0 {
                                    show(hint: savedCount == 1 ? "Kept 1 extra version" : "Kept +\(savedCount) versions in Ambient")
                                }
                            }
                        }
                    )
                }
                noticePill
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if visual.captioningID != nil, !isPrivacyLocked {
            word(visual.captionPartial.isEmpty ? "Listening…" : visual.captionPartial, symbol: "mic.fill", identifier: "camera_whisper")
                .yapReelPrivate("whisper")
                .transition(.opacity)
        } else if let hint, surface == .capture {
            word(hint, symbol: clipSound.label == hint ? "mic.slash.fill" : nil, identifier: "camera_hint")
                .transition(.opacity)
        }
    }

    private func word(_ text: String, symbol: String?, identifier: String) -> some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        // Dark of its own: what is behind it is, often as not, a whiteboard.
        .background(Color.black.opacity(0.62), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier(identifier)
    }

    private func show(hint text: String) {
        hintDismissal?.cancel()
        hint = text
        hintDismissal = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            hint = nil
        }
    }

    // MARK: Saved, Undo, Lock

    /// "Saved to Ambient" with the photo's thumbnail, Undo and Lock, or what became of it.
    /// Small, and gone by itself.
    @ViewBuilder
    private var noticePill: some View {
        if let saved = savedNotice {
            YapCaptureUndoPill(
                moment: saved.moment,
                destination: saved.destination,
                isLocked: isPrivacyLocked,
                hasLockFailed: hasLockFailed,
                isStuck: visual.hold.isBlocked && saved.moment.goesToMac,
                onThumbnailFrame: { pillThumbnailFrame = $0 },
                onOpen: { open(saved.moment) },
                onUndo: { undo(saved.moment) },
                onLock: { lock(saved.moment) },
                onSend: canSendTo ? { sendTo(saved.moment) } : nil,
                onQuickShare: snapBridge.canQuickSnap(saved.moment, isPrivacyLocked: isPrivacyLocked)
                    ? { quickShare(saved.moment) } : nil,
                isSnapchatQuickSnap: snapBridge.isSnapchatInstalled
            )
            // Undone or locked, it does not fade out with the photo in it.
            .transition(.identity)
        } else if case .imported(let message) = notice {
            Label(message, systemImage: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .yapCameraGlass(in: Capsule())
                .accessibilityIdentifier("camera_imported_pill")
        } else if notice == .undone || notice == .locked {
            Label(
                notice == .undone ? "Undone" : YapMomentAuthenticator.lockedLabel,
                systemImage: notice == .undone ? "arrow.uturn.backward" : "lock.fill"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .yapCameraGlass(in: Capsule())
            .accessibilityIdentifier(notice == .undone ? "camera_undone_pill" : "camera_locked_pill")
        }
    }

    /// There is somebody to send it to, and nothing is locked.
    private var canSendTo: Bool { model.chats.hasIdentity && !isPrivacyLocked }

    /// The photo is as good as kept: Undo is over, and it goes wherever it is due.
    private func sendTo(_ moment: YapVisualMoment) {
        guard canSendTo, !isLockedNow(), let now = visual.moment(moment.id), !now.isLocked else { return }
        dropNotice()
        sendingTo = now
    }

    /// Live Quick-Snap: sends freshly captured camera moments directly into Snapchat Snap Preview
    /// via Creative Kit (never gallery imports), falling back to the EXIF-stripped iOS Share Sheet
    /// if Snapchat is not installed. Strictly fail-closed under Privacy Lock.
    private func quickShare(_ moment: YapVisualMoment) {
        guard !isLockedNow(),
              let now = visual.moment(moment.id),
              !now.isLocked,
              snapBridge.canQuickSnap(now, isPrivacyLocked: false)
        else { return }
        YapHaptics.light()
        dropNotice()
        snapBridge.sendLiveSnap(now) {
            guard !isLockedNow(), let latest = visual.moment(now.id), !latest.isLocked else { return }
            quickSharer.share([latest]) {
                Self.topViewController()
            }
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController
            ?? scenes.first?.keyWindow?.rootViewController
        var current = root
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }

    /// Shows `notice` and takes it away again after `seconds`, unless Undo or the next
    /// photo gets there first.
    private func show(_ notice: YapCaptureNotice, for seconds: TimeInterval) {
        noticeDismissal?.cancel()
        // The photo before this one has had its time: it goes to the Mac and to Photos now.
        // Not one whose page is open: that goes as the page is closed.
        if case .saved(let id, _)? = self.notice, viewing?.id != id { visual.releaseCapture(id) }
        self.notice = notice
        dismissNotice(after: seconds)
    }

    private func dismissNotice(after seconds: TimeInterval) {
        noticeDismissal?.cancel()
        guard let notice else { return }
        noticeDismissal = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            guard !Task.isCancelled, self.notice == notice else { return }
            // Yap left the screen meanwhile: the pill is still there when it is back.
            if case .saved = notice, visual.hold.isAway { return }
            dropNotice()
        }
    }

    /// The pill goes, and the photo it was about with it, to wherever it is due. One that could not
    /// be locked is not due anywhere (`YapVisualCaptureService.lock`).
    private func dropNotice() {
        noticeDismissal?.cancel()
        offers.clear()
        if case .saved(let id, _)? = notice { visual.releaseCapture(id) }
        notice = nil
    }

    /// Undo: the photo or the clip that was just saved is gone again. Nothing of it has left
    /// this iPhone: it was held for as long as the pill was up.
    private func undo(_ moment: YapVisualMoment) {
        noticeDismissal?.cancel()
        guard visual.undoCapture(moment) else {
            // It is still there, and so is the pill, without a time to it: Undo again.
            YapHaptics.warning()
            AccessibilityNotification.Announcement("Couldn't undo. Try again.").post()
            return
        }
        offers.clear()
        YapHaptics.medium()
        show(.undone, for: YapCaptureUndo.undoneDuration)
        AccessibilityNotification.Announcement(moment.isVideo ? "Clip undone" : "Photo undone").post()
    }

    /// Lock: one tap, before anything has been sent anywhere.
    private func lock(_ moment: YapVisualMoment) {
        noticeDismissal?.cancel()
        // Neither on its way into the pill, nor as the pill goes, is it seen after this.
        flattening = nil
        offers.clear()
        guard visual.lock(moment) else {
            // The pill stays, without a time to it, and so does the hold: Undo, or try again.
            lockFailedID = moment.id
            YapHaptics.warning()
            AccessibilityNotification.Announcement(YapCaptureUndoPill.lockFailure).post()
            return
        }
        lockFailedID = nil
        YapHaptics.success()
        show(.locked, for: YapCaptureUndo.undoneDuration)
        AccessibilityNotification.Announcement(YapMomentAuthenticator.lockedLabel).post()
    }

    // MARK: The Shutter

    /// The on-screen shutter, a volume button or the Camera Control went down, or came up. All
    /// of them mean the same: a tap is a photo, a hold a clip.
    private func shutter(_ event: YapShutterEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        switch event {
        case .began:
            // A volume button pressed while a photo is open at full size is not a shutter.
            guard camera.isOperable, isViewfinderClear, !isLockedNow() else { return }
            // The second press of a long exposure ends it, and is neither a photo nor a clip.
            guard camera.exposure == nil else {
                camera.finishExposure()
                return
            }
            isChoosingLook = false
            camera.codes.endChoice()
            // What it shows now is what is done, whatever is seen until the finger is up.
            pressed = sense.press()
            press.began(at: now)
            holdTimer?.cancel()
            holdTimer = Task { @MainActor in
                try? await Task.sleep(for: .seconds(YapShutterPress.holdDelay))
                guard !Task.isCancelled else { return }
                perform(press.held(at: ProcessInfo.processInfo.systemUptime))
            }
        case .moved(let up):
            perform(press.moved(up: up))
        case .ended:
            holdTimer?.cancel()
            perform(press.ended())
            sense.release()
        case .cancelled:
            holdTimer?.cancel()
            perform(press.cancelled())
            sense.release()
        }
    }

    private func perform(_ action: YapShutterPress.Action?) {
        switch action {
        case .takePhoto:
            shoot()
        case .startClip:
            startClip()
        case .lockClip:
            YapHaptics.camera(feel.transport)
            AccessibilityNotification.Announcement("Recording hands-free").post()
        case .stopClip:
            YapHaptics.camera(feel.transport)
            camera.stopRecording()
        case nil:
            break
        }
    }

    /// A housing's Record key, and VoiceOver's "Record Clip", which has no finger to hold with.
    private func recordHandsFree() {
        guard camera.isOperable, isViewfinderClear, camera.exposure == nil, !isLockedNow() else { return }
        perform(press.startLocked())
    }

    /// Sound or Silent, before a clip begins. While Yap is listening it is not the user's to
    /// say, and the ring says why.
    private func toggleSound() {
        guard !camera.isRecording, camera.exposure == nil else { return }
        YapHaptics.camera(feel.key)
        if let label = clipSound.label, !clipSound.canToggle {
            show(hint: label)
            return
        }
        wantsClipSound.toggle()
        camera.setClipSound(wantsClipSound)
        show(hint: wantsClipSound ? "Clips have sound" : "Clips are silent")
    }

    private func shoot() {
        guard camera.isOperable, viewing == nil else { return }
        guard !camera.isCapturing else { return }
        // Asked again as the shutter is let go: the lock can have come on since it was pressed.
        guard !isLockedNow(), let permit = visual.lookPermit() else { return }
        // A caption still being dictated belongs to the photo before this one.
        visual.finishVoiceCaption()
        failureMessage = nil
        hint = nil
        // A page is laid flat when the shutter said so: the user has seen what is meant.
        let look = visual.lookAtShutter()
        let shape = pressed, outline = camera.pageOutline
        let effectiveShape: YapCameraShutterShape = isPrivacyCurtainArmed ? .closedLock : shape
        let isPage = (shape.flattensPage && !isPrivacyCurtainArmed) || (effectiveShape.locksPhoto && outline != nil)
        takenOutline = isPage ? outline : nil
        let shot = Shot(
            shape: effectiveShape, isPage: isPage, sawPage: outline != nil, look: look, seconds: reel.session?.now, session: reel.session?.id,
            place: sense.placeToken, liftsSubject: sense.isPickingUp && effectiveShape == .circle, mayLock: !sense.refusesLock)
        camera.craft = craft.atShutter(kind: visual.defaultKind, hasPage: isPage)
        camera.exposureLength = assist.exposure
        camera.capturePhoto {
            // Frames are only kept from here on, and for a second and a half.
            offers.shutterWasPressed(camera, keepsFrames: !isPage && !effectiveShape.locksPhoto && assist.exposure == .off)
            // The camera has taken it on. Not before: a blink is a photo.
            if !YapCameraHapticsEngine.shared.playIfSupported(.shutterRelease) {
                YapHaptics.camera(feel.shutter)
            }
            withAnimation(.easeOut(duration: 0.06)) {
                shutterFlash = true
            }
            withAnimation(.easeIn(duration: 0.22).delay(0.06)) {
                shutterFlash = false
            }
        } _: { data in
            // Nor is a photo kept that the lock came on over. It did not fail, and nothing is said.
            guard !isLockedNow(), visual.lookPermit() == permit else {
                takenOutline = nil
                offers.clear()
                return
            }
            guard let data else {
                offers.clear()
                // A long exposure that something came in between did not fail.
                guard !camera.isShotCalledOff else { return }
                failureMessage = "That photo didn't come out. Try again."
                YapHaptics.warning()
                return
            }
            save(data, shot)
        }
    }

    /// What was settled as the shutter was pressed.
    private struct Shot {
        var shape: YapCameraShutterShape
        var isPage: Bool
        var sawPage: Bool
        var look: YapCaptureLook
        /// When, in the reel's time, and which opening of the camera it is.
        var seconds: TimeInterval?
        var session: UUID?
        var place: String?
        /// Something was held close, and is cut out.
        var liftsSubject: Bool
        /// The user has not said that this paper is not to be locked.
        var mayLock: Bool
        var takenAt = Date()
    }

    /// Where a photo went, when nothing is being recorded for it to go with.
    private static let ordinaryPlace = "Ambient"

    private func save(_ taken: YapTakenPhoto, _ shot: Shot) {
        let kind = visual.defaultKind
        // Where it goes is what is being recorded as the shutter is pressed.
        let destination = visual.captureDestinationLabel(for: kind) ?? Self.ordinaryPlace
        let seconds = YapCaptureUndo.savedDuration(voiceOverRunning: UIAccessibility.isVoiceOverRunning)
        isSaving = true
        Task { @MainActor in
            let moment = await visual.capture(
                photoData: taken.photo, kind: kind, flattensPage: shot.isPage, look: shot.look, original: taken.original, session: shot.session,
                locks: shot.shape.locksPhoto, checksPaper: shot.mayLock, undoFor: seconds
            )
            isSaving = false
            guard let moment else {
                offers.clear()
                guard !isLockedNow() else { return }
                // One that Privacy Lock came on over did not fail, and nothing is said.
                failureMessage = "That photo couldn't be saved."
                YapHaptics.warning()
                return
            }
            reel.note(.photo, moment: moment.id, at: shot.seconds)
            guard !moment.isLocked else {
                offers.clear()
                YapHaptics.success()
                show(.locked, for: YapCaptureUndo.undoneDuration)
                AccessibilityNotification.Announcement(YapMomentAuthenticator.lockedLabel).post()
                return
            }
            // Saved already. Register as a freshly captured live shutter moment eligible for Quick-Snap.
            snapBridge.registerLiveCapture(moment.id)
            justSavedFlashTask?.cancel()
            isJustSavedFlash = true
            justSavedFlashTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(240))
                guard !Task.isCancelled else { return }
                isJustSavedFlash = false
            }
            show(.saved(id: moment.id, destination: destination), for: seconds)
            layFlat(moment)
            offers.show(
                for: moment, takenAt: shot.takenAt,
                page: YapCameraUnderstandingPolicy.pageOffer(shutter: shot.shape, wasFlattened: moment.page != nil, sawPage: shot.sawPage),
                roomName: sense.room?.name)
            if isBurstArmed {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1_650))
                    guard !Task.isCancelled, !isLockedNow(), offers.momentID == moment.id else { return }
                    let extra = await offers.keepAllTakes()
                    if extra > 0 {
                        show(hint: "Kept original +\(extra) stack takes")
                    }
                }
            }
            if let place = shot.place { visual.notePlace(place, of: moment.id) }
            if shot.liftsSubject { lift(moment) }
            AccessibilityNotification.Announcement(moment.page == nil ? "Photo saved" : "Page saved").post()
        }
    }

    /// Cuts what was held close out of the photo, which stays as it is. Gone with the photo should it be undone first.
    private func lift(_ moment: YapVisualMoment) {
        guard YapStickerLift.isOffered(for: moment, isPrivacyLocked: isLockedNow()), let data = visual.store.visualMomentImageData(for: moment),
              let picture = YapVisualImageProcessor.decode(data) else { return }
        let store = visual.store, unlocked = store.confirmedUnlockedGeneration
        Task { @MainActor in
            guard (try? await YapStickerCutoutService.lift(picture, caption: nil, store: store, isPrivacyLocked: {
                unlocked == nil || store.confirmedUnlockedGeneration != unlocked
            })) != nil, visual.moment(moment.id) != nil, !isLockedNow() else { return }
            YapHaptics.success()
            show(hint: "Lifted to your stickers")
        }
    }

    /// The one after takes the photo's place, with an Undo of its own.
    private func takeAfter() {
        guard !isSaving, !isLockedNow() else { return }
        replaceSaved { await offers.takeAfter(undoFor: $0) }
    }

    private func page(_ offer: YapCameraUnderstandingPolicy.PageOffer) {
        guard !isSaving, !isLockedNow(), let moment = savedNotice?.moment else { return }
        switch offer {
        case .addPage:
            // The system's scanner takes as many as there are.
            dropNotice()
            guard YapDocumentCamera.isSupported else { return sense.setMode(.page) }
            isScanningPages = true
        case .layFlat:
            offers.dropPage()
            replaceSaved(else: "No page found") { await visual.layFlat(moment, undoFor: $0) }
        }
    }

    private func replaceSaved(else failure: String = "That didn't work", _ make: @escaping @MainActor (TimeInterval) async -> YapVisualMoment?) {
        guard case .saved(_, let destination)? = notice else { return }
        let seconds = YapCaptureUndo.savedDuration(voiceOverRunning: UIAccessibility.isVoiceOverRunning)
        noticeDismissal?.cancel()
        YapHaptics.light()
        isSaving = true
        Task { @MainActor in
            let next = await make(seconds)
            isSaving = false
            guard let next else {
                dismissNotice(after: seconds)
                return show(hint: failure)
            }
            guard !next.isLocked else { return show(.locked, for: YapCaptureUndo.undoneDuration) }
            show(.saved(id: next.id, destination: destination), for: seconds)
        }
    }

    /// This photo for theirs. It goes once they have said so too.
    private func swap(_ moment: YapVisualMoment) {
        guard !isLockedNow() else { return }
        YapHaptics.light()
        noticeDismissal?.cancel()
        Task { @MainActor in
            if await YapTableSwapDesk.shared.approve(moment, from: { Self.topViewController() }) { show(hint: "Swaps once they agree") }
            dismissNotice(after: YapCaptureUndo.savedDuration(voiceOverRunning: UIAccessibility.isVoiceOverRunning))
        }
    }

    /// Photos from the library. One gets the pill a photo just taken gets, with Undo and Lock;
    /// several say how many there are.
    private func bringIn(_ picked: [PhotosPickerItem]) {
        // Each is let go of as the next pill comes up, so only a single one is held for its own.
        let seconds = YapCaptureUndo.savedDuration(voiceOverRunning: UIAccessibility.isVoiceOverRunning)
        failureMessage = nil
        isSaving = true
        Task { @MainActor in
            let imported = await YapLibraryImporter.shared.bringIn(picked, undoFor: picked.count == 1 ? seconds : nil)
            isSaving = false
            let message = imported.outcome.message
            if picked.count == 1, let moment = imported.moments.first {
                show(.saved(id: moment.id, destination: visual.captureDestinationLabel(for: moment.kind) ?? Self.ordinaryPlace), for: seconds)
            } else if imported.outcome.saved > 0 {
                show(.imported(message), for: seconds)
            } else {
                failureMessage = message
            }
            if imported.outcome.isComplete { YapHaptics.success() } else { YapHaptics.warning() }
            AccessibilityNotification.Announcement(message).post()
        }
    }

    /// The page goes from where it was in the viewfinder into the pill, straightening as it does.
    private func layFlat(_ moment: YapVisualMoment) {
        guard moment.page != nil, let outline = takenOutline, !reduceMotion, !isPrivacyLocked else { return }
        takenOutline = nil
        Task { @MainActor in
            guard let image = await YapVisualImageLoader.shared.image(
                filename: moment.imageFilename, maxPixel: YapVisualThumbnail.pixelSize
            ), savedNotice?.moment.id == moment.id, !isPrivacyLocked else { return }
            flattening = YapFlatteningPage(id: moment.id, image: image, outline: outline)
        }
    }

    /// "Keep photo" on the Scan surface: the one way anything there is kept.
    private func keepPhoto(_ photoData: Data) {
        save(YapTakenPhoto(photo: photoData), Shot(shape: .circle, isPage: false, sawPage: false, look: visual.lookAtShutter(), liftsSubject: false, mayLock: true))
        if !isLockedNow() {
            lens.see(photo: photoData) { [store = visual.store] in !store.isPrivacyLockConfirmedOff() }
        }
    }

    /// The pages of the system's scanner, laid flat by it already, each a photo of its own.
    private func save(pages: [Data]) {
        guard !pages.isEmpty else { return }
        let kind = visual.defaultKind
        isSaving = true
        Task { @MainActor in
            var kept = 0
            for page in pages where await visual.capture(
                photoData: page, kind: kind, flattensPage: false, subject: .document, session: reel.session?.id
            ) != nil {
                kept += 1
            }
            isSaving = false
            if kept == pages.count {
                YapHaptics.success()
                show(hint: kept == 1 ? "1 page saved to Ambient" : "\(kept) pages saved to Ambient")
            } else if !isLockedNow() {
                failureMessage = kept == 0 ? "Those pages couldn't be saved." : "\(pages.count - kept) of \(pages.count) pages couldn't be saved."
                YapHaptics.warning()
            }
        }
    }

    // MARK: Recording a Clip

    private func startClip() {
        // The permit is from before the camera begins. A lock that comes on at any time after that,
        // also one that has gone off again, costs the clip.
        guard !camera.isSwitchingSound, !isSaving, !isLockedNow(), let permit = visual.lookPermit() else {
            press.clipEnded()
            return
        }
        visual.finishVoiceCaption()
        failureMessage = nil
        hint = nil
        // The pill for the photo before would sit over a clip it has nothing to do with.
        dropNotice()
        let kind = YapVisualCaptureService.clipKind(for: visual.defaultKind)
        // Where it is kept is what is being recorded as the clip begins.
        let destination = visual.clipDestinationLabel(for: kind) ?? Self.ordinaryPlace
        let meetingId = model.activeMeeting?.id
        YapHaptics.camera(feel.transport)
        let look = visual.lookAtShutter(), began = reel.session?.now
        AccessibilityNotification.Announcement(clipSound.hasSound ? "Recording" : "Recording without sound").post()
        camera.startRecording { clip in
            guard let clip else {
                press.clipEnded()
                // Thrown away for Privacy Lock, it did not fail.
                if !camera.clips.discardsClip {
                    failureMessage = "That clip didn't come out. Try again."
                    YapHaptics.warning()
                }
                finishClosing()
                return
            }
            // The lock can have come on while it ran, or as it ended.
            guard !isLockedNow(), visual.lookPermit() == permit else {
                try? FileManager.default.removeItem(at: clip.url)
                press.clipEnded()
                finishClosing()
                return
            }
            save(clip, kind: kind, meetingId: meetingId, look: look, permit: permit, destination: destination, began: began)
        }
    }

    private func save(
        _ clip: YapRecordedClip, kind: YapVisualMomentKind, meetingId: UUID?, look: YapCaptureLook,
        permit: YapLookPermit, destination: String, began: TimeInterval?
    ) {
        isSaving = true
        // The lock button ends a clip as well, and Yap is on its way to the background then.
        let hold = YapBackgroundHold(name: "YapClipSave")
        Task { @MainActor in
            defer { hold.end() }
            let moment = await visual.capture(clip: clip, kind: kind, meetingId: meetingId, look: look, session: reel.session?.id, permit: permit)
            isSaving = false
            if let moment {
                snapBridge.registerLiveCapture(moment.id)
                reel.note(.clip, moment: moment.id, at: began)
                show(
                    .saved(id: moment.id, destination: destination),
                    for: YapCaptureUndo.savedDuration(voiceOverRunning: UIAccessibility.isVoiceOverRunning)
                )
                YapHaptics.light()
                AccessibilityNotification.Announcement("Clip saved").post()
            } else if !isLockedNow(), visual.lookPermit() == permit {
                failureMessage = "That clip couldn't be saved."
                YapHaptics.warning()
            }
            finishClosing()
        }
    }

    /// Close was pressed while a clip was recording: it is saved now, and the camera goes.
    private func finishClosing() {
        guard closesAfterClip else { return }
        closesAfterClip = false
        dismiss()
    }
}

// MARK: - The Page's Edge

/// Four corners that move as one.
private struct YapPageOutlineShape: Shape {
    var outline: YapPageQuad

    typealias Corner = AnimatablePair<Double, Double>
    var animatableData: AnimatablePair<AnimatablePair<Corner, Corner>, AnimatablePair<Corner, Corner>> {
        get {
            func pair(_ point: YapPagePoint) -> Corner { Corner(point.x, point.y) }
            return AnimatablePair(
                AnimatablePair(pair(outline.topLeft), pair(outline.topRight)),
                AnimatablePair(pair(outline.bottomRight), pair(outline.bottomLeft))
            )
        }
        set {
            func point(_ pair: Corner) -> YapPagePoint { YapPagePoint(x: pair.first, y: pair.second) }
            outline = YapPageQuad(
                topLeft: point(newValue.first.first), topRight: point(newValue.first.second),
                bottomRight: point(newValue.second.first), bottomLeft: point(newValue.second.second)
            )
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(outline.corners.map { CGPoint(x: $0.x, y: $0.y) })
        path.closeSubpath()
        return path
    }
}

/// Where the page in the viewfinder is. Apart from the camera, so that following a page draws its edge
/// again and not the whole screen.
final class YapPageOutline: ObservableObject {
    @Published fileprivate(set) var outline: YapPageQuad?
}

/// A quiet white edge round a page that has held still. Nothing at all otherwise.
private struct YapPageGlow: View {
    @ObservedObject var page: YapPageOutline

    var body: some View {
        let outline = page.outline
        ZStack {
            if let outline {
                YapPageOutlineShape(outline: outline)
                    .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.75, lineJoin: .round))
                    .shadow(color: .white.opacity(0.55), radius: 7)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.22), value: outline)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(outline == nil ? "" : "Page found")
        .accessibilityHidden(outline == nil)
        .accessibilityIdentifier("camera_page_glow")
    }
}

/// A page that has just been taken, on its way into the pill.
struct YapFlatteningPage: Identifiable {
    let id: UUID
    let image: UIImage
    /// Where it was in the viewfinder, in points.
    let outline: YapPageQuad
}

/// Bends a flat picture into four corners on the screen, and back to a rectangle.
private struct YapPageFlattenEffect: GeometryEffect {
    var from: YapPageQuad
    var to: YapPageQuad
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard size.width > 0, size.height > 0,
              let bent = YapPagePerspective(to: from.interpolated(to: to, by: progress)) else { return ProjectionTransform() }
        let m = bent.m
        let (w, h) = (Double(size.width), Double(size.height))
        var transform = ProjectionTransform()
        transform.m11 = m[0] / w; transform.m21 = m[1] / h; transform.m31 = m[2]
        transform.m12 = m[3] / w; transform.m22 = m[4] / h; transform.m32 = m[5]
        transform.m13 = m[6] / w; transform.m23 = m[7] / h; transform.m33 = m[8]
        return transform
    }
}

private struct YapPageFlattenOverlay: View {
    let page: YapFlatteningPage
    let target: CGRect
    let done: () -> Void

    @State private var progress = 0.0

    var body: some View {
        GeometryReader { geo in
            // The pill has not been laid out yet: down to where it will be.
            let end = target == .zero
                ? CGRect(x: geo.size.width / 2 - 19, y: geo.size.height * 0.62, width: 38, height: 38) : target
            Image(uiImage: page.image)
                .resizable()
                .frame(width: 200, height: 200)
                .modifier(YapPageFlattenEffect(
                    from: page.outline,
                    to: YapPageQuad(
                        topLeft: YapPagePoint(x: end.minX, y: end.minY), topRight: YapPagePoint(x: end.maxX, y: end.minY),
                        bottomRight: YapPagePoint(x: end.maxX, y: end.maxY), bottomLeft: YapPagePoint(x: end.minX, y: end.maxY)
                    ),
                    progress: progress
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .task(id: page.id) {
            progress = 0
            withAnimation(.spring(response: 0.46, dampingFraction: 0.9)) { progress = 1 }
            try? await Task.sleep(for: .milliseconds(560))
            guard !Task.isCancelled else { return }
            done()
        }
    }
}

// MARK: - Saved, Undo, Lock

/// What the pill above the deck is saying.
private enum YapCaptureNotice: Equatable {
    /// The photo or clip that was just saved, and where it went (`Meeting & Mac Ambient`).
    case saved(id: UUID, destination: String)
    /// Photos from the library, and how many of them.
    case imported(String)
    case undone
    case locked
}

/// The pill that comes up after the shutter. The photo is already saved, and the
/// viewfinder stays clear: a thumbnail that opens the photo, "Saved to Ambient", Undo and
/// Lock.
private struct YapCaptureUndoPill: View {
    let moment: YapVisualMoment
    /// `Ambient`, `Meeting`, `Ambient & Mac Meeting`.
    let destination: String
    /// Privacy Lock is on: the photo is not shown, and Undo and Lock are still offered.
    let isLocked: Bool
    /// It was to be locked and is not. It is kept here, and Lock is offered again.
    let hasLockFailed: Bool
    /// That it is held could not be written down, so nothing is sent or copied to Photos.
    let isStuck: Bool
    /// Where the thumbnail is on the screen, for the page that is on its way to it.
    let onThumbnailFrame: (CGRect) -> Void
    let onOpen: () -> Void
    let onUndo: () -> Void
    let onLock: () -> Void
    /// Nil without a Chats tab, and under Privacy Lock.
    let onSend: (() -> Void)?
    /// Live Quick-Snap (Snapchat Snap Preview via Creative Kit, or Share Sheet fallback). Nil under Privacy Lock or for gallery imports.
    let onQuickShare: (() -> Void)?
    /// Whether Snapchat is installed so the button reflects direct Snap Preview handoff.
    var isSnapchatQuickSnap: Bool = false

    @MainActor static var lockFailure: String {
        YapMomentAuthenticator.isAvailable ? "Couldn't lock it" : "Set a passcode to lock it"
    }

    var body: some View {
        HStack(spacing: 8) {
            if !isLocked {
                // The photo itself: a caption, the cover switch, its text and Delete are there.
                Button(action: onOpen) {
                    YapVisualThumbnail(moment: moment, side: 38, cornerRadius: 9)
                        // Its page goes back into the deck's once the pill is gone.
                        .yapMediaZoomSource(moment.id, group: "camera", cornerRadius: 9)
                }
                .buttonStyle(.plain)
                .background {
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { onThumbnailFrame(geo.frame(in: .global)) }
                            .onChange(of: geo.frame(in: .global)) { _, frame in onThumbnailFrame(frame) }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if moment.isVideo {
                        Image(systemName: "video.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(Color.black.opacity(0.7), in: Circle())
                            .offset(x: 3, y: 3)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(moment.isVideo ? "View Clip" : "View Photo")
                .accessibilityHint("Add a caption, cover something up, or delete it")
                .accessibilityIdentifier("camera_undo_thumbnail")
                .transition(.identity)
            }

            Group {
                if hasLockFailed {
                    Text(Self.lockFailure)
                } else if isStuck {
                    Text("Saved on this iPhone only")
                } else {
                    YapSnapOfferSlot(moment: moment) {
                        Text("Saved to \(destination)")
                    }
                }
            }
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("camera_undo_destination")

            Button(action: onUndo) {
                key("Undo", filled: true)
            }
            .buttonStyle(.plain)
            .padding(.leading, 4)
            .accessibilityHint(moment.isVideo ? "Deletes the clip that was just taken" : "Deletes the photo that was just taken")
            .accessibilityIdentifier("camera_undo_button")

            Button(action: onLock) {
                if hasLockFailed {
                    key("Retry", filled: false)
                } else {
                    key("Lock", filled: false)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasLockFailed ? "Try Locking Again" : "Lock with \(YapMomentAuthenticator.name)")
            .accessibilityHint("Nothing of it leaves this iPhone")
            .accessibilityIdentifier("camera_lock_button")

            if let onSend, !isLocked, !hasLockFailed {
                Button(action: onSend) {
                    Image(systemName: "paperplane.fill").font(.system(size: 15, weight: .semibold))
                        .frame(width: 32, height: 32).background(Color.white.opacity(0.18), in: Circle()).padding(6).contentShape(Rectangle()).padding(-6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send To")
                .accessibilityHint("Send it to people and groups")
                .accessibilityIdentifier("camera_send_to_button")
            }

            if let onQuickShare, !isLocked, !hasLockFailed {
                Button(action: onQuickShare) {
                    if isSnapchatQuickSnap {
                        Text("Snap")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.black)
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                            .background(Color(red: 1.0, green: 0.99, blue: 0.0), in: Capsule())
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .padding(.vertical, -6)
                    } else {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .semibold))
                            .frame(width: 32, height: 32).background(Color.white.opacity(0.18), in: Circle()).padding(6).contentShape(Rectangle()).padding(-6)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSnapchatQuickSnap ? "Send to Snapchat" : "Share")
                .accessibilityHint(isSnapchatQuickSnap ? "Opens this fresh capture directly in Snapchat Snap Preview" : "Share to Messages, AirDrop, or other apps")
                .accessibilityIdentifier("camera_quick_snap_button")
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, isLocked ? 14 : 7)
        .padding(.trailing, 9)
        .padding(.vertical, 7)
        .yapCameraGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera_undo_pill")
    }

    private func key(_ title: String, filled: Bool) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(filled ? Color.black : Color.white)
            .fixedSize()
            .padding(.horizontal, 13)
            .frame(height: 32)
            .background(filled ? Color.white : Color.white.opacity(0.18), in: Capsule())
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .padding(.vertical, -6)
    }
}

// MARK: - Presenting the Camera

/// Puts the camera over the whole app whenever something asks for it: the Ambient tab's
/// camera button, the capture intent, or `yap://camera`. `yap://camera/scan` opens it on Scan.
struct YapCameraCaptureHost: ViewModifier {
    @EnvironmentObject private var model: YapAppModel
    @ObservedObject private var visual = YapVisualCaptureService.shared

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $visual.isCameraPresented) {
            YapCameraCaptureView()
                .environmentObject(model)
                .environmentObject(model.sync)
        }
        // The app opens the camera for every one of its links (`YapAppModel`). Which surface it
        // shows is settled here, after that: the two are told of the link in no set order.
        .onOpenURL { url in
            guard YapCameraSurface(link: url) == .scan else { return }
            DispatchQueue.main.async {
                visual.openCamera(from: .link, surface: .scan)
            }
        }
    }
}

// MARK: - Simulator Sample

#if DEBUG && targetEnvironment(simulator)
/// What the Simulator's camera looks at: the drawn whiteboard the shutter takes.
private struct YapCameraSampleScene: View {
    /// Whoever wants the frames a camera would give. `nil` while nobody does.
    var frames: YapCameraFrameTap?
    /// Where the user has the lens, and whether a long exposure is being taken.
    var state: () -> (lens: Double?, zoom: Double, isExposing: Bool)
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(white: 0.1)
            if let image {
                // All of it, in the part of the screen the deck leaves free.
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .blur(radius: state().lens.map { YapCameraSample.blur(at: $0) / 2 } ?? 0)
                    .scaleEffect(state().zoom)
                    .offset(x: 4 * log(state().zoom))
                    .padding(.bottom, 170)
            }
            // The light falls off towards the edges, as it does through a lens.
            RadialGradient(colors: [.clear, .black.opacity(0.45)], center: .center, startRadius: 160, endRadius: 520)
        }
        .clipped()
        .task {
            image = UIImage(data: YapCameraSample.whiteboardPhoto())
        }
        .background {
            GeometryReader { geo in
                Color.clear.task(id: frames != nil && image != nil) {
                    guard let frames, let image else { return }
                    guard let scene = YapCameraSample.scene(of: image, size: geo.size, bottom: 170) else { return }
                    var cached: (zoom: Double, sample: CMSampleBuffer?)?
                    while !Task.isCancelled, YapSharedStore.shared.isPrivacyLockConfirmedOff() {
                        let (lens, zoom, isExposing) = state()
                        let sample: CMSampleBuffer?
                        if lens == nil && !isExposing, let cached, cached.zoom == zoom {
                            sample = cached.sample
                        } else {
                            sample = YapCameraSample.frame(of: scene, lens: lens, zoom: zoom,
                                at: isExposing ? ProcessInfo.processInfo.systemUptime : nil)
                            if lens == nil && !isExposing { cached = (zoom, sample) }
                        }
                        if let sample { frames.pass(sample) }
                        try? await Task.sleep(for: .milliseconds(isExposing ? 40 : 100))
                    }
                }
            }
        }
        .accessibilityLabel("Sample whiteboard")
    }
}

enum YapCameraSample {
    private static let context = CIContext()

    /// What is written on the page instead of the plan: `-YapSamplePaper "VISA|4111 1111 1111 1111"`, a line each.
    static var paper: [String]? { UserDefaults.standard.string(forKey: "YapSamplePaper")?.components(separatedBy: "|") }

    /// The whiteboard is a little past the middle of the lens's way. In pixels of a frame.
    static func blur(at lens: Double) -> Double { abs(lens - 0.6) * 24 }

    static func scene(of image: UIImage, size: CGSize, bottom: CGFloat) -> CIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let scene = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.1, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: AVMakeRect(aspectRatio: image.size, insideRect: CGRect(x: 0, y: 0, width: size.width, height: size.height - bottom)))
        }
        return scene.cgImage.map { CIImage(cgImage: $0) }
    }

    /// The scene as a frame of the camera, upright already.
    ///
    /// - Parameter lens: where the lens is. `nil` is in focus.
    /// - Parameter time: for a long exposure, a light goes round over the scene and the hand shakes.
    static func frame(of scene: CIImage, lens: Double? = nil, zoom: Double = 1, at time: TimeInterval? = nil) -> CMSampleBuffer? {
        let whole = scene.extent
        var picture = scene
        if let time {
            let angle = time * 1.1
            let centre = CGPoint(x: whole.midX + cos(angle) * whole.width * 0.36, y: whole.midY + whole.height * 0.08 + sin(angle) * whole.width * 0.3)
            let light = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(cgPoint: centre), "inputRadius0": 26, "inputRadius1": 38,
                "inputColor0": CIColor(red: 1, green: 0.62, blue: 0.2), "inputColor1": CIColor.clear
            ])?.outputImage
            picture = (light?.cropped(to: whole).composited(over: picture) ?? picture)
                .clampedToExtent().transformed(by: CGAffineTransform(translationX: sin(time * 7) * 7, y: cos(time * 5) * 6)).cropped(to: whole)
        }
        // Blurred by next to nothing, Core Image leaves a dark line at two edges.
        if let lens, blur(at: lens) > 0.3 { picture = picture.clampedToExtent().applyingGaussianBlur(sigma: blur(at: lens)).cropped(to: whole) }
        if zoom != 1 {
            let centre = CGPoint(x: whole.midX, y: whole.midY + 170)
            let optical = CGAffineTransform(translationX: centre.x + 8 * log(zoom), y: centre.y)
                .scaledBy(x: zoom, y: zoom)
                .translatedBy(x: -centre.x, y: -centre.y)
            picture = picture.transformed(by: optical)
                .composited(over: CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1))).cropped(to: whole)
        }
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, Int(whole.width), Int(whole.height), kCVPixelFormatType_32BGRA, [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true
        ] as CFDictionary, &made)
        guard let made else { return nil }
        context.render(picture, to: made)
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: made, formatDescriptionOut: &description)
        guard let description else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: made, formatDescription: description, sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }

    /// A few seconds of that whiteboard as a movie, as the camera would leave a clip: in
    /// the temporary directory. `nil` when it could not be written.
    static func clip(seconds: Double) async -> URL? {
        let width = 960
        let height = 720
        let framesPerSecond: Int32 = 5
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("yap-clip-\(UUID().uuidString).mov")
        guard let source = UIImage(data: whiteboardPhoto())?.cgImage,
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB, [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ] as CFDictionary, &made)
        guard let frame = made else { return nil }
        CVPixelBufferLockBaseAddress(frame, [])
        if let context = CGContext(
            data: CVPixelBufferGetBaseAddress(frame), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(frame), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) {
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        CVPixelBufferUnlockBaseAddress(frame, [])

        let frames = max(2, Int(seconds * Double(framesPerSecond)))
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData {
                try? await Task.sleep(for: .milliseconds(5))
            }
            guard adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: framesPerSecond)) else {
                break
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: framesPerSecond))
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }

    /// The whiteboard on its wall, seen a little from the side, as the JPEG a camera would hand
    /// over: there is a page in it to be found and laid flat.
    static func whiteboardPhoto() -> Data {
        guard let board = UIImage(data: flatWhiteboard())?.cgImage else { return Data() }
        let size = CGSize(width: 2_400, height: 1_800)
        let bend = CIFilter(name: "CIPerspectiveTransform", parameters: [
            kCIInputImageKey: CIImage(cgImage: board),
            "inputTopLeft": CIVector(x: 300, y: 1_560), "inputTopRight": CIVector(x: 2_160, y: 1_420),
            "inputBottomRight": CIVector(x: 2_130, y: 360), "inputBottomLeft": CIVector(x: 330, y: 240)
        ])
        let wall = CIImage(color: CIColor(red: 0.32, green: 0.30, blue: 0.28)).cropped(to: CGRect(origin: .zero, size: size))
        guard let photo = bend?.outputImage?.composited(over: wall),
              let image = CIContext().createCGImage(photo, from: CGRect(origin: .zero, size: size)) else { return flatWhiteboard() }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.92) ?? Data()
    }

    private static func flatWhiteboard() -> Data {
        let size = CGSize(width: 2_000, height: 1_500)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.96, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let lines: [(String, UIColor, CGFloat)] = paper.map { $0.map { ($0, .black, 130) } } ?? [
                ("LAUNCH PLAN", UIColor(red: 0.05, green: 0.15, blue: 0.6, alpha: 1), 150),
                ("Ship beta Friday", .darkGray, 110),
                ("QA sign-off Thursday", .darkGray, 110),
                ("Budget 42K approved", UIColor(red: 0.75, green: 0.1, blue: 0.1, alpha: 1), 110)
            ]
            var y: CGFloat = 170
            for (text, color, pointSize) in lines {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: pointSize, weight: .bold),
                    .foregroundColor: color
                ]
                (text as NSString).draw(at: CGPoint(x: 150, y: y), withAttributes: attributes)
                y += pointSize * 2.1
            }
        }
        return image.jpegData(compressionQuality: 0.92) ?? Data()
    }
}
#endif

// MARK: - Spaces

/// The way from the camera into a room of the user's: one button, and behind it each Space with its Dimensions. It is not
/// there without one. Nothing on it is lit, for nothing of a Space is on in the camera.
private struct YapCameraSpacesMenu: View {
    @ObservedObject var spaces: YapSpacesModel
    let onOpen: (_ spaceID: String, _ dimensionID: UUID) -> Void

    private var rooms: [YapSpaceRoom] {
        guard !spaces.isLocked else { return [] }
        return spaces.contents.rooms.filter { !$0.dimensions.isEmpty }
    }

    var body: some View {
        let rooms = rooms
        if !rooms.isEmpty {
            Menu {
                ForEach(rooms) { room in
                    Section("Open in AR · \(room.space.name)") {
                        ForEach(room.dimensions) { one in
                            Button(one.name, systemImage: one.access.symbol) { onOpen(room.id, one.id) }
                                .accessibilityIdentifier("camera_dimension_\(one.name)")
                        }
                    }
                }
            } label: {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .yapCameraGlass(in: Circle())
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Spaces")
            .accessibilityHint("Opens a Dimension of one of your Spaces in AR")
            .accessibilityIdentifier("camera_spaces_button")
            .transition(.opacity)
        }
    }
}
