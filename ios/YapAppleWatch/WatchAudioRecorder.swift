import AVFoundation
import Combine
import Foundation
import WatchKit

/// High-quality 16 kHz AAC voice recorder for Apple Watch with live audio level metering
/// and `WKExtendedRuntimeSession` keep-alive so lowering the wrist mid-thought doesn't abort capture.
///
/// Privacy invariant:
/// - Immediately cancels and deletes the temp file if Privacy Lock or Ghost Mode engages.
/// - Temp `.m4a` files live only in the temporary directory and are deleted after transfer or cancellation.
@MainActor
final class WatchAudioRecorder: NSObject, ObservableObject {
    enum Mode: Equatable {
        case jot
        case makima
    }

    @Published private(set) var isRecording = false
    @Published private(set) var activeMode: Mode?
    @Published private(set) var elapsedSeconds: TimeInterval = 0
    @Published private(set) var normalizedLevel: Double = 0
    @Published private(set) var meterBars: [Double] = Array(repeating: 0.12, count: 14)
    @Published private(set) var lastError: String?

    /// Maximum single wrist voice capture (3 minutes) to keep transfers crisp and battery friendly.
    private static let maxDuration: TimeInterval = 180

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var startedAt: Date?
    private var meterTimer: Timer?
    private var runtimeSession: WKExtendedRuntimeSession?

    var onRecordingCompleted: ((URL, Mode, Date, TimeInterval) -> Void)?

    func start(mode: Mode) {
        guard !isRecording else { return }
        lastError = nil

        Task { @MainActor [weak self] in
            let granted = await AVAudioApplication.requestRecordPermission()
            guard let self else { return }
            guard granted else {
                self.lastError = "Allow microphone access in watch Settings."
                WKInterfaceDevice.current().play(.failure)
                return
            }
            self.beginRecording(mode: mode)
        }
    }

    private func beginRecording(mode: Mode) {
        guard !isRecording else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            if #available(watchOS 11.0, *) {
                try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.allowBluetoothHFP])
            } else {
                try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [])
            }
            try session.setActive(true)
        } catch {
            lastError = "Microphone unavailable."
            WKInterfaceDevice.current().play(.failure)
            return
        }

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("alo-watch-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            AVEncoderBitRateKey: 32_000
        ]

        do {
            let rec = try AVAudioRecorder(url: fileURL, settings: settings)
            rec.isMeteringEnabled = true
            guard rec.prepareToRecord(), rec.record() else {
                try? FileManager.default.removeItem(at: fileURL)
                lastError = "Could not start recording."
                WKInterfaceDevice.current().play(.failure)
                return
            }
            recorder = rec
            recordingURL = fileURL
            startedAt = Date()
            activeMode = mode
            elapsedSeconds = 0
            normalizedLevel = 0.15
            meterBars = Array(repeating: 0.15, count: 14)
            isRecording = true

            startExtendedSession()
            startMeterTimer()
            WKInterfaceDevice.current().play(.start)
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            lastError = "Could not start recording."
            WKInterfaceDevice.current().play(.failure)
        }
    }

    func stopAndDeliver() {
        guard isRecording, let rec = recorder, let url = recordingURL, let mode = activeMode else { return }
        let start = startedAt ?? Date()
        let duration = max(0.25, Date().timeIntervalSince(start))

        rec.stop()
        teardownRecordingState()
        WKInterfaceDevice.current().play(.stop)

        // Ignore accidental ultra-short taps (< 0.35s)
        guard duration >= 0.35 else {
            try? FileManager.default.removeItem(at: url)
            lastError = "Hold or speak a little longer."
            return
        }
        onRecordingCompleted?(url, mode, start, duration)
    }

    func cancelAndDiscard() {
        recorder?.stop()
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        teardownRecordingState()
    }

    private func teardownRecordingState() {
        meterTimer?.invalidate()
        meterTimer = nil
        recorder = nil
        recordingURL = nil
        startedAt = nil
        activeMode = nil
        isRecording = false
        elapsedSeconds = 0
        normalizedLevel = 0
        meterBars = Array(repeating: 0.12, count: 14)
        stopExtendedSession()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func startMeterTimer() {
        meterTimer?.invalidate()
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampleMeter()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func sampleMeter() {
        guard isRecording, let rec = recorder, let start = startedAt else { return }
        rec.updateMeters()
        let power = Double(rec.averagePower(forChannel: 0)) // -160 ... 0 dB
        let clamped = max(0.0, min(1.0, (power + 52.0) / 48.0))
        elapsedSeconds = Date().timeIntervalSince(start)
        normalizedLevel = clamped

        var nextBars = meterBars
        nextBars.removeFirst()
        nextBars.append(max(0.10, clamped))
        meterBars = nextBars

        if elapsedSeconds >= Self.maxDuration {
            stopAndDeliver()
        }
    }

    private func startExtendedSession() {
        stopExtendedSession()
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start()
        runtimeSession = session
    }

    private func stopExtendedSession() {
        if let session = runtimeSession, session.state == .running || session.state == .scheduled {
            session.invalidate()
        }
        runtimeSession = nil
    }
}

extension WatchAudioRecorder: WKExtendedRuntimeSessionDelegate {
    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor [weak self] in
            self?.stopAndDeliver()
        }
    }

    nonisolated func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {}
}
