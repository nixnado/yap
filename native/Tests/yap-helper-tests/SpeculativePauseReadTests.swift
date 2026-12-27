import FluidAudio
import Foundation
import XCTest
@testable import yap_helper

/// Parakeet v2, v3 and Ultra read a take once in each pause, and key-up gets the words of that read
/// if nothing was said since.
final class SpeculativePauseReadTests: XCTestCase {
    private let rate = 48_000.0
    private let frames = 1024
    private var buffer: Double { Double(frames) / rate }

    private func tone(_ buffers: Int, amplitude: Float = 0.2) -> [Float] {
        (0..<buffers * frames).map { amplitude * sin(2 * .pi * 220 * Float($0) / Float(rate)) }
    }

    private func quiet(_ buffers: Int) -> [Float] {
        (0..<buffers * frames).map { $0.isMultiple(of: 2) ? 0.0005 : -0.0005 }
    }

    private func feed(_ recorder: Recorder, _ audio: [Float]) {
        for start in stride(from: 0, to: audio.count, by: frames) {
            recorder.ingestMono(Array(audio[start..<min(audio.count, start + frames)]), sampleRate: rate)
        }
    }

    // MARK: Which Models

    func testParakeetV2V3AndUltraReadInPausesToo() {
        for model in [ModelID.v2, .v3, .ultra] {
            XCTAssertEqual(model.pauseReading, .oncePerPause, model.rawValue)
        }
        for model in [ModelID.fluidPro, .fluidMini, .unifiedStreaming] {
            XCTAssertEqual(model.pauseReading, .whileQuiet, model.rawValue)
        }
        for model in [ModelID.unified, .canary, .lfm3] {
            XCTAssertNil(model.pauseReading, model.rawValue)
        }
    }

    // MARK: One Read, Good For The Whole Pause

    func testALongSilenceIsReadOnce() {
        let box = SpeculationBox()
        box.begin(take: 4, readsOncePerPause: true)
        XCTAssertTrue(box.readsOncePerPause(take: 4))
        var reads = 0
        for step in 0..<200 where box.shouldAttempt(
            take: 4, loudEnd: 2, coveredEnd: 2.12 + Double(step) * 0.02, refreshInterval: .infinity) { reads += 1 }
        XCTAssertEqual(reads, 1)
        // Not even after it failed.
        box.fail(take: 4)
        XCTAssertFalse(box.shouldAttempt(take: 4, loudEnd: 2, coveredEnd: 9, refreshInterval: .infinity))
        // The next pause is another one.
        XCTAssertTrue(box.shouldAttempt(take: 4, loudEnd: 9.5, coveredEnd: 9.62, refreshInterval: .infinity))
    }

    /// The read covered the first 120 ms or so of a pause that went on for a second.
    private func delivers(after rest: [Float]) -> Bool {
        let recorder = Recorder(attachToAudioSystem: false)
        feed(recorder, quiet(12) + tone(30) + quiet(6))
        let read = recorder.captureTimeline
        let spec = SpeculationBox.Result(
            take: 1, loudEndAtSpec: read.loudEndSeconds, coveredEndSeconds: read.totalSeconds,
            raw: "Ship it.", text: "Ship it.", ms: 60)
        feed(recorder, rest)
        let timeline = recorder.captureTimeline
        let snapshot = recorder.snapshotRaw()
        let isSilent = PauseRead.isSilent(
            snapshot.segments, endSeconds: snapshot.endSeconds, quietFrom: timeline.loudEndSeconds,
            readThrough: spec.coveredEndSeconds)
        return SpeculationBox.canDeliver(
            spec: spec, take: 1, timeline: timeline, stopSilenceSeconds: 0.1,
            maxUncoveredSeconds: isSilent ? timeline.totalSeconds - spec.coveredEndSeconds : 0.1,
            now: timeline.lastBufferUptime ?? 0, maxCaptureAge: 0.05)
    }

