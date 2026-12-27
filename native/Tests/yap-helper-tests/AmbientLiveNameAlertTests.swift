import Foundation
import XCTest

@testable import yap_helper

/// Name calls on Ambient's live window: told of within a second or two, and once.
final class AmbientLiveNameAlertTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("yap-amb-live-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Helpers

    /// What the controller did, from whichever thread.
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var storedAlerts: [AmbientAlertEvent] = []
        private var storedProbes: [LiveSpeechProbe] = []
        var alerts: [AmbientAlertEvent] { lock.withLock { storedAlerts } }
        var probes: [LiveSpeechProbe] { lock.withLock { storedProbes } }
        func note(_ alert: AmbientAlertEvent) { lock.withLock { storedAlerts.append(alert) } }
        func note(_ probe: LiveSpeechProbe) { lock.withLock { storedProbes.append(probe) } }
    }

    private func makeController(
        hears text: String = "Hey Raj!", seen: Seen, muted: AmbientMutedPeerRegistry = AmbientMutedPeerRegistry(),
        configure: (inout Config) -> Void = { _ in }
    ) -> AmbientRecordingController {
        let controller = AmbientRecordingController(
            hardwareEnabled: false, finalizeQueue: .global(qos: .userInitiated),
            storage: AmbientRecordingController.Storage(
                meetingsRoot: root, cuesURL: root.appendingPathComponent("cues.json"),
                loopsURL: root.appendingPathComponent("loops.json")),
            mutedPeerRegistry: muted)
        controller.enrolledVoiceprintsOverride = { [] }
        controller.liveTranscriberOverride = { probe in
            seen.note(probe)
            return text
        }
        controller.onAmbientAlert = { seen.note($0) }
        var config = Config()
        config.ambientEnabled = true
        config.ambientDeferOnBatteryThermal = false
        config.ambientRoomAlerts = true
        config.ambientAlertNames = "Raj"
        config.ambientExtractOpenLoops = false
        config.meetingEmotionHeatmap = false
        configure(&config)
        controller.applyConfig(config)
        XCTAssertTrue(controller.waitUntilQuiescentForTesting())
        return controller
    }

    private func chunks(_ count: Int, speech: Bool) -> [(samples: [Float], speech: Bool)] {
        let samples = (0..<TwoStageSpeechGate.chunkSamples).map {
            speech ? 0.15 * sinf(2 * .pi * 220 * Float($0) / 16_000) : 0.0003
        }
        return Array(repeating: (samples, speech), count: count)
    }

    /// Lets every reading and every alert that is on its way arrive.
    private func settle(_ controller: AmbientRecordingController, _ seconds: TimeInterval = 0.25) {
        _ = controller.waitUntilQuiescentForTesting()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        _ = controller.waitUntilQuiescentForTesting()
    }

    private func event(
        _ text: String, streamEnd: Double = 100, startsInSpeech: Bool = false, endsInSpeech: Bool = false
    ) -> LiveSpeechWindowEvent {
        LiveSpeechWindowEvent(
            text: text, audioSamples: [Float](repeating: 0, count: 38_400), timestamp: Date(), speechDuration: 1,
            streamEnd: streamEnd, startsInSpeech: startsInSpeech, endsInSpeech: endsInSpeech)
    }

    private func document(_ text: String, start: Double, end: Double, id: String = "ep") -> MeetingTranscriptDocument {
        MeetingTranscriptDocument(
            id: id, title: "T", createdAt: "", captureMode: .singleMic,
            speakers: [MeetingSpeaker(id: "A", displayName: "Speaker 1")],
            segments: [MeetingSegment(speakerId: "A", start: start, end: end, text: text, channel: .mic)])
    }

    // MARK: Short Callouts

    /// "Hey Raj!" is 0.5 to 0.8 seconds of speech. No slice is ever made of it.
    func testAShortCalloutAlertsAlthoughItsSliceIsThrownAway() throws {
        let seen = Seen()
        let controller = makeController(seen: seen)
        controller.ingestLiveChunksForTesting(chunks(4, speech: false) + chunks(3, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertEqual(seen.alerts.count, 1)
        let alert = try XCTUnwrap(seen.alerts.first)
        XCTAssertEqual(alert.kind, .nameCall)
        XCTAssertEqual(alert.title, "Someone called your name")
        XCTAssertEqual(alert.detail, "“Hey Raj!”")
        XCTAssertEqual(seen.probes.last?.endsInSpeech, false, "read at the pause, a quarter of a second later")

        // 0.77 seconds of speech is less than a slice needs: it is dropped, as before.
        var machine = AmbientSliceStateMachine(config: .default, isDualChannel: false)
        for chunk in chunks(4, speech: false) + chunks(3, speech: true) {
            XCTAssertNil(machine.ingest(primary: chunk.samples, secondaryMic: nil, stage1Awake: chunk.speech, isSpeech: chunk.speech))
        }
        XCTAssertNil(machine.finish(trigger: .manualFlush))
        XCTAssertEqual(MeetingStore.listSessions(root: root, activeSessionId: "").count, 0)
    }

    func testAQuietRoomIsNeverReadAndNeitherIsOneNobodyAskedAbout() {
        let seen = Seen()
        let quiet = makeController(seen: seen)
        quiet.ingestLiveChunksForTesting(chunks(200, speech: false))
        settle(quiet)
        let off = makeController(seen: seen) { $0.ambientRoomAlerts = false }
        off.ingestLiveChunksForTesting(chunks(20, speech: true))
        settle(off)
        XCTAssertFalse(off.livePerception.hasSubscribers)
        XCTAssertTrue(seen.probes.isEmpty)
    }

    func testOthersOnTheBusShareTheReading() {
        final class Heard: @unchecked Sendable { var events: [LiveSpeechWindowEvent] = [] }
        let seen = Seen(), heard = Heard()
        let controller = makeController(seen: seen)
        _ = controller.livePerception.subscribe { heard.events.append($0) }
        controller.ingestLiveChunksForTesting(chunks(3, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertEqual(heard.events.count, seen.probes.count, "one reading, whoever listens")
        XCTAssertEqual(heard.events.last?.audioSamples, seen.probes.last?.samples)
        XCTAssertEqual(heard.events.last?.text, "Hey Raj!")
        XCTAssertEqual(seen.alerts.count, 1)
    }

    // MARK: Once

    func testTheFinishedSliceDoesNotAlertAgain() throws {
        for isHeardLive in [true, false] {
            let seen = Seen()
            let controller = makeController(hears: isHeardLive ? "Hey Raj, are you there?" : "", seen: seen)
            controller.sliceTranscriberOverride = { _, slice in
                MeetingTranscriptDocument(
                    id: "slice", title: "Slice", createdAt: "", captureMode: .singleMic,
                    speakers: [MeetingSpeaker(id: "A", displayName: "Speaker 1", embedding: [1, 0, 0])],
                    segments: [MeetingSegment(
                        speakerId: "A", speakerLabel: "Speaker 1", start: 0.8, end: 3, text: "Hey Raj, are you there?", channel: .mic)])
            }
            controller.ingestLiveChunksForTesting(chunks(4, speech: false) + chunks(10, speech: true) + chunks(2, speech: false))
            settle(controller)
            XCTAssertEqual(seen.alerts.count, isHeardLive ? 1 : 0)
            controller.pinNow()
            settle(controller, 0.4)
            XCTAssertEqual(MeetingStore.listSessions(root: root, activeSessionId: "").count, isHeardLive ? 1 : 2, "the slice was kept")
            XCTAssertEqual(seen.alerts.count, 1, "once, by whichever heard it first (live: \(isHeardLive))")
        }
    }

    func testACallIsTheSameByWhenItWasSaidHoweverLateTheSliceIs() {
        let awareness = AmbientRoomAwareness()
        // The episode began at 1000 on the machine's clock. "Raj" was called 60 seconds into it.
        XCTAssertNotNil(awareness.liveNameCall(in: event("Hey Raj!", streamEnd: 1_061), targetNames: ["Raj"]))
        XCTAssertNil(awareness.liveNameCall(in: event("Hey Raj! Are you", streamEnd: 1_061.5), targetNames: ["Raj"]))
        // Muting Ambient in between seals the slice and forgets the rest.
        awareness.reset()
        let late = Date().addingTimeInterval(1_800)
        XCTAssertTrue(awareness.nameCalls(
            in: document("Hey Raj! Are you there?", start: 58, end: 63), targetNames: ["Raj"], episodeStart: 1_000, now: late).isEmpty)
        // One that was not heard live, two minutes on in the same slice, still counts.
        XCTAssertEqual(awareness.nameCalls(
            in: document("Raj, dinner!", start: 180, end: 182), targetNames: ["Raj"], episodeStart: 1_000, now: late).count, 1)
    }

    // MARK: Cut Sentences

    func testACutSentenceIsNotTakenForACall() {
        func calls(_ event: LiveSpeechWindowEvent) -> Bool {
            AmbientRoomAwareness().liveNameCall(in: event, targetNames: ["Raj"]) != nil
        }
        XCTAssertTrue(calls(event("Raj, can you come here")))
        XCTAssertTrue(calls(event("Raj!")))
        XCTAssertTrue(calls(event("K Raj")), "\"Hey Raj!\", as the recognizer writes it out of a quiet room")
        // "Raj said…", as far as it has got.
        XCTAssertFalse(calls(event("Raj", endsInSpeech: true)))
        // "I told Raj, the other day…", without its beginning.
        XCTAssertFalse(calls(event("Raj, the other day", startsInSpeech: true)))
        XCTAssertFalse(calls(event("told Raj about it")))
        XCTAssertTrue(calls(event("over there now. Hey Raj, look", startsInSpeech: true, endsInSpeech: true)))
    }

    // MARK: What Stops It

    func testNothingIsReadDuringADictation() {
        let seen = Seen()
        let controller = makeController(seen: seen)
        controller.setDictationOrTTSActive(true)
        controller.ingestLiveChunksForTesting(chunks(8, speech: true) + chunks(2, speech: false), dictationActive: true)
        settle(controller)
        XCTAssertTrue(seen.probes.isEmpty)
        controller.setDictationOrTTSActive(false)
        // Somebody who is talking as it ends: what they said to begin with is not known.
        controller.ingestLiveChunksForTesting(chunks(3, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertTrue(seen.alerts.isEmpty)
        controller.ingestLiveChunksForTesting(chunks(8, speech: false) + chunks(3, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertEqual(seen.alerts.count, 1)
        XCTAssertLessThanOrEqual(seen.probes.first?.samples.count ?? .max, 4 * TwoStageSpeechGate.chunkSamples,
                                 "nothing of what was dictated is in the window")
    }

    func testADictationThatBeginsDuringAReadingHasItComeToNothing() {
        let seen = Seen()
        let controller = makeController(seen: seen)
        let isReading = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        controller.liveTranscriberOverride = { _ in
            isReading.signal()
            goOn.wait()
            return "Hey Raj!"
        }
        controller.ingestLiveChunksForTesting(chunks(3, speech: true))
        XCTAssertEqual(isReading.wait(timeout: .now() + 5), .success)
        controller.setDictationOrTTSActive(true)
        goOn.signal()
        settle(controller)
        controller.setDictationOrTTSActive(false)
        settle(controller)
        XCTAssertTrue(seen.alerts.isEmpty)
    }

    /// The worker is stopped by whoever starts dictating, and that is the main thread: it must not wait
    /// for an answer.
    func testStoppingTheWorkerDoesNotWaitForItsAnswer() {
        let worker = MeetingPreviewWorkerClient()
        // Takes requests and never answers one.
        worker.launchOverrideForTesting = ("/bin/sleep", ["30"])
        let asked = expectation(description: "answered")
        DispatchQueue.global().async {
            XCTAssertNil(worker.transcribeInMemory(samples16k: [Float](repeating: 0, count: 1_600)))
            asked.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.3)
        let startedAt = Date()
        worker.setInterrupted(true)
        worker.setInterrupted(false)
        worker.setInterrupted(true)
        worker.endNow()
        XCTAssertLessThan(Date().timeIntervalSince(startedAt), 0.1)
        wait(for: [asked], timeout: 5)
        worker.stop()
    }

    func testGhostModeStopsIt() {
        let seen = Seen()
        let controller = makeController(seen: seen)
        controller.holdWindow()
        controller.ingestLiveChunksForTesting(chunks(6, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertTrue(seen.probes.isEmpty, "while it is being found out whose beacon it is")
        controller.releaseWindow()
        controller.dropWindow(from: Date())
        controller.ingestLiveChunksForTesting(chunks(6, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertTrue(seen.probes.isEmpty)
        controller.endWindow()
        controller.ingestLiveChunksForTesting(chunks(1, speech: false) + chunks(3, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertEqual(seen.alerts.count, 1)
    }

    func testAnAlertHasNoWordsWhileABeaconCouldStillTurnUp() {
        let seen = Seen()
        let controller = makeController(seen: seen)
        controller.setGhostWatched(true)
        controller.ingestLiveChunksForTesting(chunks(3, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertEqual(seen.alerts.map(\.detail), [""])
        XCTAssertNil(seen.alerts.first?.snippet)
    }

    func testAMutedPeerNearbyStopsIt() {
        let seen = Seen(), registry = AmbientMutedPeerRegistry()
        let controller = makeController(seen: seen, muted: registry)
        registry.upsertMute(request: AmbientMuteRequest(
            peerId: "peer", displayName: "Pooja", active: true))
        controller.ingestLiveChunksForTesting(chunks(6, speech: true) + chunks(1, speech: false))
        settle(controller)
        XCTAssertTrue(seen.probes.isEmpty)
        XCTAssertTrue(seen.alerts.isEmpty)
    }

    // MARK: Privacy Lock

    func testLockedAnAlertNeitherShowsNorSavesWhatWasSaid() throws {
        for vault in [false, true] {
            let seen = Seen()
            let controller = makeController(hears: "Hey Raj, the xylophone money", seen: seen) {
                $0.ambientEncryptWithSecureEnclave = vault
            }
            controller.isPrivacyLockedNow = { !vault }
            controller.ingestLiveChunksForTesting(chunks(6, speech: true) + chunks(1, speech: false))
            settle(controller)
            XCTAssertEqual(seen.alerts.count, 1)
            XCTAssertEqual(seen.alerts.first?.title, "Someone called your name")
            XCTAssertEqual(seen.alerts.first?.detail, "")
            XCTAssertNil(seen.alerts.first?.snippet)
            let cues = try String(contentsOf: root.appendingPathComponent("cues.json"), encoding: .utf8)
            XCTAssertFalse(cues.contains("xylophone"))
        }
    }

    func testALockThatCannotBeReadIsOn() throws {
        let config = root.appendingPathComponent("config.json")
        try Data("{".utf8).write(to: config)
        XCTAssertTrue(JournalCLI.isPrivacyLocked(configURL: config, env: [:]))
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/yap-helper/Meeting/AmbientRecordingController.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("isPrivacyLockedNow = hardwareEnabled ? { JournalCLI.isPrivacyLocked() }"))
    }

    func testAPrivacyMuteWipesTheWindowAndDropsWhatWasBeingRead() {
        let seen = Seen()
        let controller = makeController(seen: seen)
        let isReading = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        controller.liveTranscriberOverride = { _ in
            isReading.signal()
            goOn.wait()
            return "Hey Raj!"
        }
        controller.ingestLiveChunksForTesting(chunks(3, speech: true))
        XCTAssertEqual(isReading.wait(timeout: .now() + 5), .success)
        controller.setPrivacyMuted(true)
        goOn.signal()
        settle(controller)
        XCTAssertTrue(seen.alerts.isEmpty)

        var scan = LiveSpeechScan()
        scan.append(chunks(1, speech: true)[0].samples, isSpeech: true, endingAt: Date(), streamEnd: 1)
        XCTAssertGreaterThan(scan.bufferedSampleCount, 0)
        scan.setPaused(true, for: .privacyLock)
        XCTAssertEqual(scan.bufferedSampleCount, 0)
    }

    // MARK: Three Takes

    func testThreeTakesTeachHowANameIsMisheard() {
        var learned = NamePhoneticAliases()
        XCTAssertEqual(
            learned.learn("Mayank", from: ["K Mayang.", "Hey Myang.", "Hey my ang."], isEveryday: Vocabulary.isEveryday),
            ["mayang", "myang", "my ang"])
        func calls(_ text: String, _ learned: NamePhoneticAliases) -> Bool {
            AmbientRoomAwareness().liveNameCall(in: event(text), targetNames: ["Mayank"], learned: learned) != nil
        }
        XCTAssertFalse(calls("Hey my ang.", NamePhoneticAliases()))
        for text in ["Hey my ang.", "Hey Myang, lunch?", "Mayang, can you come?"] { XCTAssertTrue(calls(text, learned), text) }
        XCTAssertFalse(calls("I told my ang about it", learned), "talked about, not called")
        XCTAssertFalse(calls("Hey, my angle is the right one", learned))
        // The finished slice knows them too.
        XCTAssertEqual(AmbientRoomAwareness().nameCalls(
            in: document("Hey my ang.", start: 0, end: 1), targetNames: ["Mayank"], learned: learned).count, 1)

        for word in ["the", "right", "my", "can", "Hey my", "my can"] {
            var none = NamePhoneticAliases()
            XCTAssertTrue(none.learn("Mayank", from: [word, word, word], isEveryday: Vocabulary.isEveryday).isEmpty, word)
        }
    }

    func testLearnedSpellingsAreSavedWithTheConfig() throws {
        var config = Config()
        config.ambientNameAliases.learn("Raj", from: ["Hey Rodge", "Rodj", "Hey Raaj"], isEveryday: Vocabulary.isEveryday)
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config)).ambientNameAliases, config.ambientNameAliases)
        XCTAssertFalse(config.ambientNameAliases.isEmpty)
    }

    // MARK: Both Sides

    /// The iPhone and the Mac have the same files, but for the prefix and `public`.
    func testBothSidesAreTheSame() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["LivePerceptionBus", "LiveNameWindow", "NamePhoneticAliases"] {
            let phone = try String(contentsOf: repo.appendingPathComponent("ios/YapCore/Sources/YapCore/Yap\(name).swift"), encoding: .utf8)
            let mac = try String(contentsOf: repo.appendingPathComponent("native/Sources/yap-helper/Meeting/\(name).swift"), encoding: .utf8)
            let same = phone.replacingOccurrences(of: "YapLive", with: "Live").replacingOccurrences(of: "YapName", with: "Name")
                .replacingOccurrences(of: #"\bpublic (?=[a-z@])"#, with: "", options: .regularExpression)
            XCTAssertTrue(same == mac, name)
        }
    }

    // MARK: The Real Worker

    /// Synthetic speech through the real worker process. Loads a model, so only when asked for:
    /// YAP_LIVE_WORKER=<path to yap-helper> YAP_LIVE_WAV=<16 kHz mono WAV>.
    func testTheRealWorkerHearsAShortCallout() throws {
        let env = ProcessInfo.processInfo.environment
        guard let helper = env["YAP_LIVE_WORKER"], let wav = env["YAP_LIVE_WAV"] else {
            throw XCTSkip("needs YAP_LIVE_WORKER and YAP_LIVE_WAV")
        }
        let worker = MeetingPreviewWorkerClient()
        defer { worker.stop() }
        worker.launchOverrideForTesting = (helper, ["meeting-preview"])
        _ = worker.transcribeInMemory(samples16k: [Float](repeating: 0, count: 16_000))

        let seen = Seen()
        let controller = makeController(seen: seen)
        controller.liveTranscriberOverride = { probe in
            seen.note(probe)
            let startedAt = Date()
            let text = worker.transcribeInMemory(samples16k: AmbientLiveReader.padded(probe.samples))
            print("LIVE: \(Int(probe.speechDuration * 1_000)) of \(probe.samples.count / 16) ms speech, starts \(probe.startsInSpeech), "
                + "ends \(probe.endsInSpeech), \(Int(Date().timeIntervalSince(startedAt) * 1_000)) ms: \(text ?? "nil")")
            return text
        }
        let gate = TwoStageSpeechGate()
        let speech = try PCM16WAVFile.readFloats(from: URL(fileURLWithPath: wav))
        func room(_ count: Int) -> [Float] { (0..<count).map { _ in Float.random(in: -0.0006...0.0006) } }
        let audio = room(16_000) + speech + room(32_000)
        let size = TwoStageSpeechGate.chunkSamples
        var calloutEnd = Date.distantFuture
        // As fast as it is said.
        for from in stride(from: 0, to: audio.count - size, by: size) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.256))
            if from < 16_000 + speech.count {
                calloutEnd = Date().addingTimeInterval(Double(16_000 + speech.count - from - size) / 16_000)
            }
            let chunk = Array(audio[from..<from + size])
            controller.ingestLiveChunksForTesting([(chunk, gate.analyzeDSP(chunk).isSpeech)])
            if let alert = seen.alerts.first {
                print("LIVE: \(alert.detail) \(String(format: "%.2f", Date().timeIntervalSince(calloutEnd))) s after the callout ended")
                break
            }
        }
        settle(controller, 0.5)
        XCTAssertEqual(seen.alerts.count, 1)
    }
}
