import Foundation

/// What a watch is recording, and what becomes of it. While it records it is one WAV in a folder of its own.
/// Finished, it is a session in Yap's library like any other, so search, speakers, Forget and the vault
/// apply to it as they do to one this Mac heard itself.
actor WearableRecordings {
    /// Of 1. Under it there is only the microphone's own noise.
    private static let silencePeak: Int16 = 250
    private static let shortest = 0.5
    /// The phone went away in the middle of one: what there is of it is kept.
    static let idleSeconds: TimeInterval = 3 * 60
    private static let rate = 16_000

    private struct Recording {
        let id: String
        let kind: WearableKind
        let url: URL
        let handle: FileHandle
        let startedAt: Date
        var frames = 0
        var next = 0
        var moments: [MeetingMoment] = []
        var heardAt: Date

        var seconds: Double { Double(frames) / Double(rate) }
    }

    /// A finished one, in the library, that Strike That can still reach. Nothing is made of it before then.
    private struct Kept {
        let id: String
        let directory: URL
        let endedAt: Date
        var seconds: Double
    }

    private let folder: URL
    private let host: WearableHost
    private let store: WearableStore
    private let now: @Sendable () -> Date
    private var active: Recording?
    private var kept: [Kept] = []
    private let settleSeconds: TimeInterval

    init(
        folder: URL, host: WearableHost, store: WearableStore, settleSeconds: TimeInterval = WearableEngine.strikeSeconds,
        now: @escaping @Sendable () -> Date
    ) {
        self.folder = folder
        self.host = host
        self.store = store
        self.settleSeconds = settleSeconds
        self.now = now
    }

    /// Takes up what a Yap that was stopped left behind: kept, unless this Mac is locked by now.
    func resume() async {
        let unfinished = store.unfinished
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: ".").map(String.init)
            guard active?.url.lastPathComponent != url.lastPathComponent else { continue }
            guard parts.count == 3, let kind = WearableKind(rawValue: parts[0]), let started = Double(parts[1]), UUID(uuidString: parts[2]) != nil,
                  let handle = try? FileHandle(forUpdating: url), let end = try? handle.seekToEnd()
            else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            var left = Recording(
                id: parts[2], kind: kind, url: url, handle: handle, startedAt: Date(timeIntervalSince1970: started), heardAt: .distantPast)
            left.frames = max(0, Int(end) - PCM16WAVFile.headerSize) / 2
            await keep(left)
        }
        for id in unfinished {
            guard let root = host.meetingsRoot, case let directory = MeetingStore.sessionDirectory(id: id, root: root),
                  FileManager.default.fileExists(atPath: directory.path)
            else {
                try? store.setUnfinished(id, false)
                continue
            }
            await host.finalize(directory)
        }
    }

    var marks: Int { active?.moments.count ?? 0 }
    var isRecording: Bool { active != nil }

    private func permit(_ kind: WearableKind) async throws {
        guard let reason = WearableRefusal.recording(kind, await host.facts()) else { return }
        if reason == .locked { purge() }
        throw reason
    }

    func start(_ kind: WearableKind) async throws -> String {
        try await permit(kind)
        if let earlier = take() { await keep(earlier) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let id = UUID().uuidString.lowercased(), startedAt = now()
        let url = folder.appendingPathComponent("\(kind.rawValue).\(Int(startedAt.timeIntervalSince1970)).\(id).wav")
        guard FileManager.default.createFile(
            atPath: url.path, contents: PCM16WAVFile.makeHeader(dataBytes: 0, sampleRate: Self.rate), attributes: [.posixPermissions: 0o600])
        else { throw WearableRefusal.declined }
        let handle = try FileHandle(forUpdating: url)
        try handle.seekToEnd()
        active = Recording(id: id, kind: kind, url: url, handle: handle, startedAt: startedAt, heardAt: startedAt)
        Log.info("wearable: recording \(kind.rawValue)")
        return id
    }

    /// The samples of a WAV as the phone frames one, or nil when it is anything else.
    static func samples(of wav: Data) -> Data? {
        let count = wav.count - PCM16WAVFile.headerSize
        guard count > 0, count % 2 == 0, wav.prefix(PCM16WAVFile.headerSize) == PCM16WAVFile.makeHeader(dataBytes: UInt32(count), sampleRate: rate)
        else { return nil }
        return wav.suffix(count)
    }

    func append(_ id: String, sequence: Int, samples: Data) async throws {
        guard let kind = active?.kind, active?.id == id else { throw WearableRefusal.gone }
        do {
            try await permit(kind)
        } catch {
            // Locked, it is gone already. Otherwise what came before is still wanted.
            if active?.id == id, var ended = take() {
                if error as? WearableRefusal == .ghost || error as? WearableRefusal == .held {
                    trim(&ended, seconds: GhostWindowEngine.reach)
                }
                await keep(ended)
            }
            throw error
        }
        // Asked for while this waited.
        guard var recording = active, recording.id == id else { throw WearableRefusal.gone }
        // Sent again because the answer to the first was lost.
        if sequence < recording.next { return }
        guard sequence == recording.next else { throw WearableRefusal.outOfOrder }
        guard recording.seconds + Double(samples.count / 2) / Double(Self.rate) <= kind.maxSeconds else {
            if let full = take() { await keep(full) }
            throw WearableRefusal.tooLong
        }
        try recording.handle.write(contentsOf: samples)
        recording.frames += samples.count / 2
        recording.next += 1
        recording.heardAt = now()
        active = recording
    }

    /// Marks `date` in what the watch is recording. False when that is not in it.
    func mark(_ date: Date) -> Bool {
        guard let recording = active, date >= recording.startedAt else {
            guard let late = kept.last(where: { date >= $0.endedAt.addingTimeInterval(-$0.seconds) && date <= $0.endedAt }) else { return false }
            var moments = MeetingStore.loadMoments(in: late.directory)
            MeetingStore.mergeOrAppendMoment(timestamp: late.seconds - late.endedAt.timeIntervalSince(date), userNote: nil, into: &moments)
            MeetingStore.saveMoments(moments, in: late.directory)
            return true
        }
        guard recording.kind != .note else { return false }
        let at = max(0, recording.seconds - max(0, now().timeIntervalSince(date)))
        // Merged, as the watch says it again when the answer was lost.
        var moments = recording.moments
        MeetingStore.mergeOrAppendMoment(timestamp: at, userNote: nil, into: &moments)
        active?.moments = moments
        return true
    }

    /// Forgets the last `seconds` of what the watch is recording, and goes on. The same time goes from
    /// what it has only just finished. False when some of that could not be taken back.
    func strike(_ seconds: Double) -> Bool {
        if var recording = active {
            trim(&recording, seconds: seconds)
            active = recording
        }
        var isDone = true
        for index in kept.indices {
            let reach = WearableEngine.strikeSeconds - now().timeIntervalSince(kept[index].endedAt)
            guard reach > 0 else { continue }
            let left = max(0, kept[index].seconds - reach), directory = kept[index].directory
            kept[index].seconds = left
            guard left < Self.shortest else {
                isDone = Self.shorten(directory, to: left) && isDone
                continue
            }
            if let root = host.meetingsRoot { MeetingRetentionManager.permanentlyDeleteSession(id: kept[index].id, root: root) }
            isDone = !FileManager.default.fileExists(atPath: directory.path) && isDone
        }
        return isDone
    }

    private static func shorten(_ directory: URL, to seconds: Double) -> Bool {
        let url = directory.appendingPathComponent("mic/chunk-0000.wav"), bytes = Int(seconds * Double(rate)) * 2
        do {
            let handle = try FileHandle(forUpdating: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(PCM16WAVFile.headerSize + bytes))
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: PCM16WAVFile.makeHeader(dataBytes: UInt32(bytes), sampleRate: rate))
            MeetingStore.saveMoments(MeetingStore.loadMoments(in: directory).filter { $0.timestampSeconds <= seconds }, in: directory)
            return true
        } catch {
            return false
        }
    }

    /// Ends it. A voice note is answered with its words.
    func finish(_ id: String) async throws -> String? {
        guard let kind = active?.kind, active?.id == id else { throw WearableRefusal.gone }
        let reason = WearableRefusal.recording(kind, await host.facts())
        if reason == .locked {
            purge()
            throw WearableRefusal.locked
        }
        guard active?.id == id, var recording = take() else { throw WearableRefusal.gone }
        if reason == .ghost || reason == .held { trim(&recording, seconds: GhostWindowEngine.reach) }
        guard let audio = read(recording) else {
            drop(recording)
            throw recording.seconds < Self.shortest ? WearableRefusal.tooShort : .silent
        }
        guard kind == .note else {
            await keep(recording)
            return nil
        }
        let words = try? await host.transcribe(audio)
        // Locked or muted while that was going on: not a word of it goes to the watch.
        let after = WearableRefusal.recording(.note, await host.facts())
        if after == .locked { drop(recording) } else { await keep(recording) }
        if let after { throw after }
        guard let words else { throw WearableRefusal.busy }
        return words
    }

    func cancel(_ id: String) {
        guard active?.id == id, let recording = take() else { return }
        drop(recording)
    }

    func purge() {
        if let recording = take() { drop(recording) }
        try? FileManager.default.removeItem(at: folder)
    }

    func sweep() async {
        guard let recording = active, now().timeIntervalSince(recording.heardAt) > Self.idleSeconds, let left = take() else { return }
        await keep(left)
    }

    private func take() -> Recording? {
        defer { active = nil }
        return active
    }

    private func drop(_ recording: Recording) {
        try? recording.handle.close()
        try? FileManager.default.removeItem(at: recording.url)
    }

    private func trim(_ recording: inout Recording, seconds: Double) {
        recording.frames = max(0, recording.frames - Int((seconds * Double(Self.rate)).rounded(.up)))
        try? recording.handle.truncate(atOffset: UInt64(PCM16WAVFile.headerSize + recording.frames * 2))
        let left = recording.seconds
        recording.moments.removeAll { $0.timestampSeconds > left }
    }

    /// What was heard, or nil when that is nothing.
    private func read(_ recording: Recording) -> [Float]? {
        guard recording.seconds >= Self.shortest, let data = try? Data(contentsOf: recording.url, options: .mappedIfSafe) else { return nil }
        let isNote = recording.kind == .note
        var peak: Int16 = 0
        var samples: [Float] = []
        if isNote { samples.reserveCapacity(recording.frames) }
        data.dropFirst(PCM16WAVFile.headerSize).withUnsafeBytes { raw in
            for offset in stride(from: 0, to: raw.count - 1, by: 2) {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self))
                peak = max(peak, sample == .min ? .max : abs(sample))
                if isNote { samples.append(Float(sample) / 32768) }
            }
        }
        return peak < Self.silencePeak ? nil : samples
    }

    /// Makes a session of it and hands that to the finalizer.
    private func keep(_ recording: Recording) async {
        guard read(recording) != nil, !(await host.facts()).isLocked, let root = host.meetingsRoot else { return drop(recording) }
        do {
            let end = recording.startedAt.addingTimeInterval(recording.seconds), stamp = ISO8601DateFormatter()
            try recording.handle.seek(toOffset: 0)
            try recording.handle.write(contentsOf: PCM16WAVFile.makeHeader(dataBytes: UInt32(recording.frames * 2), sampleRate: Self.rate))
            try recording.handle.close()
            let id = recording.id, isAmbient = recording.kind != .meeting, startedAt = stamp.string(from: recording.startedAt)
            let session = try SessionFolder.create(at: MeetingStore.sessionDirectory(id: id, root: root))
            for name in ["mic", "sys", "final"] { try session.makeSubfolder(name) }
            let directory = MeetingStore.sessionDirectory(id: id, root: root)
            try FileManager.default.moveItem(at: recording.url, to: directory.appendingPathComponent("mic/chunk-0000.wav"))
            if !recording.moments.isEmpty { MeetingStore.saveMoments(recording.moments, in: directory) }
            if isAmbient {
                // The finalizer carries over from it that this is Ambient, and that a note is kept.
                var draft = MeetingTranscriptDocument(
                    id: id, title: recording.kind.title, createdAt: startedAt, endedAt: stamp.string(from: end), status: .finalizing,
                    captureMode: .singleMic, languageMode: .auto)
                draft.isAmbient = true
                draft.isPinned = recording.kind == .note
                try MeetingStore.saveTranscript(draft, in: directory)
            }
            try MeetingStore.appendManifestEvent(.sessionStart(
                id: id, title: recording.kind.title, createdAt: startedAt, captureMode: .singleMic, languageMode: .auto, startHostTime: 0), in: directory)
            try MeetingStore.appendManifestEvent(.sessionEnd(endedAt: stamp.string(from: end), durationSeconds: recording.seconds), in: directory)
            try? store.setUnfinished(id, true)
            Log.info("wearable: kept \(recording.kind.rawValue) (\(Int(recording.seconds)) s)")
            guard now().timeIntervalSince(recording.heardAt) < settleSeconds else { return await host.finalize(directory) }
            kept.append(Kept(id: id, directory: directory, endedAt: recording.heardAt, seconds: recording.seconds))
            Task { [settleSeconds] in
                try? await Task.sleep(for: .seconds(settleSeconds))
                await self.settle(id)
            }
        } catch {
            Log.info("wearable: could not keep a recording (\(type(of: error)))")
            drop(recording)
        }
    }
    private func settle(_ id: String) async {
        guard let index = kept.firstIndex(where: { $0.id == id }) else { return }
        let directory = kept.remove(at: index).directory
        // Forgotten meanwhile, here or on the Mac.
        guard FileManager.default.fileExists(atPath: directory.path) else {
            try? store.setUnfinished(id, false)
            return
        }
        await host.finalize(directory)
    }
}
