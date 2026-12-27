import XCTest
@testable import YapCore

private let rate = Int(YapAudioPreRollRingBuffer.sampleRate)

private func tone(_ seconds: Double, amplitude: Float = 0.2) -> [Float] {
    (0..<Int(seconds * Double(rate))).map { amplitude * sin(2 * .pi * 220 * Float($0) / Float(rate)) }
}

/// A quiet room: noise at about -66 dBFS, the same every time.
private func quiet(_ seconds: Double, level: Float = 0.0005) -> [Float] {
    var seed: UInt32 = 7
    return (0..<Int(seconds * Double(rate))).map { _ in
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return (Float(seed >> 16) / 32_768 - 1) * level * 1.7
    }
}

/// A recording as the capture box makes it: every buffer goes to the reader as it is added.
private final class Recording {
    let generation: Int
    let reader: YapSpeculativePauseRead
    private(set) var samples: [Float] = []
    /// How much there was to read, each time a pause was offered.
    private(set) var offers: [Int] = []

    init(_ reader: YapSpeculativePauseRead, generation: Int = 1) {
        self.reader = reader
        self.generation = generation
        reader.begin(captureGenerationID: generation)
    }

    /// `buffer` is what the microphone delivers at once: a tenth of a second.
    func add(_ audio: [Float], buffer: Int = 1_600) {
        for start in stride(from: 0, to: audio.count, by: buffer) {
            let piece = Array(audio[start..<min(audio.count, start + buffer)])
            samples += piece
            if let count = reader.ingest(piece, captureGenerationID: generation) { offers.append(count) }
        }
    }

    func stop(joinDeadline: TimeInterval = 5) async -> YapSpeculativePauseRead.Outcome {
        await reader.stop(sampleCount: samples.count, captureGenerationID: generation, joinDeadline: joinDeadline)
    }
}

/// A recognizer that answers when it is told to, and counts how often it was asked.
private final class Recognizer: @unchecked Sendable {
    private let lock = NSLock()
    private var asked = 0
    private var calledOff = 0
    private let answer = YapOneAnswer<String?>()
    let began = XCTestExpectation(description: "asked")

    var timesAsked: Int { lock.withLock { asked } }
    var timesCalledOff: Int { lock.withLock { calledOff } }

    func give(_ text: String?) { answer.give(text) }

    func read() async -> String? {
        lock.withLock { asked += 1 }
        began.fulfill()
        let text = await answer.wait()
        if Task.isCancelled { lock.withLock { calledOff += 1 } }
        return text
    }
}

private final class LockSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}

private func unlocked() -> YapSpeculativePauseRead {
    YapSpeculativePauseRead(isPrivacyLocked: { false })
}

