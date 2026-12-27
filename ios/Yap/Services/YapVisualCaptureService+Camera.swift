import Foundation
import UIKit
import YapCore
import YapVision

// What the camera has besides photos and clips: the negative and another print of it, the reel of an opening of the
// camera, and what Ghost Mode takes back of all of them. The records are the store's (`YapCameraSessionStore`,
// `YapPhotoNegative`, `YapClipSilence`), where they are unit tested.

/// The camera's own file, for the negative, and what was done to it for the photo.
struct YapCameraOriginal: Sendable {
    var file: Data
    var recipe: YapDevelopRecipe
    var kelvin: Double?
    var iso: Double?
}

extension YapVisualMoment {
    /// The camera laid it flat. Its text decides whether it is locked, and it goes nowhere before that is known.
    var isUncheckedPage: Bool { page != nil && cameraSessionID != nil && !isLocked && ocrText == nil }
}

extension YapVisualCaptureService {
    // MARK: - Ghost Mode

    /// Somebody nearby is in Ghost Mode, this iPhone is, or it is being found out. No clip has sound then, no photo
    /// gets words, and nothing says whose it is.
    var isGhostNearby: Bool {
        guard let app else { return true }
        return app.isGhostPaused || app.ghost.isOn || app.speechService.ambientWindow.isHeld
    }

    /// It is known now that somebody was, from `cutoff` on. In this very turn the sound and the words are out of
    /// everything the camera has made since; the movies are written without their sound after that.
    func somebodyNearbyIsOut(since cutoff: Date) {
        ghostCutoff = cutoff
        clipRecorder?.somebodyIsOut()
        reel?.somebodyIsOut()
        finishingReels.values.forEach { $0.strip() }
        store.silenceClips(since: cutoff)
        let taken = store.dropCameraSessionWords(since: cutoff, keys: momentKeys)
        reload()
        silenceClips()
        for reel in taken {
            Task { @MainActor [weak self] in
                guard let silent = await YapSessionReelWriter.silent(reel.copy.url) else { return }
                self?.store.restoreCameraSessionReel(reel, silentMovieAt: silent)
                self?.reloadSessions()
            }
        }
    }

    /// Writes every clip that waits for it without its sound. Until then none of them can be played or shared.
    func silenceClips() {
        for clip in store.clipsToSilence() {
            Task { @MainActor [weak self] in
                guard let silent = await YapSessionReelWriter.silent(clip.copy.url) else { return }
                self?.store.replaceClip(of: clip.momentID, withSilent: silent)
                self?.reload()
            }
        }
    }

    /// What was said is deleted from Ambient, and so from under the reels.
    func forgetCaptions(ofTurns turns: Set<UUID>) {
        store.forgetCameraSessionCaptions(ofTurns: turns, keys: momentKeys)
        reloadSessions()
    }

    /// The Ambient timeline was cleared.
    func forgetAllCaptions() {
        store.forgetCameraSessionCaptions(ofTurns: nil, keys: momentKeys)
        reloadSessions()
    }

    /// Taken back for Ghost Mode, it is not a photo's caption either.
    func dropCaptions(madeOf turns: Set<UUID>) {
        store.dropCaptions(madeOf: turns, keys: momentKeys)
        reload()
    }

    // MARK: - The Reel

    /// Privacy Lock came on, or the switch in Settings went off: whatever is being filmed or made is deleted. Those
    /// that are kept already stay, behind the lock.
    func dropReels() {
        reel?.abort()
        finishingReels.values.forEach { $0.discard() }
        finishingReels = [:]
    }

