import XCTest
@testable import YapCore

/// What the shutter shows, the caret and the line beside it, and every rule about what the camera offers round a
/// photo. No camera, no picture and no model.
final class YapCameraV2PolicyTests: XCTestCase {
    private typealias Policy = YapCameraUnderstandingPolicy
    private let now = Date(timeIntervalSince1970: 1_766_400_000)
    private let open = YapCameraWordsGate(isPrivacyLocked: false, isPhotoLocked: false, isGhostNearby: false)

    private func scene(_ change: (inout YapCameraScene) -> Void = { _ in }) -> YapCameraScene {
        var scene = YapCameraScene(isPrivacyLocked: false)
        change(&scene)
        return scene
    }

    private func turn(_ text: String, _ offset: TimeInterval, id: UUID = UUID()) -> YapTranscriptTurn {
        YapTranscriptTurn(id: id, speaker: "Ada", text: text, timestamp: now.addingTimeInterval(offset))
    }

    // MARK: - The Shutter

    func testTheFourShapes() {
        XCTAssertEqual(Policy.understanding(of: scene()).shutter, .circle)
        XCTAssertEqual(Policy.understanding(of: scene { $0.hasSettledPage = true }).shutter, .sheet)
        XCTAssertEqual(Policy.understanding(of: scene { $0.hasSettledPage = true; $0.hasSensitivePaper = true }).shutter, .closedLock)
        XCTAssertEqual(Policy.understanding(of: scene { $0.isGhostNearby = true }).shutter, .hollow)
        XCTAssertEqual(YapCameraShutterShape.allCases.filter(\.locksPhoto), [.closedLock])
        XCTAssertEqual(YapCameraShutterShape.allCases.filter(\.flattensPage), [.sheet])
    }

    /// With everything at once the photo is locked, and the caret still says that nobody is recorded.
    func testTheLockComesBeforeGhostModeAndGhostModeBeforeAPage() {
        let all = scene {
            $0.hasSettledPage = true; $0.hasSensitivePaper = true; $0.isGhostNearby = true; $0.isAmbientListening = true
        }
        XCTAssertEqual(Policy.understanding(of: all).shutter, .closedLock)
        XCTAssertEqual(Policy.understanding(of: all).caret, .hollow)
        XCTAssertEqual(Policy.understanding(of: scene { $0.hasSettledPage = true; $0.isGhostNearby = true }).shutter, .hollow)
    }

    func testTheCaretIsStillBreathesOrIsHollow() {
        XCTAssertEqual(Policy.understanding(of: scene()).caret, .still)
        XCTAssertEqual(Policy.understanding(of: scene { $0.isAmbientListening = true }).caret, .breathing)
        XCTAssertEqual(Policy.understanding(of: scene { $0.isAmbientListening = true; $0.isGhostNearby = true }).caret, .hollow)
    }

    /// Whatever is there, under the lock nothing is said of it, and a scene nobody has filled in is locked.
    func testUnderPrivacyLockNothingIsSaid() {
        let everything = scene {
            $0.isPrivacyLocked = true; $0.hasSettledPage = true; $0.hasSensitivePaper = true; $0.isGhostNearby = true
            $0.isAmbientListening = true; $0.hasPaymentCode = true; $0.knownRoom = "Kitchen"; $0.remarks = [.keepRoom]
        }
        XCTAssertEqual(Policy.understanding(of: everything, byHand: YapCameraByHand(mode: .page)), .nothing)
        XCTAssertTrue(YapCameraScene().isPrivacyLocked)
    }

    func testTheLineGoesByWhatMattersMost() {
        var scene = scene {
            $0.hasSettledPage = true; $0.hasSensitivePaper = true; $0.isGhostNearby = true; $0.hasPaymentCode = true
            $0.knownRoom = "Kitchen"; $0.remarks = [.wipeLens("Wipe your lens"), .sameWindow("You stood here on 14 March")]
        }
        func topic() -> YapCameraStatusLine.Topic? { Policy.understanding(of: scene).line?.topic }
        XCTAssertEqual(Policy.understanding(of: scene).line?.text, Policy.sensitivePaper)
        scene.hasSensitivePaper = false
        XCTAssertEqual(Policy.understanding(of: scene).line?.text, Policy.ghostNearby)
        scene.isGhostNearby = false
        XCTAssertEqual(topic(), .payment)
        scene.hasPaymentCode = false
        XCTAssertEqual(topic(), .page)
        scene.hasSettledPage = false
        XCTAssertEqual(topic(), .room)
        scene.knownRoom = "  "
        XCTAssertEqual(Policy.understanding(of: scene).line?.text, "You stood here on 14 March")
        scene.remarks = []
        XCTAssertNil(topic())
        XCTAssertEqual(YapCameraStatusLine.Topic.allCases.sorted(), [.privacy, .payment, .page, .room, .other])
    }

