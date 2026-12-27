import CryptoKit
import Foundation

// Where the sessions and their reels are kept: the records in one file of Yap's folder, the reels in
// `camera-sessions/`. A reel is not among the photos, whose folder is swept of what no photo names.
//
// A reel shows what its photos show. So it goes by them, and by whichever of them asks for the most: locked
// with the first that is locked, sealed with the first that gets covers, and gone with the last. That is
// worked out each time a session is read (`cameraSession`), and not only when a photo changes: Yap can be
// ended between the photo's lock and the reel's, and until the reel has its own it is not shown.

public extension YapSharedStore {
    static let cameraSessionsDirectoryName = "camera-sessions"
    internal static let cameraSessionsFilename = "yap.shared.cameraSessions.v1.json"

    /// A session as it may be shown.
    struct ShownCameraSession: Equatable, Identifiable, Sendable {
        public let group: YapCameraSessionGroup
        /// Nothing of the reel is to be shown without Face ID.
        public let isLocked: Bool
        public var id: UUID { group.id }
        public var hasReel: Bool { group.reel != nil }
    }

    // MARK: Reading

    internal func cameraSessionRecords() -> [YapCameraSessionGroup] {
        guard let data = (try? readFile(named: Self.cameraSessionsFilename)) ?? nil else { return [] }
        return (try? JSONDecoder().decode([YapCameraSessionGroup].self, from: data)) ?? []
    }

    /// The sessions there are, by their ids. None under Privacy Lock, or when there is no telling. Of one that
    /// is locked there are no captions and no events.
    func cameraSessions() -> [UUID: ShownCameraSession] {
        guard isPrivacyLockConfirmedOff() else { return [:] }
        let moments = loadVisualMomentRecords()
        return Dictionary(cameraSessionRecords().map { ($0.id, shown($0, among: moments)) }) { first, _ in first }
    }

    func cameraSession(_ id: UUID) -> ShownCameraSession? { cameraSessions()[id] }

    private func shown(_ session: YapCameraSessionGroup, among moments: [YapVisualMoment]) -> ShownCameraSession {
        let isLocked = session.isSealed || Self.locksReel(of: session.id, among: moments)
        guard isLocked else { return ShownCameraSession(group: session, isLocked: false) }
        var session = session
        session.captions = []
        session.events = []
        return ShownCameraSession(group: session, isLocked: true)
    }

    /// One of its photos is behind a lock or under covers. With none of them left there is nothing to go by, and
    /// that is a lock as well.
    internal static func locksReel(of id: UUID, among moments: [YapVisualMoment]) -> Bool {
        let own = moments.filter { $0.cameraSessionID == id }
        return own.isEmpty || own.contains { $0.isLocked || $0.isRedacted }
    }

    /// The captions and events of a locked session that was opened with Face ID (`YapMomentAccess`, by the
    /// session's own id), and of any other as they are.
    func openedCameraSession(_ id: UUID, access: YapMomentAccess, keys: YapMomentKeyStoring) -> YapCameraSessionGroup? {
        guard isPrivacyLockConfirmedOff(), let session = cameraSessionRecords().first(where: { $0.id == id }) else { return nil }
        let moments = loadVisualMomentRecords()
        guard shown(session, among: moments).isLocked else { return session }
        guard access.open.contains(id) else { return nil }
        guard let name = session.protection?.words else { return session }
        guard let words = sealedSessionWords(name, keys: keys) else { return session }
        var opened = session
        opened.captions = words.captions
        // A photo that was deleted since the lock is no chapter any more.
        let ids = Set(moments.map(\.id))
        opened.events = words.events.filter { $0.momentID.map(ids.contains) ?? true }
        return opened
    }

