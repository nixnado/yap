import CryptoKit
import Foundation

enum PhoneSyncMeetingUpload {
    static let metadataPath = "/v1/meetings/upload"
    static let audioPrefix = "/v1/meetings/audio-upload/"
    static let maxMetadataBytes = 1_500_000
    static let maxChunkBytes = 1024 * 1024
    static let maxAudioBytes = 512 * 1024 * 1024

    static func audioPath(id: String, index: Int) -> String { "\(audioPrefix)\(id)/\(index)" }
    static func audioParts(_ path: String) -> (String, Int)? {
        guard path.hasPrefix(audioPrefix) else { return nil }
        let parts = path.dropFirst(audioPrefix.count).split(separator: "/")
        guard parts.count == 2, let id = PhoneSyncMedia.canonicalID(String(parts[0])), let index = Int(parts[1]), index >= 0 else { return nil }
        return (id.lowercased(), index)
    }
    static func isAudioPath(_ path: String) -> Bool { path.hasPrefix(audioPrefix) }
}

struct PhoneSyncMeetingUploadHost: Sendable {
    var meetingsRoot: URL = MeetingStore.rootDirectory
    var gate: @Sendable () -> PhoneSyncMeetingAudioGate = { PhoneSyncMeetingAudioGate() }
    var onChanged: @MainActor @Sendable () -> Void = {}
}