    func testEveryLineIsShortAndSaysNothingOfWho() {
        for text in [Policy.sensitivePaper, Policy.ghostNearby, Policy.payment, Policy.page, Policy.longExposure, YapRoomSweepDetector.title] {
            XCTAssertLessThanOrEqual(text.split(separator: " ").count, 5, text)
        }
        XCTAssertFalse(Policy.ghostNearby.lowercased().contains("ghost"))
        let long = Policy.understanding(of: scene { $0.knownRoom = String(repeating: "Very ", count: 20) }).line
        XCTAssertLessThanOrEqual(long?.text.count ?? 99, 24)
    }

    func testWhatWasSetByHandComesFirstButForTheLock() {
        let paper = scene { $0.hasSettledPage = true; $0.hasSensitivePaper = true }
        XCTAssertEqual(Policy.understanding(of: paper, byHand: YapCameraByHand(mode: .photo)).shutter, .closedLock)
        XCTAssertEqual(Policy.understanding(of: paper, byHand: YapCameraByHand(refusesLock: true)).shutter, .sheet)
        XCTAssertEqual(Policy.understanding(of: paper, byHand: YapCameraByHand(mode: .photo, refusesLock: true)).shutter, .circle)
        let page = scene { $0.hasSettledPage = true }
        XCTAssertEqual(Policy.understanding(of: page, byHand: YapCameraByHand(keepsPageAsItIs: true)), YapCameraUnderstanding())
        XCTAssertEqual(Policy.understanding(of: scene(), byHand: YapCameraByHand(mode: .page)).shutter, .sheet)
        XCTAssertEqual(Policy.understanding(of: scene { $0.isGhostNearby = true }, byHand: YapCameraByHand(mode: .page)).shutter, .sheet)
    }

    /// What was said of one paper is not said of the next. The mode stays.
    func testARefusalIsForOnePaper() {
        var byHand = YapCameraByHand(mode: .photo, keepsPageAsItIs: true, refusesLock: true)
        byHand.paperLeft()
        XCTAssertEqual(byHand, YapCameraByHand(mode: .photo))
    }

    func testTheShapeNeverChangesUnderTheFinger() {
        var latch = YapCameraShutterLatch()
        XCTAssertFalse(latch.see(.circle), "no tick for what is there already")
        XCTAssertTrue(latch.see(.sheet))
        XCTAssertEqual(latch.press(), .sheet)
        XCTAssertFalse(latch.see(.closedLock))
        XCTAssertFalse(latch.see(.circle))
        XCTAssertEqual(latch.shape, .sheet, "what was shown at the press")
        XCTAssertTrue(latch.release())
        XCTAssertEqual(latch.shape, .circle)
        latch.press()
        XCTAssertFalse(latch.release(), "nothing changed meanwhile")
        latch.see(.sheet) ? () : XCTFail("a tick")
        latch.reset()
        XCTAssertEqual(latch.shape, .circle)
    }

    func testWhatIsOfferedAfterAPage() {
        XCTAssertEqual(Policy.pageOffer(shutter: .sheet, wasFlattened: true, sawPage: true), .addPage)
        XCTAssertEqual(Policy.pageOffer(shutter: .circle, wasFlattened: false, sawPage: true), .layFlat)
        XCTAssertNil(Policy.pageOffer(shutter: .circle, wasFlattened: false, sawPage: false))
        XCTAssertNil(Policy.pageOffer(shutter: .closedLock, wasFlattened: true, sawPage: true))
    }

    // MARK: - The Finger

