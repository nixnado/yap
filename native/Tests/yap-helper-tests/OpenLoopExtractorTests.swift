import Foundation
import XCTest

@testable import yap_helper

final class OpenLoopExtractorTests: XCTestCase {
    private var tmpDir: URL!
    private var loopsURL: URL!

    override func setUpWithError() throws {
        tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yap-openloop-extractor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        loopsURL = tmpDir.appendingPathComponent("open-loops.json")
    }

    override func tearDownWithError() throws {
        if let tmpDir { try? FileManager.default.removeItem(at: tmpDir) }
    }

    // MARK: - Helpers

    private final class MockBackend: OpenLoopExtractionBackend, @unchecked Sendable {
        let name: String
        let available: Bool
        let handler: @Sendable (String, @escaping @Sendable () -> Bool) async -> String?
        private let lock = NSLock()
        private(set) var callCount = 0

        init(
            name: String = "mock",
            available: Bool = true,
            handler: @escaping @Sendable (String, @escaping @Sendable () -> Bool) async -> String?
        ) {
            self.name = name
            self.available = available
            self.handler = handler
        }

        func isAvailable() async -> Bool { available }

        func extract(
            instructions: String,
            prompt: String,
            sample: String,
            mayProceed: @escaping @Sendable () -> Bool
        ) async -> String? {
            lock.lock()
            callCount += 1
            lock.unlock()
            return await handler(prompt, mayProceed)
        }
    }

    private func makeDoc(
        id: String = "amb-test",
        title: String = "Product Sync",
        segments: [(id: String, speakerId: String, label: String, isYou: Bool, start: Double, end: Double, text: String, isProvisional: Bool)]
    ) -> MeetingTranscriptDocument {
        var speakerMap: [String: MeetingSpeaker] = [:]
        for seg in segments {
            if speakerMap[seg.speakerId] == nil {
                speakerMap[seg.speakerId] = MeetingSpeaker(
                    id: seg.speakerId, displayName: seg.label, isYou: seg.isYou)
            }
        }
        return MeetingTranscriptDocument(
            id: id,
            title: title,
            createdAt: "2026-12-27T10:00:00Z",
            status: .completed,
            captureMode: .singleMic,
            languageMode: .auto,
            speakers: Array(speakerMap.values),
            segments: segments.map {
                MeetingSegment(
                    id: $0.id, speakerId: $0.speakerId, speakerLabel: $0.label,
                    start: $0.start, end: $0.end, text: $0.text, channel: .mic,
                    isProvisional: $0.isProvisional)
            },
            isAmbient: true
        )
    }

    // MARK: - Stage 1: Candidate Windowing

    func testStage1LiveSettleMarginHoldsBackRecentTurnsUntilFinal() {
        let doc = makeDoc(segments: [
            ("s1", "YOU", "You", true, 0, 5, "I need to call the dentist tomorrow morning.", false),
            ("s2", "YOU", "You", true, 50, 58, "Remind me to set up Mom's new phone this weekend.", false),
        ])
        // Live pass: maxEnd = 58 -> cutoff = 38. Only s1 is settled; s2 is inside the 20s live margin.
        let liveWindows = OpenLoopExtractor.findCandidateWindows(in: doc, isFinal: false)
        XCTAssertEqual(liveWindows.count, 1)
        XCTAssertEqual(liveWindows[0].turns.filter(\.isCandidate).map(\.segmentId), ["s1"])

        // Final pass: both s1 and s2 are eligible.
        let finalWindows = OpenLoopExtractor.findCandidateWindows(in: doc, isFinal: true)
        XCTAssertEqual(finalWindows.count, 1)
        XCTAssertEqual(finalWindows[0].turns.filter(\.isCandidate).map(\.segmentId), ["s1", "s2"])
    }

    func testStage1CapturesAcceptedOtherSpeakerRequestAndSkipsUnaccepted() {
        let acceptedDoc = makeDoc(segments: [
            ("s1", "S1", "Maya", false, 0, 5, "Can you review my onboarding PR before standup?", false),
            ("s2", "YOU", "You", true, 5, 8, "Yeah sure, I'm on it.", false),
        ])
        let acceptedWindows = OpenLoopExtractor.findCandidateWindows(in: acceptedDoc, isFinal: true)
        XCTAssertEqual(acceptedWindows.count, 1)
        XCTAssertTrue(acceptedWindows[0].turns.contains { $0.segmentId == "s1" && $0.isAcceptedRequest })

        // Unaccepted task by another speaker incurs 0 candidate windows (0 LLM calls).
        let unacceptedDoc = makeDoc(segments: [
            ("s1", "S1", "Alex", false, 0, 5, "I'll update the staging database before noon.", false),
            ("s2", "YOU", "You", true, 5, 8, "Cool, thanks.", false),
        ])
        XCTAssertTrue(OpenLoopExtractor.findCandidateWindows(in: unacceptedDoc, isFinal: true).isEmpty)

        // Declined request incurs 0 candidate windows.
        let declinedDoc = makeDoc(segments: [
            ("s1", "S1", "Maya", false, 0, 5, "Can you review my onboarding PR?", false),
            ("s2", "YOU", "You", true, 5, 8, "Sorry, I can't today.", false),
        ])
        XCTAssertTrue(OpenLoopExtractor.findCandidateWindows(in: declinedDoc, isFinal: true).isEmpty)
    }