final class YapSpeculativePauseReadTests: XCTestCase {
    /// Waits for the read under way to be over.
    private func settle(_ reader: YapSpeculativePauseRead) async {
        for _ in 0..<2_000 where reader.isReading { try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertFalse(reader.isReading)
    }

    // MARK: Stopped In The Pause

    func testStoppedAfterThePauseWasReadTheWordsAreThere() async throws {
        let recording = Recording(unlocked())
        let recognizer = Recognizer()
        recognizer.give("Ship it tomorrow.")
        recording.add(quiet(0.3) + tone(1) + quiet(0.3))
        let count = try XCTUnwrap(recording.offers.first)
        XCTAssertTrue(recording.reader.start(sampleCount: count, captureGenerationID: 1) { await recognizer.read() })
        await settle(recording.reader)
        recording.add(quiet(2))

        let startedAt = Date()
        let outcome = await recording.stop()
        XCTAssertEqual(outcome, .hit("Ship it tomorrow."))
        XCTAssertEqual(outcome.logValue, "pause_speculative_hit")
        XCTAssertLessThan(Date().timeIntervalSince(startedAt), 0.5)
        XCTAssertEqual(recognizer.timesAsked, 1)
        // Given out once. Nothing is kept.
        let again = await recording.stop()
        XCTAssertNil(again.text)
    }

    func testStoppedWhileThePauseIsBeingReadThatReadIsWaitedFor() async throws {
        let recording = Recording(unlocked())
        let recognizer = Recognizer()
        recording.add(quiet(0.3) + tone(1) + quiet(0.2))
        let count = try XCTUnwrap(recording.offers.first)
        XCTAssertTrue(recording.reader.start(sampleCount: count, captureGenerationID: 1) { await recognizer.read() })
        await fulfillment(of: [recognizer.began], timeout: 5)

        async let stopped = recording.stop()
        try await Task.sleep(nanoseconds: 30_000_000)
        recognizer.give("Ship it tomorrow.")
        let outcome = await stopped
        XCTAssertEqual(outcome, .inFlightHit("Ship it tomorrow."))
        XCTAssertEqual(outcome.logValue, "pause_speculative_inflight_hit")
        XCTAssertEqual(recognizer.timesAsked, 1, "it was not begun again")
        XCTAssertEqual(recognizer.timesCalledOff, 0)
    }

    func testAReadThatNeverComesBackIsNotWaitedForForever() async throws {
        let recording = Recording(unlocked())
        let recognizer = Recognizer()
        recording.add(tone(1) + quiet(0.2))
        let count = try XCTUnwrap(recording.offers.first)
        recording.reader.start(sampleCount: count, captureGenerationID: 1) { await recognizer.read() }
        await fulfillment(of: [recognizer.began], timeout: 5)
        let outcome = await recording.stop(joinDeadline: 0.05)
        XCTAssertEqual(outcome, .readAll(.timedOut))
        XCTAssertEqual(outcome.logValue, "full_stop_read")
        recognizer.give("too late")
    }

    func testAReadThatFailedOrHeardNothingIsNoAnswer() async throws {
        for text in [nil, "", "  \n"] {
            let recording = Recording(unlocked())
            recording.add(tone(1) + quiet(0.2))
            let count = try XCTUnwrap(recording.offers.first)
            recording.reader.start(sampleCount: count, captureGenerationID: 1) { text }
            await settle(recording.reader)
            let outcome = await recording.stop()
            XCTAssertEqual(outcome, .readAll(.failed))
        }
    }

    // MARK: Nothing Said Is Lost

    func testSpeechAfterThePauseThrowsAwayWhatWasRead() async throws {
        let recording = Recording(unlocked())
        recording.add(tone(1) + quiet(0.3))
        let count = try XCTUnwrap(recording.offers.first)
        recording.reader.start(sampleCount: count, captureGenerationID: 1) { "Ship it" }
        await settle(recording.reader)
        // A single buffer, let go of right away.
        recording.add(tone(0.1))
        let outcome = await recording.stop()
        XCTAssertEqual(outcome, .readAll(.speechResumed))
    }

    func testSpeechAfterThePauseCallsOffTheReadUnderWay() async throws {
        let recording = Recording(unlocked())
        let recognizer = Recognizer()
        recording.add(tone(1) + quiet(0.3))
        let count = try XCTUnwrap(recording.offers.first)
        recording.reader.start(sampleCount: count, captureGenerationID: 1) { await recognizer.read() }
        await fulfillment(of: [recognizer.began], timeout: 5)
        recording.add(tone(0.1))
        XCTAssertFalse(recording.reader.isReading, "in the step that took the sound in")
        recognizer.give("Ship it")
        let outcome = await recording.stop()
        XCTAssertEqual(outcome, .readAll(.speechResumed))
        for _ in 0..<1_000 where recognizer.timesCalledOff == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertEqual(recognizer.timesCalledOff, 1)
    }

    /// Far below what the silence meter calls speech, which alone would let this through.
    func testAWordThatIsBarelyBreathedCountsAsSpeech() async throws {
        let recording = Recording(unlocked())
        recording.add(tone(1) + quiet(0.3))
        let count = try XCTUnwrap(recording.offers.first)
        recording.reader.start(sampleCount: count, captureGenerationID: 1) { "Ship it" }
        await settle(recording.reader)
        let whisper = tone(0.1, amplitude: 0.004)
        XCTAssertLessThan(0.004, Float(YapAdaptiveNoiseGate.minimumThreshold))
        recording.add(whisper)
        let outcome = await recording.stop()
        XCTAssertEqual(outcome, .readAll(.speechResumed))
    }

    func testTheEndOfTheLastBufferIsListenedToEvenWhenItFillsNoFrame() async throws {
        let recording = Recording(unlocked())
        recording.add(tone(1) + quiet(0.3))
        let count = try XCTUnwrap(recording.offers.first)
        recording.reader.start(sampleCount: count, captureGenerationID: 1) { "Ship it" }
        await settle(recording.reader)
        recording.add(tone(0.01))
        let outcome = await recording.stop()
        XCTAssertEqual(outcome, .readAll(.speechResumed))
    }

    func testAVoiceTheModelHearsAfterThePauseCounts() async throws {
        for (startsAfterTheRead, expected) in [
            (true, YapSpeculativePauseRead.Outcome.readAll(.speechResumed)), (false, .hit("Ship it"))
        ] {
            let recording = Recording(unlocked())
            recording.add(tone(1) + quiet(0.3))
            let count = try XCTUnwrap(recording.offers.first)
            recording.reader.start(sampleCount: count, captureGenerationID: 1) { "Ship it" }
            await settle(recording.reader)
            recording.add(quiet(0.5))
            // A chunk that began before the read ended holds the speech that was read.
            recording.reader.noteVoice(startSample: startsAfterTheRead ? count : count - 1, captureGenerationID: 1)
            let outcome = await recording.stop()
            XCTAssertEqual(outcome, expected)
        }
    }

    func testAudioNobodyListenedToIsNeverPassedOver() async throws {
        let recording = Recording(unlocked())
        recording.add(tone(1) + quiet(0.3))
        let count = try XCTUnwrap(recording.offers.first)
        recording.reader.start(sampleCount: count, captureGenerationID: 1) { "Ship it" }
        await settle(recording.reader)
        let outcome = await recording.reader.stop(
            sampleCount: recording.samples.count + 1, captureGenerationID: 1, joinDeadline: 1)
        XCTAssertEqual(outcome, .readAll(.otherCapture))
    }

    func testAfterMoreWasSaidTheNextPauseIsReadWhole() async throws {
        let recording = Recording(unlocked())
        recording.add(tone(1) + quiet(0.3))
        recording.reader.start(sampleCount: try XCTUnwrap(recording.offers.first), captureGenerationID: 1) { "Ship it" }
        await settle(recording.reader)
        recording.add(tone(0.5) + quiet(0.3))
        XCTAssertEqual(recording.offers.count, 2)
        let second = try XCTUnwrap(recording.offers.last)
        XCTAssertGreaterThanOrEqual(second, Int(1.8 * Double(rate)))
        XCTAssertTrue(recording.reader.start(sampleCount: second, captureGenerationID: 1) { "Ship it tomorrow." })
        await settle(recording.reader)
        let outcome = await recording.stop()
        XCTAssertEqual(outcome, .hit("Ship it tomorrow."))
    }

    // MARK: One Read For Each Pause

    func testALongSilenceIsReadOnce() {
        for buffer in [160, 341, 1_600, 4_096] {
            let recording = Recording(unlocked())
            recording.add(quiet(0.3) + tone(1) + quiet(8), buffer: buffer)
            XCTAssertEqual(recording.offers.count, 1, "\(buffer) samples at a time")
            let quietBefore = Double(recording.offers.first ?? 0) / Double(rate) - 1.3
            XCTAssertGreaterThanOrEqual(quietBefore, YapPauseReadPolicy.quiet - 0.001)
            XCTAssertLessThan(quietBefore, YapPauseReadPolicy.quiet + 0.02 + Double(buffer) / Double(rate))
        }
    }

    func testAPauseIsNotReadTwiceAtOnce() async throws {
        let recording = Recording(unlocked())
        let recognizer = Recognizer()
        recording.add(tone(1) + quiet(0.3))
        let count = try XCTUnwrap(recording.offers.first)
        XCTAssertTrue(recording.reader.start(sampleCount: count, captureGenerationID: 1) { await recognizer.read() })
        XCTAssertFalse(recording.reader.start(sampleCount: count, captureGenerationID: 1) { await recognizer.read() })
        recognizer.give("Ship it")
        await settle(recording.reader)
        XCTAssertFalse(recording.reader.start(sampleCount: count, captureGenerationID: 1) { await recognizer.read() })
        XCTAssertEqual(recognizer.timesAsked, 1)
    }

    func testNoisesInAPauseDoNotKeepTheRecognizerBusy() {
        let recording = Recording(unlocked())
        recording.add(tone(1) + quiet(0.3))
        for _ in 0..<12 { recording.add(tone(0.02, amplitude: 0.1) + quiet(0.3)) }
        XCTAssertEqual(recording.offers.count, YapPauseReadPolicy.maximumReadsPerPause)
        recording.add(tone(0.5) + quiet(0.3))
        XCTAssertEqual(recording.offers.count, YapPauseReadPolicy.maximumReadsPerPause + 1, "somebody spoke")
    }

    func testNothingIsReadBeforeEnoughWasSaidOrOnceItIsLong() {
        let click = Recording(unlocked())
        click.add(quiet(0.5) + tone(0.02) + quiet(1))
        XCTAssertEqual(click.offers, [])
        let short = Recording(unlocked())
        short.add(quiet(0.5) + tone(0.3) + quiet(1))
        XCTAssertEqual(short.offers, [])
        let breath = Recording(unlocked())
        breath.add(tone(1) + quiet(0.08) + tone(1))
        XCTAssertEqual(breath.offers, [], "a gap between two words")
        let long = Recording(unlocked())
        long.add(tone(0.5) + quiet(0.05))
        for _ in 0..<40 { long.add(tone(0.45) + quiet(0.05)) }
        long.add(quiet(1))
        XCTAssertEqual(long.offers, [])
    }

    // MARK: Privacy Lock

    func testNothingIsReadUnderPrivacyLock() async throws {
        let locked = LockSwitch()
        let recording = Recording(YapSpeculativePauseRead(isPrivacyLocked: { locked.isOn }))
        let recognizer = Recognizer()
        recognizer.give("secret")
        locked.isOn = true
        recording.add(tone(1) + quiet(0.3))
        recording.reader.start(sampleCount: try XCTUnwrap(recording.offers.first), captureGenerationID: 1) {
            await recognizer.read()
        }
        await settle(recording.reader)
        XCTAssertEqual(recognizer.timesAsked, 0)
        // Switched off again, there is still nothing.
        locked.isOn = false
        let outcome = await recording.stop()
        XCTAssertNil(outcome.text)
    }

    func testPrivacyLockComingOnDuringTheReadDropsIt() async throws {
        let locked = LockSwitch()
        let recording = Recording(YapSpeculativePauseRead(isPrivacyLocked: { locked.isOn }))
        let recognizer = Recognizer()
        recording.add(tone(1) + quiet(0.3))
        recording.reader.start(sampleCount: try XCTUnwrap(recording.offers.first), captureGenerationID: 1) {
            await recognizer.read()
        }
        await fulfillment(of: [recognizer.began], timeout: 5)
        locked.isOn = true
        recognizer.give("secret")
        await settle(recording.reader)
        locked.isOn = false
        let outcome = await recording.stop()
        XCTAssertNil(outcome.text)
    }

    /// Nobody told the reader: only the saved setting says so.
    func testPrivacyLockIsReadAgainBeforeTheWordsAreGivenOut() async throws {
        let locked = LockSwitch()
        let recording = Recording(YapSpeculativePauseRead(isPrivacyLocked: { locked.isOn }))
        recording.add(tone(1) + quiet(0.3))
        recording.reader.start(sampleCount: try XCTUnwrap(recording.offers.first), captureGenerationID: 1) { "secret" }
        await settle(recording.reader)
        locked.isOn = true
        let outcome = await recording.stop()
        XCTAssertEqual(outcome, .readAll(.privacyLocked))
        locked.isOn = false
        let again = await recording.stop()
        XCTAssertNil(again.text, "it is gone, not held back")
    }

    func testPurgingDropsTheWordsAndTheReadAtOnce() async throws {
        let recording = Recording(unlocked())
        recording.add(tone(1) + quiet(0.3))
        let count = try XCTUnwrap(recording.offers.first)
        recording.reader.start(sampleCount: count, captureGenerationID: 1) { "secret" }
        await settle(recording.reader)
        recording.reader.purge()
        XCTAssertFalse(recording.reader.start(sampleCount: count, captureGenerationID: 1) { "secret" })
        let first = await recording.stop()
        XCTAssertNil(first.text)

        // And while a stopped dictation is waiting for it: nobody is left waiting.
        let second = Recording(unlocked())
        let recognizer = Recognizer()
        second.add(tone(1) + quiet(0.3))
        second.reader.start(sampleCount: try XCTUnwrap(second.offers.first), captureGenerationID: 1) {
            await recognizer.read()
        }
        await fulfillment(of: [recognizer.began], timeout: 5)
        async let stopped = second.stop(joinDeadline: 60)
        try await Task.sleep(nanoseconds: 30_000_000)
        second.reader.purge()
        let outcome = await stopped
        XCTAssertNil(outcome.text)
        recognizer.give("secret")
    }

    // MARK: Another Dictation

    func testWordsOfOneDictationNeverReachAnother() async throws {
        let reader = unlocked()
        let recognizer = Recognizer()
        let first = Recording(reader, generation: 1)
        first.add(tone(1) + quiet(0.3))
        reader.start(sampleCount: try XCTUnwrap(first.offers.first), captureGenerationID: 1) { await recognizer.read() }
        await fulfillment(of: [recognizer.began], timeout: 5)

        let second = Recording(reader, generation: 3)
        second.add(tone(1) + quiet(0.3))
        XCTAssertEqual(second.offers.first, first.offers.first, "the same length, to the sample")
        XCTAssertTrue(reader.start(sampleCount: second.offers[0], captureGenerationID: 3) { "second" })
        recognizer.give("first")
        await settle(reader)
        let late = await first.stop()
        XCTAssertEqual(late, .readAll(.otherCapture))
        // The one that is over did not take the other one's words with it.
        let outcome = await second.stop()
        XCTAssertEqual(outcome, .hit("second"))
    }

    // MARK: Encoder Windows

    func testOnlyTheWindowOfSixtyFourFramesIsAvoided() {
        for seconds in [3.0, 5.0, 10.0, 10.16, 15.0] {
            XCTAssertTrue(YapTranscriptionPlan.isFastEncoderWindow(melFrames: 1 + Int(seconds * 100)), "\(seconds) s")
        }
        XCTAssertFalse(YapTranscriptionPlan.isFastEncoderWindow(melFrames: 505))
    }
}

/// What the app has to do for the above to hold, which no test without a microphone can show.
final class YapSpeculativePauseReadWiringTests: XCTestCase {
    private func speech() throws -> String {
        let ios = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: ios.appendingPathComponent("Yap/Services/YapSpeechService.swift"), encoding: .utf8)
    }