    func testOneFingerMeansOneThing() {
        func touch(_ steps: [(Double, Double, TimeInterval)]) -> YapViewfinderTouch.Meaning {
            var touch = YapViewfinderTouch()
            touch.began(at: 0)
            for (x, y, time) in steps { _ = touch.moved(x: x, y: y, at: time) }
            return touch.meaning
        }
        XCTAssertEqual(touch([(2, 30, 0.1)]), .exposure)
        XCTAssertEqual(touch([(1, 1, 0.4), (30, 4, 0.5)]), .manualFocus)
        XCTAssertEqual(touch([(1, 1, 0.4), (2, 2, 0.8)]), .reading)
        XCTAssertEqual(touch([(1, 1, 0.8), (90, 0, 1)]), .reading, "it stays what it was")
        XCTAssertEqual(touch([(40, 3, 0.1)]), .nothing, "sideways at once is nothing")

        var tap = YapViewfinderTouch()
        tap.began(at: 0)
        XCTAssertTrue(tap.ended(x: 3, y: 2, at: 0.2))
        tap.began(at: 1)
        XCTAssertFalse(tap.ended(x: 3, y: 2, at: 1.6))
        XCTAssertFalse(tap.ended(x: 0, y: 0, at: 2), "there is no finger")
        XCTAssertEqual(YapViewfinderTouch.focus(from: 0.5, moved: 160), 1)
        XCTAssertEqual(YapViewfinderTouch.focus(from: 0.5, moved: -999), 0)
    }

    func testAPinchPastTheWidestLensClosesTheBarsOnceAndOpensThemToWhatThereWas() {
        var matte = YapPinchMatte()
        matte.began()
        XCTAssertNil(matte.pinched(to: 0.9, widest: 1, ratio: .film35))
        XCTAssertEqual(matte.pinched(to: 0.7, widest: 1, ratio: .film35), .panorama)
        XCTAssertNil(matte.pinched(to: 1.4, widest: 1, ratio: .panorama), "not twice in one pinch")
        matte.began()
        XCTAssertNil(matte.pinched(to: 1.1, widest: 1, ratio: .panorama))
        XCTAssertEqual(matte.pinched(to: 1.2, widest: 1, ratio: .panorama), .film35)
        // One that was chosen with its key stays.
        matte.began()
        XCTAssertNil(matte.pinched(to: 3, widest: 1, ratio: .panorama))
        XCTAssertNil(matte.pinched(to: .nan, widest: 1, ratio: .native))
    }

    // MARK: - Paper That Locks Itself

    func testWhatIsPrivateOnAPaper() {
        typealias Paper = YapSensitivePaperPolicy
        for (lines, finding): ([String], Paper.Finding) in [
            (["VALID THRU 12/29", "4111 1111 1111 1111"], .bankCard), (["5500-0000-0000-0004"], .bankCard), (["378282246310005"], .bankCard),
            (["Government of India", "2341 2341 2346"], .aadhaar), (["Permanent Account Number", "ABCPK1234L"], .pan),
            (["Your OTP is 482913"], .oneTimeCode), (["482 913 is your verification code"], .oneTimeCode),
            (["Wifi", "Password: hunter22"], .password), (["ATM PIN: 4821"], .password), (["Your seed phrase"], .recoveryPhrase),
            ((1...12).map { "\($0). \(["apple", "river", "stone", "cloud"][$0 % 4])" }, .recoveryPhrase),
            (["४१११ ११११ ११११ ११११"], .bankCard)
        ] { XCTAssertTrue(Paper.findings(in: lines).contains(finding), "\(finding): \(lines)") }
    }

    func testAnOrdinaryPageIsNotPrivate() {
        for lines in [
            ["LAUNCH PLAN", "Ship beta Friday", "Budget 42K approved"], ["Call 98765 43210"], ["4111 1111 1111 1112"], ["2341 2341 2345"],
            ["Order 1000 2000 3000 4000"], ["Agenda", "1. Hire two people", "2. Fix the login page", "3. Password reset flow"],
            ["Pin the notes to the board"], ["Section 482913"], [], [""], ["0000 0000 0000 0000"]
        ] { XCTAssertEqual(YapSensitivePaperPolicy.findings(in: lines), [], "\(lines)") }
    }

    func testAHandOverThePageDoesNotOpenTheLock() {
        var watch = YapSensitivePaperWatch()
        watch.see(isSensitive: true)
        watch.see(isSensitive: false)
        XCTAssertTrue(watch.isSensitive)
        watch.see(isSensitive: false)
        XCTAssertFalse(watch.isSensitive)
        watch.see(isSensitive: true)
        watch.pageLeft()
        XCTAssertFalse(watch.isSensitive)
    }

    // MARK: - The Back of the Photo, and Talk to It

