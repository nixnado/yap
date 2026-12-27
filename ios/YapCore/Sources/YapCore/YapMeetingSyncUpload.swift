import CryptoKit
import Foundation

/// Acknowledged by one pairing. The file stamp lets ordinary syncs skip hashing hours of audio.
public struct YapMeetingSyncCursor: Codable, Equatable, Sendable {
    public var revision: String
    public var audioHash: String?
    public var audioBytes: Int?
    public var modified: Double?
}

public struct YapMeetingSyncUpload: Sendable {
    // Stay below PhoneSync's 2 MiB limit, including the sealed frame.
    public static let chunkBytes = 1024 * 1024
    private let store: YapSharedStore
    private let transport: YapSyncTransport
    private let versions: YapMacVersionCheck
    private let audio: @Sendable (UUID) -> (url: URL, timeline: YapMeetingAudioTimeline)?

    public init(
        store: YapSharedStore, transport: YapSyncTransport, versions: YapMacVersionCheck,
        audio: @escaping @Sendable (UUID) -> (url: URL, timeline: YapMeetingAudioTimeline)?
    ) {
        self.store = store
        self.transport = transport
        self.versions = versions
        self.audio = audio
    }

    private func check() throws {
        try Task.checkCancellation()
        guard !store.loadPrivacyLockEnabled() else { throw YapMacMeetingFailure.privacyLocked }
    }

    public static func build(
        session: YapMeetingSession, turns: [YapTranscriptTurn], bookmarks: [YapMomentBookmark],
        deviceId: String, timeline: YapMeetingAudioTimeline?
    ) throws -> YapSyncMeeting? {
        guard !session.isActive, session.sharedBy == nil, let end = session.endedAt else { return nil }
        let local = turns.filter { $0.sessionId == session.id && $0.source == .meeting && $0.origin == nil }
            .sorted { $0.timestamp == $1.timestamp ? $0.id.uuidString < $1.id.uuidString : $0.timestamp < $1.timestamp }
        let duration = timeline?.duration ?? max(0, end.timeIntervalSince(session.startedAt))
        func offset(_ date: Date) -> Double {
            timeline?.audioTime(for: date) ?? min(duration, max(0, date.timeIntervalSince(session.startedAt)))
        }
        let lines = local.enumerated().map { index, turn in
            YapSyncMeeting.Turn(
                id: turn.id.uuidString.lowercased(), speaker: turn.speaker, text: turn.text,
                start: offset(turn.timestamp), end: index + 1 < local.count ? offset(local[index + 1].timestamp) : duration)
        }
        var seen = Set<String>()
        let brief = YapMeetingLibrary.brief(
            meetingID: YapMeetingLibrary.localID(session.id), vibes: nil, turns: local, duration: duration,
            speakers: local.map(\.speaker).filter { seen.insert($0).inserted })
        let marks = bookmarks.filter { $0.sessionId == session.id && $0.source == .meeting }
            .map(\.offsetSeconds).filter { $0.isFinite && $0 >= 0 }.sorted()
        var meeting = YapSyncMeeting(
            id: session.id.uuidString.lowercased(), title: session.title,
            createdAt: session.startedAt.timeIntervalSince1970, endedAt: end.timeIntervalSince1970,
            duration: duration, deviceId: deviceId, revision: "", notes: session.notes,
            summary: brief.summary, keyPoints: brief.keyPoints, actionItems: brief.actions.map(\.text),
            turns: lines, marks: marks)
        // Hash canonical metadata before attaching the independently tracked recording.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        meeting.revision = SHA256.hash(data: try encoder.encode(meeting)).map { String(format: "%02x", $0) }.joined()
        return meeting
    }