    func testKeyUpLongAfterTheReadStillGetsItsWords() {
        XCTAssertTrue(delivers(after: []))
        XCTAssertTrue(delivers(after: quiet(2)))
        XCTAssertTrue(delivers(after: quiet(50)))
    }

    func testAnythingSaidAfterTheReadRefusesIt() {
        XCTAssertFalse(delivers(after: tone(3)))
        XCTAssertFalse(delivers(after: quiet(20) + tone(2) + quiet(20)))
        // Below what the recorder counts as sound at all, which alone would have let it through.
        let whisper: Float = 0.0035
        XCTAssertLessThan(whisper, Recorder.acceptanceThreshold(noiseFloor: 0.0005))
        XCTAssertFalse(delivers(after: quiet(10) + tone(6, amplitude: whisper) + quiet(10)))
    }

    func testWhatCannotBeJudgedIsNotSilent() {
        let pause = quiet(20)
        let end = Double(pause.count) / rate
        func isSilent(_ segments: [(samples: [Float], sampleRate: Double)], from: Double = 0, through: Double = 0.15) -> Bool {
            PauseRead.isSilent(segments, endSeconds: end, quietFrom: from, readThrough: through)
        }
        XCTAssertTrue(isSilent([(pause, rate)]))
        // Snapshots cut a recording anywhere. That changes nothing.
        XCTAssertTrue(isSilent([(Array(pause[..<5_001]), rate), (Array(pause[5_001...]), rate)]))
        XCTAssertFalse(isSilent([]))
        XCTAssertFalse(isSilent([(Array(pause[..<5_001]), 44_100), (Array(pause[5_001...]), rate)]), "another microphone")
        XCTAssertFalse(isSilent([(Array(pause[..<9_000]), rate)]), "audio is missing")
        XCTAssertFalse(isSilent([(pause, rate)], through: 0.02), "too little of the pause was read")
        XCTAssertFalse(isSilent([(pause, rate)], through: end + 1))
    }

    // MARK: Called Off

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool
        init(_ value: Bool) { self.value = value }
        var isOn: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    func testAReadIsWaitedForWhileItIsQuietAndCalledOffWhenItIsNot() async throws {
        let words = await PauseRead.whileQuiet({ true }) { () async throws -> String in
            try await Task.sleep(nanoseconds: 40_000_000)
            return "Ship it."
        }
        XCTAssertEqual(words, "Ship it.")

        let isQuiet = Flag(true), wasCancelled = Flag(false)
        async let reading = PauseRead.whileQuiet({ isQuiet.isOn }) { () async throws -> String in
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { wasCancelled.isOn = true; throw error }
            return "Ship it."
        }
        try await Task.sleep(nanoseconds: 30_000_000)
        isQuiet.isOn = false
        let none = await reading
        XCTAssertNil(none)
        XCTAssertTrue(wasCancelled.isOn)

        // One that finishes just as somebody speaks is no good either.
        let late = Flag(true)
        let missed = await PauseRead.whileQuiet({ late.isOn }) { () async throws -> String in
            late.isOn = false
            return "Ship it."
        }
        XCTAssertNil(missed)
    }

    func testAReadUnderWayCanBeJoinedOnlyUntilSomebodySpeaks() {
        let box = SpeculationBox()
        box.begin(take: 2, readsOncePerPause: true)
        XCTAssertTrue(box.shouldAttempt(take: 2, loudEnd: 2, coveredEnd: 2.12, refreshInterval: .infinity))
        func timeline(loudEnd: Double) -> Recorder.CaptureTimeline {
            .init(totalSeconds: 2.2, loudEndSeconds: loudEnd, heard: true, noiseFloorReady: true)
        }
        XCTAssertEqual(box.joinableLoudEnd(take: 2, timeline: timeline(loudEnd: 2)), 2)
        XCTAssertNil(box.recognizedThrough(take: 2), "still reading")
        XCTAssertNil(box.joinableLoudEnd(take: 2, timeline: timeline(loudEnd: 2.19)))
        box.recordPendingASR(take: 2, loudEnd: 2, coveredEnd: 2.12, raw: "Ship it.", screenVersion: 0)
        XCTAssertEqual(box.recognizedThrough(take: 2), 2.12)
        XCTAssertNil(box.coveredTranscript(
            take: 2, timeline: timeline(loudEnd: 2.19), screenVersion: 0, stopSilenceSeconds: 0.1, maxUncoveredSeconds: 0.1))
    }