    /// The camera is closed. With a photo or a clip that is still there the reel is made and kept, and without one it
    /// is deleted here and now.
    func finish(_ closed: YapCameraSessionReelRecorder.Take) {
        var take = closed
        let id = take.session.id
        func ending() -> YapSessionReelPolicy.Ending {
            YapSessionReelPolicy.ending(
                kept: store.loadVisualMoments().filter { $0.cameraSessionID == id }.count, isEnabled: app?.settings.cameraSessionReelEnabled ?? false,
                isPrivacyLocked: isLockedNow())
        }
        guard take.hasReel, capturesUnderWay > 0 || ending() == .keep, let permit = lookPermit() else { return take.discard() }
        finishingReels[id] = take
        let hold = YapBackgroundHold(name: "YapSessionReel")
        Task { @MainActor in
            defer {
                finishingReels[id] = nil
                hold.end()
            }
            // The last photo may still be being kept as the camera is closed.
            for _ in 0..<60 where capturesUnderWay > 0 { guard await YapPolling.pause(0.25) else { break } }
            guard finishingReels[id] != nil, ending() == .keep else { return take.discard() }
            let kept = store.loadVisualMoments().filter { $0.cameraSessionID == id }
            for moment in kept where !take.log.events.contains(where: { $0.momentID == moment.id }) {
                take.log.note(moment.isVideo ? .clip : .photo, momentID: moment.id, at: max(0, moment.capturedAt.timeIntervalSince(take.session.startedAt)))
            }
            // Whose beacon is near may still be being found out.
            await app?.speechService.ambientWindow.settled()
            guard finishingReels[id] != nil else { return take.discard() }
            let store = store
            guard var made = await take.finish(isAllowed: { store.isPrivacyLockConfirmedOff() }) else { return }
            // Ghost Mode came on as it was being put together: it is not kept as it is.
            if made.hasAudio, take.isStripped {
                let silent = await YapSessionReelWriter.silent(made.movie)
                try? FileManager.default.removeItem(at: made.movie)
                guard let silent else { return }
                made = made.silenced(silent)
            }
            // Dropped meanwhile, or the lock was on at any time since.
            guard finishingReels[id] != nil, lookPermit() == permit, app?.settings.cameraSessionReelEnabled == true else {
                try? FileManager.default.removeItem(at: made.movie)
                return
            }
            let size = made.cut.duration
            let group = YapCameraSessionGroup(
                id: id, startedAt: take.session.startedAt, endedAt: take.endedAt,
                reel: YapSessionReel(durationSeconds: size, pixelWidth: made.width, pixelHeight: made.height, hasAudio: made.hasAudio, byteCount: made.byteCount),
                captions: captions(of: take, in: made.cut), events: take.log.placed(in: made.cut))
            let isKept = store.addCameraSession(group, movieAt: made.movie, locksReel: take.session.hasPrivatePaper, keys: momentKeys)
            reloadSessions()
            // Sizes and counts only.
            yapLog(.app, "camera.reel", [
                "kept": isKept, "photos": kept.count, "seconds": Int(size.rounded()), "bytes": made.byteCount, "sound": made.hasAudio, "events": group.events.count
            ])
            // The last words are made out a little after they were said.
            guard isKept, !take.session.hasPrivatePaper, await YapPolling.pause(20), lookPermit() == permit else { return }
            await app?.speechService.ambientWindow.settled()
            store.updateCameraSession(id, captions: captions(of: take, in: made.cut))
            reloadSessions()
        }
    }

    private func captions(of take: YapCameraSessionReelRecorder.Take, in cut: YapSessionReelCut) -> [YapSessionReelCaption] {
        guard let app else { return [] }
        return YapSessionReelCaptions.make(
            turns: app.turns, startedAt: take.session.startedAt, cut: cut, notes: take.session.notes, place: take.session.place,
            isPrivacyLocked: isLockedNow(), isQuarantined: { app.speechService.isQuarantined($0) })
    }

    func deleteReel(_ session: UUID) {
        guard !isLockedNow() else { return }
        store.deleteCameraSessionReel(session)
        reloadSessions()
    }

    // MARK: - Where It Was Taken

