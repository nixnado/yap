import FluidAudio
import Foundation
import XCTest

@testable import yap_helper

/// What alo holds in memory and computes while nobody is waiting for it.
final class LeanResourceTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = 0
        var value: Int { lock.withLock { stored } }
        func add() { lock.withLock { stored += 1 } }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Bool
        init(_ value: Bool) { stored = value }
        var value: Bool { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
    }

    // MARK: The Language Model

    func testABiggerModelIsGivenBackSooner() {
        let seconds = LocalLLMModelChoice.models.sorted { $0.approxRAMGB < $1.approxRAMGB }
            .map(SpeechRewriter.mlxIdleTimeoutSeconds(for:))
        XCTAssertEqual(seconds, seconds.sorted(by: >))
        XCTAssertEqual(SpeechRewriter.mlxIdleTimeoutSeconds(for: .qwen35_08b), 180)
        XCTAssertEqual(SpeechRewriter.mlxIdleTimeoutSeconds(for: .gemma4_e2b), 90)
        XCTAssertEqual(SpeechRewriter.mlxIdleTimeoutSeconds(for: .lfm25_8b_moe), 60)
    }

    func testNothingStartsTheModelAtLaunch() throws {
        let app = try source("App.swift")
        let ready = try XCTUnwrap(app.range(of: "Log.info(\"model \\(self.state.model) ready in"))
        let next = try XCTUnwrap(app.range(of: "self.prefetchMeetingEnhancementModels()", range: ready.upperBound..<app.endIndex))
        let launch = app[ready.upperBound..<next.lowerBound]
        XCTAssertTrue(launch.contains("prepareLocalPolish()"))
        XCTAssertFalse(launch.contains("warmLocalPolish()"))
        XCTAssertTrue(app.contains("prewarmForDictation(while:"), "the key-down does")
        XCTAssertTrue(app.contains("cancelPrewarm(exceptForDictation: true)"), "and the take that follows leaves it alone")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/yap-helper/\(name)"), encoding: .utf8)
    }

    func testATitleNobodyWaitsForStartsNoModelWhenMacOSCanWriteIt() {
        XCTAssertEqual(MeetingTitleGenerator.unattendedRoute(isEngineRunning: true, isAppleAvailable: true), .runningEngine)
        XCTAssertEqual(MeetingTitleGenerator.unattendedRoute(isEngineRunning: false, isAppleAvailable: true), .apple)
        XCTAssertEqual(MeetingTitleGenerator.unattendedRoute(isEngineRunning: false, isAppleAvailable: false), .coldEngine)
        let instructions = MeetingTitleGenerator.appleInstructions
        XCTAssertTrue(instructions.contains("3 to 7 words"))
        XCTAssertTrue(instructions.contains("Title: Q3 Budget Deck & Pricing Review"))
    }

    func testInTheMiddleOfAConversationAModelIsOnlyStartedForAQuarterOfAnHour() {
        XCTAssertFalse(OpenLoopExtractor.isWorthAColdStart(talkedUntil: 180, readUntil: 0))
        XCTAssertFalse(OpenLoopExtractor.isWorthAColdStart(talkedUntil: 1_700, readUntil: 1_000))
        XCTAssertTrue(OpenLoopExtractor.isWorthAColdStart(talkedUntil: 900, readUntil: 0))
    }

    private actor ColdBackend: OpenLoopExtractionBackend {
        nonisolated let name = "cold"
        private(set) var asked = 0
        nonisolated func isAvailable() async -> Bool { true }
        nonisolated func isReady() async -> Bool { false }
        func extract(
            instructions: String, prompt: String, sample: String, mayProceed: @escaping @Sendable () -> Bool
        ) async -> String? {
            asked += 1
            return #"{"items":[]}"#
        }
    }

    func testWhatAColdModelDidNotReadIsReadWhenTheConversationEnds() async {
        let backend = ColdBackend()
        let extractor = OpenLoopExtractor(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("lean-loops-\(UUID().uuidString).json"), backends: [backend])
        let doc = MeetingTranscriptDocument(
            id: "ep", title: "T", createdAt: "2026-12-28T10:00:00Z", captureMode: .singleMic,
            speakers: [MeetingSpeaker(id: "YOU", displayName: "You")],
            segments: [
                MeetingSegment(speakerId: "YOU", start: 10, end: 14, text: "I'll send Sarah the budget deck tomorrow.", channel: .mic),
                MeetingSegment(speakerId: "YOU", start: 60, end: 64, text: "That is all for now.", channel: .mic),
            ])
        _ = await extractor.process(document: doc, youAliases: [], isFinal: false, mayProceed: { true })
        var asked = await backend.asked
        XCTAssertEqual(asked, 0)
        _ = await extractor.process(document: doc, youAliases: [], isFinal: true, mayProceed: { true })
        asked = await backend.asked
        XCTAssertEqual(asked, 1)
    }

    // MARK: The Lease

    private final class FakeEngine: @unchecked Sendable {
        private let lock = NSLock()
        private var _isRunning = false, _isClaimed = false, _starts = 0, _ends = 0
        var isRunning: Bool { get { lock.withLock { _isRunning } } set { lock.withLock { _isRunning = newValue } } }
        var isClaimed: Bool { get { lock.withLock { _isClaimed } } set { lock.withLock { _isClaimed = newValue } } }
        var starts: Int { lock.withLock { _starts } }
        var ends: Int { lock.withLock { _ends } }

        func lease(gate: HeavyWorkGate = HeavyWorkGate(), linger: Double = 0) -> MeetingTitleServerLease {
            MeetingTitleServerLease(engine: .init(
                isRunning: { self.isRunning },
                ensureReady: { _, _, claims in
                    self.lock.withLock {
                        if !self._isRunning { self._starts += 1 }
                        self._isRunning = true
                        if claims { self._isClaimed = true }
                    }
                    return true
                },
                release: {
                    self.lock.withLock {
                        guard self._isRunning, !self._isClaimed else { return }
                        self._isRunning = false
                        self._ends += 1
                    }
                }), gate: gate, linger: linger)
        }
    }

    func testBackgroundWorkLeavesNoModelBehind() async {
        let engine = FakeEngine()
        let title = await engine.lease().unattended(patience: 1, isOptional: true, mayProceed: { true }) { "Budget Review" }
        XCTAssertEqual(title, "Budget Review")
        XCTAssertEqual(engine.starts, 1)
        XCTAssertFalse(engine.isRunning, "whether or not Local AI Polish is on")
    }

    func testAModelSomebodyHasComeToUseStays() async {
        let engine = FakeEngine()
        // A dictation begins while the title is being written.
        _ = await engine.lease().unattended(patience: 1, isOptional: true, mayProceed: { true }) { () -> String? in
            engine.isClaimed = true
            return "Budget Review"
        }
        XCTAssertTrue(engine.isRunning)

        // One that was up before is not the lease's to end.
        let warm = FakeEngine()
        warm.isRunning = true
        _ = await warm.lease().unattended(patience: 1, isOptional: true, mayProceed: { true }) { "x" }
        XCTAssertTrue(warm.isRunning)
        XCTAssertEqual(warm.ends, 0)
    }

    func testWorkThatFollowsAtOnceDoesNotStartTheModelAgain() async throws {
        let engine = FakeEngine(), lease = engine.lease(linger: 0.4)
        for _ in 0..<3 {
            _ = await lease.unattended(patience: 1, isOptional: true, mayProceed: { true }) { "x" }
        }
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(engine.starts, 1)
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertFalse(engine.isRunning)
        XCTAssertEqual(engine.ends, 1)
    }

    func testATranscriptThatIsDueEndsTheWaitForMore() async {
        let engine = FakeEngine(), gate = HeavyWorkGate(), lease = engine.lease(gate: gate, linger: 60)
        _ = await lease.unattended(patience: 1, isOptional: true, mayProceed: { true }) { "x" }
        XCTAssertTrue(engine.isRunning)
        await lease.endLinger()
        XCTAssertFalse(engine.isRunning)
    }

    func testALockThatComesOnWhileItWaitsStartsNothing() async throws {
        let engine = FakeEngine(), gate = HeavyWorkGate(), lease = engine.lease(gate: gate)
        let isOpen = Flag(true), ran = Counter()
        gate.beginFinalizing(waitingForModels: 0)
        async let title = lease.unattended(patience: 5, isOptional: false, mayProceed: { isOpen.value }) { () -> String? in
            ran.add()
            return "Secret"
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        isOpen.value = false
        gate.endFinalizing()
        let value = await title
        XCTAssertNil(value)
        XCTAssertEqual(ran.value, 0)
        XCTAssertEqual(engine.starts, 0)

        // And one that comes on while it is being written has it thrown away.
        isOpen.value = true
        let late = await lease.unattended(patience: 5, isOptional: false, mayProceed: { isOpen.value }) { () -> String? in
            isOpen.value = false
            return "Secret"
        }
        XCTAssertNil(late)
        XCTAssertFalse(engine.isRunning)
    }

    func testALockSinceItWasAskedForEndsIt() {
        let isLocked = Flag(false)
        let isStillOpen = MeetingTitleServerLease.stillOpen { isLocked.value }
        XCTAssertTrue(isStillOpen())
        isLocked.value = true
        XCTAssertFalse(isStillOpen())
    }

    /// The folder of an episode is held by the recording until it ends, and an early title is made before.
    func testAnEarlyTitleIsNotRefusedBecauseTheEpisodeIsOpen() throws {
        let app = try source("App.swift")
        let start = try XCTUnwrap(app.range(of: "private func generateAmbientTitle("))
        let body = app[start.upperBound...].prefix(2_600)
        XCTAssertTrue(body.contains("unattended: true, isOptional: source == .early"))
        XCTAssertFalse(body.contains("isSessionLocked"))
    }

    // MARK: One Heavy Thing at a Time

    func testAModelWaitsForTheTranscript() async throws {
        let gate = HeavyWorkGate()
        gate.beginFinalizing(waitingForModels: 0)
        let tooLong = await gate.beginModel(waitingAtMost: 0.1)
        XCTAssertFalse(tooLong)
        let begun = Flag(false)
        let waiting = Task {
            let got = await gate.beginModel(waitingAtMost: 10)
            begun.value = got
            return got
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertFalse(begun.value)
        gate.endFinalizing()
        let got = await waiting.value
        XCTAssertTrue(got)
        gate.endModel()
    }

    func testATranscriptWaitsForAModelThatIsAtItButNotForLong() {
        let gate = HeavyWorkGate()
        gate.beginModelRegardless()
        let startedAt = Date()
        XCTAssertFalse(gate.beginFinalizing(waitingForModels: 0.2))
        XCTAssertLessThan(Date().timeIntervalSince(startedAt), 2)
        XCTAssertTrue(gate.isFinalizing, "it goes ahead all the same")
        gate.endFinalizing()

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { gate.endModel() }
        XCTAssertTrue(gate.beginFinalizing(waitingForModels: 10))
        XCTAssertLessThan(Date().timeIntervalSince(startedAt), 5)
        gate.endFinalizing()
        XCTAssertFalse(gate.isFinalizing)
    }

    func testWorkThatMayNotBeLeftOutGoesAheadInTheEnd() async {
        let engine = FakeEngine(), gate = HeavyWorkGate(), lease = engine.lease(gate: gate)
        gate.beginFinalizing(waitingForModels: 0)
        let optional = await lease.unattended(patience: 0.05, isOptional: true, mayProceed: { true }) { "early title" }
        XCTAssertNil(optional)
        XCTAssertEqual(engine.starts, 0)
        let needed = await lease.unattended(patience: 0.05, isOptional: false, mayProceed: { true }) { "summary" }
        XCTAssertEqual(needed, "summary")
        gate.endFinalizing()
    }

    // MARK: Finishing Slices

    func testOnPowerSlicesAreNotFinishedAtTheLowestPriority() {
        for tier in [AmbientResourceTier.fast, .balanced] {
            let cadence = AmbientCadence.forTier(tier, onACPower: true)
            XCTAssertEqual(cadence.qos, .utility, tier.label)
            XCTAssertGreaterThan(cadence.workerIdleTTLSeconds, cadence.hardMaxSliceSeconds, "the next slice finds it warm")
        }
        XCTAssertEqual(AmbientCadence.forTier(.balanced, onACPower: false).qos, .background)
        XCTAssertEqual(AmbientCadence.forTier(.balanced, onACPower: false).workerIdleTTLSeconds, 30)
    }

    func testTheWorkerGoesWhenTheRoomIsQuiet() {
        func releases(
            slices: Int = 0, passes: Int = 0, capturing: Bool = true, speech: Bool = false, quiet: Double = 60
        ) -> Bool {
            AmbientRecordingController.shouldReleaseWorker(
                slicesInFlight: slices, globalPasses: passes, isCapturing: capturing, isSpeechActive: speech, quietSeconds: quiet)
        }
        XCTAssertTrue(releases())
        XCTAssertFalse(releases(quiet: 10))
        XCTAssertFalse(releases(speech: true), "between two slices of a conversation it stays")
        XCTAssertFalse(releases(slices: 1))
        XCTAssertFalse(releases(passes: 1))
        XCTAssertTrue(releases(capturing: false, quiet: 0), "muted, asleep or in a meeting")
        XCTAssertFalse(releases(slices: 1, capturing: false))
    }

    func testTheSecondVoiceModelStaysThroughAConversation() async throws {
        guard MeetingSpeakerEmbedder.isCampPlusCached else { throw XCTSkip("CAM++ is not on this Mac") }
        let embedder = MeetingSpeakerEmbedder(idleEvictSeconds: 1)
        let models = try MeetingSpeakerEmbedder.loadModels(from: MeetingEnhancementModel.campPlus.directory)
        embedder.setHeld(true)
        await embedder.installForTesting(CampPlusEmbedder(models: models))
        try await Task.sleep(nanoseconds: 1_800_000_000)
        var isLoaded = await embedder.isLoaded
        XCTAssertTrue(isLoaded, "not dropped between two slices")
        embedder.setHeld(false)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        isLoaded = await embedder.isLoaded
        XCTAssertFalse(isLoaded)
    }

    // MARK: Cleaning Up Noise

    private func tone(_ seconds: Double, level: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { level * sinf(2 * .pi * 220 * Float($0) / 16_000) }
    }

    func testOnlyLongSilenceIsLeftOutOfTheCleanup() {
        let quiet: Float = 0.0004
        XCTAssertEqual(MeetingFinalizer.audibleRanges(in: tone(20, level: 0.1)), [0..<320_000])
        XCTAssertEqual(MeetingFinalizer.audibleRanges(in: tone(20, level: quiet)), [])
        // A pause is not a silence.
        let pause = tone(5, level: 0.1) + tone(4, level: quiet) + tone(5, level: 0.1)
        XCTAssertEqual(MeetingFinalizer.audibleRanges(in: pause), [0..<pause.count])
        let long = tone(5, level: 0.1) + tone(60, level: quiet) + tone(5, level: 0.1)
        let ranges = MeetingFinalizer.audibleRanges(in: long)
        XCTAssertEqual(ranges.count, 2)
        XCTAssertGreaterThanOrEqual(ranges[0].upperBound, Int(6.4 * 16_000), "with room for a soft ending")
        XCTAssertLessThanOrEqual(ranges[1].lowerBound, Int(63.6 * 16_000))
        // Whoever speaks softly into a quiet microphone is heard, and a noisy room is cleaned up throughout.
        XCTAssertEqual(MeetingFinalizer.audibleRanges(in: tone(10, level: 0.004) + tone(40, level: 0.0003)).first?.lowerBound, 0)
        XCTAssertEqual(MeetingFinalizer.audibleRanges(in: tone(30, level: 0.02)), [0..<480_000])
        XCTAssertEqual(MeetingFinalizer.audibleRanges(in: []), [])
    }

    func testTheCleanupKeepsEverySampleInItsPlace() async throws {
        let loud = tone(5, level: 0.1), silence = tone(60, level: 0.0004)
        let samples = loud + silence + loud
        let handed = Counter()
        var given = 0
        let out = try await MeetingFinalizer.cleaningAudible(samples, reference: Array(samples.prefix(80_000))) { input, far in
            handed.add()
            given = input.count
            XCTAssertEqual(far?.count, input.count)
            return input.map { $0 * 0.5 }
        }
        XCTAssertEqual(handed.value, 1, "one run, so the model keeps what it knows of the room")
        XCTAssertEqual(out.count, samples.count)
        XCTAssertLessThan(given, samples.count / 3)
        XCTAssertEqual(out[1_000], samples[1_000] * 0.5, accuracy: 1e-6)
        XCTAssertEqual(out[samples.count - 1_000], samples[samples.count - 1_000] * 0.5, accuracy: 1e-6)
        XCTAssertEqual(out[35 * 16_000 + 7], samples[35 * 16_000 + 7])

        let silent = try await MeetingFinalizer.cleaningAudible(silence, reference: nil) { _, _ in
            XCTFail("nothing to clean up")
            return []
        }
        XCTAssertEqual(silent, silence)
        // An answer of the wrong length is not spread over the recording.
        let odd = try await MeetingFinalizer.cleaningAudible(samples, reference: nil) { input, _ in
            input.count == samples.count ? input : Array(input.dropLast())
        }
        XCTAssertEqual(odd, samples)
    }

    // MARK: Reading Live

    func testTheLiveReaderIsOnlyThereWhilePeopleTalk() throws {
        let now = Date()
        XCTAssertFalse(AmbientLiveReader.isIdle(isWarm: true, lastUse: now.addingTimeInterval(-200), now: now))
        XCTAssertTrue(AmbientLiveReader.isIdle(isWarm: true, lastUse: now.addingTimeInterval(-241), now: now))
        XCTAssertFalse(AmbientLiveReader.isIdle(isWarm: false, lastUse: .distantPast, now: now))
        XCTAssertFalse(try source("Meeting/AmbientRecordingController.swift").contains("prewarm"), "nothing starts it in a quiet room")
    }

    /// Half as many readings, and still no word that is never read whole.
    func testSomebodyWhoGoesOnTalkingIsReadOnceASecond() {
        func reads(paced: Bool) -> [ClosedRange<TimeInterval>] {
            var scan = LiveSpeechScan(), out: [ClosedRange<TimeInterval>] = []
            let size = TwoStageSpeechGate.chunkSamples
            for i in 1...118 {
                let end = Double(i * size) / 16_000
                scan.append([Float](repeating: 0.1, count: size), isSpeech: true, endingAt: Date(), streamEnd: end)
                guard let probe = scan.nextProbe() else { continue }
                out.append(end - Double(probe.samples.count) / 16_000...end)
                _ = scan.finish(probe, text: "x", took: paced ? AmbientLiveReader.pace(probe, took: 0.13) : 0.13)
            }
            return out
        }
        let before = reads(paced: false), after = reads(paced: true)
        XCTAssertLessThanOrEqual(after.count, before.count * 11 / 20, "\(before.count) → \(after.count)")
        XCTAssertLessThan(after[0].upperBound, 0.8, "the first words are read as early as ever")
        // A word half a second long, wherever it falls, with 0.3 s of neighbours on either side.
        for start in stride(from: 1.0, to: 28, by: 0.05) {
            XCTAssertTrue(after.contains { $0.lowerBound <= start - 0.3 && $0.upperBound >= start + 0.8 }, "\(start)")
        }
    }

    // MARK: The Resource Timeline

    func testListeningToAConversationCountsAsWorkOnlyWhileItIsWork() {
        func sample(_ cpu: Double, _ tag: ResourceActivityTag, at t: Double = 0) -> ResourceSample {
            ResourceSample(timestamp: Date(timeIntervalSince1970: 1_000 + t), memoryMB: tag == .idle ? 300 : 1_300, cpuPercent: cpu, activity: tag)
        }
        XCTAssertFalse(sample(3, .ambient).isActiveCompute)
        XCTAssertTrue(sample(45, .ambient).isActiveCompute)
        XCTAssertTrue(sample(3, .mlxLLM).isActiveCompute)
        XCTAssertTrue(sample(45, .idle).isActiveCompute)
        let summary = ResourceUsageSummary.compute(from: [sample(1, .idle), sample(3, .ambient, at: 30), sample(1, .idle, at: 60)])
        XCTAssertEqual(summary.idleAverageMemoryMB, 300, "a conversation is not idle")
        XCTAssertEqual(summary.activeComputeSeconds, 0)
    }
}
