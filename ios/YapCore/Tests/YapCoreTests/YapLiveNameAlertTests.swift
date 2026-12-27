import Foundation
import XCTest
@testable import YapCore

/// Mention Alerts on the live window: told of while it is being said, and once.
final class YapLiveNameAlertTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var settings = YapAmbientAlertSettings(mentionAlertsEnabled: true, watchWords: "Raj, urgent")

    // MARK: Helpers

    private func voice(_ seconds: Double) -> [Float] {
        (0..<Int(seconds * 16_000)).map { 0.2 * sinf(2 * .pi * 220 * Float($0) / 16_000) }
    }

    private func quiet(_ seconds: Double) -> [Float] { [Float](repeating: 0.0005, count: Int(seconds * 16_000)) }

    /// Audio as the microphone delivers it, a tenth of a second at a time.
    private struct Room {
        var core = YapAmbientCaptureCore()
        var clock: Date
        var utterances: [YapUtterance] = []
        var probes: [(probe: YapLiveSpeechProbe, at: Date)] = []
        var answers = true

        init(at clock: Date) {
            self.clock = clock
            core.begin()
        }

        mutating func hear(_ samples: [Float]) {
            for from in stride(from: 0, to: samples.count, by: 1_600) {
                let piece = Array(samples[from..<min(from + 1_600, samples.count)])
                clock.addTimeInterval(Double(piece.count) / 16_000)
                utterances += core.append(piece, endingAt: clock).map(\.utterance)
                guard let probe = core.nextLiveProbe() else { continue }
                probes.append((probe, clock))
                if answers { _ = core.finishLive(probe, text: "x", took: 0.1) }
            }
        }
    }

    private func event(
        _ text: String, at: TimeInterval = 0, startsInSpeech: Bool = false, endsInSpeech: Bool = false
    ) -> YapLiveSpeechWindowEvent {
        YapLiveSpeechWindowEvent(
            text: text, audioSamples: quiet(1), timestamp: start.addingTimeInterval(at), speechDuration: 0.7,
            streamEnd: at + 1, startsInSpeech: startsInSpeech, endsInSpeech: endsInSpeech)
    }

    private var ios: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func body(_ opening: String, in path: String) throws -> String {
        let text = try String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)
        let from = try XCTUnwrap(text.range(of: opening), opening)
        let to = try XCTUnwrap(text.range(of: "\n    }\n", range: from.upperBound..<text.endIndex), opening)
        return String(text[from.lowerBound..<to.lowerBound])
    }

    // MARK: The Window

    func testAShortCalloutIsReadAsSoonAsItIsOverAndLongBeforeItsUtterance() throws {
        for length in [0.5, 0.7, 1.1] {
            var room = Room(at: start)
            room.hear(quiet(1) + voice(length))
            let end = room.clock
            room.hear(quiet(0.8))
            let last = try XCTUnwrap(room.probes.last, "\(length)")
            XCTAssertLessThanOrEqual(last.at.timeIntervalSince(end), 0.41, "\(length)")
            XCTAssertFalse(last.probe.endsInSpeech)
            XCTAssertGreaterThanOrEqual(last.probe.speechDuration, length - 0.01, "all of it is in the window")
            XCTAssertEqual(last.probe.timestamp.addingTimeInterval(Double(last.probe.samples.count) / 16_000), last.at)
            XCTAssertTrue(room.utterances.isEmpty, "the utterance waits for 1.2 seconds of quiet")
            room.hear(quiet(1))
            XCTAssertEqual(room.utterances.count, 1, "and comes as before")
        }
    }

    func testSilenceAndClicksAreNeverRead() {
        var room = Room(at: start)
        room.hear(quiet(60) + voice(0.05) + quiet(10))
        XCTAssertTrue(room.probes.isEmpty)
    }

    func testALongTalkIsReadAboutTwiceASecondAndNeverMoreThanTheWindow() {
        var room = Room(at: start)
        room.hear(quiet(0.5) + voice(30))
        XCTAssertTrue((50...67).contains(room.probes.count), "\(room.probes.count)")
        XCTAssertTrue(room.probes.allSatisfy { $0.probe.samples.count <= 38_400 })
        XCTAssertLessThanOrEqual(room.core.live.bufferedSampleCount, 38_400)
        XCTAssertEqual(room.probes.last?.probe.samples.count, 38_400)
        XCTAssertEqual(room.probes.last?.probe.startsInSpeech, true)
        XCTAssertEqual(room.probes.last?.probe.endsInSpeech, true)
    }

    func testOneReadingAtATimeAndAShortCalloutMeanwhileIsNotLost() throws {
        var room = Room(at: start)
        room.answers = false
        room.hear(quiet(1) + voice(0.6))
        XCTAssertEqual(room.probes.count, 1)
        // The reading takes five seconds. By then "Hey Raj!" is long out of the window.
        room.hear(quiet(1) + voice(0.7) + quiet(4))
        XCTAssertEqual(room.probes.count, 1)
        _ = room.core.finishLive(room.probes[0].probe, text: "x", took: 5)
        let next = try XCTUnwrap(room.core.nextLiveProbe())
        XCTAssertGreaterThanOrEqual(next.speechDuration, 0.7)
    }

    func testASlowRecognizerIsAskedLessOften() {
        func probes(taking seconds: TimeInterval) -> Int {
            var scan = YapLiveSpeechScan()
            var count = 0
            for index in 1...200 {
                scan.append([Float](repeating: 0.2, count: 1_600), isSpeech: true, endingAt: start, streamEnd: Double(index) / 10)
                if let probe = scan.nextProbe() {
                    count += 1
                    _ = scan.finish(probe, text: "x", took: seconds)
                }
            }
            return count
        }
        XCTAssertGreaterThan(probes(taking: 0.05), 35)
        XCTAssertLessThan(probes(taking: 1), 13)
    }

    func testEverybodyOnTheBusGetsTheSameReading() throws {
        final class Heard: @unchecked Sendable { var events: [YapLiveSpeechWindowEvent] = [] }
        let bus = YapLivePerceptionBus(), names = Heard(), topics = Heard()
        XCTAssertFalse(bus.hasSubscribers)
        let first = bus.subscribe { names.events.append($0) }
        let second = bus.subscribe { topics.events.append($0) }

        var scan = YapLiveSpeechScan()
        scan.append(voice(0.6), isSpeech: true, endingAt: start, streamEnd: 9)
        let probe = try XCTUnwrap(scan.nextProbe())
        XCTAssertNil(scan.nextProbe(), "it is read once, whoever listens")
        let event = try XCTUnwrap(scan.finish(probe, text: " chocolates "))
        bus.publish(event)
        XCTAssertEqual(names.events, [event])
        XCTAssertEqual(topics.events, [event])
        XCTAssertEqual(event.text, "chocolates")
        XCTAssertEqual(event.audioSamples, voice(0.6))
        XCTAssertEqual(event.sampleRate, 16_000)
        XCTAssertEqual(event.endedAt.timeIntervalSince(start), 0, accuracy: 0.001)
        XCTAssertEqual(event.streamSpan.lowerBound, 8.4, accuracy: 0.001)

        bus.unsubscribe(first)
        XCTAssertTrue(bus.hasSubscribers)
        bus.unsubscribe(second)
        XCTAssertFalse(bus.hasSubscribers)
    }

    // MARK: What Stops It

    func testADictationStopsItAtOnceAndWhatWasBeingReadComesToNothing() throws {
        var room = Room(at: start)
        room.answers = false
        room.hear(quiet(1) + voice(0.6))
        let probe = try XCTUnwrap(room.probes.first).probe
        _ = room.core.setPaused(true, reason: .dictation)
        XCTAssertTrue(room.core.live.pauses.contains(.dictation))
        XCTAssertEqual(room.core.live.bufferedSampleCount, 0)
        XCTAssertNil(room.core.finishLive(probe, text: "Hey Raj", took: 0.1))
        room.answers = true
        room.hear(voice(3))
        XCTAssertEqual(room.probes.count, 1, "nothing is read while it lasts")
        XCTAssertEqual(room.core.live.bufferedSampleCount, 0)

        _ = room.core.setPaused(false, reason: .dictation)
        XCTAssertFalse(room.core.live.isPaused)
        room.hear(voice(1) + quiet(0.5))
        XCTAssertGreaterThan(room.probes.count, 1)
    }

    func testEveryReasonStopsItAndWipesTheWindow() throws {
        for reason in YapLiveSpeechScan.Pause.allCases {
            var scan = YapLiveSpeechScan()
            scan.append(voice(1), isSpeech: true, endingAt: start, streamEnd: 1)
            let probe = try XCTUnwrap(scan.nextProbe())
            scan.setPaused(true, for: reason)
            XCTAssertEqual(scan.bufferedSampleCount, 0, reason.rawValue)
            XCTAssertNil(scan.finish(probe, text: "Hey Raj"), reason.rawValue)
            scan.append(voice(1), isSpeech: true, endingAt: start, streamEnd: 2)
            XCTAssertNil(scan.nextProbe(), reason.rawValue)
            XCTAssertEqual(scan.bufferedSampleCount, 0, reason.rawValue)
            // Two reasons, and one of them is over.
            scan.setPaused(true, for: .closed)
            scan.setPaused(false, for: reason)
            XCTAssertEqual(scan.isPaused, reason != .closed)
        }
    }

    func testNothingIsKeptWhileNobodyListens() throws {
        let capture = try String(contentsOf: ios.appendingPathComponent("Yap/Services/YapAmbientCapture.swift"), encoding: .utf8)
        let isSet = try XCTUnwrap(capture.range(of: "core.setLivePaused(readLive == nil || !wantsLive(), for: .unheard)"))
        let isFed = try XCTUnwrap(capture.range(of: "finished += core.append("))
        XCTAssertLessThan(isSet.lowerBound, isFed.lowerBound, "before the audio is taken in")
    }

    func testGhostModeStopsItInTheApp() throws {
        let speech = "Yap/Services/YapSpeechService.swift", bridge = "Yap/Services/YapDictationBridge.swift"
        XCTAssertTrue(try body("    func holdWindow() {", in: bridge).contains("setLiveWindowHeld(true)"))
        XCTAssertTrue(try body("    func releaseWindow() {", in: bridge).contains("setLiveWindowHeld(false)"))
        XCTAssertTrue(try body("    func setLiveWindowHeld(", in: speech).contains("for: .ghost"))
        XCTAssertTrue(try body("    private func canReadLive(", in: speech).contains("!ambientWindow.isHeld"))
        XCTAssertTrue(try body("    private func fireLiveMentions(", in: bridge).contains("!isGhostPaused"))
        // A beacon that was somebody's closes the capture itself.
        var room = Room(at: start)
        room.hear(voice(1))
        _ = room.core.setPaused(true, reason: .user, discarding: true)
        XCTAssertEqual(room.core.live.bufferedSampleCount, 0)
        XCTAssertTrue(room.core.live.isPaused)
    }

    // MARK: Privacy Lock

    func testTheLockThatIsSavedIsReadAgainBeforeEveryAlert() throws {
        let bridge = "Yap/Services/YapDictationBridge.swift"
        XCTAssertTrue(try body("    var isPrivacyLockOnOrUnknown: Bool {", in: bridge).contains("store.loadPrivacyLockEnabled()"))
        for opening in ["    private func fireAmbientAlerts(", "    private func fireLiveMentions("] {
            let fire = try body(opening, in: bridge)
            XCTAssertTrue(fire.contains("isPrivacyLockOnOrUnknown"), opening)
            XCTAssertFalse(fire.contains("settings.privacyLockEnabled"), "\(opening) what is in memory may be old")
            XCTAssertFalse(fire.contains("await "), "\(opening) nothing comes in between")
        }
        XCTAssertTrue(try body("    private func fireLiveMentions(", in: bridge).contains("clearLiveWindow()"))
        XCTAssertTrue(try body("    func setPrivacyLocked(_ locked: Bool) {", in: "Yap/Services/YapSpeechService.swift")
            .contains("setLivePaused(locked, for: .privacyLock)"))
    }

    /// The lock was switched on elsewhere: `settings` in memory still says that it is off.
    func testALockSavedElsewhereKeepsTheWordsOutOfTheAlert() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString)", isDirectory: true)
        let suite = "yap.live.\(root.lastPathComponent)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let store = YapSharedStore(customContainerURL: root, customDefaults: defaults, enableDarwinNotifications: false)
        XCTAssertTrue(store.saveSettings(YapSettings(), explicitUnlock: true))
        let inMemory = store.loadSettings()
        var locked = inMemory
        locked.privacyLockEnabled = true
        XCTAssertTrue(store.saveSettings(locked))
        XCTAssertFalse(inMemory.privacyLockEnabled)

        for unreadable in [false, true] {
            if unreadable {
                for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                where file.lastPathComponent.contains("settings") && file.pathExtension == "json" {
                    try Data("{".utf8).write(to: file)
                }
            }
            var engine = YapAmbientAlertEngine()
            let alert = try XCTUnwrap(engine.liveAlerts(
                for: event("Hey Raj, the salary review"), settings: settings,
                privacyLockEnabled: store.loadPrivacyLockEnabled(), now: start).first)
            XCTAssertEqual(alert.title, "Yap Ambient")
            XCTAssertEqual(alert.body, "Keyword heard in Ambient")
        }
    }

    // MARK: Once

    func testACalloutHeardLiveIsNotToldOfAgainWithItsTurn() {
        for delay in [2.0, 20, 90, 600] {
            var engine = YapAmbientAlertEngine()
            let live = engine.liveAlerts(for: event("Hey Raj!", at: 5), settings: settings, privacyLockEnabled: false,
                                         now: start.addingTimeInterval(6.2))
            XCTAssertEqual(live.map(\.ruleKey), ["mention:raj"])
            XCTAssertEqual(live.first?.body, "“Hey Raj!”")
            // The window comes by again, and then the finished turn, however late.
            XCTAssertTrue(engine.liveAlerts(for: event("Hey Raj! Can you", at: 5.5), settings: settings,
                                            privacyLockEnabled: false, now: start.addingTimeInterval(6.7)).isEmpty)
            XCTAssertTrue(engine.alerts(
                text: "Hey Raj! Can you come?", soundTags: [], settings: settings, privacyLockEnabled: false,
                saidAt: start.addingTimeInterval(4.8), now: start.addingTimeInterval(6.2 + delay)).isEmpty, "\(delay)")
        }
    }

    func testWhatWasNotHeardLiveIsStillToldOfWithItsTurn() {
        var engine = YapAmbientAlertEngine()
        XCTAssertEqual(engine.liveAlerts(for: event("Hey Raj!"), settings: settings, privacyLockEnabled: false, now: start).count, 1)
        // Another word of the same turn, and the same word two minutes later.
        XCTAssertEqual(engine.alerts(text: "Hey Raj, this is urgent", soundTags: [], settings: settings, privacyLockEnabled: false,
                                     saidAt: start, now: start.addingTimeInterval(9)).map(\.ruleKey), ["mention:urgent"])
        XCTAssertEqual(engine.alerts(text: "Raj?", soundTags: [], settings: settings, privacyLockEnabled: false,
                                     saidAt: start.addingTimeInterval(120), now: start.addingTimeInterval(125)).count, 1)
    }

    func testHalfAWordIsNotAMention() {
        var engine = YapAmbientAlertEngine()
        let cut = [event("we went to Raj", endsInSpeech: true), event("raj that was fun", startsInSpeech: true)]
        for event in cut {
            XCTAssertTrue(engine.liveAlerts(for: event, settings: settings, privacyLockEnabled: false, now: start).isEmpty)
        }
        XCTAssertEqual(engine.liveAlerts(for: event("we went to Raj"), settings: settings, privacyLockEnabled: false, now: start).count, 1)
    }

    // MARK: Three Takes

    private var everyday: (String) -> Bool { { YapLexicon.hasWordList && YapLexicon.isEveryday($0) } }

    func testThreeTakesTeachHowANameIsMisheard() {
        var alerts = YapAmbientAlertSettings(mentionAlertsEnabled: true, watchWords: "Mayank")
        // As Parakeet wrote "Hey Mayank!" in three runs.
        let takes = ["K Mayang.", "Hey Myang.", "Hey my ang."]
        XCTAssertTrue(alerts.mentionedWords(in: "Hey Myang, lunch?").isEmpty)
        XCTAssertTrue(alerts.nameAliases.learn("Mayank", from: Array(takes.prefix(2)), isEveryday: everyday).isEmpty)
        XCTAssertEqual(alerts.nameAliases.learn("Mayank", from: takes, isEveryday: everyday), ["mayang", "myang", "my ang"])
        for heard in ["Hey Myang, lunch?", "MAYANG!", "is my ang here", "Mayank?"] {
            XCTAssertEqual(alerts.mentionedWords(in: heard), ["Mayank"], heard)
        }
        XCTAssertTrue(alerts.mentionedWords(in: "my angle on this is my own").isEmpty)

        var engine = YapAmbientAlertEngine()
        let alert = engine.liveAlerts(for: event("Hey my ang."), settings: alerts, privacyLockEnabled: false, now: start).first
        XCTAssertEqual(alert?.title, "“Mayank” mentioned")
    }

    func testOrdinaryWordsAreNeverLearned() throws {
        var aliases = YapNamePhoneticAliases()
        for word in ["the", "right", "my", "can", "The.", "Hey my!", "my can", "right, the", "Hey", "a", "", "Mayank", "Hey Mayank!",
                     "so then what are you doing"] {
            XCTAssertTrue(aliases.learn("Mayank", from: [word, word, word], isEveryday: { _ in false }).isEmpty, word)
        }
        if YapLexicon.hasWordList {
            XCTAssertTrue(aliases.learn("Mayank", from: ["monk", "yank", "giraffe"], isEveryday: everyday).isEmpty)
        }
        XCTAssertTrue(aliases.isEmpty)
        // Nor from a file somebody edited.
        let edited = try JSONDecoder().decode(YapNamePhoneticAliases.self, from: Data(#"{"mayank":["the","can","myang"]}"#.utf8))
        XCTAssertEqual(edited.aliases(for: "MAYANK"), ["myang"])
    }

    func testNoMoreThanSixAreKeptAndTheySurviveBeingSaved() throws {
        var aliases = YapNamePhoneticAliases()
        for round in [["mayang", "myang", "mayunk"], ["mayonk", "miyank", "mayangk"], ["mahyank", "myunk", "mayanq"]] {
            aliases.learn("Mayank", from: round, isEveryday: { _ in false })
        }
        XCTAssertEqual(aliases.aliases(for: "Mayank"), ["mayonk", "miyank", "mayangk", "mahyank", "myunk", "mayanq"])
        let saved = YapAmbientAlertSettings(mentionAlertsEnabled: true, watchWords: "Mayank", nameAliases: aliases)
        XCTAssertEqual(try JSONDecoder().decode(YapAmbientAlertSettings.self, from: JSONEncoder().encode(saved)), saved)
        // Settings from before, and damaged ones, keep the rest.
        let damaged = Data(#"{"mentionAlertsEnabled":true,"watchWords":"Raj","nameAliases":7}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(YapAmbientAlertSettings.self, from: damaged).watchWords, "Raj")
        aliases.forget("mayank")
        XCTAssertTrue(aliases.isEmpty)
    }

    // MARK: The Notification

    func testAMentionIsTimeSensitiveAndASoundIsNot() throws {
        var engine = YapAmbientAlertEngine()
        var both = settings
        both.soundAlertsEnabled = true
        let alerts = engine.alerts(text: "Raj!", soundTags: [.doorbell], settings: both, privacyLockEnabled: false, now: start)
        XCTAssertEqual(alerts.map(\.isTimeSensitive), [true, false])
        XCTAssertTrue(try body("    func post(_ alert: YapAmbientAlert) {", in: "Yap/Services/YapLocalNotifier.swift")
            .contains("content.interruptionLevel = alert.isTimeSensitive ? .timeSensitive : .active"))
    }
}
