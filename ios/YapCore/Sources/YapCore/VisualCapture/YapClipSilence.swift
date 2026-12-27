import Foundation

// A clip with sound, and somebody in Ghost Mode who was near while it was filmed. That may only be known half a
// minute later (`YapGhostWindowEngine.reach`), with the clip kept by then. Its sound goes all the same: the record
// says so at once, from then on the file is opened by nothing but what takes the sound out of it, and that is done
// when Yap next runs should it be ended first.

public extension YapSharedStore {
    /// A clip that waits to be written without its sound.
    struct ClipToSilence: Sendable {
        public let momentID: UUID
        public let copy: YapStagedMoment
    }

    /// Marks every clip with sound that was still being filmed at `cutoff`. Those that came from somebody else have
    /// the sound of where they were.
    func silenceClips(since cutoff: Date) {
        for moment in loadVisualMomentRecords() where moment.video?.hasAudio == true && moment.sharedBy == nil {
            guard moment.capturedAt.addingTimeInterval(moment.video?.durationSeconds ?? 0) >= cutoff else { continue }
            updateVisualMoment(id: moment.id, keepsSyncState: true) {
                $0.video?.hasAudio = false
                $0.video?.awaitsSilence = true
            }
        }
    }

    func clipsToSilence(inTemporary temporary: URL = FileManager.default.temporaryDirectory) -> [ClipToSilence] {
        loadVisualMomentRecords().compactMap { moment in
            guard let video = moment.video, video.awaitsSilence else { return nil }
            guard let name = moment.isLocked ? moment.protection?.clip : video.filename else { return nil }
            return ((try? withSubfolder(Self.visualMomentsDirectoryName) {
                try YapStagedMoment(copying: name, as: "mov", from: $0, inTemporary: temporary)
            }) ?? nil).map { ClipToSilence(momentID: moment.id, copy: $0) }
        }
    }

    /// Puts the clip without sound in the place of the one it had. A locked one goes back into the vault.
    @discardableResult
    func replaceClip(of id: UUID, withSilent movieURL: URL) -> Bool {
        defer { try? FileManager.default.removeItem(at: movieURL) }
        guard let before = loadVisualMomentRecords().first(where: { $0.id == id }), before.video?.awaitsSilence == true else { return false }
        var moment = before
        let name = YapVisualVideo.filename(for: UUID())
        var made = [name]
        moment.video?.awaitsSilence = false
        moment.video?.hasAudio = false
        moment.video?.byteCount = (try? movieURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        do {
            let isIn: Bool? = try withSubfolder(Self.visualMomentsDirectoryName) { folder in
                try folder.moveIn(fileAt: movieURL.path, as: name)
                guard before.isLocked else {
                    moment.video?.filename = name
                    return true
                }
                guard let sealed = try folder.sealCopy(of: name) else { return false }
                made.append(sealed)
                try folder.removeAll(name)
                moment.protection?.clip = sealed
                return true
            }
            guard isIn == true else { throw YapDrawerStorageError.notSaved }
        } catch {
            removeVisualMomentFiles(made)
            return false
        }
        return replace(before, with: moment, made: made) != nil
    }

    /// Captions that were made of lines of Ambient that are taken back.
    func dropCaptions(madeOf turns: Set<UUID>, keys: YapMomentKeyStoring) {
        guard !turns.isEmpty else { return }
        func clear(_ caption: inout String?, _ context: inout YapSnapContext?) {
            guard let turn = context?.captionTurnID, turns.contains(turn) else { return }
            caption = nil
            context?.captionTurnID = nil
            if context?.isEmpty == true { context = nil }
        }
        for moment in loadVisualMomentRecords() {
            if moment.isLocked {
                amendSealedWords(of: moment.id, keys: keys) { clear(&$0.caption, &$0.context) }
            } else if moment.context?.captionTurnID.map(turns.contains) == true {
                updateVisualMoment(id: moment.id) { clear(&$0.caption, &$0.context) }
            }
        }
    }
}