    /// A copy of the reel to play. `nil` under Privacy Lock, and for a locked one that is not open.
    func stageCameraSessionReel(
        _ id: UUID, access: YapMomentAccess, inTemporary temporary: URL = FileManager.default.temporaryDirectory
    ) -> YapStagedMoment? {
        guard isPrivacyLockConfirmedOff(), let session = cameraSessionRecords().first(where: { $0.id == id }), let reel = session.reel else { return nil }
        guard !shown(session, among: loadVisualMomentRecords()).isLocked || access.open.contains(id) else { return nil }
        guard let name = session.isSealed ? session.protection?.reel : reel.filename else { return nil }
        return (try? withSubfolder(Self.cameraSessionsDirectoryName) {
            try YapStagedMoment(copying: name, as: "mov", from: $0, inTemporary: temporary)
        }) ?? nil
    }

    /// What was said in the sessions, by their ids, for search. Of no locked one.
    func cameraSessionWords() -> [UUID: [String]] {
        cameraSessions().values.reduce(into: [:]) { words, session in
            guard !session.isLocked else { return }
            let said = session.group.captions.map(\.text)
            if !said.isEmpty { words[session.id] = said }
        }
    }

    // MARK: Writing

    /// Keeps a session, with its reel moved in from `movieURL`. Nothing is kept, and the movie is deleted, under
    /// Privacy Lock and when none of its photos is there any more. A session whose reel cannot be kept is kept
    /// without one.
    @discardableResult
    func addCameraSession(_ session: YapCameraSessionGroup, movieAt movieURL: URL?, locksReel: Bool = false, keys: YapMomentKeyStoring) -> Bool {
        defer { if let movieURL { try? FileManager.default.removeItem(at: movieURL) } }
        guard isPrivacyLockConfirmedOff(), loadVisualMomentRecords().contains(where: { $0.cameraSessionID == session.id }) else { return false }
        var session = session
        session.protection = nil
        if let reel = session.reel {
            var isIn = false
            if let movieURL, YapSessionReel.isValidFilename(reel.filename) {
                isIn = (try? withSubfolder(Self.cameraSessionsDirectoryName, creating: true) {
                    try $0.moveIn(fileAt: movieURL.path, as: reel.filename)
                }) != nil
            }
            if !isIn { session.reel = nil }
        }
        // The lock can have come on while the movie was moved.
        guard isPrivacyLockConfirmedOff(), changeCameraSessions({ $0.removeAll { $0.id == session.id }; $0.append(session) }) else {
            removeSessionFiles(session.filenames)
            return false
        }
        // One that is to be locked for what is in it, and cannot be, is not kept.
        if locksReel, !sealCameraSession(session.id, isForItself: true, keys: keys) { deleteCameraSessionReel(session.id) }
        settleCameraSessions(keys: keys)
        return true
    }

    /// A reel that was taken out for its sound, with a copy to make a silent one of.
    struct ReelWithoutSound: Sendable {
        public let sessionID: UUID
        public let reel: YapSessionReel
        public let copy: YapStagedMoment
    }

    /// Takes the sound and the words out of every session that was still going on at `cutoff`: somebody nearby
    /// was in Ghost Mode, and that is only known now.
    ///
    /// When this returns, neither is there any more: a reel with sound is out of its session, file and all. What
    /// is returned can be put back once it is silent (`restoreCameraSessionReel`). Should Yap be ended first, it
    /// stays gone, and so does the reel of a locked session.
    func dropCameraSessionWords(
        since cutoff: Date, keys: YapMomentKeyStoring, inTemporary temporary: URL = FileManager.default.temporaryDirectory
    ) -> [ReelWithoutSound] {
        var taken: [ReelWithoutSound] = []
        for session in cameraSessionRecords() where session.endedAt >= cutoff {
            guard let reel = session.reel, reel.hasAudio, !session.isSealed else { continue }
            let copy = (try? withSubfolder(Self.cameraSessionsDirectoryName) {
                try YapStagedMoment(copying: reel.filename, as: "mov", from: $0, inTemporary: temporary)
            }) ?? nil
            if let copy { taken.append(ReelWithoutSound(sessionID: session.id, reel: reel, copy: copy)) }
        }
        changeCameraSessions { sessions in
            for index in sessions.indices where sessions[index].endedAt >= cutoff && sessions[index].reel?.hasAudio == true {
                sessions[index].reel = nil
                sessions[index].protection?.reel = nil
            }
        }
        changeCaptions(keys: keys) { session, caption in
            caption.source != .place && session.endedAt >= cutoff
                && session.startedAt.addingTimeInterval(caption.sessionTime + caption.endTime - caption.startTime) >= cutoff
        }
        sweepCameraSessions()
        return taken
    }

