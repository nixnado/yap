import XCTest

@testable import yap_helper

/// A Pebble against the real engine and the real sealing, in a folder of the test's own.
final class WearableTests: XCTestCase {
    private typealias E2EE = PhoneSyncE2EE

    private final class Mac: @unchecked Sendable {
        var facts = WearableFacts(isLocked: false, isGhost: false, ambient: .listening, meeting: .none, elapsed: 0)
        var line: String? = "the words that were said"
        var performed: [(action: WearableAction, date: Date)] = []
        var refusal: WearableRefusal?
        var finalized: [URL] = []
        var muted = 0
        var spans: [WearableDay.Span] = []
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var onTranscribe: () -> Void = {}
    }

    private var tmp: URL!
    private var mac: Mac!
    private var engine: PhoneSyncEngine!
    private var sequence: UInt64 = 0
    private let wifi = PhoneSyncConnectionInfo(localHost: nil, port: 48391)

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("yap-wearable-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        mac = Mac()
        engine = makeEngine()
    }

    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    private func makeEngine() -> PhoneSyncEngine {
        let mac = mac!
        var host = PhoneSyncEngine.Host(readConfig: { Config() }, applyConfig: { _ in })
        host.now = { mac.now }
        host.historyURL = tmp.appendingPathComponent("history.jsonl")
        host.wearables = WearableHost(
            facts: { mac.facts }, words: { (mac.line, 2) },
            perform: { action, date in
                mac.performed.append((action, date))
                return mac.refusal
            },
            mute: { mac.muted += 1 },
            transcribe: { samples in
                mac.onTranscribe()
                return "buy oat milk (\(samples.count))"
            },
            finalize: { mac.finalized.append($0) }, today: { mac.spans }, meetingsRoot: tmp.appendingPathComponent("Meetings"))
        let engine = PhoneSyncEngine(
            host: host, devices: PhoneSyncDeviceStore(url: tmp.appendingPathComponent("devices.json")),
            stateURL: tmp.appendingPathComponent("state.json"),
            diagnosticLog: PhoneSyncDiagnosticLog(url: tmp.appendingPathComponent("iphone.log")),
            telemetry: PhoneResourceTelemetryStore(root: tmp.appendingPathComponent("telemetry")))
        engine.wearables.addresses = { ["100.64.0.1", "10.0.0.2"] }
        return engine
    }

    // MARK: A watch

    /// Seals a request as alo does, and opens the answer. Nil for one that is not sealed.
    private func ask(
        _ token: String, _ method: String, _ target: String, _ body: Data = Data(), on connection: PhoneSyncConnectionInfo? = nil
    ) async throws -> (status: Int, json: [String: Any])? {
        let keys = E2EE.Keys(token: token)
        sequence += 1
        let header = E2EE.Header(
            direction: .toMac, keys: keys, instance: engine.wearables.window.instance, sequence: sequence, timestamp: E2EE.milliseconds(mac.now))
        var context = E2EE.Context(method: method, target: target)
        let envelope = try E2EE.seal(E2EE.Frame(body: body), header: header, context: context, keys: keys)
        context.requestSalt = header.salt
        let parts = target.split(separator: "?", maxSplits: 1).map(String.init)
        let request = PhoneSyncHTTPRequest(
            method: method, path: parts[0], headers: ["authorization": E2EE.Header.authorization(envelope.header)], body: envelope.body,
            query: parts.count > 1 ? parts[1] : nil)
        let answer = await engine.respond(to: request, connection: connection ?? wifi)
        guard answer.contentType == "application/octet-stream" else { return nil }
        let opened = try E2EE.open(E2EE.envelope(inAnswer: answer.body), direction: .toPhone, context: context, keys: keys)
        return (opened.frame.status, (try? JSONSerialization.jsonObject(with: opened.frame.body)) as? [String: Any] ?? [:])
    }

