import Foundation
import XCTest
@testable import YapCore

/// Activity on the timeline as one closed line for each run of it, and everything else where it was.
final class YapAmbientActivityCollapseTests: XCTestCase {
    /// 2027-01-15 08:00 UTC.
    private let start: Double = 1_800_000_000

    private func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: start + minutes * 60) }

    private func stay(_ id: String, _ label: String) -> YapTraceStay {
        YapTraceStay(id: id, label: label, precision: .named, start: start, end: nil, devices: [], eventIds: [])
    }

    private func place(_ id: String, _ label: String) -> YapAmbientTraceRow { .place(stay(id, label), section: id) }

    /// `seconds` nil: it goes on.
    private func work(_ id: String, seconds: Double?, kind: YapTraceEvent.Kind = .work) -> YapAmbientTraceRow {
        .work(YapTraceEvent(
            id: id, kind: kind, start: start, end: seconds.map { start + $0 }, rev: start, expires: start + 86_400,
            deviceId: "mac", deviceName: "Mac Studio", deviceClass: .mac,
            work: kind == .work ? .init(appId: "com.apple.dt.Xcode", app: "Xcode") : nil,
            device: kind == .device ? .init(type: .snap) : nil))
    }

    private func group(_ rows: [YapAmbientTraceRow]) -> YapAmbientActivityGroup { .init(id: "g", rows: rows) }

    private func moment(_ minutes: Double) -> YapAmbientJournalBlock {
        let turn = YapTranscriptTurn(speaker: "Maya", text: "Okay then.", timestamp: at(minutes), source: .ambient)
        return .moment(YapAmbientEpisode(
            id: "episode-\(minutes)", turns: [turn], start: at(minutes), end: at(minutes + 1), speakers: ["Maya"], wordCount: 2,
            dominantMood: nil, headline: "Okay then.", preview: "", openLoops: [], decisions: [], bookmarks: []))
    }

    private func meeting(_ minutes: Double) -> YapAmbientJournalBlock {
        .meeting(YapAmbientMeetingMarker(
            id: "iphone-\(minutes)", title: "Sync", start: at(minutes), end: at(minutes + 30), turnCount: 3, isRecording: false))
    }

    private func photos(_ minutes: Double) -> YapAmbientJournalBlock {
        .photos([YapVisualMoment(capturedAt: at(minutes), kind: .ambientPhoto, useAsDayCover: false, calendar: .current)])
    }

    private func interlude() throws -> YapAmbientJournalBlock {
        .interlude(try XCTUnwrap(YapAmbientInterlude([.trace(.arrived(stay("arrived", "Office")))])))
    }

    // MARK: Grouping

    func testARunOfActivityIsOneEntryAndEverythingElseStaysWhereItIs() throws {
        let first = [place("p1", "Office"), work("a", seconds: 60), work("b", seconds: 60)]
        let second = [work("c", seconds: 60)]
        let third = [work("d", seconds: 60), work("e", seconds: 60)]
        let moment = moment(100), photos = photos(80), meeting = meeting(40), interlude = try interlude()
        let blocks = [moment] + first.map(YapAmbientJournalBlock.trace) + [photos, interlude]
            + second.map(YapAmbientJournalBlock.trace) + [meeting] + third.map(YapAmbientJournalBlock.trace)

        XCTAssertEqual(YapAmbientJournal.groupedEntries(blocks), [
            .block(moment),
            .activityGroup(.init(id: "activity-group-trace-place-p1", rows: first)),
            .block(photos), .block(interlude),
            .activityGroup(.init(id: "activity-group-trace-c", rows: second)),
            .block(meeting),
            .activityGroup(.init(id: "activity-group-trace-d", rows: third)),
        ])
    }

    func testNothingIsLostAndEveryEntryHasItsOwnID() throws {
        let blocks = [.trace(work("a", seconds: 1)), moment(9), .trace(work("b", seconds: 1)), .trace(work("c", seconds: 1)), try interlude()]
        let entries = YapAmbientJournal.groupedEntries(blocks)
        let unfolded = entries.flatMap { entry -> [YapAmbientJournalBlock] in
            switch entry {
            case .block(let block): return [block]
            case .activityGroup(let group): return group.rows.map(YapAmbientJournalBlock.trace)
            }
        }
        XCTAssertEqual(unfolded, blocks)
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        XCTAssertTrue(Set(entries.map(\.id)).isDisjoint(with: ["trace-a", "trace-b"]), "a group is not its first row")
    }

    func testWithoutActivityThereAreNoGroups() {
        XCTAssertEqual(YapAmbientJournal.groupedEntries([]), [])
        let kept = [moment(3), photos(2), meeting(1)]
        XCTAssertEqual(YapAmbientJournal.groupedEntries(kept), kept.map(YapAmbientJournalEntry.block))
        XCTAssertEqual(YapAmbientJournal.groupedEntries(kept).map(\.id), kept.map(\.id), "a block keeps its id")
    }

    // MARK: What the closed line says

    func testSpansAreCountedAndPlacesOnlyWhenThereIsNothingElse() {
        XCTAssertEqual(group([place("p", "Office"), work("a", seconds: 1), work("b", seconds: nil)]).spanCount, 2)
        XCTAssertEqual(group([place("p", "Office"), work("snap", seconds: 0, kind: .device)]).spanCount, 1)
        XCTAssertEqual(group([place("p", "Office"), place("q", "Home")]).spanCount, 2)
    }

    func testTheTimeIsOfWorkThatIsOver() {
        XCTAssertEqual(group([place("p", "Office"), work("a", seconds: 300), work("b", seconds: 180)]).totalDurationSeconds, 480)
        XCTAssertEqual(group([work("a", seconds: 300), work("b", seconds: nil)]).totalDurationSeconds, 300, "one goes on")
        XCTAssertEqual(group([work("a", seconds: 300), work("b", seconds: -900)]).totalDurationSeconds, 300, "the clock was set back")
        XCTAssertEqual(group([work("a", seconds: 300), work("snap", seconds: 60, kind: .device)]).totalDurationSeconds, 300)
        XCTAssertEqual(group([place("p", "Office")]).totalDurationSeconds, 0)
    }

    func testTheTitleNamesAPlaceWhenThereIsOne() {
        let span = work("a", seconds: 60)
        XCTAssertEqual(group([span]).title, "Activity")
        XCTAssertEqual(group([place("p", ""), span]).title, "Activity", "a place without a name")
        XCTAssertEqual(group([place("p", "Office"), span]).title, "Activity · Office")
        XCTAssertEqual(group([place("p", "Office"), span, place("q", "Office")]).title, "Activity · Office", "come back to")
        let two = group([place("p", "Office"), span, place("q", "Home"), place("r", "Office")])
        XCTAssertEqual(two.title, "Activity")
        XCTAssertEqual(two.placeLabels, ["Office", "Home"])
    }

    func testTheSummarySaysHowManyAndHowLong() {
        XCTAssertEqual(group([work("a", seconds: nil)]).summary, "1 span")
        XCTAssertEqual(group([work("a", seconds: nil), work("b", seconds: 0)]).summary, "2 spans")
        XCTAssertEqual(group([work("a", seconds: 59)]).summary, "1 span · <1m")
        XCTAssertEqual(group([work("a", seconds: 3_900)]).summary, "1 span · 1h 5m")
        let many = (0..<14).map { work("s\($0)", seconds: 35) }
        XCTAssertEqual(group([place("p", "Office")] + many).summary, "14 spans · 8m")
    }
}
