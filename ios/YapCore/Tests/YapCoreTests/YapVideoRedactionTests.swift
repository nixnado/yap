import AVFoundation
import CoreImage
import CoreText
import CryptoKit
import Vision
import XCTest
@testable import YapCore
@testable import YapVision

/// "Cover It": opaque covers over what moves in a clip, and a black frame wherever that was lost.
final class YapVideoRedactionTests: XCTestCase {
    private var folder: URL!
    private var store: YapSharedStore!

    private struct Keys: YapMomentKeyStoring {
        let stored = SymmetricKey(size: .bits256)
        func key(creating: Bool) -> SymmetricKey? { stored }
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("yap-covers-\(UUID().uuidString)")
        store = YapSharedStore(
            customContainerURL: folder.appendingPathComponent("YapShared"),
            customDefaults: try XCTUnwrap(UserDefaults(suiteName: "yap-covers-\(UUID().uuidString)")),
            enableDarwinNotifications: false
        )
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: - Covers

    private let grid = YapVideoFrameGrid(frameDuration: 0.1, count: 40)
    private let box = YapRedactionRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)

    private func seen(_ confidence: Double = 0.9, at rect: YapRedactionRect? = nil, confirmed: Bool = false) -> YapVideoRedactionObservation {
        YapVideoRedactionObservation(rect: rect ?? box, confidence: confidence, isConfirmed: confirmed)
    }

    /// One target chosen in the frame at `time`, seen in every frame but for what `change` does.
    private func plan(
        kind: YapVideoRedactionTarget.Kind = .object, at time: Double = 0, options: YapVideoRedactionOptions = .init(),
        clearing: [(Double, Double)] = [], _ change: (inout [Int: YapVideoRedactionObservation]) -> Void = { _ in }
    ) -> YapVideoRedactionPlan {
        let target = YapVideoRedactionTarget(kind: kind, rect: box, time: time)
        var all = Dictionary(uniqueKeysWithValues: (0..<grid.count).map { ($0, seen()) })
        change(&all)
        let recipe = YapVideoRedactionRecipe(
            targets: [target], options: options,
            clearances: clearing.map { YapVideoRedactionClearance(targetID: target.id, start: $0.0, end: $0.1) }
        )
        return YapVideoRedactionPlanner.plan(
            recipe, from: YapVideoRedactionTracks(grid: grid, tracks: [YapVideoRedactionTrack(targetID: target.id, observations: all)])
        )
    }

    /// The frame is black, or one cover has all of `rect` and a margin round it.
    private func assertCovered(_ rect: YapRedactionRect, _ plan: YapVideoRedactionPlan, frame: Int, line: UInt = #line) {
        guard case .covers(let covers) = plan.masks[frame] else { return }
        XCTAssertTrue(covers.contains {
            ($0.x < rect.x || rect.x <= 0) && ($0.y < rect.y || rect.y <= 0) && $0.maxX > rect.maxX && $0.maxY > rect.maxY
        }, "frame \(frame)", line: line)
    }

    func testACoverIsLargerThanWhatItIsOverAndEndsWithThePicture() throws {
        let padded = try XCTUnwrap(box.padded(by: 0.12))
        XCTAssertEqual(padded.x, 0.376, accuracy: 1e-9)
        XCTAssertEqual(padded.width, 0.248, accuracy: 1e-9)
        let corner = try XCTUnwrap(YapRedactionRect(x: 0.95, y: -0.02, width: 0.1, height: 0.1).padded(by: 0.15))
        XCTAssertEqual(corner.y, 0)
        XCTAssertEqual(corner.maxX, 1, accuracy: 1e-9)
        XCTAssertNil(YapRedactionRect(x: 1.5, y: 0, width: 0.1, height: 0.1).padded(by: 0.1))
        XCTAssertNil(YapRedactionRect(x: .nan, y: 0, width: 0.1, height: 0.1).padded(by: 0.1))
        // No setting makes the margin go away.
        for low in [0, -1, 0.02, -.infinity] { XCTAssertGreaterThanOrEqual(YapVideoRedactionOptions(paddingFraction: low).paddingFraction, 0.10) }
        var options = YapVideoRedactionOptions()
        options.paddingFraction = 0
        XCTAssertEqual(options.paddingFraction, 0.10)
        XCTAssertEqual(try JSONDecoder().decode(YapVideoRedactionOptions.self, from: Data("{\"paddingFraction\":0}".utf8)).paddingFraction, 0.10)
    }

    func testAThingThatIsSeenThroughoutIsCoveredThroughoutAndNothingIsBlack() {
        let plan = plan()
        XCTAssertEqual(plan.blackoutFrames, 0)
        XCTAssertEqual(plan.gaps, [])
        for frame in plan.masks.indices { assertCovered(box, plan, frame: frame) }
    }

    // MARK: - Failing Closed

