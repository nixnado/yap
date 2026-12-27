import XCTest
@testable import YapCore

final class YapSpeakerAssignmentTests: XCTestCase {
    private func person(_ name: String, isYou: Bool = false) -> YapPersonSummary {
        YapPersonSummary(
            id: "name:\(name.lowercased())", name: name, isYou: isYou, strength: .none,
            conversations: [], record: YapRecognitionRecord(answers: []), topics: [], linkedYapperID: nil
        )
    }

    private func options(_ query: String = "", current: String = "Speaker 2") -> YapSpeakerAssignmentOptions {
        let shares = ["Speaker 2", "Priya", "You", "Speaker 3", "Room", "Renée"].map {
            YapSpeakerTalkShare(speaker: $0, words: 4, turns: 2, fraction: 1 / 6)
        }
        return YapSpeakerAssignmentOptions(
            currentSpeaker: current, shares: shares,
            people: [person("PRIYA"), person("Maya"), person(" maya "), person("Me"), person("Self", isYou: true), person("Priyanka")],
            query: query
        )
    }

    func testMeetingNamesWinAndSelfAppearsOnlyOnce() {
        let all = options()
        XCTAssertTrue(all.showYou)
        XCTAssertEqual(all.inMeeting.map(\.speaker), ["Priya", "Renée"])
        XCTAssertEqual(all.people.map(\.name), ["Maya", "Priyanka"])
        XCTAssertFalse(options(current: "You").showYou)
        XCTAssertFalse(options(current: "me").showYou)
        let named = options(current: "Priya")
        XCTAssertEqual(named.inMeeting.map(\.speaker), ["Renée"])
        XCTAssertEqual(named.people.map(\.name), ["Maya", "Priyanka"])
    }

    func testSearchAndReturnUseExistingSpellingOrCleanTheNewName() {
        let partial = options(" PRi ")
        XCTAssertFalse(partial.showYou)
        XCTAssertEqual(partial.inMeeting.map(\.speaker), ["Priya"])
        XCTAssertEqual(partial.people.map(\.name), ["Priyanka"])
        XCTAssertEqual(options("rene").inMeeting.map(\.speaker), ["Renée"])
        XCTAssertEqual(options("priya").submittedName, "Priya")
        XCTAssertNil(options("priya").customName)
        XCTAssertEqual(options("MAYA").submittedName, "Maya")
        XCTAssertEqual(options("me").submittedName, "You")
        XCTAssertNil(options("You", current: "You").submittedName)
        XCTAssertNil(options("Speaker 2").submittedName)
        XCTAssertNil(options("   ").submittedName)
        XCTAssertEqual(options("  Jo\nLee ").customName, "Jo Lee")
        XCTAssertEqual(options("  Jo\nLee ").submittedName, "Jo Lee")
        XCTAssertEqual(options("Maya", current: "maya").customName, "Maya")
    }

    func testAssignmentRechecksPersistedLockAndDamagedSettingsBeforeMerging() throws {
        let suite = "yap.speaker.assignment.\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = YapSharedStore(customContainerURL: folder, customDefaults: defaults, enableDarwinNotifications: false)
        let meeting = UUID()
        let turns = ["Speaker 2", "Priya", "speaker 2"].enumerated().map { index, name in
            YapTranscriptTurn(speaker: name, text: "One", timestamp: Date(timeIntervalSince1970: Double(index)),
                              source: .meeting, sessionId: meeting)
        }
        store.saveTurns(turns)
        let name = try XCTUnwrap(options("priya").submittedName)
        func assign() -> Int {
            store.renameSpeaker(inMeetingID: YapMeetingLibrary.localID(meeting), from: "Speaker 2", to: name)
        }
        XCTAssertTrue(store.saveSettings(YapSettings(privacyLockEnabled: true)))
        XCTAssertEqual(assign(), 0)
        XCTAssertTrue(store.saveSettings(YapSettings(), explicitUnlock: true))
        let file = folder.appendingPathComponent("yap.shared.settings.v1.json")
        let good = try Data(contentsOf: file)
        try Data("{".utf8).write(to: file)
        XCTAssertEqual(assign(), 0)
        XCTAssertEqual(store.loadTurns().map(\.speaker), turns.map(\.speaker))
        try good.write(to: file)
        XCTAssertEqual(assign(), 2)
        let shares = YapMeetingSpeakers.shares(turns: store.loadTurns())
        XCTAssertEqual(shares.map(\.speaker), ["Priya"])
        XCTAssertEqual(shares.first?.turns, 3)
        XCTAssertEqual(shares.first?.fraction, 1)
    }
}