    /// What the place looks like, beside the token for where it is. Worked out after the photo is kept.
    func notePlace(_ token: String, of id: UUID) {
        guard let moment = moment(id), !moment.isLocked, !moment.isRedacted, let photo = store.visualMomentImageData(for: moment), let permit = lookPermit() else { return }
        Task { @MainActor in
            let print = await Task.detached(priority: .utility) { YapCameraSense.fingerprint(of: photo) }.value
            guard let print, lookPermit() == permit, let now = self.moment(id), !now.isLocked, !now.isRedacted else { return }
            store.updateVisualMoment(id: id, keepsSyncState: true) { $0.place = YapPhotoPlace(token: token, fingerprint: print) }
            reload()
        }
    }

    // MARK: - Another Print

    /// The negative, for the page it is developed on. `nil` for a photo without one, behind a lock or under blocks.
    func negative(of moment: YapVisualMoment) -> Data? {
        isLockedNow() ? nil : store.negativeData(of: moment)
    }

    /// Develops the negative once more and puts that in the photo's place. What is on its way of the photo as it was,
    /// to Photos or to the Mac, is called off first, as it is for blocks.
    func develop(_ id: UUID, as recipe: YapDevelopRecipe) async -> Bool {
        guard let moment = moment(id), let negative = negative(of: moment), let permit = lookPermit() else { return false }
        beginEditing(id)
        defer { endEditing(id) }
        let made = await Task.detached(priority: .userInitiated) { () -> Data? in
            let order = YapFilmOrder(recipe, takenAt: moment.capturedAt)
            var print: Data? = negative
            if order.isAnything { print = autoreleasepool { YapFilmDeveloper.develop(negative, order) } }
            return print.flatMap { YapVisualImageProcessor.prepare(imageData: $0)?.jpegData }
        }.value
        guard let made, lookPermit() == permit, store.develop(id: id, as: recipe, jpeg: made) != nil else { return false }
        images.forget(filename: moment.imageFilename)
        reload()
        yapLog(.app, "camera.developed_again", ["film": recipe.film != nil, "ratio": recipe.ratio.rawValue, "border": recipe.rebate.rawValue])
        return true
    }

    /// Another picture in the place of one that was just taken: the one after it, or the page that is in it. The first
    /// goes once the second is kept.
    func replace(_ moment: YapVisualMoment, with file: Data, flattensPage: Bool, undoFor seconds: TimeInterval) async -> YapVisualMoment? {
        guard !moment.isLocked, self.moment(moment.id) != nil else { return nil }
        var original: YapCameraOriginal?
        var photo = file
        if !flattensPage, let negative = moment.negative {
            original = YapCameraOriginal(file: file, recipe: negative.recipe, kelvin: negative.kelvin, iso: negative.iso)
            if negative.recipe.isAnything {
                let order = YapFilmOrder(negative.recipe, takenAt: moment.capturedAt)
                photo = await Task.detached(priority: .userInitiated) { autoreleasepool { YapFilmDeveloper.develop(file, order) } ?? file }.value
            }
        }
        let next = await capture(
            photoData: photo, kind: moment.kind, capturedAt: moment.capturedAt, meetingId: moment.meetingId, flattensPage: flattensPage,
            look: .unattested, original: original, session: moment.cameraSessionID, place: moment.place, checksPaper: flattensPage, undoFor: seconds)
        guard let next else { return nil }
        reel?.note(flattensPage ? .page : .photo, moment: next.id)
        if let caption = moment.trimmedCaption, !next.isLocked { setCaption(next.id, caption, madeOf: moment.context?.captionTurnID) }
        guard undoCapture(moment) else {
            _ = undoCapture(next)
            return nil
        }
        return next
    }

    /// Looks for a page in a photo that was taken as a photo. `nil` when there is none.
    func layFlat(_ moment: YapVisualMoment, undoFor seconds: TimeInterval) async -> YapVisualMoment? {
        guard let file = negative(of: moment) else { return nil }
        let hasPage = await Task.detached(priority: .userInitiated) { () -> Bool in
            guard let image = YapVisualImageProcessor.decode(file, maxPixel: YapPageVision.workingEdge) else { return false }
            return await YapPageVision.page(in: image) != nil
        }.value
        guard hasPage, !isLockedNow() else { return nil }
        return await replace(moment, with: file, flattensPage: true, undoFor: seconds)
    }
}
