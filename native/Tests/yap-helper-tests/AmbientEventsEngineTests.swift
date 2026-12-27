import AVFoundation
import CryptoKit
import XCTest
@testable import yap_helper

/// Ambient Events on the Mac: the rules from end to end, through the `yap event` command, the socket
/// and the hooks. The engine itself has its tests in YapCore (`YapAmbientEventsTests`).
final class AmbientEventsEngineTests: XCTestCase {
    private var root: URL!
    private let key = SymmetricKey(size: .bits256)
    private var hub: MacAmbientEventHub?
    /// A path for a socket may have 104 bytes, which a temporary folder nearly fills.
    private var socketURL: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("yap-events-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        socketURL = URL(fileURLWithPath: "/tmp/yap-ev-\(UUID().uuidString.prefix(8)).sock")
    }

    override func tearDownWithError() throws {
        hub?.stop()
        hub = nil
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: socketURL)
    }

    // MARK: Helpers

    private static func voice(_ index: Int) -> [Float] { (0..<256).map { $0 == index ? 1 : 0.01 } }

    private var store: AmbientEventRuleStore {
        AmbientEventRuleStore(url: root.appendingPathComponent("config/ambient-events.json"), keys: AmbientEventFixedKey(key))
    }

    private let compiler = AmbientEventRuleCompiler(
        people: [.init(voiceprintId: "v-me", name: "Raj", isSelf: true), .init(voiceprintId: "v-pooja", name: "Pooja")], ownNames: ["raj"])

    private struct Answer: AmbientEventJudge {
        let verdict: AmbientEventVerdict
        func verdict(on question: AmbientEventQuestion) async -> AmbientEventVerdict { verdict }
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    private func cli(out: Lines = Lines(), err: Lines = Lines(), isLocked: Bool = false, owner: Bool = false, environment: [String: String] = [:]) -> MacAmbientEventCLI {
        var cli = MacAmbientEventCLI()
        cli.store = store
        cli.socketURL = socketURL
        cli.isPrivacyLocked = { isLocked }
        cli.compiler = { [compiler] in compiler }
        cli.confirmOwner = { _ in owner }
        cli.environment = environment
        cli.lookSeconds = 0.05
        cli.out = out.add
        cli.err = err.add
        return cli
    }

    private func json(_ lines: Lines) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(lines.all.last).utf8)) as? [String: Any])
    }

    private func runtime(
        _ verdict: AmbientEventVerdict = .yes, privacy: @escaping @Sendable () -> AmbientEventPrivacy = { .init(isLocked: false, isPaused: false) },
        listen: @escaping @Sendable ([Float]) -> AmbientSoundFeatures? = { _ in nil }, deliver: @escaping AmbientEventEngine.Deliver
    ) -> MacAmbientEventRuntime {
        let voices = ["v-me": Self.voice(0), "v-pooja": Self.voice(1)]
        let runtime = MacAmbientEventRuntime(
            store: store, judge: Answer(verdict: verdict), privacy: privacy, voiceprints: { voices }, voiceprintsURL: root.appendingPathComponent("none"),
            headphones: { nil }, listen: listen, unload: {}, deliver: deliver)
        runtime.reload()
        return runtime
    }

    /// A finished stretch of Ambient, of a minute ago from now on.
    private func transcript(_ turns: [(speaker: String, text: String)], id: String = "amb-1", at date: Date = Date()) -> MeetingTranscriptDocument {
        MeetingTranscriptDocument(
            id: id, title: "Ambient", createdAt: ISO8601DateFormatter().string(from: date.addingTimeInterval(1)),
            speakers: [
                MeetingSpeaker(id: "YOU", displayName: "You", isYou: true, embedding: Self.voice(0)),
                MeetingSpeaker(id: "S1", displayName: "Speaker 1", embedding: Self.voice(1)), MeetingSpeaker(id: "S2", displayName: "Pooja", embedding: Self.voice(2)),
            ],
            segments: turns.enumerated().map {
                MeetingSegment(id: "t\($0.offset)", speakerId: $0.element.speaker, start: Double($0.offset) * 100, end: Double($0.offset) * 100 + 4, text: $0.element.text)
            })
    }

    // MARK: - The Same Code

    func testBothSidesHoldTheSameCode() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let mine = repository.appendingPathComponent("native/Sources/yap-helper/AmbientEvents")
        let theirs = repository.appendingPathComponent("ios/YapCore/Sources/YapCore/AmbientEvents")
        guard FileManager.default.fileExists(atPath: theirs.path) else { throw XCTSkip("no iOS sources here") }
        func names(_ folder: URL) throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) }
        let shared = try names(mine).filter { $0.hasPrefix("Ambient") }
        XCTAssertEqual(shared, try names(theirs))
        XCTAssertEqual(shared.count, 8)
        for name in shared {
            XCTAssertTrue(try Data(contentsOf: mine.appendingPathComponent(name)) == Data(contentsOf: theirs.appendingPathComponent(name)), name)
        }
        let model = "YapAmbientEventAppleModel.swift"
        XCTAssertTrue(try Data(contentsOf: mine.appendingPathComponent(model)) == Data(contentsOf: repository.appendingPathComponent("ios/Yap/Services/\(model)")))
    }

    func testTheCompilerOnThisSide() throws {
        XCTAssertEqual(try compiler.compile("when Pooja talks about chocolates").rule.kind, .topic)
        XCTAssertEqual(try compiler.compile("when someone calls my name").rule.kind, .name)
        XCTAssertEqual(try compiler.compile("when you hear the intercom buzzer").rule.kind, .sound)
    }

    func testAThousandRulesOnThisSide() throws {
        var rules = (0..<999).map { AmbientEventRule(source: "\($0)", kind: .topic, words: ["word\($0)", "other\($0)"], phrases: ["a phrase \($0)"]) }
        rules.append(try compiler.compile("when Pooja talks about chocolates").rule)
        let matcher = AmbientEventMatcher(rules: rules, voiceprints: ["v-pooja": Self.voice(1)], nameCall: MacAmbientEventRuntime.nameCall)
        let window = AmbientEventWindow(text: "She said a phrase or two about the chocolates we had last week.", heardAt: Date().addingTimeInterval(1), voiceprint: Self.voice(1))
        var fastest = Double.infinity
        for _ in 0..<300 {
            let begin = DispatchTime.now().uptimeNanoseconds
            XCTAssertEqual(matcher.matches(window).count, 1)
            fastest = min(fastest, Double(DispatchTime.now().uptimeNanoseconds - begin) / 1_000)
        }
        print("AmbientEventMatcher: 1000 rules in \(fastest) µs")
        XCTAssertLessThan(fastest, 1_000)
    }

    // MARK: - The Command

    func testAnAgentAddsWaitsAndIsWokenOnceTheUserHasApproved() async throws {
        let out = Lines(), err = Lines(), store = store
        XCTAssertEqual(cli(out: out).run(["add", "when Pooja talks about chocolates", "--action", "agent_wake", "--ttl", "2h", "--cooldown", "60", "--created-by", "claude"]), 0)
        let added = try json(out)
        let id = try XCTUnwrap(added["id"] as? String)
        XCTAssertEqual(added["approvalState"] as? String, "pending")
        XCTAssertEqual(added["summary"] as? String, "Pooja · chocolates · wake agent")
        XCTAssertNil((added["rule"] as? [String: Any])?["seal"])

        let hub = MacAmbientEventHub(url: socketURL)
        self.hub = hub
        XCTAssertTrue(hub.start())
        let runtime = runtime { firing in
            for action in firing.actions where action == .agentWake { hub.publish(firing) }
        }
        let waiting = cli(out: out, err: err)
        let wait = Task.detached { waiting.run(["wait", id, "--timeout", "30"]) }
        while hub.waitingCount(for: id) == 0 { try await Task.sleep(nanoseconds: 5_000_000) }

        // It is said, and nobody has approved it.
        runtime.hear(transcript([("S1", "I love chocolates")], id: "before"), since: 0, isSealed: false) { true }
        await runtime.settle()
        XCTAssertEqual(hub.waitingCount(for: id), 1)

        // The user approves it in Yap, and it is said again, first by somebody else.
        try store.approve(try XCTUnwrap(store.load().rules.first))
        runtime.hear(transcript([("S2", "chocolates are fine"), ("S1", "my secret: I ate the chocolates")]), since: 0, isSealed: false) { true }
        let code = await wait.value
        XCTAssertEqual(code, 0)
        let line = try XCTUnwrap(out.all.last)
        XCTAssertFalse(line.contains("\n"))
        XCTAssertFalse(line.contains("secret"), "what was said is not in it")
        let event = try json(out)
        XCTAssertEqual(event["event"] as? String, "ambient.event")
        XCTAssertEqual(event["ruleId"] as? String, id)
        XCTAssertEqual(event["stage"] as? String, "confirmed")
        XCTAssertTrue(err.all.contains { $0.contains("waiting for approval") })
        XCTAssertEqual(hub.waitingCount(for: id), 0)
    }

    func testWaitingEnds() throws {
        let hub = MacAmbientEventHub(url: socketURL)
        self.hub = hub
        hub.start()
        let rule = try store.saveApproved(try compiler.compile("when someone says 'ship it'").rule)
        let begin = Date()
        XCTAssertEqual(cli().run(["wait", rule.id, "--timeout", "0.2s"]), 2)
        XCTAssertLessThan(Date().timeIntervalSince(begin), 5)
        XCTAssertEqual(cli().run(["wait", "ev-nothing"]), 3)
        try store.reject(id: rule.id)
        XCTAssertEqual(cli().run(["wait", rule.id]), 3)
        let brief = try store.addPending(try compiler.compile("when someone says 'ship it'", options: .init(timeToLive: 1), now: Date().addingTimeInterval(-60)).rule)
        XCTAssertEqual(cli().run(["wait", brief.id]), 3)
        hub.stop()
        let lasting = try store.saveApproved(try compiler.compile("when someone says 'ship it'").rule)
        XCTAssertEqual(cli().run(["wait", lasting.id, "--timeout", "1s"]), 1, "Yap is not running")
    }

    func testNobodyApprovesForTheUser() throws {
        let out = Lines(), err = Lines()
        XCTAssertEqual(cli(out: out).run(["add", "when someone talks about lunch", "--interactive"]), 0)
        XCTAssertEqual(try json(out)["approvalState"] as? String, "pending", "nobody proved to be there")
        let id = try XCTUnwrap(try json(out)["id"] as? String)
        XCTAssertEqual(cli(err: err).run(["approve", id]), 1)
        XCTAssertEqual(cli(owner: true, environment: ["YAP_HOOK_DEPTH": "1"]).run(["approve", id]), 1, "not from a hook")
        XCTAssertEqual(store.load().active, [])
        XCTAssertEqual(cli(out: out, owner: true).run(["approve", id]), 0)
        XCTAssertEqual(store.load().active.map(\.id), [id])
        XCTAssertEqual(cli(out: out, owner: true).run(["add", "when someone talks about tea", "--interactive"]), 0)
        XCTAssertEqual(try json(out)["approvalState"] as? String, "approved")
        XCTAssertEqual(cli().run(["remove", id]), 0)
        XCTAssertEqual(cli().run(["remove", id]), 1)
    }

    func testListAndWhatItSaysUnderPrivacyLock() throws {
        let out = Lines()
        try store.saveApproved(try compiler.compile("when Pooja talks about chocolates").rule)
        XCTAssertEqual(cli(out: out).run(["list"]), 0)
        let event = try XCTUnwrap((try json(out)["events"] as? [[String: Any]])?.first)
        XCTAssertEqual(event["approvalState"] as? String, "approved")
        XCTAssertNil(event["seal"])
        XCTAssertEqual(cli(out: out, isLocked: true).run(["list"]), 0)
        XCTAssertFalse(out.all.last!.contains("Pooja"))
        XCTAssertFalse(out.all.last!.contains("chocolate"))
        XCTAssertEqual(cli(isLocked: true).run(["add", "when Pooja talks about tea"]), 1)
        XCTAssertEqual(cli(isLocked: true, owner: true).run(["approve", store.load().rules[0].id]), 1)
    }

    func testWhatTheCommandTurnsDown() {
        for arguments in [
            ["add"], ["add", "when", "Pooja"], ["add", "when someone talks about tea", "--action", "explode"], ["add", "when someone talks about tea", "--ttl", "soon"],
            ["add", "when someone talks about tea", "--ttl"], ["add", "when someone talks about tea", "--approved"], ["add", "when Zelda talks about tea"],
            ["add", "when you hear the espresso machine"], ["add", "when you hear the doorbell", "--action", "bookmark_moment"], ["add", "when someone talks about tea", "--check-sound"], ["frobnicate"], ["wait"],
            ["wait", "ev-1", "--timeout"], ["approve", "../x"],
        ] {
            XCTAssertEqual(cli().run(arguments), 1, arguments.joined(separator: " "))
        }
        XCTAssertEqual(store.load().rules, [])
        XCTAssertEqual(try MacAmbientEventCLI.seconds("90", "--ttl"), 90)
        XCTAssertEqual(try MacAmbientEventCLI.seconds("1.5h", "--ttl"), 5_400)
    }

    // MARK: - Hooks

    func testTheHookRunsOnlyOnceApprovedAndNotOnceChanged() throws {
        let hooks = HookStore(url: root.appendingPathComponent("config/hooks.json"), keyProvider: InMemoryHookKeyProvider())
        let output = root.appendingPathComponent("payload.jsonl")
        func hook(_ id: String, ambientText: Bool) -> EventHook {
            EventHook(id: id, events: [.ambientEvent], command: "cat >> '\(output.path)'", filter: HookFilter(kinds: ["ev-1"]), allowAmbientText: ambientText)
        }
        try hooks.mutate { $0.hooks = [hook("quiet", ambientText: false)] }
        let engine = HookEngine(
            store: hooks, history: HookRunHistory(url: root.appendingPathComponent("history.jsonl")), yapBinaryPath: "/usr/bin/true", configDirectory: root,
            watchFilesystem: false, callbackQueue: DispatchQueue(label: "events-test"))
        engine.start(hooksEnabled: true, historyEnabled: false)
        defer { engine.stop() }
        func fire(_ rule: String = "ev-1") {
            engine.emit(.ambientEvent(AmbientEventFiring(
                id: "evt_1", ruleID: rule, kind: .topic, stage: .confirmed, actions: [.hook], heardAt: Date(), title: "", body: "", source: "about tea",
                speaker: "Pooja", term: "tea", text: "tea is ready")))
            XCTAssertTrue(engine.waitUntilIdle(timeout: 20))
        }
        func payloads() -> [String] { ((try? String(contentsOf: output, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

        fire()
        XCTAssertEqual(payloads(), [], "pending")
        try hooks.approve(id: "quiet")
        engine.reload()
        fire()
        fire("ev-2")
        XCTAssertEqual(payloads().count, 1)
        XCTAssertTrue(payloads()[0].contains("\"event\":\"ambient.event\""))
        XCTAssertFalse(payloads()[0].contains("tea is ready"))
        XCTAssertFalse(payloads()[0].contains("Pooja"))

        try hooks.mutate { $0.hooks[0].allowAmbientText = true }
        engine.reload()
        fire()
        XCTAssertEqual(payloads().count, 1, "changed since it was approved")
        try hooks.approve(id: "quiet")
        engine.reload()
        fire()
        XCTAssertTrue(payloads().last?.contains("tea is ready") ?? false)
        XCTAssertTrue(HookEventType.ambientEvent.isSensitive, "its output is kept in no history")
    }

    func testAChangedRuleFiresNothingEvenBeforeItIsReadAgain() async throws {
        let rule = try store.saveApproved(try compiler.compile("when someone says 'ship it'").rule)
        let fired = Lines(), runtime = runtime { fired.add($0.ruleID) }
        XCTAssertTrue(runtime.engine.hasRules)
        let text = try String(contentsOf: store.url, encoding: .utf8).replacingOccurrences(of: "\"notify\"", with: "\"agent_wake\"")
        try AtomicFileWriter.write(Data(text.utf8), to: store.url)
        await runtime.engine.heard(AmbientEventWindow(text: "ship it", heardAt: Date().addingTimeInterval(1)))
        XCTAssertEqual(fired.all, [])
        try store.saveApproved(rule)
        await runtime.engine.heard(AmbientEventWindow(text: "ship it", heardAt: Date().addingTimeInterval(120)))
        XCTAssertEqual(fired.all, [rule.id])
    }

    // MARK: - What Ambient Hears

    func testPrivacyLockIsReadFromTheDiskEachTimeAndFailsClosed() async throws {
        let config = root.appendingPathComponent("config.json"), ghost = root.appendingPathComponent("ghost.json")
        let topic = try store.saveApproved(try compiler.compile("when someone talks about lunch", options: .init(cooldownSeconds: 0)).rule)
        let name = try store.saveApproved(try compiler.compile("when someone calls my name", options: .init(cooldownSeconds: 0)).rule)
        let fired = Lines()
        let runtime = runtime(privacy: {
            AmbientEventPrivacy(isLocked: JournalCLI.isPrivacyLocked(configURL: config, env: [:]), isPaused: MeshDesk.savedGhostMode(ghost) != false)
        }) { fired.add($0.ruleID) }
        var seconds = 1.0
        func hear() async -> Set<String> {
            seconds += 100
            let before = fired.all.count
            await runtime.engine.heard(AmbientEventWindow(text: "Raj, lunch?", heardAt: Date().addingTimeInterval(seconds)))
            return Set(fired.all.dropFirst(before))
        }
        try Data(#"{"privacyLockEnabled": false}"#.utf8).write(to: config)
        var heard = await hear()
        XCTAssertEqual(heard, [topic.id, name.id])
        try Data(#"{"privacyLockEnabled": true}"#.utf8).write(to: config)
        heard = await hear()
        XCTAssertEqual(heard, [name.id])
        try Data("{".utf8).write(to: config)
        heard = await hear()
        XCTAssertEqual(heard, [name.id], "what cannot be read is on")
        try Data("{}".utf8).write(to: config)
        try JSONEncoder().encode(GhostState(active: true)).write(to: ghost)
        heard = await hear()
        XCTAssertEqual(heard, [], "Ghost Mode")
        try Data("{".utf8).write(to: ghost)
        heard = await hear()
        XCTAssertEqual(heard, [], "there is no telling")
        try JSONEncoder().encode(GhostState()).write(to: ghost)
        heard = await hear()
        XCTAssertEqual(heard, [topic.id, name.id])
    }

    func testATranscriptIsReadOnceAndNotWhatIsMutedOldOrForgotten() async throws {
        try store.saveApproved(try compiler.compile("when someone talks about lunch", options: .init(cooldownSeconds: 0)).rule)
        let fired = Lines(), runtime = runtime { fired.add($0.segmentID ?? "") }
        var doc = transcript([("S1", "lunch?"), ("S1", "lunch?"), ("YOU", "lunch!"), ("S2", "lunch?")])
        doc.segments[1].isPeerMutedRedaction = true
        runtime.hear(doc, since: 0, isSealed: false) { true }
        // The next stretch brings the whole transcript once more.
        runtime.hear(doc, since: 0, isSealed: false) { true }
        await runtime.settle()
        XCTAssertEqual(fired.all, ["t0", "t2", "t3"])
        runtime.hear(transcript([("S1", "lunch?"), ("S1", "lunch?")], id: "amb-2"), since: 50, isSealed: false) { true }
        runtime.hear(transcript([("S1", "lunch?")], id: "amb-3"), since: 0, isSealed: false) { false }
        runtime.hear(transcript([("S1", "lunch?")], id: "amb-4"), since: 0, isSealed: true) { true }
        runtime.hear(transcript([("S1", "lunch?")], id: "amb-5", at: Date().addingTimeInterval(-3_600)), since: 0, isSealed: false) { true }
        await runtime.settle()
        XCTAssertEqual(fired.all, ["t0", "t2", "t3", "t1"], "only the turn of amb-2 that is new")
    }

    func testLiveWordsAreAskedForOnlyWhileARuleNeedsThemAndCountOnce() async throws {
        let wanted = Lines(), fired = Lines(), runtime = runtime { fired.add($0.sessionID ?? "live") }
        runtime.onLiveWordsWanted = { wanted.add("\($0)") }
        runtime.reload()
        try store.saveApproved(try compiler.compile("when Pooja talks about lunch").rule)
        runtime.reload()
        try store.saveApproved(try compiler.compile("when someone says 'ship it'").rule)
        runtime.reload()
        XCTAssertEqual(wanted.all, ["false", "false", "true"], "a voice is measured from the finished sentence")
        let now = Date()
        for step in 0..<3 { runtime.hearLive("we ship it today", from: now.addingTimeInterval(1 + Double(step) * 0.5), lasting: 2.4) }
        runtime.hear(transcript([("S1", "we ship it today")], at: now), since: 0, isSealed: false) { true }
        await runtime.settle()
        XCTAssertEqual(fired.all, ["live"])
    }

    func testBeingCalledAndNotBeingTalkedAbout() async throws {
        try store.saveApproved(try compiler.compile("when someone calls my name", options: .init(cooldownSeconds: 0)).rule)
        let fired = Lines(), runtime = runtime { fired.add($0.segmentID ?? "") }
        runtime.hear(transcript([("S1", "Hey Raj, come here"), ("S1", "I told Raj that it works"), ("YOU", "Hey Raj, that is me")]), since: 0, isSealed: false) { true }
        await runtime.settle()
        XCTAssertEqual(fired.all, ["t0"])
    }

    func testTheMicrophoneIsOnlyListenedToWithARuleForIt() async throws {
        let looks = Lines(), fired = Lines()
        let loud = [Float](repeating: 0.2, count: 4_096)
        let features = AmbientSoundFeatures(classes: ["Doorbell": 0.9], spectrum: [])
        let runtime = runtime(listen: { _ in
            looks.add("look")
            return features
        }) { fired.add($0.body) }
        for _ in 0..<12 { runtime.hearMicrophone(loud) }
        await runtime.settle()
        XCTAssertEqual(looks.all, [])
        try store.saveApproved(try compiler.compile("when you hear the doorbell").rule)
        runtime.reload()
        for _ in 0..<12 { runtime.hearMicrophone(loud) }
        await runtime.settle()
        XCTAssertEqual(looks.all.count, 1)
        XCTAssertEqual(fired.all, ["Heard just now."])
        let quiet = [Float](repeating: 0.001, count: 4_096)
        // The end of what was loud is still in the window.
        for _ in 0..<12 { runtime.hearMicrophone(quiet) }
        await runtime.settle()
        let before = looks.all.count
        for _ in 0..<24 { runtime.hearMicrophone(quiet) }
        await runtime.settle()
        XCTAssertEqual(looks.all.count, before, "silence is not looked at")
    }

    /// What `yap-mlx` takes since it can hear (`input_audio`), and the probe one that cannot tells it by.
    func testTheRequestForAModelThatHears() async throws {
        let wav = WAVFile.data(samples: [0, 0.5, -0.5], sampleRate: 16_000)
        func content(_ body: [String: Any]) throws -> [[String: Any]] {
            let read = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: body)) as? [String: Any])
            XCTAssertNil(read["request_group"], "that would make it a dictation, which is text only")
            XCTAssertNil(read["draft_hint"])
            XCTAssertEqual(read["priority"] as? String, "low")
            return try XCTUnwrap((read["messages"] as? [[String: Any]])?.last?["content"] as? [[String: Any]])
        }
        let parts = try content(SpeechRewriter.hearingBody(instructions: "Listen.", prompt: "A bell?", wav: wav, maxTokens: 6))
        XCTAssertEqual(parts.map { $0["type"] as? String }, ["input_audio", "text"])
        XCTAssertEqual(((parts[0]["input_audio"] as? [String: Any])?["data"] as? String).flatMap { Data(base64Encoded: $0) }, wav)
        let probe = try content(SpeechRewriter.hearingBody(instructions: "", prompt: "Hi", wav: nil, maxTokens: 1))
        XCTAssertNil((probe[0]["input_audio"] as? [String: Any])?["data"])

        let question = AmbientEventQuestion(question: AmbientEventQuestion.sound("the doorbell"), clip: [0.1])
        let byReading = await YapAmbientEventAppleModel().verdict(on: question)
        XCTAssertEqual(byReading, .unavailable, "a model that only reads makes nothing up")
        let withoutEngine = await SpeechRewriter.shared.completeHearing([0.1], instructions: "", prompt: "", maxTokens: 6)
        XCTAssertNil(withoutEngine)
    }

    func testHeadphones() {
        XCTAssertEqual(MacAmbientEventHeadphones.areHeadphones(isBluetooth: true, name: "Raj’s AirPods Pro"), true)
        XCTAssertNil(MacAmbientEventHeadphones.areHeadphones(isBluetooth: true, name: "JBL Flip 6"), "that may be a loudspeaker")
        XCTAssertEqual(MacAmbientEventHeadphones.areHeadphones(isBluetooth: false, name: "Studio Display"), false)
    }

    // MARK: - The Real Sound Model

    /// Three recordings of a chime, each in another room, made with the sounds that come with macOS.
    func testAChimeWithTheRealModel() throws {
        let detector = MeetingSoundEventDetector(computeUnits: .cpuOnly)
        guard detector.isAvailable else { throw XCTSkip("CED-Tiny is not on this Mac") }
        func sound(_ name: String) throws -> [Float] {
            let url = URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff")
            guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("no \(name) here") }
            let file = try AVAudioFile(forReading: url)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            return Recorder.resample([(samples, file.processingFormat.sampleRate)])
        }
        /// With an echo, noise and somewhere else in the window.
        func inRoom(_ samples: [Float], _ room: Int, decibels: Float) -> [Float] {
            var out = [Float](repeating: 0, count: 40_800)
            for (delay, gain) in [(room * 1_600, Float(0.5)), (room * 1_600 + 400 + room * 90, 0.2), (room * 1_600 + 1_500 + room * 130, 0.1)] {
                for (index, sample) in samples.enumerated() where delay + index < out.count { out[delay + index] += sample * gain }
            }
            return AmbientSoundTemplateMatcher.mixed(out, with: AmbientSoundTemplateMatcher.noises[room % 3].samples, decibels: decibels)
        }
        let glass = try sound("Glass")
        let enrollment = try AmbientSoundTemplateMatcher.enroll(clips: (0..<3).map { inRoom(glass, $0, decibels: 25) }) { detector.features(samples16k: $0) }
        XCTAssertEqual(enrollment.reliability, .reliable)
        let templates = [enrollment.template.id: enrollment.template]
        func finds(_ samples: [Float]) throws -> Bool {
            AmbientSoundTemplateMatcher.score(try XCTUnwrap(detector.features(samples16k: samples)), rule: enrollment.sound, templates: templates) != nil
        }
        XCTAssertTrue(try finds(inRoom(glass, 4, decibels: 15)))
        for other in ["Basso", "Frog", "Morse"] { XCTAssertFalse(try finds(inRoom(try sound(other), 1, decibels: 20)), other) }
        for noise in AmbientSoundTemplateMatcher.noises { XCTAssertFalse(try finds(noise.samples), noise.name) }
    }
}
