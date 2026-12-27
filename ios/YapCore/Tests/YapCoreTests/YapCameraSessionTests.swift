import AVFoundation
import CoreImage
import CoreML
import CoreText
import CryptoKit
import ImageIO
import Vision
import XCTest
@testable import YapCore
@testable import YapSearch
@testable import YapVision

/// The negative beside each photo, the photos of one opening of the camera, and the reel of it: what is kept, what
/// is locked with what, and that nothing is left behind.
final class YapCameraSessionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_766_400_000)
    private var folder: URL!
    private var store: YapSharedStore!

    private struct Keys: YapMomentKeyStoring {
        var stored: SymmetricKey? = SymmetricKey(size: .bits256)
        func key(creating: Bool) -> SymmetricKey? { stored }
    }
    private let keys = Keys()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("yap-session-\(UUID().uuidString)")
        store = YapSharedStore(
            customContainerURL: folder.appendingPathComponent("YapShared"),
            customDefaults: try XCTUnwrap(UserDefaults(suiteName: "yap-session-\(UUID().uuidString)")), enableDarwinNotifications: false)
        store.saveSettings(YapSettings())
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func names(_ directory: String) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: store.containerURL.appendingPathComponent(directory).path)) ?? [])
    }
    private var photoFiles: Set<String> { names(YapSharedStore.visualMomentsDirectoryName) }
    private var reelFiles: Set<String> { names(YapSharedStore.cameraSessionsDirectoryName) }

    private func setLock(_ isOn: Bool) {
        var settings = store.loadSettings()
        settings.privacyLockEnabled = isOn
        store.saveSettings(settings, explicitUnlock: !isOn)
    }

    private func access(_ ids: UUID...) -> YapMomentAccess {
        var access = YapMomentAccess()
        ids.forEach { access.grant($0) }
        return access
    }

    private let recipe = YapDevelopRecipe(
        film: YapBuiltInFilmStock.all[0].makeRecipe(), ratio: .panorama, rebate: .film35, stockCode: "P400",
        viewport: YapFramelineViewport(width: 390, height: 844, isLandscape: false))

    @discardableResult
    private func addPhoto(session: UUID? = nil, at offset: TimeInterval = 0, negative: String? = "whole", place: YapPhotoPlace? = nil) -> YapVisualMoment {
        let moment = YapVisualMoment(
            capturedAt: now.addingTimeInterval(offset), kind: .ambientPhoto, caption: "Tea",
            negative: negative.map { _ in YapPhotoNegative(recipe: recipe) }, cameraSessionID: session, place: place)
        XCTAssertTrue(store.addVisualMoment(moment, jpegData: Data("developed".utf8), negativeJPEG: negative.map { Data($0.utf8) }))
        return store.loadVisualMoments().first { $0.id == moment.id }!
    }

    private func movie(_ text: String = "movie") throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(UUID().uuidString).mov")
        try Data(text.utf8).write(to: url)
        return url
    }

    private func session(_ id: UUID, shot: UUID? = nil, sound: Bool = true, at offset: TimeInterval = 0) -> YapCameraSessionGroup {
        YapCameraSessionGroup(
            id: id, startedAt: now.addingTimeInterval(offset - 10), endedAt: now.addingTimeInterval(offset + 10),
            reel: YapSessionReel(durationSeconds: 20, pixelWidth: 360, pixelHeight: 780, hasAudio: sound, byteCount: 5),
            captions: [.init(startTime: 4, endTime: 6, text: "The lighthouse at dusk", source: .ambient, turnID: Self.turn), .init(startTime: 0, endTime: 3, text: "Home", source: .place)],
            events: [.init(seconds: 3, kind: .film, label: "Portra 400"), .init(seconds: 5, kind: .photo, momentID: shot)])
    }
    private static let turn = UUID()

    // MARK: - The Negative

    func testTheNegativeAndItsRecipeAreKeptBesideThePhoto() throws {
        let photo = addPhoto()
        XCTAssertEqual(photo.negative?.recipe, recipe)
        XCTAssertEqual(store.negativeData(of: photo), Data("whole".utf8))
        XCTAssertEqual(photoFiles, Set(photo.filenames))
        XCTAssertEqual(photo.filenames.count, 2)
        // Without one there is no word of one either.
        let plain = addPhoto(negative: nil)
        XCTAssertNil(plain.negative)
        XCTAssertNil(store.negativeData(of: plain))
        // It is only ever a file of its own kind.
        for name in ["../x.negative.jpg", "a.jpg", YapVisualMoment.imageFilename(for: UUID())] { XCTAssertFalse(YapPhotoNegative.isValidFilename(name)) }
    }

    func testAnotherPrintLeavesTheNegativeAsItWas() throws {
        let photo = addPhoto()
        let square = YapDevelopRecipe(ratio: .square, viewport: recipe.viewport)
        let after = try XCTUnwrap(store.develop(id: photo.id, as: square, jpeg: Data("square".utf8)))
        XCTAssertEqual(store.visualMomentImageData(for: after), Data("square".utf8))
        XCTAssertEqual(store.negativeData(of: after), Data("whole".utf8))
        XCTAssertEqual(after.negative?.recipe, square)
        XCTAssertNotEqual(after.uploadId, photo.uploadId, "a Mac is sent the new one")
        XCTAssertEqual(photoFiles, Set(after.filenames), "the print from before is gone")
        XCTAssertFalse(recipe.cleared.isAnything)
        XCTAssertNil(store.develop(id: UUID(), as: square, jpeg: Data("x".utf8)))
    }

    func testTheNegativeIsLockedAndOpenedWithItsPhoto() throws {
        let photo = addPhoto(place: YapPhotoPlace(token: "here", fingerprint: Data([1, 2])))
        let locked = try XCTUnwrap(store.lockVisualMoment(id: photo.id, keys: keys))
        XCTAssertTrue(photoFiles.allSatisfy { $0.hasSuffix(".sealed") }, "nothing of it lies open: \(photoFiles)")
        XCTAssertNotNil(locked.protection?.negative)
        XCTAssertNil(locked.place)
        XCTAssertNil(store.negativeData(of: locked))
        XCTAssertNil(store.develop(id: photo.id, as: recipe.cleared, jpeg: Data("x".utf8)))
        let opened = try XCTUnwrap(store.unlockVisualMoment(id: photo.id, access: access(photo.id), keys: keys))
        XCTAssertEqual(store.negativeData(of: opened), Data("whole".utf8))
        XCTAssertEqual(opened.negative?.recipe, recipe)
        XCTAssertEqual(opened.place?.token, "here")
        XCTAssertEqual(photoFiles, Set(opened.filenames))
    }

    func testCoversSendTheNegativeToTheVault() throws {
        let photo = addPhoto()
        let blocks = YapRedactionRecipe([.init(x: 0, y: 0, width: 0.5, height: 0.5)])
        let covered = try XCTUnwrap(store.redactVisualMoment(id: photo.id, recipe: blocks, flattened: Data("covered".utf8), visibleText: nil))
        XCTAssertNil(store.negativeData(of: covered))
        XCTAssertNotNil(covered.protection?.originalNegative)
        XCTAssertEqual(photoFiles.filter { !$0.hasSuffix(".sealed") }, [covered.imageFilename], "only the covered one is open")
        XCTAssertNil(store.develop(id: photo.id, as: recipe.cleared, jpeg: Data("x".utf8)), "it would show what is covered")
        // Locked and opened, it is covered still.
        XCTAssertNotNil(store.lockVisualMoment(id: photo.id, keys: keys))
        let opened = try XCTUnwrap(store.unlockVisualMoment(id: photo.id, access: access(photo.id), keys: keys))
        XCTAssertNil(store.negativeData(of: opened))
        let bare = try XCTUnwrap(store.removeRedaction(id: photo.id, access: access(photo.id)))
        XCTAssertEqual(store.negativeData(of: bare), Data("whole".utf8))
        XCTAssertEqual(bare.negative?.recipe, recipe)
        XCTAssertEqual(photoFiles, Set(bare.filenames))
    }

    func testNoNegativeIsLeftBehind() throws {
        let one = addPhoto(), two = addPhoto(at: 5), three = addPhoto(at: 9)
        XCTAssertTrue(store.deleteVisualMoment(id: one.id))
        XCTAssertEqual(photoFiles, Set(two.filenames + three.filenames))
        XCTAssertNotNil(store.lockVisualMoment(id: two.id, keys: keys))
        XCTAssertTrue(store.deleteVisualMoment(id: two.id))
        XCTAssertEqual(photoFiles, Set(three.filenames))
        XCTAssertTrue(store.clearVisualMoments())
        XCTAssertEqual(photoFiles, [])
    }

    /// The oldest negatives go when there is no more room for them, and the photos stay.
    func testNegativesGoBeforePhotos() throws {
        let old = addPhoto(), new = addPhoto(at: 60)
        XCTAssertEqual(store.pruneVisualMoments(keeping: new.id, maxNegativeBytes: 5), [])
        let kept = store.loadVisualMoments()
        XCTAssertEqual(kept.map(\.id), [old.id, new.id])
        XCTAssertNil(kept[0].negative)
        XCTAssertNotNil(kept[1].negative)
        XCTAssertEqual(photoFiles, Set(kept.flatMap(\.filenames)))
    }

    // MARK: - The Switch

    func testTheReelIsOnUntilItIsSwitchedOffAndADamagedSwitchIsOff() throws {
        XCTAssertTrue(YapSettings().cameraSessionReelEnabled)
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(YapSettings())) as? [String: Any])
        func read() throws -> Bool { try JSONDecoder().decode(YapSettings.self, from: JSONSerialization.data(withJSONObject: saved)).cameraSessionReelEnabled }
        XCTAssertTrue(try read())
        saved["cameraSessionReelEnabled"] = false
        XCTAssertFalse(try read())
        saved["cameraSessionReelEnabled"] = "maybe"
        XCTAssertFalse(try read())
        saved["cameraSessionReelEnabled"] = nil
        XCTAssertTrue(try read(), "settings from before there was one")
    }

    func testWhenItRollsAndWhatBecomesOfIt() {
        typealias Reel = YapSessionReelPolicy
        XCTAssertTrue(Reel.rolls(isEnabled: true, isPrivacyLocked: false))
        XCTAssertFalse(Reel.rolls(isEnabled: false, isPrivacyLocked: false))
        XCTAssertFalse(Reel.rolls(isEnabled: true, isPrivacyLocked: true))
        XCTAssertFalse(Reel.rolls(isEnabled: true, isPrivacyLocked: false, wasStoppedByUser: true))
        XCTAssertEqual(Reel.ending(kept: 0, isEnabled: true, isPrivacyLocked: false), .discard)
        XCTAssertEqual(Reel.ending(kept: 2, isEnabled: true, isPrivacyLocked: false), .keep)
        XCTAssertEqual(Reel.ending(kept: 2, isEnabled: false, isPrivacyLocked: false), .discard)
        XCTAssertEqual(Reel.ending(kept: 2, isEnabled: true, isPrivacyLocked: true), .discard)
        XCTAssertTrue(Reel.hearsSound(isListening: true, isPrivacyLocked: false, wasGhostNearby: false))
        for (listening, locked, ghost) in [(false, false, false), (true, true, false), (true, false, true)] {
            XCTAssertFalse(Reel.hearsSound(isListening: listening, isPrivacyLocked: locked, wasGhostNearby: ghost))
        }
        let size = Reel.size(screenWidth: 402, screenHeight: 874)
        XCTAssertEqual(size.width, 360)
        XCTAssertTrue(size.height.isMultiple(of: 2) && size.height <= Reel.longestEdge)
        XCTAssertGreaterThan(Reel.size(screenWidth: 874, screenHeight: 402).width, 360)
        XCTAssertEqual(Reel.size(screenWidth: .nan, screenHeight: 0).width, 360)
    }

    // MARK: - What Is Kept of It

    private func pieces(_ count: Int, _ length: TimeInterval = 6) -> [YapSessionReelCut.Piece] {
        (0..<count).map { .init(index: $0, start: Double($0) * length, duration: length) }
    }

    func testBeforeAShotOnlyTheLastMinuteAndAHalfIsKept() {
        let cut = YapSessionReelCut(pieces(100), shots: [], now: 600)
        XCTAssertLessThanOrEqual(cut.duration, YapSessionReelPolicy.leadIn + 6)
        XCTAssertEqual(cut.pieces.last?.index, 99)
        // With a shot in it, what led up to that one stays, and however long the camera is open, no more than the most.
        let shot = YapSessionReelCut(pieces(400), shots: [300], now: 2_400)
        XCTAssertLessThanOrEqual(shot.duration, YapSessionReelPolicy.longest)
        XCTAssertGreaterThanOrEqual(shot.pieces[0].end, 300 - YapSessionReelPolicy.leadIn)
        XCTAssertNotNil(shot.place(of: 300))
    }

    func testEveryShotIsInItAlsoWhenTheyAreFarApart() {
        let shots: [TimeInterval] = [20, 700, 1_500]
        let cut = YapSessionReelCut(pieces(300), shots: shots, now: 1_800)
        for shot in shots { XCTAssertNotNil(cut.place(of: shot), "\(shot)") }
        XCTAssertLessThanOrEqual(cut.duration, YapSessionReelPolicy.longest)
        XCTAssertEqual(cut.pieces, cut.pieces.sorted { $0.start < $1.start })
    }

    func testTimesAreWhereTheyAreInWhatIsLeft() throws {
        let all = pieces(4, 10)
        let cut = YapSessionReelCut([all[0], all[2], all[3]], shots: [5], now: 40)
        XCTAssertEqual(try XCTUnwrap(cut.place(of: 4)), 4, accuracy: 1e-9)
        XCTAssertNil(cut.place(of: 15), "not kept")
        XCTAssertEqual(try XCTUnwrap(cut.place(of: 25)), 15, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(cut.place(of: 40)), 30, accuracy: 1e-9)
        XCTAssertNil(cut.place(of: 41))
        XCTAssertEqual(cut.place(from: 22, to: 34), 12...24)
        XCTAssertNil(cut.place(from: 12, to: 18))
    }

    /// The camera draws nothing while it takes a photo, and one piece may end there.
    func testAPhotoBetweenTwoFramesHasItsMark() throws {
        let cut = YapSessionReelCut(
            [.init(index: 1, start: 0.4, duration: 6), .init(index: 2, start: 7.5, duration: 6), .init(index: 4, start: 30, duration: 6)], shots: [7], now: 40)
        XCTAssertEqual(cut.pieces.count, 3)
        XCTAssertEqual(try XCTUnwrap(cut.place(of: 7)), 6, accuracy: 1e-9, "where the picture goes on")
        XCTAssertNil(cut.place(of: 20), "a piece that was there is gone")
        var log = YapCameraActionLog()
        for seconds in [0.1, 7, 20, 36.8, 60] { log.note(.photo, momentID: UUID(), at: seconds) }
        log.note(.film, "Portra 400", at: 36.9)
        XCTAssertEqual(log.placed(in: cut).map(\.seconds), [0, 6, 18])
        XCTAssertEqual(log.placed(in: cut).map(\.kind), [.photo, .photo, .photo])
    }

    // MARK: - What Was Done

    func testTheShutterAndTheControlsAreMarkedWithTheirTimes() {
        var log = YapCameraActionLog()
        let first = UUID(), second = UUID()
        log.note(.film, "Portra 400", at: 1)
        for step in 0..<20 { log.note(.zoom, "\(step)", at: 2 + Double(step) * 0.05) }
        log.note(.zoom, "3×", at: 9)
        log.note(.photo, momentID: first, at: 10)
        log.note(.photo, momentID: second, at: 12)
        XCTAssertEqual(log.events.map(\.kind), [.film, .zoom, .zoom, .photo, .photo])
        XCTAssertEqual(log.events[1].label, "19", "one drag, and where it ended")
        XCTAssertEqual(log.shots, [10, 12])
        log.forget(first)
        XCTAssertEqual(log.shots, [12])
        XCTAssertEqual(log.events[0].title, "Film · Portra 400")
        let cut = YapSessionReelCut([.init(index: 1, start: 8, duration: 6)], shots: [12], now: 14)
        XCTAssertEqual(log.placed(in: cut).map(\.seconds), [1, 4], "the film was changed in a part that is gone")
        for _ in 0..<1_000 { log.note(.ratio, "1:1", at: 13) }
        XCTAssertLessThanOrEqual(log.events.count, 400)
        XCTAssertEqual(log.shots, [12])
    }

    func testCaptionsFollowTheReelAndLeaveOutWhatIsNotToBeHeard() throws {
        let cut = YapSessionReelCut(pieces(5), shots: [12], now: 30)
        let turns = [
            YapTranscriptTurn(speaker: "Ada", text: "Look at the lighthouse. It is lit.", timestamp: now.addingTimeInterval(4)),
            YapTranscriptTurn(speaker: "Ben", text: "Somebody is here.", timestamp: now.addingTimeInterval(15))
        ]
        func make(locked: Bool = false, _ quarantined: @escaping (Date) -> Bool = { _ in false }) -> [YapSessionReelCaption] {
            YapSessionReelCaptions.make(
                turns: turns, startedAt: now, cut: cut, notes: [(20, "Amma's kitchen")], place: "Home", isPrivacyLocked: locked, isQuarantined: quarantined)
        }
        let all = make()
        XCTAssertEqual(all.map(\.text), ["Home", "Look at the lighthouse.", "It is lit.", "Somebody is here.", "Amma's kitchen"])
        XCTAssertEqual(all.map(\.source), [.place, .ambient, .ambient, .ambient, .talkToIt])
        XCTAssertEqual(all[1].startTime, 4, accuracy: 0.01)
        XCTAssertLessThanOrEqual(all[1].endTime, all[2].startTime + 0.01)
        XCTAssertEqual(all[1].turnID, turns[0].id)
        XCTAssertEqual(make(locked: true), [])
        // Somebody in Ghost Mode came by after ten seconds.
        XCTAssertEqual(make { [now] in $0 >= now.addingTimeInterval(10) }.map(\.text), ["Home", "Look at the lighthouse.", "It is lit."])
        let group = YapCameraSessionGroup(startedAt: now, endedAt: now, captions: all)
        XCTAssertEqual(group.caption(at: 20.5)?.text, "Amma's kitchen")
        XCTAssertNil(group.caption(at: 29.9))
    }

    // MARK: - Kept, Locked and Gone with Its Photos

    func testASessionWithoutAPhotoIsNotKept() throws {
        let id = UUID(), url = try movie()
        XCTAssertFalse(store.addCameraSession(session(id), movieAt: url, keys: keys))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(store.cameraSessions(), [:])
        XCTAssertEqual(reelFiles, [])
    }

    func testNothingIsKeptNorShownUnderPrivacyLock() throws {
        let id = UUID(), photo = addPhoto(session: id)
        setLock(true)
        let url = try movie()
        XCTAssertFalse(store.addCameraSession(session(id, shot: photo.id), movieAt: url, keys: keys))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        setLock(false)
        XCTAssertTrue(store.addCameraSession(session(id, shot: photo.id), movieAt: try movie(), keys: keys))
        XCTAssertNotNil(store.stageCameraSessionReel(id, access: access()))
        setLock(true)
        XCTAssertEqual(store.cameraSessions(), [:])
        XCTAssertEqual(store.cameraSessionWords(), [:])
        XCTAssertNil(store.stageCameraSessionReel(id, access: access(id)))
        XCTAssertNil(store.openedCameraSession(id, access: access(id), keys: keys))
        // Settings that cannot be read are a lock.
        setLock(false)
        try Data("{".utf8).write(to: store.containerURL.appendingPathComponent("yap.shared.settings.v1.json"))
        XCTAssertEqual(store.cameraSessions(), [:])
    }

    func testTheReelIsLockedWithTheFirstPhotoThatIs() throws {
        let id = UUID(), one = addPhoto(session: id), two = addPhoto(session: id, at: 5)
        XCTAssertTrue(store.addCameraSession(session(id, shot: one.id), movieAt: try movie(), keys: keys))
        XCTAssertEqual(store.cameraSession(id)?.isLocked, false)
        XCTAssertEqual(store.cameraSessionWords()[id]?.contains("The lighthouse at dusk"), true)
        XCTAssertNotNil(store.lockVisualMoment(id: two.id, keys: keys))
        let shown = try XCTUnwrap(store.cameraSession(id))
        XCTAssertTrue(shown.isLocked)
        XCTAssertEqual(shown.group.captions, [])
        XCTAssertEqual(shown.group.events, [])
        XCTAssertEqual(store.cameraSessionWords(), [:])
        XCTAssertNil(store.stageCameraSessionReel(id, access: access()))
        XCTAssertNil(store.stageCameraSessionReel(id, access: access(two.id)), "a grant is for one thing")
        XCTAssertTrue(reelFiles.allSatisfy { $0.hasSuffix(".sealed") }, "\(reelFiles)")
        let record = try String(contentsOf: store.containerURL.appendingPathComponent(YapSharedStore.cameraSessionsFilename), encoding: .utf8)
        XCTAssertFalse(record.contains("lighthouse"))
        XCTAssertEqual(store.openedCameraSession(id, access: access(id), keys: keys)?.captions.count, 2)
        XCTAssertNotNil(store.stageCameraSessionReel(id, access: access(id)))
        // It stays in for as long as one photo is.
        XCTAssertFalse(store.unlockCameraSession(id, access: access(id), keys: keys))
        XCTAssertNotNil(store.unlockVisualMoment(id: two.id, access: access(two.id), keys: keys))
        XCTAssertTrue(store.cameraSession(id)?.isLocked == true, "not by itself")
        XCTAssertTrue(store.unlockCameraSession(id, access: access(id), keys: keys))
        XCTAssertEqual(store.cameraSession(id)?.isLocked, false)
        XCTAssertEqual(store.cameraSession(id)?.group.captions.count, 2)
        XCTAssertEqual(reelFiles.count, 1)
    }

    /// Yap ended between the photo's lock and the reel's, or without the key: it is not shown either way.
    func testAReelWhosePhotoIsLockedIsNotShownBeforeItIsSealed() throws {
        let id = UUID(), photo = addPhoto(session: id)
        XCTAssertTrue(store.addCameraSession(session(id), movieAt: try movie(), keys: keys))
        XCTAssertNotNil(store.commitLock(of: photo.id, keys: keys, macs: []))
        XCTAssertFalse(store.cameraSessionRecords()[0].isSealed)
        XCTAssertEqual(store.cameraSession(id)?.isLocked, true)
        XCTAssertNil(store.stageCameraSessionReel(id, access: access()))
        store.settleCameraSessions(keys: Keys(stored: nil))
        XCTAssertEqual(store.cameraSession(id)?.isLocked, true)
        store.settleCameraSessions(keys: keys)
        XCTAssertTrue(store.cameraSessionRecords()[0].isSealed)
    }

    func testAPrivatePaperLocksTheReelForItself() throws {
        let id = UUID()
        addPhoto(session: id)
        XCTAssertTrue(store.addCameraSession(session(id), movieAt: try movie(), locksReel: true, keys: keys))
        XCTAssertEqual(store.cameraSession(id)?.isLocked, true)
        XCTAssertFalse(store.unlockCameraSession(id, access: access(id), keys: keys))
        XCTAssertTrue(store.unlockCameraSession(id, access: access(id), keys: keys, evenForItself: true))
    }

    func testCoversOnAPhotoLockItsReel() throws {
        let id = UUID(), photo = addPhoto(session: id)
        XCTAssertTrue(store.addCameraSession(session(id), movieAt: try movie(), keys: keys))
        let blocks = YapRedactionRecipe([.init(x: 0, y: 0, width: 0.5, height: 0.5)])
        XCTAssertNotNil(store.redactVisualMoment(id: photo.id, recipe: blocks, flattened: Data("covered".utf8), visibleText: nil))
        XCTAssertEqual(store.cameraSession(id)?.isLocked, true, "it shows the faces without them")
        store.settleCameraSessions(keys: keys)
        XCTAssertTrue(reelFiles.allSatisfy { $0.hasSuffix(".sealed") })
    }

    func testTheReelGoesWithTheLastPhotoAndLeavesNothing() throws {
        let id = UUID(), one = addPhoto(session: id), two = addPhoto(session: id, at: 5)
        XCTAssertTrue(store.addCameraSession(session(id, shot: one.id), movieAt: try movie(), keys: keys))
        XCTAssertEqual(store.cameraSession(id)?.group.shutterMarks.count, 1)
        XCTAssertTrue(store.deleteVisualMoment(id: one.id))
        XCTAssertEqual(store.cameraSession(id)?.group.shutterMarks.count, 0, "no chapter for a photo that is gone")
        XCTAssertEqual(reelFiles.count, 1)
        XCTAssertNotNil(store.lockVisualMoment(id: two.id, keys: keys))
        XCTAssertTrue(store.deleteVisualMoment(id: two.id))
        XCTAssertEqual(store.cameraSessionRecords(), [])
        XCTAssertEqual(reelFiles, [])

        addPhoto(session: id)
        XCTAssertTrue(store.addCameraSession(session(id), movieAt: try movie(), keys: keys))
        XCTAssertTrue(store.clearVisualMoments())
        XCTAssertEqual(store.cameraSessionRecords(), [])
        XCTAssertEqual(reelFiles, [])
    }

    func testOnlyTheReelCanGo() throws {
        let id = UUID(), photo = addPhoto(session: id)
        XCTAssertTrue(store.addCameraSession(session(id), movieAt: try movie(), keys: keys))
        XCTAssertTrue(store.deleteCameraSessionReel(id))
        XCTAssertEqual(reelFiles, [])
        XCTAssertEqual(store.cameraSession(id)?.hasReel, false)
        XCTAssertEqual(store.loadVisualMoments().map(\.id), [photo.id])
    }

    /// It is only known now that somebody in Ghost Mode was there already as the camera was open.
    func testASoundThatWasNotToBeHeardIsGoneAtOnce() throws {
        let id = UUID(), before = UUID()
        addPhoto(session: id)
        addPhoto(session: before, at: -500)
        XCTAssertTrue(store.addCameraSession(session(id), movieAt: try movie(), keys: keys))
        XCTAssertTrue(store.addCameraSession(session(before, at: -500), movieAt: try movie(), keys: keys))
        let taken = store.dropCameraSessionWords(since: now.addingTimeInterval(-8), keys: keys, inTemporary: folder)
        XCTAssertEqual(taken.map(\.sessionID), [id])
        XCTAssertEqual(store.cameraSession(id)?.hasReel, false, "not to be played before it is silent")
        XCTAssertEqual(store.cameraSession(id)?.group.captions.map(\.source), [.place])
        XCTAssertEqual(store.cameraSession(before)?.hasReel, true)
        XCTAssertEqual(store.cameraSession(before)?.group.captions.count, 2)
        XCTAssertEqual(reelFiles.count, 1)
        XCTAssertTrue(store.restoreCameraSessionReel(taken[0], silentMovieAt: try movie("silent")))
        XCTAssertEqual(store.cameraSession(id)?.group.reel?.hasAudio, false)
    }

    func testWhatIsDeletedFromAmbientIsGoneFromUnderTheReel() throws {
        let id = UUID(), photo = addPhoto(session: id)
        XCTAssertTrue(store.addCameraSession(session(id), movieAt: try movie(), keys: keys))
        store.saveTurns([YapTranscriptTurn(id: Self.turn, speaker: "Ada", text: "The lighthouse at dusk", timestamp: now)])
        store.deleteTurns(ids: [Self.turn])
        XCTAssertEqual(store.cameraSession(id)?.group.captions.map(\.text), ["Home"])
        // Also out of the vault.
        store.updateCameraSession(id, captions: session(id).captions)
        XCTAssertNotNil(store.lockVisualMoment(id: photo.id, keys: keys))
        store.forgetCameraSessionCaptions(ofTurns: [Self.turn], keys: keys)
        XCTAssertEqual(store.openedCameraSession(id, access: access(id), keys: keys)?.captions.map(\.text), ["Home"])
    }

    // MARK: - Clips That Are Silent After All

    private func addClip(at offset: TimeInterval, sound: Bool = true) throws -> YapVisualMoment {
        let moment = YapVisualMoment(
            capturedAt: now.addingTimeInterval(offset), kind: .ambientPhoto,
            video: YapVisualVideo(filename: YapVisualVideo.filename(for: UUID()), durationSeconds: 5, pixelWidth: 1_080, pixelHeight: 1_920, hasAudio: sound, byteCount: 5))
        XCTAssertTrue(store.addVisualMoment(moment, posterJPEG: Data("poster".utf8), movieAt: try movie("with sound")))
        return try XCTUnwrap(store.loadVisualMoments().first { $0.id == moment.id })
    }

    private func clip(_ id: UUID) throws -> YapVisualMoment { try XCTUnwrap(store.loadVisualMomentRecords().first { $0.id == id }) }

    /// Ghost Mode reaches half a minute back, and the clip is long kept.
    func testAClipSomebodyInGhostModeWasNearLosesItsSound() throws {
        let long = try addClip(at: -60), before = try addClip(at: -14), during = try addClip(at: -9), silent = try addClip(at: -8, sound: false)
        store.silenceClips(since: now.addingTimeInterval(-8))
        // The one that ended before is as it was, and the one that was still running then is not.
        XCTAssertEqual(try [long, before].map { try clip($0.id).video?.hasAudio }, [true, true])
        XCTAssertEqual(try clip(during.id).video?.hasAudio, false)
        XCTAssertEqual(try clip(during.id).video?.awaitsSilence, true)
        XCTAssertEqual(try clip(silent.id).video?.awaitsSilence, false)
        // Nothing opens it meanwhile: not to play, not to share, not to sync.
        XCTAssertNil(store.stageVisualMoment(try clip(during.id), inTemporary: folder))
        XCTAssertNil(store.stageVisualMoment(try clip(during.id), access: access(during.id), inTemporary: folder))
        let waiting = store.clipsToSilence(inTemporary: folder)
        XCTAssertEqual(waiting.map(\.momentID), [during.id])
        XCTAssertTrue(store.replaceClip(of: during.id, withSilent: try movie("silent")))
        let done = try clip(during.id)
        XCTAssertEqual(done.video?.awaitsSilence, false)
        XCTAssertEqual(done.video?.hasAudio, false)
        XCTAssertEqual(try store.visualMomentVideoURL(for: done).map { try Data(contentsOf: $0) }, Data("silent".utf8))
        XCTAssertEqual(photoFiles, Set(try [long, before, during, silent].flatMap { try clip($0.id).filenames }), "the one with sound is gone")
        XCTAssertFalse(store.replaceClip(of: during.id, withSilent: try movie("again")))
    }

    func testALockedClipLosesItsSoundInTheVault() throws {
        let id = try addClip(at: -5).id
        XCTAssertNotNil(store.lockVisualMoment(id: id, keys: keys))
        store.silenceClips(since: now.addingTimeInterval(-3))
        XCTAssertEqual(store.clipsToSilence(inTemporary: folder).map(\.momentID), [id])
        XCTAssertTrue(store.replaceClip(of: id, withSilent: try movie("silent")))
        let done = try clip(id)
        XCTAssertTrue(done.isLocked)
        XCTAssertEqual(done.video?.awaitsSilence, false)
        XCTAssertFalse(photoFiles.contains { $0.hasSuffix(".mov") }, "it is never in the open")
        XCTAssertEqual(photoFiles, Set(done.filenames))
        let staged = try XCTUnwrap(store.stageVisualMoment(done, access: access(id), inTemporary: folder))
        XCTAssertEqual(try Data(contentsOf: staged.url), Data("silent".utf8))
    }

    func testACaptionGoesWithTheLineItWasMadeOf() throws {
        let line = UUID(), other = UUID()
        let made = addPhoto(), theirs = addPhoto(at: 1), locked = addPhoto(at: 2)
        for (photo, turn) in [(made, line), (theirs, other), (locked, line)] {
            store.updateVisualMoment(id: photo.id) {
                $0.caption = "The lighthouse at dusk"
                $0.context = $0.context ?? YapSnapContext()
                $0.context?.captionTurnID = turn
            }
        }
        XCTAssertNotNil(store.lockVisualMoment(id: locked.id, keys: keys))
        store.dropCaptions(madeOf: [line], keys: keys)
        XCTAssertNil(try clip(made.id).caption)
        XCTAssertEqual(try clip(theirs.id).caption, "The lighthouse at dusk")
        XCTAssertNil(store.words(of: try clip(locked.id), access: access(locked.id), keys: keys).caption)
    }

    func testAClipHasNoSoundWithSomebodyInGhostModeNearby() throws {
        for inUse in [false, true] {
            for allowed in [false, true] {
                XCTAssertEqual(YapClipAudio.track(isMicrophoneInUse: inUse, isMicrophoneAuthorized: allowed, isGhostNearby: true), .pictureOnly(.ghostMode))
            }
            let sound = YapClipSound(wantsSound: true, isMeetingActive: inUse, isMicrophoneInUse: inUse, isMicrophoneDenied: false, isGhostNearby: true)
            XCTAssertFalse(sound.hasSound || sound.canToggle)
        }
        // Said as silent, and never as somebody.
        for said in [YapClipAudio.notice(for: .pictureOnly(.ghostMode)), YapClipAudio.explanation(for: .pictureOnly(.ghostMode))] {
            XCTAssertFalse(try XCTUnwrap(said).lowercased().contains("ghost"))
        }
        XCTAssertTrue(YapClipSound(wantsSound: true, isMeetingActive: false, isMicrophoneInUse: false, isMicrophoneDenied: false).hasSound)
    }

    // MARK: - Vision

    /// Whatever this Mac has: never the Neural Engine, and the words of a page are still read.
    func testVisionStaysOffTheNeuralEngine() throws {
        let lines = VNRecognizeTextRequest(), faces = VNDetectFaceRectanglesRequest(), print = VNGenerateImageFeaturePrintRequest()
        for request in [lines, faces, print] as [VNRequest] {
            XCTAssertTrue(YapVisionCompute.keepOffNeuralEngine(request))
            for stage in try request.supportedComputeStageDevices.keys {
                let device = try XCTUnwrap(request.computeDevice(for: stage), "\(type(of: request)) \(stage.rawValue)")
                if case .neuralEngine = device { XCTFail("\(type(of: request)) is on the Neural Engine") }
            }
        }
        let devices = try faces.supportedComputeStageDevices.values.flatMap { $0 }
        for preference in [YapVisionCompute.Preference.cpu, .gpu] {
            if case .neuralEngine? = YapVisionCompute.choice(among: devices, preferring: preference) { XCTFail("\(preference)") }
        }
        XCTAssertNil(YapVisionCompute.choice(among: devices.filter { if case .neuralEngine = $0 { true } else { false } }, preferring: .gpu))
    }

    func testAPageWithACardNumberIsReadAsPrivate() throws {
        func page(_ words: [String]) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(
                data: nil, width: 1_200, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 1_200, height: 800))
            for (index, line) in words.enumerated() {
                let text = NSAttributedString(string: line, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 72, nil)])
                context.textPosition = CGPoint(x: 90, y: 600 - Double(index) * 150)
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
            return try XCTUnwrap(context.makeImage())
        }
        // The number that every shop tries its till with.
        let card = try XCTUnwrap(YapCameraVision.quickLines(in: page(["VISA", "4111 1111 1111 1111"])))
        XCTAssertTrue(YapSensitivePaperPolicy.isSensitive(card), "\(card)")
        let recipe = try XCTUnwrap(YapCameraVision.quickLines(in: page(["Lemon cake", "200 g flour, 3 eggs"])))
        XCTAssertFalse(recipe.isEmpty)
        XCTAssertFalse(YapSensitivePaperPolicy.isSensitive(recipe))
        XCTAssertEqual(YapCameraVision.faces(in: try page(["Lemon cake"]))?.count, 0)
    }

    /// The negative is as large as a photo Yap keeps, and no file that is not a picture becomes one.
    func testTheNegativeIsAPictureOfTheWholeFrame() throws {
        let negative = try XCTUnwrap(YapPhotoNegative.jpeg(of: YapSpaceBench.picture(1_600, exif: true)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(negative as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 1_600)
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary], "where it was taken is not in the file")
        XCTAssertNil(YapPhotoNegative.jpeg(of: Data("no picture".utf8)))
    }

    // MARK: - In the Timeline and in Search

    func testPhotosOfOneOpeningAreOneCardWhateverWasSaidBetweenThem() {
        let id = UUID()
        func photo(_ offset: TimeInterval, _ session: UUID?) -> YapVisualMoment {
            YapVisualMoment(capturedAt: now.addingTimeInterval(offset), kind: .ambientPhoto, cameraSessionID: session)
        }
        let one = photo(0, id), two = photo(1_500, id), other = photo(1_400, nil)
        let mark = YapMomentBookmark(timestamp: now.addingTimeInterval(700), source: .ambient)
        let blocks = YapAmbientJournal.blocks([.item(.visual(two)), .item(.visual(other)), .item(.bookmark(mark)), .item(.visual(one))])
        XCTAssertEqual(blocks, [.photos([one, two]), .photos([other]), .mark(mark)])
        XCTAssertEqual(YapCameraSessionGrouping.groups([two, other, one])[id]?.map(\.id), [one.id, two.id])
        // One photo each from openings that follow each other are one card, with the reel of each.
        let next = UUID(), later = photo(60, next)
        XCTAssertEqual(YapAmbientJournal.blocks([.item(.visual(later)), .item(.visual(one))]), [.photos([one, later])])
        XCTAssertEqual(YapCameraSessionGrouping.order(of: [one, two, other, later]), [id, next])
    }

    func testAPhotoIsFoundByWhatWasSaidAroundIt() throws {
        let id = UUID(), one = addPhoto(session: id), two = addPhoto(session: id, at: 5)
        XCTAssertTrue(store.addCameraSession(session(id), movieAt: try movie(), keys: keys))
        let words = store.cameraSessionWords(), tags = YapCameraSessionGrouping.tags([one, two], words: words)
        let items = [one, two].map(YapAmbientTimelineItem.visual)
        XCTAssertEqual(YapAmbientTimeline.search(items, for: "lighthouse", tags: tags).map(\.id), [items[0].id])
        let rows = YapSearchIndexer.visuals([one, two], sessionWords: words)[0].records
        XCTAssertTrue(rows[0].body.contains("lighthouse"))
        XCTAssertFalse(rows[1].body.contains("lighthouse"), "a sentence is found once")
        // Nothing of it once a photo of it is locked, whoever still has the words.
        XCTAssertNotNil(store.lockVisualMoment(id: two.id, keys: keys))
        let now = store.loadVisualMoments()
        XCTAssertEqual(YapCameraSessionGrouping.tags(now, words: words), [:])
        XCTAssertFalse(YapSearchIndexer.visuals(now, sessionWords: words)[0].records.contains { $0.body.contains("lighthouse") })
    }

    // MARK: - The Movie

    private func frame(_ color: CIColor) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let buffer = try XCTUnwrap(made)
        CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360)), to: buffer)
        return buffer
    }

    private func pixel(_ buffer: CVPixelBuffer, _ x: Double, _ y: Double) -> (r: Int, g: Int, b: Int) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let row = Int(Double(CVPixelBufferGetHeight(buffer) - 1) * y), column = Int(Double(CVPixelBufferGetWidth(buffer) - 1) * x)
        let at = CVPixelBufferGetBaseAddress(buffer)!.advanced(by: row * CVPixelBufferGetBytesPerRow(buffer) + column * 4).assumingMemoryBound(to: UInt8.self)
        return (Int(at[2]), Int(at[1]), Int(at[0]))
    }

    /// The picture with its bars, the controls over it where they are, and a ring where the finger is.
    func testAFrameShowsTheCameraBeingUsed() throws {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 360, 640, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let target = try XCTUnwrap(made), red = try frame(CIColor(red: 1, green: 0, blue: 0))
        let canvas = try XCTUnwrap(CGContext(
            data: nil, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 180, height: 32))
        let compositor = YapSessionReelCompositor()
        var scene = YapReelScene(
            angle: 90, frame: CGRect(x: 0, y: 0.25, width: 1, height: 0.5), chrome: canvas.makeImage(), touches: [.init(x: 0.5, y: 0.5, time: 10)])
        compositor.draw(red, scene, at: 10, into: target)
        XCTAssertGreaterThan(pixel(target, 0.1, 0.5).r, 200, "inside the lines")
        XCTAssertLessThan(pixel(target, 0.1, 0.1).r, 120, "outside them it is dark")
        XCTAssertGreaterThan(pixel(target, 0.5, 0.97).g, 200, "the controls are at the bottom")
        XCTAssertGreaterThan(pixel(target, 0.5, 0.5).g, 20, "the finger")
        compositor.draw(red, scene, at: 11, into: target)
        XCTAssertLessThan(pixel(target, 0.5, 0.5).g, 20, "and gone")
        scene.hidesPicture = true
        compositor.draw(red, scene, at: 12, into: target)
        XCTAssertLessThan(pixel(target, 0.1, 0.5).r, 40, "a private paper is not in it")
        XCTAssertGreaterThan(pixel(target, 0.5, 0.97).g, 200)
    }

    private func film(_ writer: YapSessionReelWriter, seconds: Double, shots: [TimeInterval]) throws {
        let buffer = try frame(CIColor(red: 0, green: 0, blue: 1)), compositor = YapSessionReelCompositor()
        for index in 0..<Int(seconds * 15) {
            let time = Double(index) / 15
            for _ in 0..<400 {
                if writer.append(at: time, shots: shots.filter { $0 <= time }, draw: { compositor.draw(buffer, YapReelScene(), at: time, into: $0); return true }) { break }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
    }

    func testTheReelIsAPlainSmallMovieWithTheSoundThatWasHeard() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let writer = try XCTUnwrap(YapSessionReelWriter(width: 360, height: 640, inTemporary: folder)), sound = YapSessionReelSound()
        try film(writer, seconds: 8, shots: [3])
        [Float](repeating: 0.2, count: 32_000).withUnsafeBufferPointer { sound.append($0, endingAt: 4) }
        let finished = await writer.finish(shots: [3], now: 8, sound: sound, isAllowed: { true })
        let made = try XCTUnwrap(finished)
        XCTAssertTrue(made.hasAudio)
        let asset = AVURLAsset(url: made.movie)
        let length = try await asset.load(.duration).seconds
        XCTAssertEqual(length, made.cut.duration, accuracy: 0.35)
        let picture = try await asset.loadTracks(withMediaType: .video), voice = try await asset.loadTracks(withMediaType: .audio)
        let size = try await picture[0].load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 360, height: 640))
        XCTAssertEqual(voice.count, 1)
        XCTAssertLessThan(made.byteCount, 3_000_000)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(YapSessionReelWriter.directoryName).path)
        XCTAssertEqual(left, [made.movie.lastPathComponent], "no piece is left")
        let quiet = await YapSessionReelWriter.silent(made.movie, inTemporary: folder)
        let voices = try await AVURLAsset(url: XCTUnwrap(quiet)).loadTracks(withMediaType: .audio)
        XCTAssertEqual(voices.count, 0)
    }

    /// A page is a page before it is a private one, and a code is there before it is read.
    func testWhatWasFilmedJustBeforeASightingIsTakenOut() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appendingPathComponent(YapSessionReelWriter.directoryName)
        func files() -> Int { (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "mov" }.count }
        let writer = try XCTUnwrap(YapSessionReelWriter(width: 360, height: 640, inTemporary: folder)), sound = YapSessionReelSound()
        try film(writer, seconds: 14, shots: [])
        XCTAssertEqual(files(), 3)
        writer.forget(since: 14 - YapSessionReelPolicy.sightingReach)
        XCTAssertEqual(files(), 1, "the piece it began in goes whole")
        let buffer = try frame(CIColor(red: 0, green: 0, blue: 0)), compositor = YapSessionReelCompositor()
        for index in 0..<15 {
            for _ in 0..<400 {
                if writer.append(at: 14 + Double(index) / 15, shots: [], draw: { compositor.draw(buffer, YapReelScene(), at: 14, into: $0); return true }) { break }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        let finished = await writer.finish(shots: [14.5], now: 15, sound: sound, isAllowed: { true })
        let made = try XCTUnwrap(finished)
        XCTAssertEqual(made.cut.pieces.map(\.index), [1, 4])
        XCTAssertNil(made.cut.place(of: 9), "and has no place in it")
        XCTAssertEqual(made.cut.duration, 7, accuracy: 0.3)
        let length = try await AVURLAsset(url: made.movie).load(.duration).seconds
        XCTAssertEqual(length, made.cut.duration, accuracy: 0.2)
        try FileManager.default.removeItem(at: made.movie)

        let all = try XCTUnwrap(YapSessionReelWriter(width: 360, height: 640, inTemporary: folder))
        try film(all, seconds: 1, shots: [])
        all.forget(since: -5)
        let nothing = await all.finish(shots: [0.5], now: 1, sound: sound, isAllowed: { true })
        XCTAssertNil(nothing, "there may be nothing else")
        XCTAssertEqual(files(), 0)
    }

    func testDiscardedStrippedOrLockedNothingOfItIsLeft() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appendingPathComponent(YapSessionReelWriter.directoryName)
        func left() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? [] }
        let sound = YapSessionReelSound()

        let discarded = try XCTUnwrap(YapSessionReelWriter(width: 360, height: 640, inTemporary: folder))
        try film(discarded, seconds: 1, shots: [])
        discarded.discard()
        XCTAssertEqual(left(), [], "at once")
        XCTAssertFalse(discarded.append(at: 2, shots: [], draw: { _ in true }))

        let locked = try XCTUnwrap(YapSessionReelWriter(width: 360, height: 640, inTemporary: folder))
        try film(locked, seconds: 1, shots: [0.5])
        let nothing = await locked.finish(shots: [0.5], now: 1, sound: sound, isAllowed: { false })
        XCTAssertNil(nothing)
        XCTAssertEqual(left(), [])

        [Float](repeating: 0.2, count: 16_000).withUnsafeBufferPointer { sound.append($0, endingAt: 1) }
        XCTAssertFalse(sound.isEmpty)
        sound.strip()
        [Float](repeating: 0.2, count: 16_000).withUnsafeBufferPointer { sound.append($0, endingAt: 1) }
        XCTAssertTrue(sound.isEmpty, "none is taken in after that either")
        let ghosted = try XCTUnwrap(YapSessionReelWriter(width: 360, height: 640, inTemporary: folder))
        try film(ghosted, seconds: 1, shots: [0.5])
        let made = await ghosted.finish(shots: [0.5], now: 1, sound: sound, isAllowed: { true })
        XCTAssertEqual(made?.hasAudio, false)
    }
}