    func testStage1IgnoresReportedSpeechAndProvisionalSegments() {
        let doc = makeDoc(segments: [
            ("s1", "YOU", "You", true, 0, 5, "And she was just like I'll send you the account details tomorrow.", false),
            ("s2", "YOU", "You", true, 6, 10, "I'll call the dentist tomorrow.", true), // provisional
        ])
        XCTAssertTrue(OpenLoopExtractor.findCandidateWindows(in: doc, isFinal: true).isEmpty)
    }

    // MARK: - Stage 2 & 3: Routing, Quality Gate, Grounding, and Fail-Closed Privacy

    func testQualityGateRejectsRealFailureModesAndAcceptsCleanTasks() {
        // Real failure modes observed on Mac usage:
        for bad in [
            "Send you either",
            "Finish full",
            "Send this to my manager",
            "Add it",
            "Update like env keys for prod",
            "Check with the guy about the watch",
            "Should I call Alex?",
            "Check the webhook logs...",
            "Send the deck to",
            "Basically update the prompt",
            "Ship stuff tomorrow",
        ] {
            XCTAssertNil(OpenLoopQualityGate.validateTask(bad), "Should reject: \(bad)")
        }

        // Clean self-contained imperatives (including "this weekend" temporal phrase):
        XCTAssertEqual(
            OpenLoopQualityGate.validateTask("Remind me to set up Mom's new phone this weekend."),
            "Set up Mom's new phone this weekend"
        )
        XCTAssertEqual(
            OpenLoopQualityGate.validateTask("send Q4 pricing deck to Priya"),
            "Send Q4 pricing deck to Priya"
        )
        XCTAssertEqual(
            OpenLoopQualityGate.validateTask("Call the dentist to reschedule"),
            "Call the dentist to reschedule"
        )

        // Person sanitization drops "You" / "Speaker 1" / "the guy" without dropping valid tasks.
        XCTAssertNil(OpenLoopQualityGate.sanitizePerson("You"))
        XCTAssertNil(OpenLoopQualityGate.sanitizePerson("Speaker 1"))
        XCTAssertNil(OpenLoopQualityGate.sanitizePerson("the guy"))
        XCTAssertEqual(OpenLoopQualityGate.sanitizePerson("Priya"), "Priya")
        XCTAssertNil(OpenLoopQualityGate.sanitizeDue("later"))
        XCTAssertEqual(OpenLoopQualityGate.sanitizeDue("Thursday"), "Thursday")
    }

    func testRoutingFallsThroughAndSanitizesPersonAndDue() async {
        let doc = makeDoc(segments: [
            ("s0", "S1", "Alex", false, 0, 4, "Did you finish the Q4 pricing deck?", false),
            ("s1", "YOU", "You", true, 5, 10, "Almost, I'll send it to Priya by Thursday.", false),
        ])
        let unavailableCloud = MockBackend(name: "apple-pcc", available: false) { _, _ in nil }
        let failingPrimary = MockBackend(name: "primary-fail", available: true) { _, _ in nil }
        let workingFallback = MockBackend(name: "local-mlx", available: true) { _, _ in
            // Includes both a valid item (with Gemma-style "You" in person) and a non-grounded/bad item.
            """
            ```json
            {"items":[
              {"turn":"t1","task":"send Q4 pricing deck to Priya","person":"You","due":"Thursday"},
              {"turn":"t0","task":"Review unaccepted Alex task","person":"Alex","due":"noon"},
              {"turn":"t1","task":"Send this to manager","person":"Priya","due":"later"}
            ]}
            ```
            """
        }

        let extractor = OpenLoopExtractor(url: loopsURL, backends: [unavailableCloud, failingPrimary, workingFallback])
        let result = await extractor.process(document: doc, youAliases: [], isFinal: true, mayProceed: { true })

        XCTAssertEqual(unavailableCloud.callCount, 0)
        XCTAssertEqual(failingPrimary.callCount, 1)
        XCTAssertEqual(workingFallback.callCount, 1)
        XCTAssertEqual(result?.count, 1)
        XCTAssertEqual(result?.first?.text, "Send Q4 pricing deck to Priya")
        XCTAssertEqual(result?.first?.sourceTurnId, "s1")
        XCTAssertEqual(result?.first?.due, "Thursday")
        // "You" was sanitized, falling back cleanly to the single named other participant ("Alex").
        XCTAssertEqual(result?.first?.withSpeaker, "Alex")
    }

    func testZeroAvailableBackendsFailsQuietWithoutRegexDump() async {
        let doc = makeDoc(segments: [
            ("s1", "YOU", "You", true, 0, 5, "I'll send you either the deck or invoice tomorrow.", false),
        ])
        let extractor = OpenLoopExtractor(url: loopsURL, backends: [])
        let result = await extractor.process(document: doc, youAliases: [], isFinal: true, mayProceed: { true })
        XCTAssertNil(result)
        XCTAssertTrue(AmbientOpenLoopStore.load(from: loopsURL).isEmpty)
    }