    private func digest(_ url: URL, bytes: Int) throws -> String {
        try check()
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        var remaining = bytes
        while remaining > 0 {
            try check()
            guard let data = try file.read(upToCount: min(Self.chunkBytes, remaining)), !data.isEmpty
            else { throw YapMacMeetingFailure.changed }
            hash.update(data: data)
            remaining -= data.count
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public enum Result: Equatable, Sendable {
        case done, unsupported, interrupted
    }

    /// Called only after a successful sync, using its verified primary and sealed transport.
    public func run(
        macID: UUID, deviceId: String, endpoint: YapSyncEndpoint, token: String,
        excluding: Set<UUID> = [], settleTime: TimeInterval = 0
    ) async -> Result {
        func post(_ path: String, _ body: Data, headers: [String: String] = [:]) async throws -> Bool {
            try check()
            var request = YapHTTPRequest(method: "POST", path: path, headers: headers, body: body)
            request.headers["Authorization"] = "Bearer \(token)"
            let answer = try await versions.send(
                request, to: endpoint, token: token, over: transport, timeout: 20,
                connectTimeout: YapComputeTiming.connectTimeout, mayGo: check)
            try check()
            if answer.status == 404 || answer.status == 405 { return false }
            if [400, 413, 422].contains(answer.status) { throw YapMacMeetingFailure.unreadable }
            guard answer.status == 200 else { throw YapMacMeetingFailure.unreachable }
            return true
        }

        do {
            try check()
            var sessions = store.loadMeetings().filter {
                !$0.isActive && $0.endedAt != nil && $0.sharedBy == nil && !excluding.contains($0.id)
            }
            guard !sessions.isEmpty else { return .done }
            try check()
            // Wait out the Ghost Mode window even for a meeting without a final turn.
            // Re-read the library afterwards so a strike or deletion during the wait wins.
            if settleTime > 0, let latest = sessions.compactMap(\.endedAt).max() {
                let wait = latest.timeIntervalSinceNow + settleTime
                if wait > 0 && wait <= settleTime + 1 {
                    try await Task.sleep(for: .seconds(wait))
                    try check()
                    let original = Set(sessions.map(\.id))
                    sessions = store.loadMeetings().filter { original.contains($0.id) && !$0.isActive && $0.sharedBy == nil }
                }
            }
            let turns = Dictionary(grouping: store.loadTurns(), by: \.sessionId)
            try check()
            let marks = Dictionary(grouping: store.loadBookmarks(), by: \.sessionId)
            var cursors = store.loadMeetingUploadCursors()[macID.uuidString] ?? [:]
            for session in sessions {
                try check()
                guard let end = session.endedAt, end.timeIntervalSinceNow + settleTime <= 0 else { continue }
                do {
                    let recording = audio(session.id)
                    guard var meeting = try Self.build(
                        session: session, turns: turns[session.id] ?? [], bookmarks: marks[session.id] ?? [],
                        deviceId: deviceId, timeline: recording?.timeline) else { continue }
                    let previous = cursors[meeting.id]
                    var next = YapMeetingSyncCursor(revision: meeting.revision, audioHash: previous?.audioHash)
                    if let url = recording?.url {
                        try check()
                        let attrs = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
                        if attrs.isRegularFile == true, let size = attrs.fileSize, (1...512 * Self.chunkBytes).contains(size) {
                            next.modified = attrs.contentModificationDate?.timeIntervalSince1970
                            next.audioBytes = size
                            if next.modified == nil || next.modified != previous?.modified || size != previous?.audioBytes {
                                next.audioHash = try digest(url, bytes: size)
                            }
                            meeting.audioHash = next.audioHash
                            meeting.audioBytes = size
                        }
                    }
                    let needsAudio = meeting.audioHash != nil && meeting.audioHash != previous?.audioHash
                    if previous?.revision != meeting.revision || needsAudio {
                        let body = try JSONEncoder().encode(meeting)
                        guard body.count <= 1_500_000 else { continue }
                        guard try await post(YapSyncMeetingUpload.metadataPath, body) else { return .unsupported }
                    }
                    if needsAudio, let url = recording?.url, let bytes = meeting.audioBytes, let hash = meeting.audioHash {
                        try check()
                        let file = try FileHandle(forReadingFrom: url)
                        defer { try? file.close() }
                        let total = (bytes + Self.chunkBytes - 1) / Self.chunkBytes
                        let headers = ["x-yap-meeting-total": String(total), "x-yap-meeting-bytes": String(bytes),
                                       "x-yap-meeting-hash": hash]
                        for index in 0..<total {
                            try check()
                            let count = min(Self.chunkBytes, bytes - index * Self.chunkBytes)
                            guard let data = try file.read(upToCount: count), data.count == count else { return .interrupted }
                            let path = YapSyncMeetingUpload.audioPath(id: meeting.id, index: index)
                            guard try await post(path, data, headers: headers) else { return .unsupported }
                        }
                    }
                    try check()
                    if next != previous {
                        cursors[meeting.id] = next
                        store.saveMeetingUploadCursors(cursors, for: macID)
                    }
                } catch YapMacMeetingFailure.unreadable {
                    // A rejected session must not block other meetings on every subsequent sync.
                    continue
                } catch is CocoaError {
                    // A local recording was removed or evicted while this pass was running.
                    continue
                }
            }
            return .done
        } catch { return .interrupted }
    }
}