    func testTheSentenceOnTheBackIsTheOneSaidAroundIt() {
        let turns = [turn("We should go.", -20), turn("That is the old lighthouse. We came here in May.", 1.5), turn("What time is it?", -3)]
        func sentence(_ gate: YapCameraWordsGate, _ isQuarantined: @escaping (Date) -> Bool = { _ in false }) -> String? {
            YapPhotoBackPolicy.sentence(for: now, turns: turns, gate: gate, isQuarantined: isQuarantined)
        }
        XCTAssertEqual(sentence(open), "That is the old lighthouse.")
        for gate in [
            YapCameraWordsGate(isPrivacyLocked: true, isPhotoLocked: false, isGhostNearby: false),
            YapCameraWordsGate(isPrivacyLocked: false, isPhotoLocked: true, isGhostNearby: false),
            YapCameraWordsGate(isPrivacyLocked: false, isPhotoLocked: false, isGhostNearby: true)
        ] { XCTAssertNil(sentence(gate)) }
        XCTAssertNil(sentence(open) { _ in true }, "said near somebody in Ghost Mode, who has left since")
        XCTAssertNil(YapPhotoBackPolicy.sentence(for: now, turns: [turns[0]], gate: open, isQuarantined: { _ in false }))
        let long = YapPhotoBackPolicy.firstSentence(of: String(repeating: "word ", count: 90))
        XCTAssertLessThanOrEqual(long?.count ?? 999, YapPhotoBackPolicy.limit + 1)
    }

    func testWhatIsSaidToAPhotoIsOfferedAsItsCaption() {
        func caption(_ text: String, _ offset: TimeInterval = 2) -> String? { YapTalkToItPolicy.caption(from: text, offset: offset, gate: open) }
        XCTAssertEqual(caption("this is Amma's kitchen."), "This is Amma's kitchen.")
        XCTAssertEqual(caption("Okay so, this is the new desk"), "This is the new desk")
        XCTAssertEqual(caption("Yeh dekho, purana ghar"), "Purana ghar")
        XCTAssertEqual(caption("note that the switch is behind the door"), "The switch is behind the door")
        for text in ["this is", "", "what is this", "I think this is wrong", "dekho", "note that ..."] { XCTAssertNil(caption(text), text) }
        XCTAssertNil(caption("this is the desk", -1), "before the shutter it was about something else")
        XCTAssertNil(caption("this is the desk", YapTalkToItPolicy.window + 1))
        XCTAssertNil(YapTalkToItPolicy.caption(
            from: "this is the desk", offset: 1, gate: .init(isPrivacyLocked: false, isPhotoLocked: false, isGhostNearby: true)))
    }

    // MARK: - The One After

    func testTheOneAfterIsOnlyEverFromAfterAndOnlyWhenItIsBetter() {
        typealias After = YapOneAfterPolicy
        XCTAssertFalse(After.accepts(offset: 0, kept: 0))
        XCTAssertFalse(After.accepts(offset: -0.1, kept: 0), "nobody had pressed anything")
        XCTAssertTrue(After.accepts(offset: 1.5, kept: 0))
        XCTAssertFalse(After.accepts(offset: 1.51, kept: 0))
        XCTAssertFalse(After.accepts(offset: 1, kept: After.maximumFrames))

        let frames = [After.Frame(offset: 0.4, faceQualities: [0.5, 0.5]), .init(offset: 0.9, faceQualities: [0.8, 0.7]), .init(offset: 1.2, faceQualities: [0.95])]
        XCTAssertEqual(After.choice(photo: [0.4, 0.6], frames: frames, isPrivacyLocked: false), 1)
        XCTAssertNil(After.choice(photo: [0.4, 0.6], frames: frames, isPrivacyLocked: true))
        XCTAssertNil(After.choice(photo: [0.8, 0.8], frames: frames, isPrivacyLocked: false), "as good as it is")
        XCTAssertNil(After.choice(photo: [], frames: frames, isPrivacyLocked: false), "no faces, no question")
        XCTAssertNil(After.choice(photo: [0.1], frames: [.init(offset: -0.2, faceQualities: [1])], isPrivacyLocked: false))
        XCTAssertEqual(After.choice(photo: [0.6], frames: [.init(offset: 0.5, faceQualities: [0.61], hasLaughter: true)], isPrivacyLocked: false), 0)
    }

    // MARK: - The Door

