import CryptoKit
import Foundation

enum PhoneSyncMeetingUpload {
    static let metadataPath = "/v1/meetings/upload"
    static let audioPrefix = "/v1/meetings/audio-upload/"
    static let maxMetadataBytes = 1_500_000
    static let maxChunkBytes = 8 * 1024 * 1024
    static let maxAudioBytes = 512 * 1024 * 1024

    static func audioPath(id: String, index: Int) -> String { "\(audioPrefix)\(id)/\(index)" }
    static func audioParts(_ path: String) -> (String, Int)? {
        guard path.hasPrefix(audioPrefix) else { return nil }
        let parts = path.dropFirst(audioPrefix.count).split(separator: "/")
        guard parts.count == 2, let id = PhoneSyncMedia.canonicalID(String(parts[0])), let index = Int(parts[1]), index >= 0 else { return nil }
        return (id, index)
    }
    static func isAudioPath(_ path: String) -> Bool { audioParts(path) != nil }
}

final class PhoneSyncMeetingUploadHandler: @unchecked Sendable {
    private let host: PhoneSyncMeetingUploadHost
    private let queue = DispatchQueue(label: "yap.phone-sync.meeting-upload", qos: .utility)

    init(host: PhoneSyncMeetingUploadHost) { self.host = host }

    func ingest(_ meeting: YapSyncMeeting) async -> Bool {
        guard meeting.source.lowercased() == "iphone", let id = PhoneSyncMedia.canonicalID(Self.macID(meeting.id)), meeting.revision.count == 64,
              (await host.gate()).refusal == nil else { return false }
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.write(meeting, macID: id)) }
        }
    }

    func respondMetadata(to request: PhoneSyncHTTPRequest, device: PhoneSyncDevice?) async -> PhoneSyncHTTPResponse {
        guard request.method == "POST", device != nil else { return .error(401, "Unauthorized") }
        guard request.openedFor != nil else { return PhoneSyncEngine.needsEncryption }
        guard request.body.count <= PhoneSyncMeetingUpload.maxMetadataBytes,
              let meeting = try? JSONDecoder().decode(YapSyncMeeting.self, from: request.body),
              let id = PhoneSyncMedia.canonicalID(Self.macID(meeting.id)), meeting.source.lowercased() == "iphone",
              meeting.revision.count == 64 else { return .error(400, "Invalid meeting") }
        guard let refusal = await host.gate().refusal else {
            let result = await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: self.write(meeting, macID: id)) }
            }
            if result { await host.onChanged() }
            if let refusal = await host.gate().refusal { return refusal }
            return result ? .json(200, ["ok": true]) : .error(422, "Could not save meeting")
        }
        return refusal
    }

    func respondAudio(to request: PhoneSyncHTTPRequest, device: PhoneSyncDevice?) async -> PhoneSyncHTTPResponse {
        guard request.method == "POST", device != nil else { return .error(401, "Unauthorized") }
        guard request.openedFor != nil, let (id, index) = PhoneSyncMeetingUpload.audioParts(request.path),
              request.body.count <= PhoneSyncMeetingUpload.maxChunkBytes else { return .error(400, "Invalid audio chunk") }
        guard let refusal = await host.gate().refusal else {
            let hash = request.headers["x-yap-meeting-hash"] ?? ""
            let total = Int(request.headers["x-yap-meeting-total"] ?? "") ?? 0
            let bytes = Int(request.headers["x-yap-meeting-bytes"] ?? "") ?? 0
            guard total > 0, total <= 128, bytes > 0, bytes <= PhoneSyncMeetingUpload.maxAudioBytes else { return .error(400, "Invalid audio metadata") }
            let result = await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: self.writeChunk(request.body, id: id, index: index, total: total, bytes: bytes, hash: hash)) }
            }
            if let refusal = await host.gate().refusal { return refusal }
            return result ? .json(200, ["ok": true]) : .error(422, "Could not save audio")
        }
        return refusal
    }

    private static func macID(_ id: String) -> String {
        let raw = id.hasPrefix("iphone-") ? String(id.dropFirst("iphone-".count)) : id
        return raw
    }

    private func write(_ meeting: YapSyncMeeting, macID: String) -> Bool {
        guard let uuid = UUID(uuidString: macID) else { return false }
        let dir = MeetingStore.sessionDirectory(id: uuid.uuidString.lowercased(), root: host.meetingsRoot)
        do {
            try FileManager.default.createDirectory(at: host.meetingsRoot, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let speakers = Dictionary(grouping: meeting.turns, by: \.speaker).map { key, values in
                MeetingSpeaker(id: "IPHONE-\(key)", displayName: key, isYou: key.caseInsensitiveCompare("You") == .orderedSame,
                               totalSpeakingSeconds: values.reduce(0) { $0 + max(0, $1.end - $1.start) },
                               turnCount: values.count, wordCount: values.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count })
            }
            let segments = meeting.turns.map { turn in
                MeetingSegment(id: turn.id, speakerId: "IPHONE-\(turn.speaker)", speakerLabel: turn.speaker,
                               start: max(0, turn.start), end: max(turn.start, turn.end), text: turn.text)
            }
            var metrics = MeetingQualityMetadata()
            metrics.durationSeconds = max(0, meeting.duration); metrics.wordCount = segments.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
            metrics.speakerCount = speakers.count; metrics.captureMode = .singleMic
            let iso = ISO8601DateFormatter()
            var doc = MeetingTranscriptDocument(id: uuid.uuidString.lowercased(), title: meeting.title,
                createdAt: iso.string(from: Date(timeIntervalSince1970: meeting.createdAt)),
                endedAt: meeting.endedAt.map { iso.string(from: Date(timeIntervalSince1970: $0)) },
                speakers: speakers, segments: segments, metrics: metrics)
            doc.sharedBy = "iPhone"
            try MeetingStore.saveTranscript(doc, in: dir)
            MeetingStore.saveNotes(meeting.notes, in: dir)
            if !meeting.marks.isEmpty {
                MeetingStore.saveMoments(meeting.marks.map { MeetingMoment(timestampSeconds: $0) }, in: dir)
            }
            return true
        } catch { return false }
    }

    private func writeChunk(_ data: Data, id: String, index: Int, total: Int, bytes: Int, hash: String) -> Bool {
        let dir = host.meetingsRoot.appendingPathComponent(".iphone-upload-\(id)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: dir.appendingPathComponent(String(index)), options: .atomic)
            let files = (try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])).filter { Int($0.lastPathComponent) != nil }
            guard files.count == total else { return true }
            let ordered = files.sorted { (Int($0.lastPathComponent) ?? 0) < (Int($1.lastPathComponent) ?? 0) }
            var combined = Data(); for file in ordered { combined.append(try Data(contentsOf: file)) }
            guard combined.count == bytes, SHA256.hash(data: combined).map({ String(format: "%02x", $0) }).joined() == hash else { return false }
            let destination = MeetingStore.sessionDirectory(id: id, root: host.meetingsRoot).appendingPathComponent("audio.m4a")
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try combined.write(to: destination, options: .atomic)
            try FileManager.default.removeItem(at: dir)
            return true
        } catch { return false }
    }
}
