import Foundation
import XCTest

@testable import yap_helper

/// The Activity list opens with every section closed, and says on one line what is in each.
@MainActor
final class AmbientTraceCollapseTests: XCTestCase {
    private let start: Double = 1_800_000_000

    /// `seconds` nil: it goes on.
    private func event(_ id: String, seconds: Double?, kind: AmbientTraceEvent.Kind = .work) -> AmbientTraceEvent {
        AmbientTraceEvent(
            id: id, kind: kind, start: start, end: seconds.map { start + $0 }, rev: start, expires: start + 86_400,
            deviceId: "mac", deviceName: "Mac Studio", deviceClass: .mac,
            work: kind == .work ? .init(appId: "com.apple.dt.Xcode", app: "Xcode") : nil,
            device: kind == .device ? .init(type: .snap) : nil)
    }

    private func section(_ id: String, _ rows: [String]) -> AmbientTraceSection {
        AmbientTraceSection(id: id, stay: nil, rows: rows.map { event($0, seconds: 60) })
    }

    // MARK: Open or closed

    func testASectionIsClosedUntilSomebodyOpensIt() {
        for section in [section("from-a", ["a", "b"]), section("stay-p", [])] {
            XCTAssertFalse(AmbientTraceList.isSectionExpanded(section, expanded: [], openID: nil))
        }
    }

    func testOnlyTheSectionThatWasOpenedIsOpen() {
        let first = section("from-a", ["a", "b"]), second = section("from-c", ["c"])
        XCTAssertTrue(AmbientTraceList.isSectionExpanded(first, expanded: ["from-a"], openID: nil))
        XCTAssertFalse(AmbientTraceList.isSectionExpanded(second, expanded: ["from-a"], openID: nil))
        XCTAssertTrue(AmbientTraceList.isSectionExpanded(first, expanded: ["from-a", "from-c"], openID: "c"))
    }

    func testTheSectionOfTheSpanBeingLookedAtIsOpen() {
        let first = section("from-a", ["a", "b"]), second = section("from-c", ["c"])
        XCTAssertTrue(AmbientTraceList.isSectionExpanded(first, expanded: [], openID: "b"))
        XCTAssertFalse(AmbientTraceList.isSectionExpanded(second, expanded: [], openID: "b"))
        XCTAssertFalse(AmbientTraceList.isSectionExpanded(first, expanded: [], openID: "gone"))
        XCTAssertFalse(AmbientTraceList.isSectionExpanded(first, expanded: [], openID: "from-a"), "a section is not a span")
        XCTAssertFalse(AmbientTraceList.isSectionExpanded(first, expanded: ["a"], openID: nil), "and a span is not a section")
    }

    // MARK: What the closed line says

    func testTheSummarySaysHowMany() {
        XCTAssertEqual(AmbientTraceList.summary(for: []), "0 spans")
        XCTAssertEqual(AmbientTraceList.summary(for: [event("a", seconds: nil)]), "1 span", "it goes on")
        XCTAssertEqual(AmbientTraceList.summary(for: [event("a", seconds: nil), event("b", seconds: 0)]), "2 spans")
        XCTAssertEqual(AmbientTraceList.summary(for: [event("a", seconds: -60)]), "1 span", "the clock was set back")
        XCTAssertEqual(AmbientTraceList.summary(for: [event("a", seconds: 60, kind: .device)]), "1 span", "a photo takes no time")
    }

    func testTheSummarySaysHowLong() {
        XCTAssertEqual(AmbientTraceList.summary(for: [event("a", seconds: 59)]), "1 span · <1m")
        XCTAssertEqual(AmbientTraceList.summary(for: [event("a", seconds: 60)]), "1 span · 1m")
        XCTAssertEqual(AmbientTraceList.summary(for: [event("a", seconds: 3_600), event("b", seconds: 300)]), "2 spans · 1h 5m")
        XCTAssertEqual(AmbientTraceList.summary(for: [event("a", seconds: 300), event("b", seconds: nil)]), "2 spans · 5m")
        // Short ones are added up before they are rounded. The iPhone's tests hold the same line.
        XCTAssertEqual(AmbientTraceList.summary(for: (0..<14).map { event("s\($0)", seconds: 35) }), "14 spans · 8m")
    }
}