    func testAFrameTheThingWasLostInIsBlackFromEdgeToEdge() {
        let isGone: [(inout [Int: YapVideoRedactionObservation]) -> Void] = [
            { all in for frame in 15..<20 { all[frame] = nil } },
            { all in for frame in 15..<20 { all[frame] = self.seen(0.1) } },
            { all in for frame in 15..<20 { all[frame] = self.seen(0.45) } },
            { all in for frame in 15..<20 { all[frame] = self.seen(.nan) } },
            { all in for frame in 15..<20 { all[frame] = self.seen(at: YapRedactionRect(x: .nan, y: 0, width: 1, height: 1)) } },
            { all in for frame in 15..<20 { all[frame] = self.seen(at: YapRedactionRect(x: 3, y: 3, width: 0.2, height: 0.2)) } },
        ]
        for change in isGone {
            let plan = plan(change)
            // Found again only after a few good frames, and with a frame or two to spare on both sides.
            for frame in 13..<22 { XCTAssertEqual(plan.masks[frame], .fullFrameBlackout, "\(frame)") }
            for frame in 0..<13 { XCTAssertNotEqual(plan.masks[frame], .fullFrameBlackout, "\(frame)") }
            XCTAssertNotEqual(plan.masks[30], .fullFrameBlackout, "it recovers")
            XCTAssertEqual(plan.gaps.count, 1)
        }
    }

    func testSomethingThatNeverComesBackStaysBlackToTheEndAndSoDoesTheTimeBeforeItWasFound() {
        let gone = plan { all in for frame in 20..<40 { all[frame] = nil } }
        XCTAssertTrue(gone.masks[18...].allSatisfy { $0 == .fullFrameBlackout })
        let before = plan(at: 2) { all in for frame in 0..<10 { all[frame] = nil } }
        XCTAssertTrue(before.masks[..<10].allSatisfy { $0 == .fullFrameBlackout })
        XCTAssertNotEqual(before.masks[20], .fullFrameBlackout)
    }

    func testAFollowerThatLeapsToSomethingElseHasLostIt() {
        let elsewhere = YapRedactionRect(x: 0, y: 0, width: 0.2, height: 0.2)
        let plan = plan { all in for frame in 20..<40 { all[frame] = self.seen(at: elsewhere) } }
        XCTAssertTrue(plan.masks[20...].allSatisfy { $0 == .fullFrameBlackout }, "sure of itself, and in the wrong place")
        // A face detector that sees it there is believed.
        let face = self.plan(kind: .face) { all in for frame in 20..<40 { all[frame] = self.seen(at: elsewhere, confirmed: true) } }
        assertCovered(elsewhere, face, frame: 30)
        XCTAssertNotEqual(face.masks[30], .fullFrameBlackout)
    }

