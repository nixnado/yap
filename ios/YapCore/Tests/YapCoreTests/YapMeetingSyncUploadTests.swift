import CryptoKit
import XCTest
@testable import YapCore

final class YapMeetingSyncUploadTests: XCTestCase {
    private final class Transport: YapSyncTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [YapHTTPRequest] = []
        var requests: [YapHTTPRequest] { lock.withLock { sent } }
        var respond: @Sendable (Int) -> Int = { _ in 200 }

        func send(_ request: YapHTTPRequest, to endpoint: YapSyncEndpoint, timeout: TimeInterval) async throws -> YapHTTPResponse {
            let count = lock.withLock { sent.append(request); return sent.count }
            return YapHTTPResponse(status: respond(count))
        }
    }

    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let mac = UUID()
    private let wire = Transport()
    private var store: YapSharedStore!
    private var session: YapMeetingSession!
    private var turns: [YapTranscriptTurn]!
    private var audio: YapMeetingAudioStore!
    private let data = Data(repeating: 7, count: YapMeetingSyncUpload.chunkBytes + 5)

    override func setUpWithError() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        store = YapSharedStore(customContainerURL: root, customDefaults: defaults, enableDarwinNotifications: false)
        XCTAssertTrue(store.saveSettings(YapSettings(privacyLockEnabled: false)))
        session = YapMeetingSession(title: "Test", startedAt: start, endedAt: start.addingTimeInterval(30),
                                    isActive: false, notes: "Notes")
        store.saveMeetings([session])
        turns = [
            .init(speaker: "Speaker 1", text: "Milestone", timestamp: start.addingTimeInterval(2),
                  source: .meeting, sessionId: session.id, soundTags: [.focus]),
            .init(speaker: "You", text: "I will make a list.", timestamp: start.addingTimeInterval(23),
                  source: .meeting, sessionId: session.id, soundTags: [.actionItem]),
            .init(speaker: "Other", text: "Foreign", timestamp: start, source: .meeting, sessionId: session.id, origin: .mac)
        ]
        store.saveTurns(turns)
        store.appendBookmark(.init(timestamp: start, source: .meeting, sessionId: session.id, offsetSeconds: 4))
        audio = YapMeetingAudioStore(directory: root, protector: .init(protect: { _ in }, isProtected: { _ in true }))
        try data.write(to: audio.audioURL(for: session.id))
        let timeline = YapMeetingAudioTimeline(segments: [
            .init(startedAt: start, audioOffset: 0, duration: 10),
            .init(startedAt: start.addingTimeInterval(20), audioOffset: 10, duration: 10)
        ])
        try JSONEncoder().encode(timeline).write(to: audio.timelineURL(for: session.id))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func upload(_ id: UUID? = nil, excluding: Set<UUID> = []) async -> YapMeetingSyncUpload.Result {
        let uploader = YapMeetingSyncUpload(store: store, transport: wire, versions: .init(gate: .lenient),
                                            audio: { [audio] in audio?.stored(for: $0) })
        return await uploader.run(macID: id ?? mac, deviceId: "phone", endpoint: .init(host: "test"),
                                  token: UUID().uuidString, excluding: excluding)
    }

    private func meeting(_ index: Int) throws -> YapSyncMeeting {
        let request = try XCTUnwrap(wire.requests.dropFirst(index).first)
        XCTAssertEqual(request.path, "/v1/meetings/upload")
        return try JSONDecoder().decode(YapSyncMeeting.self, from: request.body)
    }

    func testPayloadAndAudioFraming() async throws {
        let result = await upload()
        XCTAssertEqual(result, .done)
        let item = try meeting(0)
        XCTAssertEqual(item.id, session.id.uuidString.lowercased())
        XCTAssertEqual(item.title, session.title)
        XCTAssertEqual(item.notes, session.notes)
        XCTAssertEqual(item.duration, 20)
        XCTAssertEqual(item.turns.map(\.start), [2, 13])
        XCTAssertEqual(item.turns.map(\.end), [13, 20])
        XCTAssertEqual(item.turns.map(\.speaker), ["Speaker 1", "You"])
        XCTAssertEqual(item.marks, [4])
        XCTAssertNotNil(item.summary)
        XCTAssertEqual(item.keyPoints, ["Milestone"])
        XCTAssertEqual(item.actionItems, ["I will make a list."])
        XCTAssertEqual(item.revision.count, 64)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(item.audioHash, hash)
        XCTAssertEqual(item.audioBytes, data.count)
        let chunks = wire.requests.dropFirst()
        XCTAssertEqual(chunks.map(\.body.count), [YapMeetingSyncUpload.chunkBytes, 5])
        XCTAssertEqual(chunks.reduce(Data()) { $0 + $1.body }, data)
        for (index, request) in chunks.enumerated() {
            XCTAssertEqual(request.path, "/v1/meetings/audio-upload/\(item.id)/\(index)")
            XCTAssertEqual(request.headers["x-yap-meeting-total"], "2")
            XCTAssertEqual(request.headers["x-yap-meeting-bytes"], String(data.count))
            XCTAssertEqual(request.headers["x-yap-meeting-hash"], hash)
        }
    }

    func testChangesAreIndependentAndEachMacHasItsOwnCursor() async throws {
        _ = await upload()
        _ = await upload()
        XCTAssertEqual(wire.requests.count, 3)
        turns[0].speaker = "A"
        store.saveTurns(turns)
        _ = await upload()
        session.notes = "Updated"
        store.saveMeetings([session])
        _ = await upload()
        session.rename(to: "New")
        store.saveMeetings([session])
        _ = await upload()
        XCTAssertEqual(wire.requests.count, 6)
        let items = try [0, 3, 4, 5].map(meeting)
        XCTAssertEqual(Set(items.map(\.revision)).count, 4)
        XCTAssertEqual(Set(items.map(\.audioHash)).count, 1)
        _ = await upload(UUID())
        XCTAssertEqual(wire.requests.count, 9)
        try Data([1, 2]).write(to: audio.audioURL(for: session.id))
        _ = await upload()
        XCTAssertEqual(wire.requests.count, 11)
        XCTAssertEqual(try meeting(9).revision, items.last?.revision)
        XCTAssertNotEqual(try meeting(9).audioHash, items.last?.audioHash)
    }

    func testRecordingUnfinishedAndSharedMeetingsStayHere() async {
        _ = await upload(excluding: [session.id])
        session.isActive = true
        store.saveMeetings([session])
        _ = await upload()
        session.isActive = false
        session.sharedBy = "Peer"
        store.saveMeetings([session])
        _ = await upload()
        session.sharedBy = nil
        session.endedAt = nil
        store.saveMeetings([session])
        _ = await upload()
        XCTAssertTrue(wire.requests.isEmpty)
    }

    func testCatalogEchoKeepsOnlyLocalEntry() {
        let echo = YapVibesMeeting(id: session.id.uuidString.lowercased(), title: "Copy", createdAt: "")
        let entries = YapMeetingLibrary.entries(sessions: [session], vibes: [echo], turns: turns)
        XCTAssertEqual(entries.map(\.id), [YapMeetingLibrary.localID(session.id)])
    }

    func testOldMacAndInterruptedAudioStayPending() async {
        wire.respond = { _ in 404 }
        let first = await upload()
        XCTAssertEqual(first, .unsupported)
        wire.respond = { $0 == 3 ? 404 : 200 }
        let second = await upload()
        XCTAssertEqual(second, .unsupported)
        XCTAssertTrue(store.loadMeetingUploadCursors().isEmpty)
        XCTAssertEqual(wire.requests.count, 3)
    }

    func testUnreadableSettingsFailClosed() async throws {
        try Data("damaged".utf8).write(to: root.appendingPathComponent("yap.shared.settings.v1.json"))
        let result = await upload()
        XCTAssertEqual(result, .interrupted)
        XCTAssertTrue(wire.requests.isEmpty)
        XCTAssertTrue(store.loadMeetingUploadCursors().isEmpty)
    }

    func testTranscriptOnlyAndRemovedMark() async throws {
        audio.remove(meeting: session.id)
        _ = await upload()
        let item = try meeting(0)
        XCTAssertNil(item.audioHash)
        XCTAssertNil(item.audioBytes)
        XCTAssertEqual(item.duration, 30)
        store.clearBookmarks()
        _ = await upload()
        let edit = try meeting(1)
        XCTAssertNotEqual(item.revision, edit.revision)
        XCTAssertTrue(edit.marks.isEmpty)
        XCTAssertEqual(wire.requests.count, 2)
    }

    func testLockOnDiskStopsBeforeMetadataAndAfterFirstChunk() async {
        XCTAssertTrue(store.saveSettings(.init(privacyLockEnabled: true)))
        _ = await upload()
        XCTAssertTrue(wire.requests.isEmpty)
        XCTAssertTrue(store.saveSettings(.init(privacyLockEnabled: false), explicitUnlock: true))
        wire.respond = { [store] count in
            if count == 2 { _ = store?.saveSettings(.init(privacyLockEnabled: true)) }
            return 200
        }
        let result = await upload()
        XCTAssertEqual(result, .interrupted)
        XCTAssertEqual(wire.requests.count, 2)
        XCTAssertTrue(store.loadMeetingUploadCursors().isEmpty)
    }
}
