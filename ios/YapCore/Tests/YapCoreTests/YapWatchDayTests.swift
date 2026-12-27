import XCTest
@testable import YapCore
@testable import YapWatch
@testable import YapWatch

/// What a watch adds to a day: the lines of the timeline, the songs, and that this iPhone stops listening when its
/// owner has left.
final class YapWatchDayTests: XCTestCase {
    /// 14 November 2023, 22:13 UTC. Minutes from there.
    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }
    private func span(_ body: YapWatchBody, _ from: Double, _ to: Double) -> YapWatchSpan { YapWatchSpan(body: body, start: at(from), end: at(to)) }

    private func episode(_ from: Double, _ to: Double, _ speakers: [String] = ["You", "Maya"]) -> YapAmbientEpisode {
        var turns = speakers.enumerated().map { index, name in
            YapTranscriptTurn(speaker: name, text: "Something was said here", timestamp: at(from).addingTimeInterval(Double(index)), source: .ambient)
        }
        turns.append(YapTranscriptTurn(speaker: speakers[0], text: "", timestamp: at(to), source: .ambient))
        return YapAmbientTimeline.episode(of: turns)
    }

    private func quiet(_ from: Double, _ to: Double) -> YapAmbientTimelineRow { .item(.quiet(YapAmbientQuietGap(start: at(from), end: at(to)))) }
    private func gap(_ from: Double, _ to: Double, _ reason: YapRecordingPauseReason) -> YapAmbientTimelineRow {
        .gap(YapTimelineGapSpan(startDate: at(from), endDate: at(to), reason: reason))
    }

    /// The lines of a day whose rows are given newest first.
    private func lines(_ rows: [YapAmbientTimelineRow], _ change: (inout YapWatchDay) -> Void) -> [String] {
        var day = YapWatchDay()
        change(&day)
        return YapAmbientJournal.blocks(rows, watch: day).compactMap {
            guard case .interlude(let interlude) = $0 else { return nil }
            XCTAssertLessThanOrEqual(interlude.parts.count, 2)
            return interlude.text { _ in "T" }
        }
    }

    // MARK: - Qualified quiet

    func testAQuietHourSaysHowItWasQuiet() {
        let rows = [.item(.episode(episode(200, 205))), quiet(120, 200), .item(.episode(episode(100, 120)))]
        XCTAssertEqual(lines(rows) { _ in }, ["1 hr 20 min quiet"], "as without a watch")
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.still, 110, 210)] }, ["1 hr 20 min still and quiet"])
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.still, 120, 150)] }, ["1 hr 20 min quiet"], "too little is known")
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.onCharger, 130, 175)] }, ["Watch on charger · 45 min"])
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.offWrist, 120, 200)] }, ["Watch off · 1 hr 20 min"])
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.asleep, 125, 200)] }, ["Asleep"], "and nobody counts the hours")
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.onCharger, 130, 145)] }, ["1 hr 20 min quiet"], "a moment on the charger explains nothing")
    }

    func testAWalkIsWorthALineSoonerThanAnHour() {
        let rows = [.item(.episode(episode(60, 65))), quiet(20, 60), .item(.episode(episode(10, 20)))]
        XCTAssertEqual(lines(rows) { _ in }, [], "forty quiet minutes are only the space between two cards")
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.walking, 22, 57)] }, ["A quiet walk · 35 min"])
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.walking, 22, 30)] }, [])
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.still, 20, 60)] }, [])
    }

    func testAReasonThatIsKnownAlreadyIsNotSaidTwice() {
        let rows = [.item(.episode(episode(200, 205))), gap(130, 190, .user), quiet(120, 200), .item(.episode(episode(100, 120)))]
        XCTAssertEqual(lines(rows) { $0.spans = [self.span(.still, 100, 210)] }, ["Paused · 1 hr"])
    }

    func testWalkingAwayIsAGapWithItsReason() {
        XCTAssertEqual(lines([gap(0, 12, .awayFromPhone)]) { _ in }, ["Away from iPhone · 12 min"])
        XCTAssertEqual(
            YapAmbientInterlude([gap(0, 12, .awayFromPhone)])?.accessibilityText { _ in "" }, "Not recorded. Away from iPhone, 12 min")
        // With the watch on its charger this iPhone was listening. It would be untrue to say that nothing was recorded.
        let day = { (body: YapWatchBody) -> String? in
            var day = YapWatchDay()
            day.spans = [self.span(body, 0, 90)]
            let watch = YapAmbientInterlude.Watch(day: day, stretch: DateInterval(start: self.at(0), end: self.at(90)), episode: nil)
            return YapAmbientInterlude([self.quiet(0, 90)], watch: watch)?.accessibilityText { _ in "" }
        }
        XCTAssertEqual(day(.onCharger), "Quiet. Watch on charger, 1 hr 30 min")
        XCTAssertEqual(day(.asleep), "Not recorded. Asleep")
    }

    // MARK: - Stopped to talk, undivided

    func testStoppingToTalk() {
        let talk = [YapAmbientTimelineRow.item(.episode(episode(30, 34)))]
        XCTAssertEqual(lines(talk) { $0.spans = [self.span(.walking, 20, 29.9), self.span(.still, 29.9, 40)] }, ["Ran into Maya · 4 min"])
        let nobody = [YapAmbientTimelineRow.item(.episode(episode(30, 34, ["You", "Speaker 1"])))]
        XCTAssertEqual(lines(nobody) { $0.spans = [self.span(.walking, 20, 29.9)] }, ["Stopped to talk · 4 min"])
        for (name, change) in [
            ("they had stopped a while ago", { $0.spans = [self.span(.walking, 20, 29)] }),
            ("three steps are no walk", { $0.spans = [self.span(.walking, 29.5, 29.9)] }),
            ("they sat down in a train", { $0.spans = [self.span(.walking, 20, 29.9), self.span(.inTransit, 29.9, 40)] }),
            ("the telephone rang", {
                $0.spans = [self.span(.walking, 20, 29.9)]
                $0.calls = [YapWatchCall(direction: .incoming, start: self.at(29.9), end: self.at(34))]
            }),
        ] as [(String, (inout YapWatchDay) -> Void)] {
            XCTAssertFalse(lines(talk, change).contains { $0.hasPrefix("Ran into") || $0.hasPrefix("Stopped") }, name)
        }
    }

    func testUndivided() {
        let talk = [YapAmbientTimelineRow.item(.episode(episode(0, 40)))]
        let left = DateInterval(start: at(5), end: at(39))
        XCTAssertEqual(lines(talk) { $0.undivided = [left] }, ["Undivided · 40 min with Maya"])
        XCTAssertEqual(lines(talk) { _ in }, [], "nothing asked for attention, so there is nothing to praise")
        XCTAssertEqual(lines(talk) { $0.undivided = [left]; $0.turnedTo = [self.at(20)] }, [], "this iPhone was unlocked meanwhile")
        XCTAssertEqual(lines([.item(.episode(episode(0, 9)))]) { $0.undivided = [DateInterval(start: self.at(1), end: self.at(8))] }, [])
        XCTAssertEqual(lines([.item(.episode(episode(0, 40, ["You", "Maya", "Shyam"])))]) { $0.undivided = [left] }, ["Undivided · 40 min"])
    }

    // MARK: - Calls, runs, mornings

    func testACallIsSaidByWhoeverKnowsMore() {
        let rows = [.item(.episode(episode(60, 65))), gap(30, 42, .interruption), .item(.episode(episode(10, 20)))]
        XCTAssertEqual(lines(rows) { _ in }, ["On a call · 12 min"])
        let call = { (direction: YapWatchCall.Direction) in YapWatchCall(direction: direction, start: self.at(30), end: self.at(42)) }
        XCTAssertEqual(lines(rows) { $0.calls = [call(.outgoing)] }, ["Made a call · 12 min"])
        XCTAssertEqual(lines(rows) { $0.calls = [call(.incoming)] }, ["Took a call · 12 min"], "and once")
        XCTAssertEqual(lines(rows) { $0.calls = [call(.unknown)] }, ["On a call · 12 min"])
        // iOS says only that it rang: the microphone was gone for as long as the call was.
        XCTAssertEqual(lines(rows) { $0.calls = [YapWatchCall(direction: .incoming, start: self.at(30), end: self.at(30.2))] }, ["Took a call · 12 min"])
        // It rang, and the microphone was back at once: nobody can say that it was answered.
        XCTAssertEqual(lines([gap(30, 30.5, .interruption)]) { $0.calls = [YapWatchCall(direction: .incoming, start: self.at(30), end: self.at(30.5))] }, ["On a call · 30 sec"])
        // Another recording took the microphone, and the call was an hour before.
        XCTAssertEqual(lines([gap(100, 110, .interruption)]) { $0.calls = [YapWatchCall(direction: .incoming, start: self.at(30), end: self.at(30.5))] }, ["On a call · 10 min"])
    }

    func testTheMorningAndARun() {
        let rows = [YapAmbientTimelineRow.item(.episode(episode(100, 105)))]
        XCTAssertEqual(lines(rows) { $0.wakes = [YapWatchWake(date: self.at(10), snoozes: 2)] }, ["Up at T · two snoozes"])
        XCTAssertEqual(lines(rows) { $0.wakes = [YapWatchWake(date: self.at(10), snoozes: 0)] }, ["Up at T"])
        let run = DateInterval(start: at(40), end: at(72)), song = YapSongStampCard(title: "Discovery", artist: "Daft Punk", stampedAt: at(50))!
        XCTAssertEqual(lines(rows) { $0.runs = [run]; $0.songs = [song] }, ["Ran · 32 min · ♪ Discovery"])
        XCTAssertEqual(lines(rows) { $0.songs = [song] }, [], "a song alone is no line")
    }

    func testNeverMoreThanTwoThingsAndPlacesFirst() {
        let stay = YapTraceStay(
            id: "office", placeId: nil, label: "Office", precision: .named, start: at(45).timeIntervalSince1970, end: nil, devices: [], eventIds: [])
        let rows = [.item(.episode(episode(100, 140))), .trace(.arrived(stay)), quiet(20, 100), .item(.episode(episode(10, 20)))]
        let everything = lines(rows) {
            $0.undivided = [DateInterval(start: self.at(101), end: self.at(139))]
            $0.runs = [DateInterval(start: self.at(30), end: self.at(44))]
            $0.wakes = [YapWatchWake(date: self.at(25), snoozes: 1)]
            $0.spans = [self.span(.still, 20, 100)]
            $0.songs = [YapSongStampCard(title: "Discovery", artist: "", stampedAt: self.at(50))!]
        }
        XCTAssertEqual(everything, ["Arrived at Office · T · Up at T · one snooze"])
    }

    func testTheWatchNeverMakesARowOrADay() {
        let rows = [YapAmbientTimelineRow.item(.episode(episode(100, 105))), .item(.episode(episode(50, 60)))]
        var day = YapWatchDay()
        day.spans = [span(.still, 60, 100), span(.walking, 0, 30), span(.onCharger, 100, 200)]
        XCTAssertEqual(YapAmbientJournal.blocks(rows, watch: day), YapAmbientJournal.blocks(rows))
        var snapshot = YapAmbientTimelineSnapshot()
        XCTAssertEqual(snapshot.update(watch: YapAmbientTimeline.watchByDay(day, isPrivacyLocked: false)).isEmpty, false)
        XCTAssertEqual(snapshot.dayKeys, [])
        XCTAssertEqual(YapAmbientTimeline.watchByDay(day, isPrivacyLocked: true), [:], "nothing under Privacy Lock")
    }

    // MARK: - Soundtrack

    func testSongsGoToTheMomentTheyWereHeardIn() throws {
        let talk = episode(0, 20), key = YapVibesDates.dayKey(for: base, calendar: .current)
        var snapshot = YapAmbientTimelineSnapshot(), day = YapWatchDay()
        snapshot.update(days: [YapAmbientDay(key: key, items: [.episode(talk)])])
        day.songs = [YapSongStampCard(title: "Discovery", artist: "Daft Punk", stampedAt: at(4))!]
        snapshot.update(watch: YapAmbientTimeline.watchByDay(day, isPrivacyLocked: false))
        XCTAssertEqual(snapshot.songs(during: talk.id, on: key).map(\.title), ["Discovery"])
        snapshot.update(watch: YapAmbientTimeline.watchByDay(day, isPrivacyLocked: true))
        XCTAssertEqual(snapshot.songs(during: talk.id, on: key), [])
    }

    func testASongIsStampedOnceItWasListenedTo() {
        var ledger = YapWatchLedger()
        XCTAssertEqual(ledger.playing(title: "One", artist: "A", album: nil, at: at(0)), at(0.5))
        XCTAssertNil(ledger.playing(title: "One", artist: "A", album: nil, at: at(0.1)), "said again")
        ledger.playing(title: "Two", artist: "A", album: nil, at: at(0.2))
        XCTAssertEqual(ledger.day.songs, [], "the first was skipped")
        ledger.settle(at: at(0.6))
        XCTAssertEqual(ledger.day.songs, [])
        ledger.settle(at: at(0.75))
        XCTAssertEqual(ledger.day.songs.map(\.title), ["Two"])
        XCTAssertEqual(ledger.day.songs.first?.stampedAt, at(0.2), "when it began")
        ledger.playing(title: "Three", artist: "A", album: "B", at: at(4))
        ledger.stopped(at: at(8))
        ledger.playing(title: "TWO", artist: "a", album: nil, at: at(9))
        ledger.stopped(at: at(12))
        XCTAssertEqual(ledger.day.songs.map(\.title), ["Two", "Three"], "the same one within a quarter of an hour is one")
        XCTAssertNil(ledger.playing(title: "  ", artist: "A", album: nil, at: at(13)))
    }

    // MARK: - The ledger

    func testSpansFollowEachOtherAndNeverOverlap() {
        var ledger = YapWatchLedger()
        ledger.note(body: .still, at: at(0))
        ledger.note(body: .still, at: at(5))
        ledger.note(body: .walking, at: at(10))
        ledger.note(body: .still, at: at(4))
        XCTAssertEqual(ledger.day.spans, [span(.still, 0, 10), span(.walking, 10, 10), span(.still, 10, 10)], "also when the clock was set back")
        ledger.pause(at: at(20))
        ledger.note(body: .still, at: at(40))
        XCTAssertEqual(ledger.day.spans.last, span(.still, 40, 40), "nobody knows what was in between")
        XCTAssertNil({ () -> YapWatchBody? in var other = ledger; other.pause(at: self.at(41)); return other.currentBody }())
    }

    func testWhatGoesOnGoesOnWhileTheWatchIsThere() {
        var ledger = YapWatchLedger()
        ledger.touch(at: at(1))
        XCTAssertTrue(ledger.day.isEmpty)
        ledger.note(body: .still, at: at(0))
        ledger.touch(at: at(4))
        XCTAssertEqual(ledger.day.spans, [span(.still, 0, 0)], "not with every reading")
        ledger.touch(at: at(6))
        XCTAssertEqual(ledger.day.spans, [span(.still, 0, 6)])
        ledger.pause(at: at(7))
        ledger.touch(at: at(30))
        XCTAssertEqual(ledger.day.spans, [span(.still, 0, 7)], "and never over a time in which nothing may be known")
    }

    func testACallThatNobodyAnsweredIsNone() {
        var ledger = YapWatchLedger()
        ledger.callBegan(.incoming, at: at(0))
        ledger.callMissed()
        ledger.callEnded(at: at(1))
        XCTAssertEqual(ledger.day.calls, [])
        ledger.callBegan(.incoming, at: at(2))
        ledger.callBegan(.incoming, at: at(2.2))
        ledger.callEnded(at: at(12))
        XCTAssertEqual(ledger.day.calls, [YapWatchCall(direction: .incoming, start: at(2), end: at(12))])
    }

    func testForgettingTakesEverythingSince() {
        var ledger = YapWatchLedger()
        ledger.note(body: .still, at: at(0))
        ledger.note(body: .walking, at: at(10))
        ledger.playing(title: "One", artist: "", album: nil, at: at(9))
        ledger.stopped(at: at(12))
        ledger.woke(at: at(11), snoozes: 0)
        ledger.undivided(seconds: 600, until: at(12))
        ledger.forget(since: at(8))
        XCTAssertEqual(ledger.day.spans, [span(.still, 0, 8)])
        XCTAssertEqual([ledger.day.songs.count, ledger.day.wakes.count, ledger.day.undivided.count], [0, 0, 0])
        XCTAssertNil(ledger.currentBody)
    }

    func testNothingIsKeptForMoreThanAMonth() {
        var ledger = YapWatchLedger()
        ledger.note(body: .still, at: at(0))
        ledger.note(body: .walking, at: at(10))
        ledger.note(body: .still, at: at(10).addingTimeInterval(YapWatchLedger.keptFor + 60))
        XCTAssertEqual(ledger.day.spans.count, 2)
        XCTAssertEqual(ledger.day.spans.first?.body, .walking)
    }

    func testTheLedgerIsInAFileAndGoesWithIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = YapWatchLedgerFile(folder: folder)
        XCTAssertEqual(file.load(), YapWatchLedger())
        var ledger = YapWatchLedger()
        ledger.note(body: .still, at: at(0))
        ledger.note(body: .walking, at: at(1))
        XCTAssertTrue(file.save(ledger))
        XCTAssertEqual(file.load().day, ledger.day)
        XCTAssertNil(file.load().currentBody, "after Yap was closed nobody knows whether it still goes on")
        XCTAssertTrue(file.remove())
        XCTAssertTrue(file.remove())
        XCTAssertEqual(file.load(), YapWatchLedger())
    }

    func testNothingIsAdmittedUnlessAllThreeAllowIt() {
        for locked in [false, true] {
            for ghost in [false, true] {
                for ambient in [false, true] {
                    XCTAssertEqual(
                        YapWatchLedger.Admission(isLocked: locked, isGhost: ghost, isAmbientOn: ambient).isGranted, !locked && !ghost && ambient)
                }
            }
        }
    }

    // MARK: - Presence follows the wrist

    private func present(_ body: YapWatchBody? = .still, phone: YapWristPresence.Phone = .still) -> YapWristPresence {
        var presence = YapWristPresence()
        presence.connected(at: base)
        if let body { presence.note(body: body, at: base) }
        presence.note(phone: phone, at: base)
        return presence
    }

    private func after(_ seconds: TimeInterval) -> Date { base.addingTimeInterval(seconds) }

    func testWalkingOutOfTheRoomStopsTheIPhone() {
        var presence = present(.walking)
        for second in stride(from: 0.0, through: 4, by: 2) { presence.note(strength: -92, at: after(second)) }
        XCTAssertFalse(presence.isAway, "not at once")
        presence.note(strength: -95, at: after(8))
        XCTAssertTrue(presence.isAway)
        XCTAssertEqual(presence.leftAt, base, "and what was heard since the first weak reading goes")
        presence.note(strength: -70, at: after(60))
        XCTAssertTrue(presence.isAway, "one good reading may be a door that opened")
        for second in stride(from: 62.0, through: 70, by: 2) { presence.note(strength: -60, at: after(second)) }
        XCTAssertFalse(presence.isAway, "and back")
        XCTAssertNil(presence.leftAt)
    }

    func testALostLinkIsAsGoodAsHavingLeft() {
        for (body, wait) in [(YapWatchBody.walking, 4.0), (.still, 10)] {
            var presence = present(body)
            presence.disconnected(at: after(0))
            XCTAssertFalse(presence.isAway)
            XCTAssertEqual(presence.nextDeadline, after(wait))
            presence.tick(at: after(wait - 0.1))
            XCTAssertFalse(presence.isAway)
            presence.tick(at: after(wait))
            XCTAssertTrue(presence.isAway, "\(body)")
            // Being linked again is not being near again.
            presence.connected(at: after(100))
            XCTAssertTrue(presence.isAway)
            presence.note(strength: -60, at: after(101))
            presence.note(strength: -60, at: after(103))
            XCTAssertFalse(presence.isAway)
        }
        var brief = present(.still)
        brief.disconnected(at: after(0))
        brief.connected(at: after(3))
        brief.tick(at: after(60))
        XCTAssertFalse(brief.isAway, "a link that came back at once")
    }

    func testAnIPhoneThatDoesNotKnowWhetherItIsCarriedStopsToo() {
        var presence = present(.still, phone: .unknown)
        presence.disconnected(at: after(0))
        presence.tick(at: after(10))
        XCTAssertTrue(presence.isAway)
    }

    func testAnIPhoneInAPocketGoesOn() {
        var presence = present(.walking, phone: .moving)
        presence.disconnected(at: after(0))
        presence.tick(at: after(300))
        XCTAssertFalse(presence.isAway, "carried along, and only the link is bad")
        XCTAssertNil(presence.nextDeadline)
        presence.note(phone: .still, at: after(301))
        presence.tick(at: after(302))
        XCTAssertFalse(presence.isAway, "put down just now: the time counts from here")
        presence.tick(at: after(305))
        XCTAssertTrue(presence.isAway)
        // Somebody else picks it up.
        presence.note(phone: .moving, at: after(400))
        presence.tick(at: after(500))
        XCTAssertTrue(presence.isAway, "that is not its owner coming back")
        presence.ownerIsHere(at: after(501))
        XCTAssertFalse(presence.isAway, "unlocking it is")
        presence.note(phone: .still, at: after(502))
        presence.tick(at: after(900))
        XCTAssertFalse(presence.isAway, "and without the watch nothing more is concluded")
    }

    func testAnIPhoneIsStillOnceItHasNotTurnedForAWhile() {
        var stillness = YapStillness()
        XCTAssertEqual(stillness.note(x: 0, y: 0, z: -1, uptime: 0), .unknown)
        XCTAssertEqual(stillness.note(x: 0.01, y: 0, z: -1, uptime: 2), .unknown)
        XCTAssertEqual(stillness.note(x: 0, y: 0.02, z: -0.99, uptime: 4.1), .still)
        XCTAssertEqual(stillness.note(x: 0.3, y: 0, z: -0.95, uptime: 4.3), .moving, "picked up")
        XCTAssertEqual(stillness.note(x: 0.3, y: 0.01, z: -0.95, uptime: 6), .unknown)
        XCTAssertEqual(stillness.note(x: 0.3, y: 0, z: -0.95, uptime: 9), .still, "and put down")
        XCTAssertEqual(stillness.note(x: 0, y: 0, z: 0, uptime: 10), .moving, "falling")
        XCTAssertEqual(stillness.note(x: .nan, y: 0, z: 0, uptime: 11), .moving)
    }

    func testAWatchOnATableSaysNothingAboutAnybody() {
        for body in [YapWatchBody.offWrist, .onCharger] {
            var presence = present(body)
            XCTAssertFalse(presence.isArmed)
            presence.disconnected(at: after(0))
            presence.tick(at: after(100))
            XCTAssertFalse(presence.isAway)
        }
        var never = present(nil)
        never.disconnected(at: after(0))
        never.tick(at: after(100))
        XCTAssertFalse(never.isAway, "nor does one that has not said anything")
        // Taken off in another room: its owner is not back for that.
        var left = present(.walking)
        left.disconnected(at: after(0))
        left.tick(at: after(10))
        left.connected(at: after(20))
        left.note(body: .offWrist, at: after(21))
        XCTAssertTrue(left.isAway)
    }

    func testEachSessionIsJudgedAnew() {
        var presence = present(.still)
        presence.disconnected(at: after(0))
        presence.tick(at: after(10))
        XCTAssertTrue(presence.isAway)
        presence.restart()
        XCTAssertFalse(presence.isAway)
        XCTAssertFalse(presence.isArmed, "Ambient Listening was switched on with the watch away")
        presence.connected(at: after(20))
        XCTAssertTrue(presence.isArmed)
        presence.note(strength: 127, at: after(21))
        presence.note(strength: .nan, at: after(22))
        XCTAssertNil(presence.nextDeadline, "readings that are none")
    }

    // MARK: - The capture

    func testTheWatchHoldsAmbientAndNeverAMeeting() {
        var holds = YapAmbientHolds()
        XCTAssertTrue(holds.setWatch(true))
        XCTAssertEqual(holds.begin(pausedFor: []), [.user])
        XCTAssertFalse(holds.setMeeting(isActive: true), "a meeting is recorded wherever the watch is")
        XCTAssertTrue(holds.setMeeting(isActive: false))
        XCTAssertTrue(holds.set(true, byFlip: true))
        XCTAssertTrue(holds.setWatch(false), "the flip holds on")
        XCTAssertFalse(holds.set(false, byFlip: true))
    }

    func testNoClockAndNoMacEverGetsAReasonOfTheWatch() throws {
        let watch = YapRecordingPauseReason.allCases.filter(\.isFromWatch)
        XCTAssertEqual(watch, [.awayFromPhone, .asleep, .watchOffWrist, .watchOnCharger])
        for reason in watch {
            var clock = YapRecordingClock(startedAt: base)
            XCTAssertFalse(clock.pause(at: at(1), reason: reason))
            XCTAssertFalse(clock.isPaused)
        }
        // And the gaps are read back as they were written.
        for reason in YapRecordingPauseReason.allCases {
            let gap = YapTimelineGapSpan(startDate: at(0), endDate: at(1), reason: reason)
            XCTAssertEqual(try JSONDecoder().decode(YapTimelineGapSpan.self, from: JSONEncoder().encode(gap)), gap)
        }
        var recorder = YapTimelineGapRecorder()
        _ = recorder.update(isCapturing: true, sessionId: nil, reasons: [.awayFromPhone, .asleep], at: at(0))
        XCTAssertEqual(recorder.currentReason, .asleep)
        _ = recorder.update(isCapturing: true, sessionId: nil, reasons: [.awayFromPhone, .user], at: at(1))
        XCTAssertEqual(recorder.currentReason, .user)
    }

    // MARK: - What the watch hears in place of the iPhone

    /// Loud and quiet stretches, in seconds, at 16 kHz.
    private func sound(_ stretches: [(isLoud: Bool, seconds: Double)]) -> [Float] {
        stretches.flatMap { one in (0..<Int(one.seconds * 16_000)).map { one.isLoud ? 0.2 * sin(Float($0) * 0.3) : 0 } }
    }

    func testTheEarPlacesWhatItHearsByTheRecordingAndNotByWhenItArrives() throws {
        let start = Date(timeIntervalSince1970: 1_798_300_000)
        var ear = YapWatchEar(startedAt: start), said: [(utterance: YapUtterance, startedAt: Date)] = []
        // In packets of eight frames, all of them at once.
        let samples = sound([(false, 2), (true, 1), (false, 3), (true, 2), (false, 0.5)])
        for first in stride(from: 0, to: samples.count, by: 2_560) { said += ear.append(Array(samples[first..<min(first + 2_560, samples.count)])) }
        XCTAssertEqual(said.count, 1)
        // With a little of the quiet before it.
        XCTAssertEqual(said[0].startedAt.timeIntervalSince(start), 1.7, accuracy: 0.05)
        let last = try XCTUnwrap(ear.finish())
        XCTAssertEqual(last.startedAt.timeIntervalSince(start), 5.7, accuracy: 0.05)
        XCTAssertGreaterThan(last.utterance.duration, 2)
        XCTAssertNil(ear.finish())
    }

    func testWhatTheEarDropsIsGoneAndTheRestStaysInItsPlace() throws {
        let start = Date(timeIntervalSince1970: 1_798_300_000)
        var ear = YapWatchEar(startedAt: start)
        XCTAssertTrue(ear.append(sound([(true, 4)])).isEmpty)
        ear.drop()
        XCTAssertNil(ear.finish())
        let said = ear.append(sound([(false, 1), (true, 1), (false, 2)]))
        XCTAssertEqual(said.count, 1)
        XCTAssertEqual(said[0].startedAt.timeIntervalSince(start), 4.7, accuracy: 0.05)
    }

    func testTheWatchListensOnlyForAnIPhoneThatNothingElseHolds() {
        var holds = YapAmbientHolds()
        XCTAssertFalse(holds.isHeldByWatchAlone)
        _ = holds.setWatch(true)
        XCTAssertTrue(holds.isHeldByWatchAlone)
        for hold in [
            { (holds: inout YapAmbientHolds, isOn: Bool) in _ = holds.set(isOn, byFlip: false) }, { _ = $0.set($1, byFlip: true) }, { _ = $0.setGhost($1) },
            { _ = $0.setMeeting(isActive: $1) }, { _ = $0.setJot($1) },
        ] {
            hold(&holds, true)
            XCTAssertFalse(holds.isHeldByWatchAlone)
            hold(&holds, false)
            XCTAssertTrue(holds.isHeldByWatchAlone)
        }
        // Talking into the watch is a dictation: Ambient Listening does not take it down as well, and a meeting does.
        holds = YapAmbientHolds()
        XCTAssertTrue(holds.setJot(true))
        XCTAssertFalse(holds.setMeeting(isActive: true))
        XCTAssertTrue(holds.setMeeting(isActive: false))
        XCTAssertFalse(holds.setJot(false))
    }

    func testWhatIsSaidIntoTheWatchIsADictation() throws {
        XCTAssertEqual(YapDictationSource.watch.displayLabel, "Watch")
        XCTAssertEqual(try JSONDecoder().decode([YapDictationSource].self, from: Data(#"["watch","something new"]"#.utf8)), [.watch, .app])
        // A Mac from before there were watches takes it for one of the iPhone's.
        XCTAssertEqual(YapDictationSource.watch.syncValue, "app")
        XCTAssertTrue(YapWidgetDictationSourceFilter.thisDevice.includes(.watch))
        XCTAssertFalse(YapWidgetDictationSourceFilter.computer.includes(.watch))
    }
}