    /// Puts the reel back, silent. Not under Privacy Lock, and not in a session that is locked by now.
    @discardableResult
    func restoreCameraSessionReel(_ taken: ReelWithoutSound, silentMovieAt movieURL: URL) -> Bool {
        defer { try? FileManager.default.removeItem(at: movieURL) }
        guard isPrivacyLockConfirmedOff(), let session = cameraSession(taken.sessionID), !session.isLocked, !session.hasReel else { return false }
        var reel = taken.reel
        reel.filename = YapSessionReel.filename(for: UUID())
        reel.hasAudio = false
        reel.byteCount = (try? movieURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? reel.byteCount
        guard (try? withSubfolder(Self.cameraSessionsDirectoryName, creating: true, { try $0.moveIn(fileAt: movieURL.path, as: reel.filename) })) != nil else { return false }
        changeCameraSessions { sessions in
            if let place = sessions.firstIndex(where: { $0.id == taken.sessionID }), !sessions[place].isSealed { sessions[place].reel = reel }
        }
        sweepCameraSessions()
        return cameraSession(taken.sessionID)?.hasReel == true
    }

    /// What was said is deleted from Ambient or a meeting, and so from under the reels.
    ///
    /// - Parameter turns: which lines. `nil` is all of them.
    /// - Parameter keys: without them the words of locked sessions stay as they are, for the next time.
    func forgetCameraSessionCaptions(ofTurns turns: Set<UUID>?, keys: YapMomentKeyStoring?) {
        changeCaptions(keys: keys) { _, caption in
            guard caption.source == .ambient else { return false }
            guard let turns else { return true }
            return caption.turnID.map(turns.contains) ?? false
        }
    }

    /// The captions of a session as they are by now: more was made out since the camera was closed. Not of a
    /// locked one.
    func updateCameraSession(_ id: UUID, captions: [YapSessionReelCaption]) {
        guard cameraSession(id)?.isLocked == false else { return }
        changeCameraSessions { sessions in
            if let place = sessions.firstIndex(where: { $0.id == id }), !sessions[place].isSealed { sessions[place].captions = captions }
        }
    }

    /// Takes the captions out that `isGone` says, those of locked sessions included when there are `keys`.
    private func changeCaptions(keys: YapMomentKeyStoring?, _ isGone: (YapCameraSessionGroup, YapSessionReelCaption) -> Bool) {
        changeCameraSessions { sessions in
            for index in sessions.indices {
                let session = sessions[index]
                sessions[index].captions.removeAll { isGone(session, $0) }
            }
        }
        guard let keys, let key = keys.key(creating: false) else { return }
        for session in cameraSessionRecords() {
            guard let name = session.protection?.words, var words = sealedSessionWords(name, keys: keys) else { continue }
            let before = words.captions.count
            words.captions.removeAll { isGone(session, $0) }
            guard words.captions.count != before else { continue }
            // Another file, and then the record: ended in between, the words from before are swept and not kept.
            let next = (try? withSubfolder(Self.cameraSessionsDirectoryName) { try Self.write(words, key: key, in: $0) }) ?? nil
            changeCameraSessions { sessions in
                if let place = sessions.firstIndex(where: { $0.id == session.id }) { sessions[place].protection?.words = next }
            }
        }
        sweepCameraSessions()
    }

    /// The reel goes and the photos stay together.
    @discardableResult
    func deleteCameraSessionReel(_ id: UUID) -> Bool {
        let isGone = changeCameraSessions { sessions in
            guard let place = sessions.firstIndex(where: { $0.id == id }) else { return }
            sessions[place].reel = nil
            sessions[place].captions = []
            sessions[place].events = []
            sessions[place].protection = nil
        }
        if isGone { sweepCameraSessions() }
        return isGone
    }

    /// Brings the sessions in line with the photos there are. After a photo was locked, covered, deleted or
    /// pruned, and as Yap starts.
    ///
    /// - Parameter keys: what the words are encrypted with. Without them a session that is to be locked is not
    ///   sealed yet, and is not shown all the same.
    func settleCameraSessions(keys: YapMomentKeyStoring?) {
        guard canReadVisualMomentRecords() else { return }
        let before = cameraSessionRecords()
        guard !before.isEmpty else { return sweepCameraSessions() }
        let moments = loadVisualMomentRecords()
        let present = Set(moments.compactMap(\.cameraSessionID)), ids = Set(moments.map(\.id))
        changeCameraSessions { sessions in
            sessions.removeAll { !present.contains($0.id) }
            for index in sessions.indices {
                // A shot that is gone is no chapter any more.
                sessions[index].events.removeAll { event in event.momentID.map { !ids.contains($0) } ?? false }
            }
            // The newest first, for as long as there is room.
            var left = YapSessionReelPolicy.byteLimit
            for index in sessions.indices.sorted(by: { sessions[$0].startedAt > sessions[$1].startedAt }) {
                guard let reel = sessions[index].reel else { continue }
                left -= reel.byteCount
                if left < 0 {
                    sessions[index].reel = nil
                    sessions[index].protection?.reel = nil
                }
            }
        }
        if let keys {
            for session in cameraSessionRecords() where !session.isSealed && Self.locksReel(of: session.id, among: moments) {
                sealCameraSession(session.id, isForItself: false, keys: keys)
            }
        }
        sweepCameraSessions()
    }

    /// Takes a session out of the vault again, once none of its photos is locked or covered any more. Only of
    /// one that is open: the user has been recognized for it, or for the last photo that kept it there.
    @discardableResult
    func unlockCameraSession(_ id: UUID, access: YapMomentAccess, keys: YapMomentKeyStoring, evenForItself: Bool = false) -> Bool {
        guard access.open.contains(id), let before = cameraSessionRecords().first(where: { $0.id == id }), let protection = before.protection,
              evenForItself || !protection.isForItself, !Self.locksReel(of: id, among: loadVisualMomentRecords()) else { return false }
        var session = before
        session.protection = nil
        if let sealed = protection.reel, var reel = before.reel {
            reel.filename = YapSessionReel.filename(for: UUID())
            guard (try? withSubfolder(Self.cameraSessionsDirectoryName, { try $0.openCopy(of: sealed, as: reel.filename) })) == true else { return false }
            session.reel = reel
        } else {
            session.reel = nil
        }
        if let words = protection.words.flatMap({ sealedSessionWords($0, keys: keys) }) {
            session.captions = words.captions
            session.events = words.events
        }
        guard changeCameraSessions({ sessions in
            if let place = sessions.firstIndex(where: { $0.id == id }) { sessions[place] = session }
        }) else {
            removeSessionFiles(session.filenames)
            return false
        }
        sweepCameraSessions()
        return true
    }

    /// The timeline was cleared.
    func clearCameraSessions() {
        changeCameraSessions { $0.removeAll() }
        removeSubfolder(Self.cameraSessionsDirectoryName)
    }

    // MARK: The Vault

    /// The reel under complete data protection and a name nothing else opens, the words encrypted, and nothing
    /// of either in the record. Everything is in the vault before the record says so.
    @discardableResult
    internal func sealCameraSession(_ id: UUID, isForItself: Bool, keys: YapMomentKeyStoring) -> Bool {
        guard let before = cameraSessionRecords().first(where: { $0.id == id }), !before.isSealed, let key = keys.key(creating: true) else { return false }
        var made: [String] = []
        do {
            let sealed: YapSessionProtection? = try withSubfolder(Self.cameraSessionsDirectoryName, creating: true) { folder in
                var protection = YapSessionProtection(isForItself: isForItself)
                if let reel = before.reel {
                    guard let copy = try folder.sealCopy(of: reel.filename) else { throw YapDrawerStorageError.unreadable }
                    made.append(copy)
                    protection.reel = copy
                }
                let name = try Self.write(SessionWords(captions: before.captions, events: before.events), key: key, in: folder)
                made.append(name)
                protection.words = name
                return protection
            }
            guard let sealed else { return false }
            guard changeCameraSessions({ sessions in
                guard let place = sessions.firstIndex(where: { $0.id == id }) else { return }
                sessions[place].protection = sealed
                sessions[place].reel?.filename = YapSessionReel.filename(for: UUID())
                sessions[place].captions = []
                sessions[place].events = []
            }) else { throw YapDrawerStorageError.notSaved }
        } catch {
            removeSessionFiles(made)
            return false
        }
        sweepCameraSessions()
        return true
    }

    private struct SessionWords: Codable {
        var captions: [YapSessionReelCaption]
        var events: [YapCameraSessionActionEvent]
    }

    private static func write(_ words: SessionWords, key: SymmetricKey, in folder: YapDrawerDirectory) throws -> String {
        guard let box = try AES.GCM.seal(JSONEncoder().encode(words), using: key).combined else { throw YapDrawerStorageError.notSaved }
        let name = YapVisualProtection.newFilename()
        try YapDrawerDirectory(descriptor: folder.descriptor, protector: .complete).save(box, as: name)
        return name
    }

    private func sealedSessionWords(_ name: String, keys: YapMomentKeyStoring) -> SessionWords? {
        guard YapVisualProtection.isValidFilename(name), let key = keys.key(creating: false),
              let data = (try? withSubfolder(Self.cameraSessionsDirectoryName) { try $0.data(of: name, maximumBytes: 4_000_000) }) ?? nil,
              let box = try? AES.GCM.SealedBox(combined: data), let plain = try? AES.GCM.open(box, using: key) else { return nil }
        return try? JSONDecoder().decode(SessionWords.self, from: plain)
    }

    // MARK: Pieces

    /// Reads and writes the records in one step. Returns whether they are on disk as `change` left them. Records
    /// that are there and cannot be made out are written over: their reels are swept with them.
    @discardableResult
    private func changeCameraSessions(_ change: (inout [YapCameraSessionGroup]) -> Void) -> Bool {
        do {
            try updateFile(named: Self.cameraSessionsFilename) { data in
                var sessions = data.flatMap { try? JSONDecoder().decode([YapCameraSessionGroup].self, from: $0) } ?? []
                let before = sessions
                change(&sessions)
                guard sessions != before || data == nil && !sessions.isEmpty else { return nil }
                return try JSONEncoder().encode(sessions)
            }
            return true
        } catch {
            return false
        }
    }

    /// Deletes every file in the folder that no record names. Not while the records cannot be read.
    private func sweepCameraSessions() {
        guard let data = try? readFile(named: Self.cameraSessionsFilename) else { return }
        guard let sessions = try? JSONDecoder().decode([YapCameraSessionGroup].self, from: data) else { return }
        let named = Set(sessions.flatMap(\.filenames))
        let found = (try? withSubfolder(Self.cameraSessionsDirectoryName) { try $0.entries().map(\.name) }) ?? []
        removeSessionFiles(found.filter { !$0.hasPrefix(".") && !named.contains($0) })
    }

    private func removeSessionFiles(_ names: [String]) {
        guard !names.isEmpty else { return }
        _ = try? withSubfolder(Self.cameraSessionsDirectoryName) { folder in
            for name in names { try? folder.removeAll(name) }
        }
    }
}