/// Serialize changes to a session, including the decision to accept its next chunk.
actor PhoneSyncMeetingUploadHandler {
    private let host: PhoneSyncMeetingUploadHost
    private static let receipt = "iphone-sync.json"
    private static let staged = ".iphone-audio.part"
    private struct Receipt: Codable {
        var deviceId: String
        var audioHash: String?
        var audioBytes: Int?
        var summary: String?
        var keyPoints: [String]
        var actionItems: [String]
    }
    private struct Transfer {
        var total: Int
        var hash: String
        var next = 0
        var bytes = 0
        var digest = SHA256()
    }
    private var transfers: [String: Transfer] = [:]

    init(host: PhoneSyncMeetingUploadHost) { self.host = host }

    private func checkAccess() throws {
        guard host.gate().refusal == nil else { throw CancellationError() }
    }

    private static func digest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func respondMetadata(to request: PhoneSyncHTTPRequest, device: PhoneSyncDevice?) async -> PhoneSyncHTTPResponse {
        guard request.method == "POST", let device else { return .error(401, "Unauthorized") }
        guard request.openedFor != nil else { return PhoneSyncEngine.needsEncryption }
        if let refusal = host.gate().refusal { return refusal }
        guard request.body.count <= PhoneSyncMeetingUpload.maxMetadataBytes,
              let meeting = try? JSONDecoder().decode(YapSyncMeeting.self, from: request.body),
              let uuid = UUID(uuidString: meeting.id.hasPrefix("iphone-") ? String(meeting.id.dropFirst(7)) : meeting.id),
              meeting.deviceId == device.deviceId, meeting.source == "iphone", Self.digest(meeting.revision),
              let ended = meeting.endedAt, (0...253402300799).contains(meeting.createdAt),
              (meeting.createdAt...253402300799).contains(ended), (0...31_536_000).contains(meeting.duration),
              meeting.turns.allSatisfy({ $0.start >= 0 && $0.start <= $0.end && $0.end <= 31_536_000 }),
              Set(meeting.turns.map(\.id)).count == meeting.turns.count,
              meeting.marks.allSatisfy({ (0...31_536_000).contains($0) }),
              (meeting.audioHash == nil && meeting.audioBytes == nil) ||
                (meeting.audioHash.map(Self.digest) == true && (1...PhoneSyncMeetingUpload.maxAudioBytes).contains(meeting.audioBytes ?? 0))
        else { return .error(400, "Invalid meeting") }
        do {
            try write(meeting, id: uuid.uuidString.lowercased())
            try checkAccess()
            await host.onChanged()
            return .json(200, ["ok": true])
        } catch { return host.gate().refusal ?? .error(422, "Could not save meeting") }
    }

    private func write(_ meeting: YapSyncMeeting, id: String) throws {
        let dir = MeetingStore.sessionDirectory(id: id, root: host.meetingsRoot)
        try checkAccess()
        let folder = try SessionFolder.create(at: dir)
        guard !MeetingStore.isSessionLocked(dir), !AmbientVault.refusesPlaintext("meeting", in: dir)
        else { throw SessionFolder.Failure.unsafePath }
        if try !folder.names().isEmpty {
            // A paired phone may update only a directory it created, never a Mac recording.
            let previous = try JSONDecoder().decode(Receipt.self, from: folder.read(Self.receipt))
            guard previous.deviceId == meeting.deviceId else { throw SessionFolder.Failure.shared }
        }
        let existing = MeetingStore.loadTranscript(in: dir)
        var segments = meeting.turns.map {
            MeetingSegment(id: $0.id, speakerId: "IPHONE-\($0.speaker)", speakerLabel: $0.speaker,
                           start: $0.start, end: $0.end, text: $0.text, channel: .mic)
        }
        // The iPhone timeline rolls over at 500 turns. Keep earlier lines on a later notes edit.
        if let existing {
            let incoming = Set(segments.map(\.id))
            segments += existing.segments.filter { !incoming.contains($0.id) }
            segments.sort { $0.start < $1.start }
        }
        let speakers = Dictionary(grouping: segments, by: \.speakerId).map { key, values in
            let name = values[0].speakerLabel
            return MeetingSpeaker(
                id: key, displayName: name, isYou: name.caseInsensitiveCompare("You") == .orderedSame,
                totalSpeakingSeconds: values.reduce(0) { $0 + $1.end - $1.start }, turnCount: values.count,
                wordCount: values.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count })
        }.sorted { $0.id < $1.id }
        var metrics = MeetingQualityMetadata()
        metrics.durationSeconds = meeting.duration
        metrics.wordCount = speakers.reduce(0) { $0 + $1.wordCount }
        metrics.speakerCount = speakers.count
        metrics.captureMode = .singleMic
        let iso = ISO8601DateFormatter()
        var doc = MeetingTranscriptDocument(
            id: id, title: meeting.title, createdAt: iso.string(from: Date(timeIntervalSince1970: meeting.createdAt)),
            endedAt: meeting.endedAt.map { iso.string(from: Date(timeIntervalSince1970: $0)) },
            captureMode: .singleMic, speakers: speakers, segments: segments, metrics: metrics, isPinned: existing?.isPinned ?? false)
        doc.sharedBy = "iPhone"
        let receipt = Receipt(deviceId: meeting.deviceId, audioHash: meeting.audioHash, audioBytes: meeting.audioBytes,
                              summary: meeting.summary, keyPoints: meeting.keyPoints, actionItems: meeting.actionItems)
        try checkAccess()
        try folder.write(JSONEncoder().encode(receipt), to: Self.receipt)
        transfers[id] = nil
        try checkAccess()
        try folder.remove(Self.staged)
        // Write the sidecars first so both the summary and the full-text index see the new values.
        try checkAccess()
        try folder.write(Data(meeting.notes.utf8), to: "notes.md")
        let moments = meeting.marks.sorted().map { MeetingMoment(timestampSeconds: $0) }
        try checkAccess()
        try folder.write(JSONEncoder().encode(moments), to: "moments.json")
        try MeetingStore.saveTranscript(doc, in: dir, checkAccess: checkAccess, mayIndex: { [host] in
            host.gate().refusal == nil
        })
    }

    func respondAudio(to request: PhoneSyncHTTPRequest, device: PhoneSyncDevice?) async -> PhoneSyncHTTPResponse {
        guard request.method == "POST", let device else { return .error(401, "Unauthorized") }
        guard request.openedFor != nil else { return PhoneSyncEngine.needsEncryption }
        if let refusal = host.gate().refusal { return refusal }
        guard let (id, index) = PhoneSyncMeetingUpload.audioParts(request.path),
              let hash = request.headers["x-yap-meeting-hash"], Self.digest(hash),
              let total = Int(request.headers["x-yap-meeting-total"] ?? ""), (1...512).contains(total), index < total,
              let bytes = Int(request.headers["x-yap-meeting-bytes"] ?? ""),
              (1...PhoneSyncMeetingUpload.maxAudioBytes).contains(bytes),
              (1...PhoneSyncMeetingUpload.maxChunkBytes).contains(request.body.count)
        else { return .error(400, "Invalid audio chunk") }
        let dir = MeetingStore.sessionDirectory(id: id, root: host.meetingsRoot)
        do {
            let folder = try SessionFolder(dir)
            let receipt = try JSONDecoder().decode(Receipt.self, from: folder.read(Self.receipt))
            guard receipt.deviceId == device.deviceId, receipt.audioHash == hash, receipt.audioBytes == bytes,
                  !MeetingStore.isSessionLocked(dir), !AmbientVault.refusesPlaintext("audio", in: dir),
                  try folder.exists("transcript.json") else { return .error(422, "Invalid audio metadata") }
            if index == 0 {
                try checkAccess()
                try folder.write(Data(), to: Self.staged)
                transfers[id] = Transfer(total: total, hash: hash)
            }
            guard var state = transfers[id], state.next == index, state.total == total, state.hash == hash,
                  state.bytes + request.body.count <= bytes, try folder.size(of: Self.staged) == Int64(state.bytes)
            else { return .error(409, "Restart audio upload") }
            try checkAccess()
            try folder.append(request.body, to: Self.staged, sync: false)
            state.digest.update(data: request.body)
            state.bytes += request.body.count
            state.next += 1
            if state.next == total {
                transfers[id] = nil
                guard state.bytes == bytes, state.digest.finalize().map({ String(format: "%02x", $0) }).joined() == hash else {
                    try folder.remove(Self.staged)
                    return .error(422, "Invalid audio digest")
                }
                try checkAccess()
                try folder.publish(Self.staged, as: "audio.m4a")
                try checkAccess()
                await host.onChanged()
            } else {
                transfers[id] = state
            }
            return host.gate().refusal ?? .json(200, ["ok": true])
        } catch { return host.gate().refusal ?? .error(422, "Could not save audio") }
    }
}