    func testFacesAreCountedAndOnlyAskedAboutOnTheWayOut() {
        typealias Door = YapPhotoDoorPolicy
        XCTAssertNil(Door.offer(faces: 0, peopleNearby: 0, isGhostNearby: true, isAlreadyCovered: false))
        XCTAssertNil(Door.offer(faces: 2, peopleNearby: 2, isGhostNearby: false, isAlreadyCovered: false))
        XCTAssertNil(Door.offer(faces: 5, peopleNearby: 0, isGhostNearby: true, isAlreadyCovered: true))
        XCTAssertEqual(Door.offer(faces: 3, peopleNearby: 2, isGhostNearby: false, isAlreadyCovered: false)?.title, "Cover 3 Faces")
        XCTAssertEqual(Door.offer(faces: 1, peopleNearby: 0, isGhostNearby: false, isAlreadyCovered: false)?.title, "Cover 1 Face")
        XCTAssertEqual(Door.offer(faces: 1, peopleNearby: 9, isGhostNearby: true, isAlreadyCovered: false)?.coversByDefault, true)
        XCTAssertEqual(Door.offer(faces: 3, peopleNearby: 1, isGhostNearby: false, isAlreadyCovered: false)?.coversByDefault, false)
        let faces = (0..<3).map { YapRedactionRect(x: Double($0) / 4, y: 0, width: 0.1, height: 0.1) }
        XCTAssertEqual(Door.covered(faces, sparing: [1]), [faces[0], faces[2]])
    }

    // MARK: - Same Window, Later