    func testPrivacyLockMidFlightBlocksPersistence() async {
        final class LockFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var open = true
            var isOpen: Bool {
                lock.lock(); defer { lock.unlock() }; return open
            }
            func close() {
                lock.lock(); open = false; lock.unlock()
            }
        }
        let flag = LockFlag()
        let doc = makeDoc(segments: [
            ("s1", "YOU", "You", true, 0, 5, "I'll send the Q4 pricing deck to Priya by Thursday.", false),
        ])
        let backend = MockBackend(name: "local-mlx", available: true) { _, _ in
            // Privacy Lock turns on while the LLM is generating.
            flag.close()
            return #"{"items":[{"turn":"t0","task":"Send Q4 pricing deck to Priya","person":"Priya","due":"Thursday"}]}"#
        }
        let extractor = OpenLoopExtractor(url: loopsURL, backends: [backend])
        let result = await extractor.process(document: doc, youAliases: [], isFinal: true, mayProceed: { flag.isOpen })
        XCTAssertNil(result)
        XCTAssertTrue(AmbientOpenLoopStore.load(from: loopsURL).isEmpty)
    }

    // MARK: - Storage: In-Place Turn Update & Jaccard Dedupe

    func testIngestVerifiedUpdatesInPlaceByTurnIdAndRespectsDismissedJaccard() {
        let initial = AmbientOpenLoop(
            id: "sess-1-10-1",
            text: "Fix laptop charger for Pooja",
            withSpeaker: "Pooja",
            sessionId: "sess-1",
            sessionTitle: "Room Chat",
            timestampSeconds: 10,
            createdAt: "2026-12-27T10:00:00Z",
            completed: false,
            sourceTurnId: "turn-42"
        )
        let afterFirst = AmbientOpenLoopStore.ingestVerified([initial], in: loopsURL)
        XCTAssertEqual(afterFirst.count, 1)

        // Revised ASR text for the exact same sourceTurnId updates in-place instead of duplicating.
        let refined = AmbientOpenLoop(
            id: "sess-1-10-2",
            text: "Fix laptop charger for Priya",
            withSpeaker: "Priya",
            sessionId: "sess-1",
            sessionTitle: "Room Chat",
            timestampSeconds: 10,
            createdAt: "2026-12-27T10:00:00Z",
            completed: false,
            sourceTurnId: "turn-42",
            due: "tonight"
        )
        let afterUpdate = AmbientOpenLoopStore.ingestVerified([refined], in: loopsURL)
        XCTAssertEqual(afterUpdate.count, 1)
        XCTAssertEqual(afterUpdate[0].id, "sess-1-10-1")
        XCTAssertEqual(afterUpdate[0].text, "Fix laptop charger for Priya")
        XCTAssertEqual(afterUpdate[0].due, "tonight")
        XCTAssertEqual(OpenLoopPillText.contextTag(for: afterUpdate[0], includeSessionTitle: false), "with Priya · tonight")

        // Dismiss the loop, then try re-ingesting a near-duplicate wording in the same session.
        _ = AmbientOpenLoopStore.delete(id: "sess-1-10-1", in: loopsURL)
        let nearDup = AmbientOpenLoop(
            id: "sess-1-12-3",
            text: "Fix the laptop charger for Priya",
            withSpeaker: "Priya",
            sessionId: "sess-1",
            sessionTitle: "Room Chat",
            timestampSeconds: 12,
            createdAt: "2026-12-27T10:00:00Z",
            completed: false,
            sourceTurnId: "turn-43"
        )
        let afterDismissed = AmbientOpenLoopStore.ingestVerified([nearDup], in: loopsURL)
        XCTAssertTrue(afterDismissed.isEmpty)
    }

    // MARK: - MeetingBriefGenerator Dynamic Context Sizing

    func testMeetingBriefDynamicExcerptSizing() {
        XCTAssertEqual(
            MeetingBriefGenerator.excerptLimit(usesMLX: true, appleCloudAvailable: false, appleDeviceContextSize: 4_096),
            MeetingBriefGenerator.mlxExcerptChars
        )
        XCTAssertEqual(
            MeetingBriefGenerator.excerptLimit(usesMLX: false, appleCloudAvailable: false, appleDeviceContextSize: 8_192),
            MeetingBriefGenerator.apple8KExcerptChars
        )
        XCTAssertEqual(
            MeetingBriefGenerator.excerptLimit(usesMLX: false, appleCloudAvailable: true, appleDeviceContextSize: 4_096),
            MeetingBriefGenerator.apple8KExcerptChars
        )
        XCTAssertEqual(
            MeetingBriefGenerator.excerptLimit(usesMLX: false, appleCloudAvailable: false, appleDeviceContextSize: 4_096),
            MeetingBriefGenerator.maxExcerptChars
        )
    }
}
