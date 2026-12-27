import CryptoKit
import XCTest
@testable import yap_helper

final class PhoneSyncMeetingUploadTests: XCTestCase {
    private typealias E2EE = PhoneSyncE2EE
    private typealias Route = PhoneSyncMeetingUpload
    private let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var root: URL { tmp.appendingPathComponent("meetings", isDirectory: true) }
    private let id = UUID().uuidString.lowercased()
    private var dir: URL { MeetingStore.sessionDirectory(id: id, root: root) }
    private let audio = Data([1, 2, 3, 4, 5])
    private var audioHash: String { SHA256.hash(data: audio).map { String(format: "%02x", $0) }.joined() }
    private var engine: PhoneSyncEngine!
    private var keys: E2EE.Keys!
    private let muted = PhoneSyncLiveFlag(false)
    private let vault = PhoneSyncLiveFlag(false)
    private var index: MeetingSearchIndex!

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        index = MeetingSearchIndex(index: YapGlobalSearchIndex(databaseURL: tmp.appendingPathComponent("index.db"), sessionsRoot: root))
        MeetingSearchIndex.testIndex = (root, index)
        var host = PhoneSyncEngine.Host(readConfig: { Config() }, applyConfig: { _ in })
        host.meetingUpload = PhoneSyncMeetingUploadHost(meetingsRoot: root, gate: { [vault, muted] in
            .init(vaultLocked: vault.isOn, privacyLocked: muted.isOn)
        })
        engine = PhoneSyncEngine(
            host: host, devices: PhoneSyncDeviceStore(url: tmp.appendingPathComponent("devices.json")),
            stateURL: tmp.appendingPathComponent("state.json"),
            diagnosticLog: PhoneSyncDiagnosticLog(url: tmp.appendingPathComponent("iphone.log")),
            telemetry: PhoneResourceTelemetryStore(root: tmp.appendingPathComponent("telemetry")))
        keys = try E2EE.Keys(token: engine.devices.pair(deviceId: "phone", deviceName: "iPhone"))
    }

    override func tearDownWithError() throws {
        MeetingSearchIndex.testIndex = nil
        index?.close()
        try? FileManager.default.removeItem(at: tmp)
    }

    private var meeting: YapSyncMeeting {
        YapSyncMeeting(
            id: "iphone-" + id, title: "Test", createdAt: 1_700_000_000, endedAt: 1_700_000_030, duration: 30,
            source: "iphone", deviceId: "phone", revision: String(repeating: "a", count: 64),
            notes: "Tangerine", summary: "Overview", keyPoints: ["Topic"], actionItems: ["Follow up"],
            turns: [.init(id: "first", speaker: "Speaker 1", text: "Orchid", start: 2, end: 5)],
            marks: [3], audioHash: audioHash, audioBytes: audio.count)
    }

    private func post(_ path: String, _ body: Data, headers: [String: String] = [:], expecting status: Int = 200,
                      file: StaticString = #filePath, line: UInt = #line) async throws {
        let header = E2EE.Header(direction: .toMac, keys: keys, instance: engine.sealedWindow.instance,
                                 sequence: 1, timestamp: E2EE.milliseconds(Date()))
        var context = E2EE.Context(method: "POST", target: path)
        let sealed = try E2EE.seal(.init(headers: headers, body: body), header: header, context: context, keys: keys)
        context.requestSalt = header.salt
        let request = PhoneSyncHTTPRequest(method: "POST", path: path,
            headers: ["authorization": E2EE.Header.authorization(sealed.header)], body: sealed.body)
        XCTAssertNil(engine.refusalBeforeBody(for: request))
        let answer = await engine.respond(to: request, connection: .init(localHost: "192.168.1.2", port: 48391))
        let result = try E2EE.open(E2EE.envelope(inAnswer: answer.body), direction: .toPhone, context: context, keys: keys)
        XCTAssertEqual(result.frame.status, status, file: file, line: line)
    }

    private func chunk(_ data: Data, index: Int, status: Int = 200) async throws {
        try await post(Route.audioPath(id: id.uppercased(), index: index), data,
                       headers: ["x-yap-meeting-total": "2", "x-yap-meeting-bytes": String(audio.count),
                                 "x-yap-meeting-hash": audioHash], expecting: status)
    }

    func testSealedUploadAndEditUpdateOneSearchableSession() async throws {
        try await post(Route.metadataPath, JSONEncoder().encode(meeting))
        try await chunk(audio.prefix(3), index: 0)
        let file = dir.appendingPathComponent("audio.m4a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try await chunk(audio.suffix(2), index: 1)
        XCTAssertEqual(try Data(contentsOf: file), audio)
        let list = MeetingStore.listSessions(root: root)
        XCTAssertEqual(list.map(\.id), [id])
        XCTAssertEqual(list.first?.momentCount, 1)
        XCTAssertEqual(list.first?.status, .completed)
        XCTAssertEqual(MeetingStore.loadMoments(in: dir).map(\.timestampSeconds), [3])
        XCTAssertEqual(MeetingStore.loadNotes(in: dir), "Tangerine")
        XCTAssertEqual(index.search(query: "Orchid"), [id])
        XCTAssertEqual(index.search(query: "Tangerine"), [id])
        var edit = meeting
        edit.id = id
        edit.title = "Renamed"
        edit.turns[0].speaker = "Alex"
        edit.notes = "Pear"
        edit.marks = []
        edit.revision = String(repeating: "b", count: 64)
        try await post(Route.metadataPath, JSONEncoder().encode(edit))
        XCTAssertEqual(MeetingStore.listSessions(root: root).map(\.title), ["Renamed"])
        XCTAssertEqual(MeetingStore.loadNotes(in: dir), "Pear")
        XCTAssertTrue(MeetingStore.loadMoments(in: dir).isEmpty)
        let doc = try XCTUnwrap(MeetingStore.loadTranscript(in: dir))
        XCTAssertEqual(doc.segments.first?.speakerLabel, "Alex")
        XCTAssertEqual(doc.speakers.first?.displayName, "Alex")
        XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent("transcript.md"), encoding: .utf8).contains("Alex"))
        XCTAssertEqual(index.search(query: "Pear"), [id])
        XCTAssertTrue(index.search(query: "Tangerine").isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), audio)
    }

    func testRejectsInvalidMetadataChunksAndBadDigest() async throws {
        var invalid = meeting
        invalid.id = "../bad"
        try await post(Route.metadataPath, JSONEncoder().encode(invalid), expecting: 400)
        invalid = meeting
        invalid.deviceId = "other"
        try await post(Route.metadataPath, JSONEncoder().encode(invalid), expecting: 400)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        try await post(Route.metadataPath, JSONEncoder().encode(meeting))
        try await chunk(Data(repeating: 1, count: Route.maxChunkBytes + 1), index: 0, status: 413)
        try await chunk(audio, index: 2, status: 400)
        try await chunk(audio.suffix(2), index: 1, status: 409)
        try await chunk(audio.prefix(3), index: 0)
        try await chunk(Data([0, 0]), index: 1, status: 422)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("audio.m4a").path))
        try await chunk(audio.prefix(3), index: 0)
        try await chunk(audio.suffix(2), index: 1)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("audio.m4a")), audio)
    }

    func testLockAndVaultBlockMetadataAndAudio() async throws {
        for flag in [muted, vault] {
            flag.set(true)
            try await post(Route.metadataPath, JSONEncoder().encode(meeting), expecting: 403)
            try await chunk(audio.prefix(3), index: 0, status: 403)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
            XCTAssertTrue(index.search(query: "Orchid").isEmpty)
            flag.set(false)
        }
        try await post(Route.metadataPath, JSONEncoder().encode(meeting))
        try await chunk(audio.prefix(3), index: 0)
        muted.set(true)
        try await chunk(audio.suffix(2), index: 1, status: 403)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("audio.m4a").path))
    }

    func testDoesNotOverwriteAMacRecording() async throws {
        _ = try MeetingStore.createSession(id: id, title: "Local", captureMode: .singleMic, languageMode: .auto, root: root)
        try await post(Route.metadataPath, JSONEncoder().encode(meeting), expecting: 422)
        XCTAssertNil(MeetingStore.loadTranscript(in: dir))
    }
}