    func testOnlyTheDayIsSaidOfTheSameWindow() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let place = YapPhotoPlace(token: "here", fingerprint: Data([1]))
        func photo(daysAgo: Double, place: YapPhotoPlace? = place, _ change: (inout YapVisualMoment) -> Void = { _ in }) -> YapVisualMoment {
            var moment = YapVisualMoment(capturedAt: now.addingTimeInterval(-daysAgo * 86_400), kind: .ambientPhoto, caption: "Secret", place: place)
            change(&moment)
            return moment
        }
        func match(_ moments: [YapVisualMoment], locked: Bool = false, _ distance: Double = 0.1) -> YapSameWindowPolicy.Match? {
            YapSameWindowPolicy.match(tokens: ["here", "next"], now: now, moments: moments, isPrivacyLocked: locked) { _ in distance }
        }
        let old = photo(daysAgo: 40)
        let found = try XCTUnwrap(match([old]))
        XCTAssertEqual(found.momentID, old.id)
        let line = YapSameWindowPolicy.line(for: found, now: now, calendar: calendar, locale: Locale(identifier: "en_GB"))
        XCTAssertEqual(line, "You stood here on 12 November")
        XCTAssertFalse(line.contains("Secret"))
        XCTAssertNil(match([old], locked: true))
        XCTAssertNil(match([old], 0.27), "another room")
        XCTAssertNil(match([photo(daysAgo: 0.5)]), "the same afternoon")
        XCTAssertNil(match([photo(daysAgo: 40, place: nil)]))
        XCTAssertNil(match([photo(daysAgo: 40, place: .init(token: "there", fingerprint: Data()))]))
        XCTAssertNil(match([photo(daysAgo: 40) { $0.protection = YapVisualProtection(isLocked: true) }]))
        XCTAssertNil(match([photo(daysAgo: 40) { $0.redaction = YapRedactionRecipe([.init(x: 0, y: 0, width: 0.5, height: 0.5)]) }]))
    }

    // MARK: - Pick It Up, Keep This Room, Dark and Still

    func testSomethingHeldCloseAndStillIsPickedUp() {
        var detector = YapPickItUpDetector()
        XCTAssertFalse(detector.see(lens: 0.2, at: 0))
        XCTAssertFalse(detector.see(lens: 0.21, at: 0.2))
        XCTAssertTrue(detector.see(lens: 0.2, at: 0.9))
        XCTAssertTrue(detector.isHolding)
        XCTAssertFalse(detector.see(lens: 0.38, at: 1), "a little further is still the same thing")
        XCTAssertTrue(detector.isHolding)
        XCTAssertTrue(detector.see(lens: 0.8, at: 1.2))
        XCTAssertFalse(detector.isHolding)
        for (time, lens) in [(2.0, 0.1), (2.3, 0.2), (2.6, 0.1), (2.9, 0.2), (3.2, 0.1)] { _ = detector.see(lens: lens, at: time) }
        XCTAssertFalse(detector.isHolding, "it is being moved about")
        XCTAssertFalse(detector.see(lens: nil, at: 4))
    }

    func testARoomIsOfferedAfterASlowTurnOnceAndNeverWithoutTheScanner() {
        func offers(_ turn: Double, seconds: Double = 12, lidar: Bool = true, known: Bool = false, locked: Bool = false) -> Int {
            var detector = YapRoomSweepDetector()
            return stride(from: 0, to: seconds, by: 0.1).filter {
                detector.see(turn: turn, at: $0, hasLiDAR: lidar, isKnownRoom: known, isPrivacyLocked: locked)
            }.count
        }
        XCTAssertEqual(offers(0.4), 1)
        XCTAssertEqual(offers(-0.4), 1)
        XCTAssertEqual(offers(0.4, seconds: 3), 0)
        XCTAssertEqual(offers(2), 0, "looking for something")
        XCTAssertEqual(offers(0.05), 0)
        XCTAssertEqual(offers(0.4, lidar: false), 0)
        XCTAssertEqual(offers(0.4, known: true), 0)
        XCTAssertEqual(offers(0.4, locked: true), 0)
    }

    func testALongExposureIsMentionedInTheDarkOnATable() {
        var detector = YapDarkAndStillDetector()
        XCTAssertFalse(detector.see(isoFraction: 0.6, turn: 0.001, at: 0))
        XCTAssertTrue(detector.see(isoFraction: 0.6, turn: 0.001, at: 1.6))
        XCTAssertTrue(detector.see(isoFraction: 0.6, turn: 0.2, at: 1.7))
        XCTAssertFalse(detector.isDarkAndStill)
        XCTAssertFalse(detector.see(isoFraction: 0.05, turn: 0, at: 9))
    }

    // MARK: - The Other Side of the Table

    func testAPhotoOnlyGoesForAPhotoOnceBothHaveSaidSo() throws {
        let table = UUID(), moment = YapVisualMoment(capturedAt: now, kind: .ambientPhoto)
        func shot(_ seat: UInt8, _ offset: TimeInterval, id: UUID = UUID(), table other: UUID? = nil) -> YapTableSwap.Shot {
            .init(id: id, table: other ?? table, seat: Data([seat]), takenAt: now.addingTimeInterval(offset))
        }
        let mine = shot(1, 0, id: moment.id)
        XCTAssertNil(YapTableSwap(mine: mine, theirs: shot(1, 2)), "one's own")
        XCTAssertNil(YapTableSwap(mine: mine, theirs: shot(2, 9)))
        XCTAssertNil(YapTableSwap(mine: mine, theirs: shot(2, 2, table: UUID())))
        let near = shot(2, -2)
        var swap = try XCTUnwrap(YapTableSwap.offer(for: mine, among: [shot(3, 5), near], isPrivacyLocked: false, isPhotoLocked: false))
        XCTAssertEqual(swap.theirs, near)
        XCTAssertNil(YapTableSwap.offer(for: mine, among: [near], isPrivacyLocked: true, isPhotoLocked: false))
        XCTAssertNil(YapTableSwap.offer(for: mine, among: [near], isPrivacyLocked: false, isPhotoLocked: true))

        func sends(_ moment: YapVisualMoment?, locked: Bool = false, ghost: Bool = false) -> Bool {
            swap.sendsMine(moment: moment, isPrivacyLocked: locked, isGhostNearby: ghost)
        }
        XCTAssertFalse(sends(moment))
        swap.theyApproved()
        XCTAssertFalse(sends(moment), "nobody has asked the user")
        swap.approveMine()
        XCTAssertTrue(sends(moment))
        XCTAssertFalse(sends(moment, locked: true))
        XCTAssertFalse(sends(nil), "undone")
        XCTAssertFalse(sends(moment, ghost: true), "not with its faces")
        var locked = moment
        locked.protection = YapVisualProtection(isLocked: true)
        XCTAssertFalse(sends(locked))
    }

    // MARK: - Films by the Light

    func testTheLightOnlyOrdersTheFilms() {
        let all = YapBuiltInFilmStock.all
        XCTAssertEqual(YapFilmOrderPolicy.sorted(all, kelvin: nil, iso: nil).map(\.code), all.map(\.code))
        XCTAssertEqual(YapFilmOrderPolicy.sorted(all, kelvin: 2_900, iso: 1_600).first?.code, "800T")
        XCTAssertTrue(["RVP50", "KR64", "EK100"].contains(YapFilmOrderPolicy.sorted(all, kelvin: 5_600, iso: 50).first?.code))
        for (kelvin, iso) in [(2_900.0, 1_600.0), (5_600, 50), (.nan, 400)] {
            XCTAssertEqual(Set(YapFilmOrderPolicy.sorted(all, kelvin: kelvin, iso: iso).map(\.code)), Set(all.map(\.code)))
        }
    }
}
