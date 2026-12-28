import AVFoundation
import Foundation
import UIKit
import YapCore
import YapVision

/// A clip as the camera hands it over: a movie in the temporary directory.
struct YapRecordedClip {
    let url: URL
    /// When it began: where it belongs in the timeline.
    let startedAt: Date
    let hasAudio: Bool
}

/// Records video clips for Yap's camera: the movie output, and the one place the camera's
/// session is ever given a microphone.
///
/// Whether a clip has sound is `YapClipAudio`'s to say, and the answer is no whenever Yap
/// is using the microphone for anything else: Ambient Listening, a meeting, a dictation,
/// the keyboard's voice bridge. A clip taken then is the picture alone. The session gets
/// no microphone input and the audio session is not touched, so the recording that is
/// already running carries on exactly as it was, and what was said is in it.
///
/// A clip with sound needs the audio session set up for recording, which the camera's
/// session does not do itself (`automaticallyConfiguresApplicationAudioSession` is off, so
/// that a photo never touches it). This sets it up, and gives it back when the camera is
/// put away or set to Photo again, unless something has started listening meanwhile: then
/// the session is that recording's, and is left to it.
///
/// `attach`, `detach`, `start`, `stop` and `releaseMicrophone` are called on the camera's
/// session queue. `resolveTrack` and `plannedTrack` are called on the main thread.
final class YapClipRecorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    /// Whether Yap has the microphone right now. Asked on the main thread. Until the
    /// camera screen says otherwise the answer is yes, and no clip takes the microphone.
    var isMicrophoneInUse: () -> Bool = { true }
    /// Somebody nearby is in Ghost Mode, or this iPhone is, or there is no telling. Asked on the main thread. Until the
    /// camera screen says otherwise the answer is yes, and no clip has sound.
    var isGhostNearby: () -> Bool = { true }
    /// Somebody came near in the middle of a clip: all of it is kept without sound. Main thread.
    private(set) var losesSound = false
    /// Has the audio session switched on in turn with everything else that switches it on or
    /// off, by the work it is handed, and waits for it. Called on the session queue. Until the
    /// camera screen says otherwise it is refused.
    var activateAudioSession: (YapAudioSessionClaims.Claim, () throws -> Void) throws -> Void = { _, _ in
        throw YapAudioSessionClaims.Refusal.engineIsRunning
    }
    /// Has the audio session switched off, unless it has been claimed since. Not waited for.
    /// Called on the main thread.
    var deactivateAudioSession: (YapAudioSessionClaims.Claim) -> Void = { _ in }

    /// The clip that is running is to be thrown away: its file is deleted as it ends, and nobody is
    /// given it. Set back as the next one begins. Main thread.
    var discardsClip = false

    private let output = AVCaptureMovieFileOutput()
    // Only touched on the session queue.
    private var microphone: AVCaptureDeviceInput?
    /// The camera switched the audio session on for a clip's sound, or tried to, as this claim.
    private var audioClaim: YapAudioSessionClaims.Claim?
    private var completion: ((YapRecordedClip?) -> Void)?
    private var onStart: (() -> Void)?
    private var hasSound = false
    private var startedAt: Date?

    // MARK: Sound or Not

    /// What a clip taken now would have, without asking iOS for anything.
    func plannedTrack() -> YapClipAudio.Track {
        YapClipAudio.track(
            isMicrophoneInUse: isMicrophoneInUse(),
            isMicrophoneAuthorized: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            isGhostNearby: isGhostNearby()
        )
    }

    /// Somebody nearby is in Ghost Mode as of now. The clip that is running has no sound once it is over.
    func somebodyIsOut() { losesSound = true }

    /// Settles whether a clip has sound, asking for the microphone when Yap never has.
    /// It is never asked for while Yap is using the microphone: then there is no question.
    /// `then` is called on the main thread.
    func resolveTrack(_ then: @escaping (YapClipAudio.Track) -> Void) {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        guard !isMicrophoneInUse(), !isGhostNearby(), status == .notDetermined else {
            then(plannedTrack())
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                // Looked at again: something may have started listening meanwhile.
                then(YapClipAudio.track(
                    isMicrophoneInUse: self?.isMicrophoneInUse() ?? true,
                    isMicrophoneAuthorized: granted, isGhostNearby: self?.isGhostNearby() ?? true
                ))
            }
        }
    }

    // MARK: The Session

    /// Sets `session` up to record clips: the movie output, and a microphone when `track`
    /// is sound. Inside a configuration. Returns what a clip will really have, or `nil`
    /// when this session cannot record clips at all.
    func attach(to session: AVCaptureSession, track: YapClipAudio.Track) -> YapClipAudio.Track? {
        if !session.outputs.contains(output) {
            guard session.canAddOutput(output) else { return nil }
            session.addOutput(output)
        }
        // Keep video stabilization off while framing stills so AVCaptureVideoPreviewLayer does not
        // apply stabilization overscan crop (~15–23%), which would otherwise shrink AVCaptureVideoDataOutput
        // overlays (Focus Peaking, Zebras, Film, Long Exposure) and widen stills relative to the viewfinder.
        setVideoStabilization(enabled: false)
        guard track == .sound else {
            removeMicrophone(from: session)
            return track
        }
        return addMicrophone(to: session)
    }

    /// Enables video stabilization only while recording a clip, and disables it while idle so the
    /// viewfinder, video data output, and still photo output share an identical field of view.
    /// On the session queue.
    func setVideoStabilization(enabled: Bool) {
        guard let connection = output.connection(with: .video), connection.isVideoStabilizationSupported else { return }
        guard enabled else {
            if connection.preferredVideoStabilizationMode != .off {
                connection.preferredVideoStabilizationMode = .off
            }
            return
        }
        let device = (connection.inputPorts.first?.input as? AVCaptureDeviceInput)?.device
        let mode: AVCaptureVideoStabilizationMode = device?.activeFormat.isVideoStabilizationModeSupported(.standard) == true
            ? .standard
            : .auto
        if connection.preferredVideoStabilizationMode != mode {
            connection.preferredVideoStabilizationMode = mode
        }
    }

    /// Sets `session` up for clips once more after iOS had taken the camera away: a call
    /// leaves the audio session off, and a restart of the media services leaves nothing of
    /// it. Inside a configuration. Returns what `attach` does.
    func reattach(to session: AVCaptureSession, track: YapClipAudio.Track) -> YapClipAudio.Track? {
        removeMicrophone(from: session)
        return attach(to: session, track: track)
    }

    /// Takes clips out of `session` again: set to Photo. Inside a configuration.
    func detach(from session: AVCaptureSession) {
        removeMicrophone(from: session)
        if session.outputs.contains(output) {
            session.removeOutput(output)
        }
        releaseAudioSession()
    }

    /// The viewfinder is gone: the microphone, if a clip had it, is let go of.
    func releaseMicrophone(from session: AVCaptureSession) {
        if microphone != nil {
            session.beginConfiguration()
            removeMicrophone(from: session)
            session.commitConfiguration()
        }
        releaseAudioSession()
    }

    private func addMicrophone(to session: AVCaptureSession) -> YapClipAudio.Track {
        if microphone != nil { return .sound }
        guard let device = AVCaptureDevice.default(for: .audio) else { return .pictureOnly(.microphoneDenied) }
        // Claimed before anything is waited for: a release the last clip left on the audio
        // queue is not to switch this one's session off.
        let claim = YapAudioSessionClaims.shared.claim()
        audioClaim = claim
        do {
            try activateAudioSession(claim) {
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(
                    .playAndRecord, mode: .videoRecording,
                    options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers]
                )
                try audio.setActive(true, options: [])
            }
        } catch {
            yapLog(.audio, "camera.clip_audio_refused", ["code": YapDiagnosticLog.code(for: error)])
            // The claim may have called off the last clip's release: this one stands in for it.
            releaseAudioSession()
            return .pictureOnly(error is YapAudioSessionClaims.Refusal ? .recorderHasMicrophone : .microphoneDenied)
        }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            releaseAudioSession()
            return .pictureOnly(.microphoneDenied)
        }
        session.addInput(input)
        microphone = input
        return .sound
    }

    private func removeMicrophone(from session: AVCaptureSession) {
        guard let microphone else { return }
        session.removeInput(microphone)
        self.microphone = nil
    }

    /// Switches the audio session off again, when the camera was the one that switched
    /// it on and nothing has started listening since.
    ///
    /// Whether to is settled on the main thread, and it is not done there: it can take
    /// seconds, and the viewfinder has just been closed. By the time it is done another clip
    /// may have the session, so it is asked for by claim.
    private func releaseAudioSession() {
        guard let claim = audioClaim else { return }
        audioClaim = nil
        DispatchQueue.main.async {
            guard YapClipAudio.releasesAudioSession(
                activatedByClip: true, isMicrophoneInUse: self.isMicrophoneInUse()
            ) else {
                YapAudioSessionClaims.shared.relinquish(claim)
                return
            }
            self.deactivateAudioSession(claim)
        }
    }

    // MARK: Recording

    /// Starts a clip. Returns `false` when it could not be started.
    ///
    /// - Parameters:
    ///   - rotationAngle: the angle that makes the clip upright, however the iPhone is held.
    ///   - onStart: the camera has begun to record. On any queue.
    ///   - completion: the clip, once it has been stopped and its file is whole, or `nil`
    ///     when nothing was recorded. On the main thread.
    func start(
        rotationAngle: CGFloat?,
        onStart: @escaping () -> Void,
        completion: @escaping (YapRecordedClip?) -> Void
    ) -> Bool {
        guard !output.isRecording, let connection = output.connection(with: .video) else { return false }
        setVideoStabilization(enabled: true)
        if let rotationAngle, connection.isVideoRotationAngleSupported(rotationAngle) {
            connection.videoRotationAngle = rotationAngle
        }
        output.maxRecordedDuration = CMTime(seconds: YapClipAudio.maximumSeconds, preferredTimescale: 600)
        self.completion = completion
        self.onStart = onStart
        hasSound = microphone != nil
        startedAt = nil
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("yap-clip-\(UUID().uuidString).mov")
        output.startRecording(to: url, recordingDelegate: self)
        return true
    }

    /// A clip is being written. On the session queue.
    var isRecording: Bool { output.isRecording }

    func stop() {
        guard output.isRecording else { return }
        output.stopRecording()
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        let started = Date()
        DispatchQueue.main.async {
            self.startedAt = started
            self.losesSound = false
            self.onStart?()
            self.onStart = nil
        }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        // A clip that reached its longest, or was cut short by a call, the lock button, the
        // heat or the viewfinder going away, ends with an error and is whole all the same:
        // the error says so.
        let isWhole = YapCameraResiliencePolicy.keepsClip(
            hasError: error != nil,
            finishedSuccessfully: (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        )
        if let error {
            yapLog(.app, "camera.clip_cut_short", ["code": YapDiagnosticLog.code(for: error), "kept": isWhole])
        }
        DispatchQueue.main.async {
            let completion = self.completion
            self.completion = nil
            self.onStart = nil
            guard isWhole, !self.discardsClip else {
                try? FileManager.default.removeItem(at: outputFileURL)
                completion?(nil)
                return
            }
            let startedAt = self.startedAt ?? Date()
            guard self.hasSound, self.losesSound || self.isGhostNearby() else {
                completion?(YapRecordedClip(url: outputFileURL, startedAt: startedAt, hasAudio: self.hasSound))
                return
            }
            // Somebody asked not to be recorded. There is a clip without sound, or there is none.
            Task { @MainActor in
                let silent = await YapSessionReelWriter.silent(outputFileURL)
                try? FileManager.default.removeItem(at: outputFileURL)
                completion?(silent.map { YapRecordedClip(url: $0, startedAt: startedAt, hasAudio: false) })
            }
        }
    }
}