    // MARK: Privacy Lock

    func testALockDropsWhatWasReadAndRefusesWhatComesLate() {
        let box = SpeculationBox()
        box.begin(take: 6, readsOncePerPause: true)
        XCTAssertTrue(box.shouldAttempt(take: 6, loudEnd: 2, coveredEnd: 2.12, refreshInterval: .infinity))
        box.recordPendingASR(take: 6, loudEnd: 2, coveredEnd: 2.12, raw: "secret", screenVersion: 0)
        box.storePolish(take: 6, loudEnd: 2, coveredEnd: 2.12, raw: "secret", text: "Secret.", ms: 60)
        XCTAssertNotNil(box.result(take: 6))

        XCTAssertEqual(box.purgeForLock(), 6)
        let timeline = Recorder.CaptureTimeline(totalSeconds: 2.15, loudEndSeconds: 2, heard: true, noiseFloorReady: true)
        func assertEmpty(_ when: String) {
            XCTAssertNil(box.result(take: 6), when)
            XCTAssertNil(box.recognizedThrough(take: 6), when)
            XCTAssertNil(box.livePartial(take: 6, timeline: timeline, screenVersion: 0), when)
            XCTAssertNil(box.joinableLoudEnd(take: 6, timeline: timeline), when)
        }
        assertEmpty("at once")
        // The recognizer and the polish were still at it.
        box.recordPendingASR(take: 6, loudEnd: 2, coveredEnd: 2.12, raw: "secret", screenVersion: 0)
        box.storePolish(take: 6, loudEnd: 2, coveredEnd: 2.12, raw: "secret", text: "Secret.", ms: 60)
        assertEmpty("afterwards")
        XCTAssertTrue(box.isPurged(take: 6))
        XCTAssertFalse(box.shouldAttempt(take: 6, loudEnd: 5, coveredEnd: 5.12, refreshInterval: .infinity))
        XCTAssertNil(box.purgeForLock(), "once")

        box.begin(take: 7, readsOncePerPause: true)
        XCTAssertTrue(box.shouldAttempt(take: 7, loudEnd: 2, coveredEnd: 2.12, refreshInterval: .infinity))
    }

    func testALockLeavesTheOtherModelsAsTheyWere() {
        let box = SpeculationBox()
        box.begin(take: 3, readsOncePerPause: false)
        box.store(take: 3, loudEnd: 2, coveredEnd: 2.12, raw: "Ship it.", text: "Ship it.", ms: 20)
        XCTAssertNil(box.purgeForLock())
        XCTAssertNotNil(box.result(take: 3))
    }

    func testSettingsThatCannotBeReadCountAsLocked() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("yap-pause-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{ not json".utf8).write(to: url)
        XCTAssertTrue(JournalCLI.isPrivacyLocked(configURL: url, env: [:]))
        try Data(#"{"privacyLockEnabled": true}"#.utf8).write(to: url)
        XCTAssertTrue(JournalCLI.isPrivacyLocked(configURL: url, env: [:]))
        try Data("{}".utf8).write(to: url)
        XCTAssertFalse(JournalCLI.isPrivacyLocked(configURL: url, env: [:]))
    }

    // MARK: Encoder Windows

    func testOnlyTheWindowOfSixtyFourFramesIsAvoided() {
        for seconds in [3.0, 5.0, 10.0, 10.16, 15.0] {
            XCTAssertTrue(AsrModels.isFastWindow(melFrames: 1 + Int(seconds * 100)), "\(seconds) s")
        }
        XCTAssertFalse(AsrModels.isFastWindow(melFrames: 505))
    }
}