    func testACoverDoesNotShrinkWithTheBoxOfWhatFollowsIt() {
        let plan = plan { all in
            for frame in 1..<40 {
                let left = 1 - 0.015 * Double(frame)
                all[frame] = self.seen(at: YapRedactionRect(x: 0.5 - 0.1 * left, y: 0.5 - 0.1 * left, width: 0.2 * left, height: 0.2 * left))
            }
        }
        XCTAssertEqual(plan.blackoutFrames, 0)
        for frame in plan.masks.indices { assertCovered(box, plan, frame: frame) }
        // One that is found anew, by something that knows it, is as large as it is.
        let far = YapRedactionRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1)
        let away = self.plan(kind: .face) { all in for frame in 10..<40 { all[frame] = self.seen(at: far, confirmed: true) } }
        XCTAssertEqual(away.masks[30], .covers([far.padded(by: 0.12, tall: 1.5)!]))
    }

    func testWhatNobodyFollowedOrPlannedIsBlack() {
        let recipe = YapVideoRedactionRecipe(targets: [YapVideoRedactionTarget(kind: .object, rect: box, time: 0)])
        let nobody = YapVideoRedactionPlanner.plan(recipe, from: YapVideoRedactionTracks(grid: grid, tracks: []))
        XCTAssertEqual(nobody.blackoutFrames, grid.count)
        let known = plan()
        for time in [-1, 4.0, 100, Double.nan] { XCTAssertEqual(known.mask(at: time), .fullFrameBlackout, "\(time)") }
        let unfollowed = YapVideoRedactionPlanner.plan(
            YapVideoRedactionRecipe(options: .init(coversEveryFace: true)),
            from: YapVideoRedactionTracks(grid: grid, tracks: [], unfollowed: [5, 6, 900])
        )
        XCTAssertEqual(unfollowed.masks[5], .fullFrameBlackout)
        XCTAssertEqual(unfollowed.masks[20], .covers([]))
    }

    /// Whatever a tracker says, there is no frame in which the thing may be seen.
    func testNoFrameIsExposedWhateverTheTrackerDoes() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var truth: [Int: YapRedactionRect] = [:]
            var x = 0.4
            let plan = plan(at: Double(Int.random(in: 0..<40, using: &random)) / 10) { all in
                for frame in 0..<40 {
                    x = min(0.7, max(0.1, x + Double.random(in: -0.01...0.01, using: &random)))
                    let rect = YapRedactionRect(x: x, y: 0.4, width: 0.2, height: 0.2)
                    truth[frame] = rect
                    switch Int.random(in: 0..<6, using: &random) {
                    case 0: all[frame] = nil
                    case 1: all[frame] = self.seen(Double.random(in: 0..<0.6, using: &random), at: self.box)
                    default: all[frame] = self.seen(at: rect)
                    }
                }
            }
            for (frame, rect) in truth { assertCovered(rect, plan, frame: frame) }
        }
    }

    func testOnlyTheUserClearsAStretchAndOnlyThatOne() throws {
        let lose: (inout [Int: YapVideoRedactionObservation]) -> Void = { all in for frame in (10..<15).map({ $0 }) + Array(30..<40) { all[frame] = nil } }
        let black = plan(lose)
        XCTAssertEqual(black.gaps.count, 2)
        let last = try XCTUnwrap(black.gaps.last)
        let cleared = plan(clearing: [(last.start, last.end)], lose)
        XCTAssertEqual(cleared.masks[35], .covers([]), "they looked, and there is nothing")
        XCTAssertEqual(cleared.masks[12], .fullFrameBlackout, "nobody looked at this one")
        XCTAssertEqual(cleared.gaps, black.gaps.map { YapVideoRedactionGap(targetID: cleared.gaps[0].targetID, start: $0.start, end: $0.end) })
        assertCovered(box, cleared, frame: 31)
        XCTAssertTrue(YapVideoRedactionOptions().failClosedOnLostTrack)
        XCTAssertNil(YapVideoRedactionPlan.blackoutNotice(seconds: 0))
        XCTAssertNotNil(YapVideoRedactionPlan.blackoutNotice(seconds: black.blackoutSeconds))
    }

    // MARK: - Every Face

    func testCoverNFacesCountsPeopleAndNotPictures() {
        let a = YapRedactionRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), b = YapRedactionRect(x: 0.6, y: 0.1, width: 0.2, height: 0.2)
        let nearlyA = YapRedactionRect(x: 0.11, y: 0.1, width: 0.2, height: 0.2)
        let targets = YapCoverFaces.targets(in: [
            YapVideoFaceSighting(time: 4, faces: [a, b]), YapVideoFaceSighting(time: 0, faces: [a, nearlyA]),
            YapVideoFaceSighting(time: 2, faces: [b, a]), YapVideoFaceSighting(time: 3, faces: []),
        ])
        XCTAssertEqual(targets.map(\.rect), [b, a])
        XCTAssertEqual(Set(targets.map(\.time)), [2], "all from one frame, the first with the most")
        XCTAssertTrue(targets.allSatisfy { $0.kind == .face })
        XCTAssertEqual([YapCoverFaces.title(1), YapCoverFaces.title(2)], ["Cover 1 Face", "Cover 2 Faces"])
        XCTAssertTrue(YapCoverFaces.recipe(for: targets).options.coversEveryFace)
        XCTAssertEqual(YapCoverFaces.targets(in: []), [])
        XCTAssertEqual(YapCoverFaces.keyTimes(duration: 10), [0, 2, 4, 6, 8])
    }

    func testTheFacesOfTwoPeopleAreBothCoveredAndNeitherStandsInForTheOther() {
        let a = YapRedactionRect(x: 0.1, y: 0.4, width: 0.15, height: 0.15), b = YapRedactionRect(x: 0.7, y: 0.4, width: 0.15, height: 0.15)
        XCTAssertEqual(YapVideoFaceMatcher.match([.init(rect: a), .init(rect: b)], to: [b, a]), [1, 0])
        // A is gone. B's face, right where it was, is not A come back.
        XCTAssertEqual(YapVideoFaceMatcher.match([.init(rect: a, isLost: true), .init(rect: b)], to: [b]), [nil, 0])
        let nearA = YapRedactionRect(x: 0.14, y: 0.42, width: 0.15, height: 0.15)
        XCTAssertEqual(YapVideoFaceMatcher.match([.init(rect: a, isLost: true)], to: [nearA]), [0])
        XCTAssertEqual(YapVideoFaceMatcher.match([.init(rect: a, isLost: true, mayReturn: false)], to: [nearA]), [nil], "gone too long")
        XCTAssertEqual(YapVideoFaceMatcher.match([.init(rect: a, isLost: true)], to: [nearA, a]), [nil], "either could be")

        let targets = [a, b].map { YapVideoRedactionTarget(kind: .face, rect: $0, time: 0) }
        var tracks = targets.map { target in
            YapVideoRedactionTrack(targetID: target.id, observations: Dictionary(uniqueKeysWithValues: (0..<40).map { ($0, seen(at: target.rect)) }))
        }
        let both = YapVideoRedactionPlanner.plan(YapCoverFaces.recipe(for: targets), from: YapVideoRedactionTracks(grid: grid, tracks: tracks))
        for frame in 0..<40 {
            assertCovered(a, both, frame: frame)
            assertCovered(b, both, frame: frame)
        }
        for frame in 20..<40 { tracks[1].observations[frame] = nil }
        // One found on the way is no different from one that was chosen.
        let one = YapVideoRedactionPlanner.plan(
            YapCoverFaces.recipe(for: [targets[0]]), from: YapVideoRedactionTracks(grid: grid, tracks: tracks, found: [targets[1]])
        )
        XCTAssertEqual(one.masks[30], .fullFrameBlackout, "one of two lost is a lost one")
        assertCovered(b, one, frame: 5)
        XCTAssertEqual(YapVisionMaskTracker.uncovered([3: [a, b], 30: [b]], by: tracks), [30: [b]])
    }

    func testTheChipIsOnlyOfferedOnAFreshOpenClip() {
        let now = Date()
        var clip = YapVisualMoment(capturedAt: now, kind: .ambientPhoto, video: YapVisualVideo(filename: YapVisualVideo.filename(for: UUID()), durationSeconds: 3))
        XCTAssertTrue(YapCoverFaces.isOffered(for: clip, isPrivacyLocked: false, now: now))
        XCTAssertFalse(YapCoverFaces.isOffered(for: clip, isPrivacyLocked: true, now: now))
        XCTAssertFalse(YapCoverFaces.isOffered(for: clip, isPrivacyLocked: false, now: now.addingTimeInterval(3_600)))
        XCTAssertFalse(YapCoverFaces.isOffered(for: YapVisualMoment(capturedAt: now, kind: .ambientPhoto), isPrivacyLocked: false, now: now))
        clip.videoRedaction = YapVideoRedactionRecipe()
        XCTAssertFalse(YapCoverFaces.isOffered(for: clip, isPrivacyLocked: false, now: now))
    }

    // MARK: - In the Store

    private func addClip(text: String? = "Salary 120,000") throws -> YapVisualMoment {
        let id = UUID()
        let movie = folder.appendingPathComponent("filmed.mov")
        try Data("filmed".utf8).write(to: movie)
        var moment = YapVisualMoment(
            id: id, capturedAt: Date(), kind: .whiteboard, ocrText: text,
            video: YapVisualVideo(filename: YapVisualVideo.filename(for: id), durationSeconds: 4, hasAudio: true, byteCount: 6)
        )
        moment.syncedToMacAt = Date()
        XCTAssertTrue(store.addVisualMoment(moment, posterJPEG: Data("bare poster".utf8), movieAt: movie))
        return try XCTUnwrap(store.loadVisualMoments().first)
    }

    private func cover(_ id: UUID, sound: Bool = false, removing: Bool = true, movie text: String = "covered") throws -> YapVisualMoment? {
        let movie = folder.appendingPathComponent("made-\(UUID().uuidString).mov")
        try Data(text.utf8).write(to: movie)
        defer { XCTAssertFalse(FileManager.default.fileExists(atPath: movie.path), "none is left behind") }
        return store.redactVisualClip(
            id: id, recipe: YapVideoRedactionRecipe(
                targets: [YapVideoRedactionTarget(kind: .face, rect: box, time: 1)], options: .init(removeAudio: removing)
            ),
            movieAt: movie, video: YapVisualVideo(filename: "", durationSeconds: 4, hasAudio: sound), poster: Data("\(text) poster".utf8),
            visibleText: "Launch plan"
        )
    }

    private var files: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: store.visualMomentsDirectory.path)) ?? []) }
    private func open(_ id: UUID) -> YapMomentAccess {
        var access = YapMomentAccess()
        access.grant(id)
        return access
    }
    private func shared(_ moment: YapVisualMoment) -> Data? {
        store.stageVisualMoment(moment, inTemporary: folder).flatMap { try? Data(contentsOf: $0.url) }
    }

    func testACoveredClipIsTheOnlyOneThereIsOutsideTheVault() throws {
        let clip = try addClip()
        let covered = try XCTUnwrap(cover(clip.id))
        XCTAssertEqual(store.loadVisualMoments(), [covered], "read back as it was written")
        XCTAssertTrue(covered.isRedacted)
        XCTAssertEqual(shared(covered), Data("covered".utf8))
        XCTAssertEqual(store.visualMomentImageData(for: covered), Data("covered poster".utf8), "never the one from before")
        XCTAssertNotEqual(covered.imageFilename, clip.imageFilename, "whatever was decoded by the old name is not asked for")
        XCTAssertNotEqual(covered.video?.filename, clip.video?.filename)
        XCTAssertNil(store.visualMomentImageData(for: clip))
        XCTAssertNil(shared(clip))
        XCTAssertEqual(covered.ocrText, "Launch plan")
        XCTAssertEqual(covered.video?.hasAudio, false)
        XCTAssertEqual(covered.videoRedaction?.options.removeAudio, true)
        // What a Mac or an upload may have of it is another version.
        XCTAssertNotEqual(covered.uploadId, clip.uploadId)
        XCTAssertFalse(covered.isSyncedToMac)
        let protection = try XCTUnwrap(covered.protection)
        XCTAssertEqual(files, Set([covered.imageFilename, try XCTUnwrap(covered.video?.filename)] + protection.filenames))
        XCTAssertEqual(protection.filenames.count, 2)

        // The one from before takes Face ID, also to place other covers on.
        XCTAssertNil(store.stageUnredactedClip(of: covered, access: YapMomentAccess(), inTemporary: folder))
        let original = try XCTUnwrap(store.stageUnredactedClip(of: covered, access: open(clip.id), inTemporary: folder))
        XCTAssertEqual(try Data(contentsOf: original.url), Data("filmed".utf8))
        let again = try XCTUnwrap(cover(clip.id, movie: "again"))
        XCTAssertEqual(again.protection?.originalClip, protection.originalClip, "still the clip as it was filmed")
        store.pruneVisualMoments()
        XCTAssertEqual(files.count, 4)

        XCTAssertNil(store.removeRedaction(id: clip.id, access: YapMomentAccess()))
        let restored = try XCTUnwrap(store.removeRedaction(id: clip.id, access: open(clip.id)))
        XCTAssertFalse(restored.isRedacted)
        XCTAssertEqual(shared(restored), Data("filmed".utf8))
        XCTAssertEqual(store.visualMomentImageData(for: restored), Data("bare poster".utf8))
        XCTAssertEqual(restored.video?.hasAudio, true)
        XCTAssertEqual(files.count, 2)
    }

    func testSoundThatWasToGoAndIsStillThereIsRefused() throws {
        let clip = try addClip()
        XCTAssertNil(try cover(clip.id, sound: true, removing: true))
        XCTAssertEqual(store.loadVisualMoments(), [clip], "nothing has changed")
        XCTAssertEqual(shared(clip), Data("filmed".utf8))
        XCTAssertFalse(YapVideoRedactionOptions().removeAudio, "the user's to choose")
        XCTAssertFalse(YapVideoRedactionRecipe(options: .init(removeAudio: true)).isEmpty, "sound alone can go")
    }

    func testACoveredClipCanBeLockedAndOpenedAgain() throws {
        let clip = try addClip(), keys = Keys()
        let covered = try XCTUnwrap(cover(clip.id))
        XCTAssertNotNil(store.lockVisualMoment(id: clip.id, keys: keys))
        XCTAssertNil(try cover(clip.id), "not while it is locked")
        XCTAssertTrue(files.allSatisfy { $0.hasSuffix(".sealed") })
        let back = try XCTUnwrap(store.unlockVisualMoment(id: clip.id, access: open(clip.id), keys: keys))
        XCTAssertEqual(shared(back), Data("covered".utf8))
        XCTAssertEqual(back.protection?.originalClip, covered.protection?.originalClip)
        XCTAssertEqual(shared(try XCTUnwrap(store.removeRedaction(id: clip.id, access: open(clip.id)))), Data("filmed".utf8))
    }

    func testCoversThatCannotBeReadAreStillCovers() throws {
        let covered = try { try XCTUnwrap(cover(addClip().id)) }()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(covered)) as? [String: Any])
        json["videoRedaction"] = "damaged"
        XCTAssertTrue(try JSONDecoder().decode(YapVisualMoment.self, from: JSONSerialization.data(withJSONObject: json)).isRedacted)
    }

    // MARK: - Privacy Lock

    func testTheGateIsShutUnlessTheLockIsKnownToBeOffAndHasStayedOff() throws {
        XCTAssertNil(YapVideoRedactionGate(store), "nothing was ever saved")
        store.saveSettings(YapSettings(privacyLockEnabled: false))
        let gate = try XCTUnwrap(YapVideoRedactionGate(store))
        XCTAssertNoThrow(try gate.check())
        store.saveSettings(YapSettings(privacyLockEnabled: true))
        XCTAssertThrowsError(try gate.check()) { XCTAssertEqual($0 as? YapVideoRedactionError, .locked) }
        XCTAssertNil(YapVideoRedactionGate(store))
        store.saveSettings(YapSettings(privacyLockEnabled: false), explicitUnlock: true)
        XCTAssertFalse(gate.isOpen, "on and off again was on")
        let next = try XCTUnwrap(YapVideoRedactionGate(store))
        try Data("damaged".utf8).write(to: store.containerURL.appendingPathComponent("yap.shared.settings.v1.json"))
        XCTAssertFalse(next.isOpen, "no telling is on")
    }

    func testAGateThatWasClosedStaysClosed() throws {
        store.saveSettings(YapSettings(privacyLockEnabled: false))
        let gate = try XCTUnwrap(YapVideoRedactionGate(store))
        gate.close()
        XCTAssertFalse(gate.isOpen)
    }

    /// The lock is asked before, between and after the long steps, and before anything is stored.
    func testTheServiceAsksTheLockAtEveryStageAndDeletesWhatItMade() throws {
        let ios = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let service = try String(contentsOf: ios.appendingPathComponent("Yap/Services/YapVisualCaptureService.swift"), encoding: .utf8)
        let start = try XCTUnwrap(service.range(of: "        clip moment: YapVisualMoment, with recipe: YapVideoRedactionRecipe,"))
        let end = try XCTUnwrap(service.range(of: "    /// Takes the blocks off.", range: start.upperBound..<service.endIndex))
        var from = start.upperBound
        for part in [
            "!isLockedNow()", "beginEditing(", "copy?.remove()", "made?.remove()", "try gate.check()", ".track(", "try gate.check()",
            "YapVideoRedactionRenderer.render(", "try gate.check()", "prepare(movieAt: destination", "try gate.check()", "!isLockedNow()",
            "store.redactVisualClip(", "macs: mediaSync.macs(thatMayHave: current)", "images.forget(", "mediaSync.takeBack(",
        ] {
            let found = try XCTUnwrap(service.range(of: part, range: from..<end.lowerBound), "\(part) is missing, or comes too early")
            from = found.upperBound
        }
        XCTAssertTrue(service.contains("coverGates.allObjects.forEach { $0.close() }"))
    }

    // MARK: - Real Clips

    private static let size = (width: 480, height: 320)

    /// A bright card on a grey ground. `card` is where it is in a frame, and `nil` where it is not.
    private func movie(frames: Int = 45, sound: Bool = true, turned: Bool = false, card: (Int) -> CGRect?) async throws -> URL {
        try await movie(frames: frames, sound: sound, turned: turned) { frame, context in
            guard let card = card(frame) else { return }
            // From the top.
            let place = CGRect(x: card.minX, y: CGFloat(Self.size.height) - card.maxY, width: card.width, height: card.height)
            context.setFillColor(red: 1, green: 0.05, blue: 0.05, alpha: 1)
            context.fill(place)
            context.setFillColor(red: 1, green: 0.05, blue: 1, alpha: 1)
            context.fillEllipse(in: place.insetBy(dx: place.width * 0.25, dy: place.height * 0.2))
        }
    }

    private func movie(frames: Int, sound: Bool, turned: Bool = false, drawing: (Int, CGContext) -> Void) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("clip-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Self.size.width, AVVideoHeightKey: Self.size.height,
        ])
        if turned { picture.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(Self.size.height), ty: 0) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: picture, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.size.width, kCVPixelBufferHeightKey as String: Self.size.height,
        ])
        writer.add(picture)
        let voice = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
        ])
        if sound { writer.add(voice) }
        // Neither waits for the other.
        for input in [picture, voice] { input.expectsMediaDataInRealTime = true }
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            while !picture.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &made)
            let buffer = try XCTUnwrap(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = try XCTUnwrap(CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: Self.size.width, height: Self.size.height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ))
            context.setFillColor(gray: 0.35, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: Self.size.width, height: Self.size.height))
            drawing(frame, context)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
            guard sound else { continue }
            // Beside the picture: the writer waits for whichever is behind.
            while !voice.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(voice.append(try hum(from: frame * 1_470, count: 1_470)))
        }
        picture.markAsFinished()
        if sound { voice.markAsFinished() }
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    private func hum(from start: Int, count: Int) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 1, interleaved: true))
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        CMBlockBufferFillDataBytes(with: 7, blockBuffer: try XCTUnwrap(block), offsetIntoDestination: 0, dataLength: count * 2)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: try XCTUnwrap(block), formatDescription: format.formatDescription, sampleCount: count,
            presentationTimeStamp: CMTime(value: Int64(start), timescale: 44_100), packetDescriptions: nil, sampleBufferOut: &sample
        )
        return try XCTUnwrap(sample)
    }

    /// How many pixels of the card are to be seen in each frame, and whether the frame is all black.
    private func look(at url: URL) async throws -> [(red: Int, isBlack: Bool)] {
        let asset = AVURLAsset(url: url)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var found: [(Int, Bool)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = sample.imageBuffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
            var red = 0, brightest = 0
            for y in 0..<CVPixelBufferGetHeight(buffer) {
                for x in 0..<CVPixelBufferGetWidth(buffer) {
                    let pixel = bytes + y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
                    if Int(pixel[2]) > Int(pixel[1]) + 60 { red += 1 }
                    brightest = max(brightest, Int(max(pixel[0], pixel[1], pixel[2])))
                }
            }
            found.append((red, brightest < 24))
        }
        return found
    }

    private func made() -> URL { folder.appendingPathComponent("made-\(UUID().uuidString).mov") }
    private func card(_ x: Double, _ y: Double = 120) -> CGRect { CGRect(x: x, y: y, width: 70, height: 60) }

    private func follow(_ url: URL, tapped: CGPoint, seconds: Double, size: (width: Int, height: Int) = YapVideoRedactionTests.size) async throws -> YapVideoRedactionPlan {
        let tracker = YapVisionMaskTracker()
        let point = YapPagePoint(x: tapped.x / Double(size.width), y: tapped.y / Double(size.height))
        let target = try await tracker.target(at: point, seconds: seconds, inMovieAt: url)
        XCTAssertTrue(target.rect.contains(point))
        let recipe = YapVideoRedactionRecipe(targets: [target])
        let tracks = try await tracker.track([target], coversEveryFace: false, inMovieAt: url, isAllowed: { true }, progress: { _ in })
        return YapVideoRedactionPlanner.plan(recipe, from: tracks)
    }

    func testAMovingCardIsInNoFrameOfTheNewClipAndNeitherIsTheSound() async throws {
        let url = try await movie { self.card(60 + Double($0) * 5) }
        let before = try await look(at: url)
        XCTAssertTrue(before.allSatisfy { $0.red > 2_000 })
        // Tapped in the middle: it is followed both ways.
        let plan = try await follow(url, tapped: CGPoint(x: 60 + 22 * 5 + 35, y: 150), seconds: 22.5 / 30)
        for removes in [true, false] {
            let out = made()
            try await YapVideoRedactionRenderer.render(plan, movieAt: url, removeAudio: removes, to: out, isAllowed: { true })
            let after = try await look(at: out)
            XCTAssertEqual(after.count, 45)
            for (index, frame) in after.enumerated() { XCTAssertEqual(frame.red, 0, "frame \(index)") }
            XCTAssertLessThan(plan.blackoutFrames, 15, "and it is followed for most of the clip")
            let sounds = try await AVURLAsset(url: out).loadTracks(withMediaType: .audio)
            XCTAssertEqual(sounds.isEmpty, removes)
        }
    }

    func testAClipThatWasFilmedUprightIsCoveredWhereItIsSeen() async throws {
        // Stored on its side: what is at (x, y) is seen at (height - y, x).
        let url = try await movie(frames: 20, sound: false, turned: true) { self.card(100 + Double($0) * 3, 40) }
        let plan = try await follow(url, tapped: CGPoint(x: 320 - 70, y: 100 + 35), seconds: 0, size: (320, 480))
        let out = made()
        try await YapVideoRedactionRenderer.render(plan, movieAt: url, removeAudio: false, to: out, isAllowed: { true })
        for (index, frame) in try await look(at: out).enumerated() { XCTAssertEqual(frame.red, 0, "frame \(index)") }
        XCTAssertLessThan(plan.blackoutFrames, 10)
    }

    func testACardThatGoesAwayAndComesBackIsNeverSeen() async throws {
        let url = try await movie(frames: 60) { (20..<35).contains($0) ? nil : self.card(200) }
        let plan = try await follow(url, tapped: CGPoint(x: 235, y: 150), seconds: 0)
        let out = made()
        try await YapVideoRedactionRenderer.render(plan, movieAt: url, removeAudio: false, to: out, isAllowed: { true })
        for (index, frame) in try await look(at: out).enumerated() { XCTAssertEqual(frame.red, 0, "frame \(index)") }
    }

    /// Something small in the middle of a large card is what a follower ends up on.
    func testACardWithSomethingInItIsCoveredToItsEdgesInALongClip() async throws {
        let url = try await movie(frames: 200, sound: false) { frame, context in
            let place = CGRect(x: 40 + Double(frame), y: 70, width: 150, height: 150)
            context.setFillColor(red: 0.7, green: 0.3, blue: 0.3, alpha: 1)
            context.fill(place)
            context.setFillColor(red: 1, green: 0.8, blue: 0.1, alpha: 1)
            context.fillEllipse(in: place.insetBy(dx: 40, dy: 40))
        }
        let before = try await look(at: url)
        XCTAssertGreaterThan(before[100].red, 2_000)
        let plan = try await follow(url, tapped: CGPoint(x: 55, y: 175), seconds: 0)
        let out = made()
        try await YapVideoRedactionRenderer.render(plan, movieAt: url, removeAudio: false, to: out, isAllowed: { true })
        for (index, frame) in try await look(at: out).enumerated() { XCTAssertEqual(frame.red, 0, "frame \(index)") }
    }

    func testACardThatComesNearerIsCoveredAsItGrows() async throws {
        let url = try await movie(sound: false) { frame in
            let size = 1 + Double(frame) / 45
            return CGRect(x: 240 - 35 * size, y: 160 - 30 * size, width: 70 * size, height: 60 * size)
        }
        let plan = try await follow(url, tapped: CGPoint(x: 240, y: 160), seconds: 0)
        let out = made()
        try await YapVideoRedactionRenderer.render(plan, movieAt: url, removeAudio: false, to: out, isAllowed: { true })
        for (index, frame) in try await look(at: out).enumerated() { XCTAssertEqual(frame.red, 0, "frame \(index)") }
    }

    /// A face Apple Vision takes for one. Which emoji are is the system's to change.
    private func drawFace(at x: Double, in context: CGContext) {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 150, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: "\u{1F9D1}\u{1F3FD}", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        ))
        context.textPosition = CGPoint(x: x, y: 90)
        CTLineDraw(line, context)
    }

    func testTwoFacesAndOneThatComesLaterAreInNoFrame() async throws {
        // Two stay. A third is there for a third of a second, between the frames faces are counted in.
        let url = try await movie(frames: 75, sound: false) { frame, context in
            drawFace(at: 10 + Double(frame) * 0.3, in: context)
            drawFace(at: 170, in: context)
            if (47..<58).contains(frame) { drawFace(at: 320, in: context) }
        }
        let tracker = YapVisionMaskTracker()
        let targets = YapCoverFaces.targets(in: try await tracker.faces(inMovieAt: url, isAllowed: { true }))
        try XCTSkipIf(targets.isEmpty, "this system sees no face in the emoji")
        XCTAssertEqual(targets.count, 2)
        let tracks = try await tracker.track(targets, coversEveryFace: true, inMovieAt: url, isAllowed: { true }, progress: { _ in })
        XCTAssertEqual(tracks.found.count, 1, "whoever comes later is followed as well")
        let plan = YapVideoRedactionPlanner.plan(YapCoverFaces.recipe(for: targets), from: tracks)
        XCTAssertFalse(plan.gaps.isEmpty)
        let out = made()
        try await YapVideoRedactionRenderer.render(plan, movieAt: url, removeAudio: false, to: out, isAllowed: { true })
        // With everything the user can clear cleared, there is still nobody to be seen.
        var cleared = YapCoverFaces.recipe(for: targets)
        cleared.clearances = plan.gaps.map(YapVideoRedactionClearance.init)
        let open = YapVideoRedactionPlanner.plan(cleared, from: tracks)
        XCTAssertEqual(open.blackoutFrames, 0)
        let looser = made()
        try await YapVideoRedactionRenderer.render(open, movieAt: url, removeAudio: false, to: looser, isAllowed: { true })
        for made in [out, looser] {
            let pictures = try await YapClipPictures(movieAt: made)
            for frame in 0..<75 {
                let picture = try unwrapped(await pictures.picture(at: Double(frame) / 30))
                let request = VNDetectFaceRectanglesRequest()
                try VNImageRequestHandler(cgImage: picture).perform([request])
                XCTAssertEqual(request.results?.count, 0, "frame \(frame)")
            }
        }
    }

    private func unwrapped<T>(_ value: T?) throws -> T { try XCTUnwrap(value) }

    func testABlackFrameIsBlackToItsEdges() async throws {
        let url = try await movie(frames: 20, sound: false) { _ in self.card(200) }
        let pictures = try await YapClipPictures(movieAt: url)
        let masks = (0..<pictures.grid.count).map { $0 < 10 ? YapVideoRedactionFrameMask.covers([]) : .fullFrameBlackout }
        let out = made()
        try await YapVideoRedactionRenderer.render(
            YapVideoRedactionPlan(grid: pictures.grid, masks: masks, gaps: []), movieAt: url, removeAudio: false, to: out, isAllowed: { true }
        )
        let after = try await look(at: out)
        XCTAssertEqual(after.map(\.isBlack), (0..<20).map { $0 >= 10 })
        // A cover is black through and through, one pixel wider than it has to be.
        let painted = YapVideoRedactionRenderer.paint(.covers([box]), over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100)))
        var pixels = [UInt8](repeating: 9, count: 100 * 100 * 4)
        CIContext().render(painted, toBitmap: &pixels, rowBytes: 400, bounds: CGRect(x: 0, y: 0, width: 100, height: 100), format: .RGBA8, colorSpace: nil)
        var wrong = 0
        for y in 0..<100 {
            for x in 0..<100 {
                let pixel = Array(pixels[(y * 400 + x * 4)..<(y * 400 + x * 4 + 4)])
                if (39..<61).contains(x), (39..<61).contains(y), pixel != [0, 0, 0, 255] { wrong += 1 }
                if !(38..<63).contains(x) || !(38..<63).contains(y), pixel != [255, 255, 255, 255] { wrong += 1 }
            }
        }
        XCTAssertEqual(wrong, 0)
    }

    func testTheLockEndsItInTheMiddleAndLeavesNothing() async throws {
        let url = try await movie(sound: false) { _ in self.card(200) }
        let tracker = YapVisionMaskTracker()
        let target = YapVideoRedactionTarget(kind: .object, rect: YapRedactionRect(x: 200.0 / 480, y: 120.0 / 320, width: 70.0 / 480, height: 60.0 / 320), time: 0)
        final class Asked: @unchecked Sendable {
            private let lock = NSLock()
            private var left: Int
            init(_ left: Int) { self.left = left }
            func ask() -> Bool { lock.withLock { left -= 1; return left >= 0 } }
        }
        for times in [0, 3] {
            let asked = Asked(times)
            do {
                _ = try await tracker.track([target], coversEveryFace: false, inMovieAt: url, isAllowed: { asked.ask() }, progress: { _ in })
                XCTFail("it went on")
            } catch { XCTAssertEqual(error as? YapVideoRedactionError, .locked) }
            do {
                _ = try await tracker.faces(inMovieAt: url, isAllowed: { false })
                XCTFail("it looked")
            } catch { XCTAssertEqual(error as? YapVideoRedactionError, .locked) }
        }
        let tracks = try await tracker.track([target], coversEveryFace: false, inMovieAt: url, isAllowed: { true }, progress: { _ in })
        let plan = YapVideoRedactionPlanner.plan(YapVideoRedactionRecipe(targets: [target]), from: tracks)
        for times in [0, 1, 10] {
            let out = made(), asked = Asked(times)
            do {
                try await YapVideoRedactionRenderer.render(plan, movieAt: url, removeAudio: false, to: out, isAllowed: { asked.ask() })
                XCTFail("it went on")
            } catch { XCTAssertEqual(error as? YapVideoRedactionError, .locked) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        }
        // A plan for another clip paints nothing.
        let other = YapVideoRedactionPlan(grid: grid, masks: [], gaps: [])
        do {
            try await YapVideoRedactionRenderer.render(other, movieAt: url, removeAudio: false, to: made(), isAllowed: { true })
            XCTFail("it painted")
        } catch { XCTAssertEqual(error as? YapVideoRedactionError, .unreadable) }
    }
}