    private func body(_ opening: String, in text: String) throws -> Substring {
        let start = try XCTUnwrap(text.range(of: opening), opening)
        let end = try XCTUnwrap(text.range(of: "\n    }\n", range: start.upperBound..<text.endIndex), opening)
        return text[start.lowerBound..<end.upperBound]
    }

    func testTheReaderIsToldOfTheLockTheScreenTheEndAndEverySample() throws {
        let speech = try speech()
        XCTAssertTrue(speech.contains("YapSharedStore.shared.loadPrivacyLockEnabled() || YapSharedStore.shared.isPrivacyLockOnOrUnknown"))
        for (opening, call) in [
            ("    func setPrivacyLocked(_ locked: Bool) {", "pauseRead.purge()"),
            ("    @objc private nonisolated func handleDidEnterBackground() {", "pauseRead.purge()"),
            ("    @objc private nonisolated func handleInterruption(", "self.pauseRead.purge()"),
            ("    private func discardActiveDictation() {", "pauseRead.end()"),
            ("    private func record(_ audio: YapMicrophoneFeed.Audio) {", "listenForPause(samples)"),
        ] {
            XCTAssertTrue(try body(opening, in: speech).contains(call), opening)
        }
    }

    func testStoppingAsksForThePauseBeforeReadingEverything() throws {
        let read = try body("    private func readOnDevice(\n", in: speech())
        let early = try XCTUnwrap(read.range(of: "await pauseRead.stop("))
        XCTAssertNotNil(read.range(of: "await transcribeWithParakeet(", range: early.upperBound..<read.endIndex))
    }
}