// MARK: - Poster Frame

/// What is read off a clip before it is saved: its first frame as a photo, how long it
/// is, and how big.
enum YapVisualVideoProcessor {
    struct Prepared {
        let poster: YapVisualImageProcessor.Prepared
        let palette: YapVibesPalette?
        let durationSeconds: Double
        let pixelWidth: Int
        let pixelHeight: Int
        let byteCount: Int
    }

    /// `nil` when the file is not a movie with a picture in it, or is too short to be one.
    ///
    /// - Parameter posterTime: where the poster is taken from, when not a moment in.
    static func prepare(movieAt url: URL, posterTime: Double? = nil) async -> Prepared? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration),
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else { return nil }
        let seconds = duration.seconds
        guard seconds.isFinite, seconds >= YapClipAudio.minimumSeconds else { return nil }
        // As it is shown: a clip taken upright is stored on its side.
        let shown = natural.applying(transform)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(
            width: YapVisualImageProcessor.maxLongEdge, height: YapVisualImageProcessor.maxLongEdge
        )
        // A moment in, where the camera has settled on its exposure.
        let at = CMTime(seconds: posterTime ?? min(0.15, seconds / 2), preferredTimescale: 600)
        if posterTime != nil {
            // That frame, and not a keyframe near it, which can be a black one.
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }
        guard let frame = try? await generator.image(at: at).image,
              let poster = YapVisualImageProcessor.prepare(cgImage: frame) else { return nil }
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return Prepared(
            poster: poster,
            palette: YapVisualImageProcessor.palette(jpegData: poster.jpegData),
            durationSeconds: seconds,
            pixelWidth: Int(abs(shown.width).rounded()),
            pixelHeight: Int(abs(shown.height).rounded()),
            byteCount: bytes
        )
    }
}