    private func json(_ value: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: value) }

    private func key(_ line: String?) throws -> String { String(try XCTUnwrap(line?.split(separator: ":").last)) }

    private func pair(app: String = "alo") async throws -> String {
        let line = await engine.wearables.beginPairing()
        let answer = try await ask(try key(line), "POST", WearableRoute.pair, json(["name": "Pebble Round 2", "app": app]))
        XCTAssertEqual(answer?.status, 200)
        return try XCTUnwrap(answer?.json["token"] as? String)
    }

    private func act(_ token: String, _ body: [String: Any]) async throws -> (status: Int, json: [String: Any])? {
        try await ask(token, "POST", WearableRoute.action, json(body))
    }

    private func start(_ token: String, _ kind: String) async throws -> String {
        let answer = try await ask(token, "POST", "\(WearableRoute.audioStart)?kind=\(kind)")
        return try XCTUnwrap(answer?.json["id"] as? String)
    }

    private func wav(_ seconds: Int, amplitude: Double = 8000) -> Data {
        var data = PCM16WAVFile.makeHeader(dataBytes: UInt32(seconds * 32_000), sampleRate: 16_000)
        for index in 0..<(seconds * 16_000) {
            withUnsafeBytes(of: Int16(amplitude * sin(Double(index) / 6)).littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    @discardableResult
    private func send(_ token: String, _ id: String, _ sequence: Int, seconds: Int = 1) async throws -> (status: Int, json: [String: Any])? {
        mac.now += Double(seconds)
        return try await ask(token, "POST", "\(WearableRoute.audioChunk)?id=\(id)&seq=\(sequence)", wav(seconds))
    }

    private func finish(_ token: String, _ id: String) async throws -> (status: Int, json: [String: Any])? {
        try await ask(token, "POST", "\(WearableRoute.audioFinish)?id=\(id)")
    }

    private var sessions: [String] { (try? FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("Meetings").path)) ?? [] }
    private var spooled: [String] { (try? FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("wearable-audio").path)) ?? [] }
    private func seconds(_ id: String) throws -> Double {
        let url = tmp.appendingPathComponent("Meetings/\(id)/mic/chunk-0000.wav")
        return Double(try Data(contentsOf: url).count - 44) / 32_000
    }

    // MARK: Pairing

    func testASetupLineIsGoodForOnePairingAndNoLonger() async throws {
        let begun = await engine.wearables.beginPairing()
        let line = try XCTUnwrap(begun)
        XCTAssertTrue(line.hasPrefix("alo1:100.64.0.1,10.0.0.2:48391:"))
        let once = try key(line)
        let paired = try await ask(once, "POST", WearableRoute.pair, json(["name": "Pebble", "app": "alo"]))
        XCTAssertEqual(paired?.json["hosts"] as? [String], ["100.64.0.1", "10.0.0.2"])
        let again = try await ask(once, "POST", WearableRoute.pair, json(["name": "Pebble"]))
        XCTAssertNil(again)
        let late = try key(await engine.wearables.beginPairing())
        mac.now += 301
        let expired = try await ask(late, "POST", WearableRoute.pair, json([:]))
        XCTAssertNil(expired)
        XCTAssertEqual(engine.wearables.store.devices.count, 1)
        // The key pairs. It opens nothing.
        let fresh = try key(await engine.wearables.beginPairing())
        let status = try await ask(fresh, "GET", WearableRoute.status)
        XCTAssertNil(status)
    }

    func testSixDigitsWorkOnlyOverTailscaleAndNotForAGuesser() async throws {
        await engine.wearables.beginPairing()
        let code = try XCTUnwrap(engine.wearables.snapshot().code)
        func post(_ code: String, encrypted: Bool) async -> Int {
            var connection = wifi
            connection.isEncrypted = encrypted
            return await engine.respond(
                to: PhoneSyncHTTPRequest(method: "POST", path: WearableRoute.pairWithCode, body: json(["code": code])), connection: connection).status
        }
        let onWiFi = await post(code, encrypted: false)
        XCTAssertEqual(onWiFi, 403)
        for _ in 0..<5 {
            let wrong = await post("x", encrypted: true)
            XCTAssertEqual(wrong, 403)
        }
        let tooLate = await post(code, encrypted: true)
        XCTAssertEqual(tooLate, 403)
        await engine.wearables.beginPairing()
        let right = await post(try XCTUnwrap(engine.wearables.snapshot().code), encrypted: true)
        XCTAssertEqual(right, 200)
    }

    func testNobodyPairsWhileLocked() async throws {
        let line = await engine.wearables.beginPairing()
        mac.facts.isLocked = true
        let none = await engine.wearables.beginPairing()
        XCTAssertNil(none)
        let answer = try await ask(try key(line), "POST", WearableRoute.pair, json(["name": "Pebble"]))
        XCTAssertEqual(answer?.status, 423)
        XCTAssertTrue(engine.wearables.store.devices.isEmpty)
    }

    func testAnIPhoneGetsASetupLineOnlyOverASealedConnection() async throws {
        let token = try engine.devices.pair(deviceId: "IPHONE", deviceName: "iPhone")
        let plain = await engine.respond(
            to: PhoneSyncHTTPRequest(method: "POST", path: WearableRoute.pairViaPhone, headers: ["authorization": "Bearer \(token)"]), connection: wifi)
        XCTAssertEqual(plain.status, 426)
        var request = PhoneSyncHTTPRequest(method: "POST", path: WearableRoute.pairViaPhone)
        request.openedFor = engine.devices.devices.first
        let sealed = await engine.wearables.respondToPhone(request)
        let line = try XCTUnwrap(JSONSerialization.jsonObject(with: sealed.body) as? [String: String])["setup"]
        let paired = try await ask(try key(line), "POST", WearableRoute.pair, json(["name": "Pebble"]))
        XCTAssertEqual(paired?.status, 200)
        mac.facts.isLocked = true
        let locked = await engine.wearables.respondToPhone(request)
        XCTAssertEqual(locked.status, 423)
    }

    func testAWatchAndAnIPhoneAreNotTakenForEachOther() async throws {
        let watch = try await pair()
        let phone = try engine.devices.pair(deviceId: "IPHONE", deviceName: "iPhone")
        let asWatch = try await ask(phone, "GET", WearableRoute.status)
        XCTAssertNil(asWatch)
        for path in ["/v1/sync", "/v1/remote/status", WearableRoute.pairViaPhone] {
            let head = PhoneSyncHTTPRequest(method: "POST", path: path, headers: ["authorization": "Bearer \(watch)"])
            XCTAssertEqual(engine.refusalBeforeBody(for: head)?.status, 401, path)
        }
        XCTAssertEqual(engine.refusalBeforeBody(for: PhoneSyncHTTPRequest(method: "GET", path: WearableRoute.status))?.status, 401)
        engine.wearables.unpair(try XCTUnwrap(engine.wearables.store.devices.first?.id))
        let gone = try await ask(watch, "GET", WearableRoute.status)
        XCTAssertNil(gone)
    }

    // MARK: What a watch is told

    func testLockedAWatchIsToldThatAndNothingElse() async throws {
        let token = try await pair()
        let open = try await ask(token, "GET", WearableRoute.status)
        XCTAssertEqual(open?.json["line"] as? String, "the words that were said")
        mac.facts.isLocked = true
        let locked = try await ask(token, "GET", WearableRoute.status)
        XCTAssertEqual(locked?.json as NSDictionary?, ["state": "locked"])
    }

    func testNoWordsAndNoAlertWhilePausedOrInGhostMode() async throws {
        let token = try await pair()
        engine.wearables.heard(isName: true)
        let told = try await ask(token, "GET", WearableRoute.status)
        XCTAssertEqual((told?.json["alert"] as? [String: Any])?["kind"] as? String, "name")
        for change in [
            { (facts: inout WearableFacts) in facts.ambient = .paused }, { $0.ambient = .held }, { $0.isGhost = true }, { $0.meeting = .paused },
        ] as [(inout WearableFacts) -> Void] {
            let before = mac.facts
            change(&mac.facts)
            let answer = try await ask(token, "GET", WearableRoute.status)
            XCTAssertNil(answer?.json["line"])
            XCTAssertNil(answer?.json["alert"])
            mac.facts = before
        }
    }

    func testALockFromTheWristHoldsUntilThisMacUndoesIt() async throws {
        let token = try await pair()
        let id = try await start(token, "meeting")
        try await send(token, id, 0)
        let answer = try await act(token, ["action": "lock"])
        XCTAssertEqual(answer?.json["ok"] as? Bool, true)
        XCTAssertEqual(mac.muted, 1)
        XCTAssertTrue(spooled.isEmpty)
        for action in ["resume", "mark", "meetingStart", "ghostOff", "strike"] {
            let refused = try await act(token, ["action": action])
            XCTAssertEqual(refused?.status, 423, action)
        }
        XCTAssertTrue(mac.performed.isEmpty)
        // Another run of Yap.
        engine = makeEngine()
        let after = try await ask(token, "GET", WearableRoute.status)
        XCTAssertEqual(after?.json["state"] as? String, "locked")
        engine.wearables.unlock()
        let unlocked = try await ask(token, "GET", WearableRoute.status)
        XCTAssertEqual(unlocked?.json["state"] as? String, "listening")
    }

    func testADamagedFileLocksAndLetsNobodyIn() async throws {
        let token = try await pair()
        try Data("{".utf8).write(to: tmp.appendingPathComponent("wearables.json"))
        XCTAssertTrue(engine.wearables.store.isLocked)
        let answer = try await ask(token, "GET", WearableRoute.status)
        XCTAssertNil(answer)
        engine.wearables.unlock()
        XCTAssertFalse(engine.wearables.store.isLocked)
    }

    func testWhateverCannotBeReadOfTheSettingsCountsAsLocked() throws {
        let url = tmp.appendingPathComponent("config.json")
        XCTAssertTrue(WearableLock.isLocked(configURL: url), "missing")
        for (text, locked) in [
            ("{", true), ("[]", true), ("{}", true), (#"{"ambientEncryptWithSecureEnclave":true}"#, true),
            (#"{"ambientEncryptWithSecureEnclave":false}"#, false),
            (#"{"ambientEncryptWithSecureEnclave":false,"privacyLockEnabled":true}"#, true),
            (#"{"ambientEncryptWithSecureEnclave":false,"privacyLockEnabled":null}"#, true),
            (#"{"ambientEncryptWithSecureEnclave":false,"privacyLockEnabled":false}"#, false),
        ] {
            try Data(text.utf8).write(to: url)
            XCTAssertEqual(WearableLock.isLocked(configURL: url), locked, text)
        }
    }

    // MARK: Recording

    func testAVoiceNoteComesBackAsWordsAndIsKept() async throws {
        let token = try await pair()
        let id = try await start(token, "note")
        try await send(token, id, 0)
        try await send(token, id, 0)
        try await send(token, id, 1)
        let answer = try await finish(token, id)
        XCTAssertEqual(answer?.json["text"] as? String, "buy oat milk (32000)")
        XCTAssertEqual(try seconds(id), 2)
        let directory = tmp.appendingPathComponent("Meetings/\(id)")
        let draft = try XCTUnwrap(MeetingStore.loadTranscript(in: directory))
        XCTAssertTrue(draft.isAmbient, "so Forget reaches it")
        XCTAssertEqual(MeetingStore.readManifest(in: directory).count, 2)
        XCTAssertEqual(engine.wearables.store.unfinished, [id])
        // Yap is stopped before the finalizer had it.
        engine = makeEngine()
        await engine.wearables.recordings.resume()
        XCTAssertEqual(mac.finalized.map(\.lastPathComponent), [id])
    }

    func testALockInTheMiddleOfARecordingLeavesNothingOfIt() async throws {
        let token = try await pair()
        for kind in ["note", "ambient", "meeting"] {
            mac.facts.isLocked = false
            let id = try await start(token, kind)
            try await send(token, id, 0)
            mac.facts.isLocked = true
            let refused = try await send(token, id, 1)
            XCTAssertEqual(refused?.status, 423)
            XCTAssertTrue(spooled.isEmpty)
            let another = try await ask(token, "POST", "\(WearableRoute.audioStart)?kind=\(kind)")
            XCTAssertEqual(another?.status, 423)
        }
        XCTAssertTrue(sessions.isEmpty)
    }

    func testALockDuringTranscriptionKeepsTheWordsFromTheWatch() async throws {
        let token = try await pair()
        let id = try await start(token, "note")
        try await send(token, id, 0)
        let mac = mac!
        mac.onTranscribe = { mac.facts.isLocked = true }
        let answer = try await finish(token, id)
        XCTAssertEqual(answer?.status, 423)
        XCTAssertNil(answer?.json["text"])
        XCTAssertTrue(sessions.isEmpty && spooled.isEmpty)
    }

    func testGhostModeEndsWhatTakesInTheRoomAndTakesItsReachBack() async throws {
        let token = try await pair()
        let id = try await start(token, "meeting")
        for index in 0..<12 { try await send(token, id, index, seconds: 3) }
        mac.facts.isGhost = true
        let refused = try await send(token, id, 12)
        XCTAssertEqual(refused?.json["error"] as? String, "ghost")
        XCTAssertEqual(try seconds(id), 36 - GhostWindowEngine.reach)
        let note = try await ask(token, "POST", "\(WearableRoute.audioStart)?kind=note")
        XCTAssertEqual(note?.status, 200, "somebody talking to their own watch")
        mac.facts.ambient = .paused
        let muted = try await ask(token, "POST", "\(WearableRoute.audioStart)?kind=note")
        XCTAssertEqual(muted?.json["error"] as? String, "paused")
    }

    func testARecordingThatWasCutShortByYapIsTakenUp() async throws {
        let token = try await pair()
        let id = try await start(token, "meeting")
        try await send(token, id, 0, seconds: 2)
        engine = makeEngine()
        await engine.wearables.recordings.resume()
        XCTAssertEqual(try seconds(id), 2)
        XCTAssertEqual(mac.finalized.map(\.lastPathComponent), [id])
        XCTAssertTrue(spooled.isEmpty)
    }

    func testForeignAudioIsNotTaken() async throws {
        let token = try await pair()
        let id = try await start(token, "note")
        var bad = wav(1)
        bad[24] = 0
        let target = "\(WearableRoute.audioChunk)?id=\(id)&seq=0"
        let answers = [try await ask(token, "POST", target, bad)?.status, try await ask(token, "POST", target, Data([1, 2, 3]))?.status]
        XCTAssertEqual(answers, [400, 400])
        let skipped = try await send(token, id, 5)
        XCTAssertEqual(skipped?.json["error"] as? String, "out_of_order")
        let silent = try await finish(token, id)
        XCTAssertEqual(silent?.json["error"] as? String, "too_short")
    }

    // MARK: Mark and Strike That

    func testAMarkIsPutWhereItWasMade() async throws {
        let token = try await pair()
        let past = mac.now.timeIntervalSince1970 - 3600
        let late = try await act(token, ["action": "mark", "at": past])
        XCTAssertEqual(late?.json["ok"] as? Bool, true)
        XCTAssertEqual(mac.performed.last?.date.timeIntervalSince1970, past)
        let ancient = try await act(token, ["action": "mark", "at": past - 30 * 86_400])
        XCTAssertEqual(ancient?.json["error"] as? String, "nothing_to_mark")
        let id = try await start(token, "ambient")
        try await send(token, id, 0, seconds: 3)
        _ = try await act(token, ["action": "mark", "at": mac.now.timeIntervalSince1970 - 2])
        XCTAssertEqual(mac.performed.count, 1, "it is in the watch's own recording")
        _ = try await finish(token, id)
        XCTAssertEqual(MeetingStore.loadMoments(in: tmp.appendingPathComponent("Meetings/\(id)")).map(\.timestampSeconds), [1])
    }

    func testStrikeThatTakesTheLastMinuteBackEverywhere() async throws {
        let token = try await pair()
        let id = try await start(token, "meeting")
        for index in 0..<23 { try await send(token, id, index, seconds: 4) }
        let struck = try await act(token, ["action": "strike"])
        XCTAssertEqual(struck?.json["ok"] as? Bool, true)
        XCTAssertEqual(mac.performed.last?.action, .strike)
        XCTAssertEqual(mac.performed.last?.date, mac.now - 60)
        try await send(token, id, 23, seconds: 4)
        _ = try await finish(token, id)
        XCTAssertEqual(try seconds(id), 92 - 60 + 4)
        // Just finished, and nothing was made of it yet.
        mac.now += 40
        _ = try await act(token, ["action": "strike"])
        XCTAssertEqual(try seconds(id), 36 - 20)
        let note = try await start(token, "note")
        try await send(token, note, 0)
        _ = try await finish(token, note)
        _ = try await act(token, ["action": "strike"])
        XCTAssertFalse(sessions.contains(note))
        mac.refusal = .declined
        let failed = try await act(token, ["action": "strike"])
        XCTAssertEqual(failed?.json["ok"] as? Bool, false, "never said to be gone when it is not")
    }

    // MARK: alo Ink

    func testInkIsToldTheShapeOfTheDayAndNothingElse() async throws {
        let token = try await pair(app: "face")
        let status = try await ask(token, "GET", WearableRoute.status)
        XCTAssertEqual(status?.status, 403)
        engine.wearables.setStyle(.night)
        let quiet = try await ask(token, "GET", WearableRoute.day)
        mac.facts.isGhost = true
        let ghost = try await ask(token, "GET", WearableRoute.day)
        XCTAssertEqual(quiet?.json as NSDictionary?, ghost?.json as NSDictionary?, "Ghost Mode does not show")
        XCTAssertEqual((quiet?.json["beats"] as? String)?.count, 144)
        mac.facts.isLocked = true
        let locked = try await ask(token, "GET", WearableRoute.day)
        XCTAssertEqual(locked?.json as NSDictionary?, ["style": 2])
    }

    func testTheDayIsDrawnInTenMinutes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        func at(_ minutes: Double) -> Date { midnight + minutes * 60 }
        let beats = Array(WearableDay.beats([
            .init(start: at(-30), end: at(5), isMeeting: false), .init(start: at(60), end: at(85), isMeeting: true),
            .init(start: at(65), end: at(95), isMeeting: false), .init(start: at(600), end: at(900), isMeeting: false),
        ], now: at(610), calendar: calendar))
        XCTAssertEqual(String(beats[0..<12]), "100000222100")
        XCTAssertEqual(beats.lastIndex(of: "1"), 61)
        XCTAssertEqual(beats.filter { $0 != "0" }.count, 7)
    }
}
