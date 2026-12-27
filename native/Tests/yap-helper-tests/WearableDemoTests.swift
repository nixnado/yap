import XCTest

@testable import yap_helper

/// Not a test: the real server on made-up data, for alo in the Pebble emulator. Skipped unless it is asked for.
///
///     YAP_WEARABLE_DEMO=/tmp/alo swift test --package-path native --filter WearableDemoTests
///
/// It writes the setup line to `setup` in that folder, and reads `state.json` there twice a second:
/// {"ambient", "meeting", "ghost", "locked", "line", "style", "alert", "unlock", "offline", "stop"}. What it was asked for is in
/// `asked`. With `YAP_WEARABLE_ASR=1` the installed Yap transcribes, in that folder as its home.
final class WearableDemoTests: XCTestCase {
    private final class Mac: @unchecked Sendable {
        var facts = WearableFacts(isLocked: false, isGhost: false, ambient: .listening, meeting: .none, elapsed: 0)
        var line = "Let’s move the launch to Thursday, then."
        var marks = 0
        var asked: [String] = []
        var spans: [WearableDay.Span] = []
    }

    func testServeUntilStopped() async throws {
        guard let path = ProcessInfo.processInfo.environment["YAP_WEARABLE_DEMO"] else { throw XCTSkip("asked for with YAP_WEARABLE_DEMO") }
        let folder = URL(fileURLWithPath: path, isDirectory: true), mac = Mac()
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Late enough in the day for alo Ink to have something to paint.
        let midnight = Calendar.current.startOfDay(for: Date()), ahead = (midnight + 17.7 * 3600).timeIntervalSinceNow
        for (from, to, isMeeting) in [(7.5, 8.2, false), (9.0, 10.5, true), (11.2, 12.8, false), (14.0, 15.0, true), (16.5, 19.0, false)] {
            mac.spans.append(.init(start: midnight + from * 3600, end: midnight + to * 3600, isMeeting: isMeeting))
        }
        var host = PhoneSyncEngine.Host(readConfig: { Config() }, applyConfig: { _ in })
        host.now = { Date() + ahead }
        host.historyURL = folder.appendingPathComponent("history.jsonl")
        host.wearables = WearableHost(
            facts: { mac.facts }, words: { (mac.line, mac.marks) },
            perform: { action, date in
                mac.asked.append("\(action.rawValue) \(Int((date.timeIntervalSinceNow - ahead).rounded()))")
                switch action {
                case .mark: mac.marks += 1
                case .pause: mac.facts.ambient = .paused
                case .resume: mac.facts.ambient = .listening
                case .meetingStart: (mac.facts.meeting, mac.facts.elapsed) = (.recording, 0)
                case .meetingStop: mac.facts.meeting = .none
                case .ghostOn: mac.facts.isGhost = true
                case .ghostOff: mac.facts.isGhost = false
                case .strike: mac.line = ""
                case .lock: break
                }
                return nil
            },
            mute: { mac.asked.append("mute") },
            transcribe: { samples in try Self.transcribe(samples, home: folder) },
            finalize: { mac.asked.append("finalize \(WearableDemoTests.seconds($0))") },
            today: { mac.spans }, meetingsRoot: folder.appendingPathComponent("Meetings"))
        let engine = PhoneSyncEngine(
            host: host, devices: PhoneSyncDeviceStore(url: folder.appendingPathComponent("devices.json")),
            stateURL: folder.appendingPathComponent("sync.json"),
            diagnosticLog: PhoneSyncDiagnosticLog(url: folder.appendingPathComponent("iphone.log")),
            telemetry: PhoneResourceTelemetryStore(root: folder.appendingPathComponent("telemetry")))
        engine.wearables.addresses = { ["127.0.0.1"] }
        // The same one when it comes back, or nobody would find it.
        let server = YapPhoneSyncServer(engine: engine, preferredPort: 48_731, advertise: false, peerToPeer: false)
        server.start()
        defer { server.stop() }
        while server.status.port == nil { try await Task.sleep(for: .milliseconds(20)) }
        engine.wearables.port = try XCTUnwrap(server.status.port)

        for _ in 0..<(20 * 60 * 2) {
            if !FileManager.default.fileExists(atPath: folder.appendingPathComponent("setup").path) {
                let line = await engine.wearables.beginPairing()
                try Data((line ?? "").utf8).write(to: folder.appendingPathComponent("setup"), options: .atomic)
            }
            let url = folder.appendingPathComponent("state.json")
            if let data = try? Data(contentsOf: url), let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                try? FileManager.default.removeItem(at: url)
                if state["stop"] != nil { return }
                if let value = state["ambient"] as? String { mac.facts.ambient = try XCTUnwrap(WearableAmbient(rawValue: value)) }
                if let value = state["meeting"] as? String { mac.facts.meeting = try XCTUnwrap(WearableMeeting(rawValue: value)) }
                if let value = state["ghost"] as? Bool { mac.facts.isGhost = value }
                if let value = state["locked"] as? Bool { mac.facts.isLocked = value }
                if let value = state["line"] as? String { mac.line = value }
                if let value = state["offline"] as? Bool { value ? server.stop() : server.start() }
                if state["alert"] != nil { engine.wearables.heard(isName: true) }
                if state["unlock"] != nil { engine.wearables.unlock() }
                if let value = state["style"] as? Int { engine.wearables.setStyle(try XCTUnwrap(WearableFaceStyle(rawValue: value))) }
            }
            let spooled = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("wearable-audio").path)) ?? []
            let said = (mac.asked + ["spooled \(spooled.count)", "locked \(engine.wearables.store.isLocked)"]).joined(separator: "\n")
            try Data(said.utf8).write(to: folder.appendingPathComponent("asked"), options: .atomic)
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    private static func seconds(_ directory: URL) -> Int {
        ((try? Data(contentsOf: directory.appendingPathComponent("mic/chunk-0000.wav")).count) ?? 0) / 32_000
    }

    private static func transcribe(_ samples: [Float], home: URL) throws -> String {
        guard ProcessInfo.processInfo.environment["YAP_WEARABLE_ASR"] == "1" else { return "Remember to book the train to Pune on Friday." }
        let url = home.appendingPathComponent("take.wav"), file = try PCM16WAVFile(creating: url)
        try file.append(floats: samples)
        file.close()
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/Applications/Yap.app/Contents/MacOS/Yap")
        process.arguments = ["transcribe", url.path]
        process.environment = ["YAP_HOME_DIR": home.path, "HOME": NSHomeDirectory(), "LLVM_PROFILE_FILE": "/dev/null"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let answer = output.fileHandleForReading.readDataToEndOfFile()
        return (try JSONSerialization.jsonObject(with: answer) as? [String: Any])?["text"] as? String ?? ""
    }
}
