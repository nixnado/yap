import Foundation
import XCTest
@testable import yap_helper

final class MakimaJournalCLITests: XCTestCase {
    private func makeTempSupport() throws -> (home: URL, support: URL, config: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("yap-journal-cli-test-\(UUID().uuidString)", isDirectory: true)
        let support = root.appendingPathComponent("Library/Application Support/yap", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (root, support, support.appendingPathComponent("config.json"))
    }

    func testPrivacyLockFailsClosedOnFlagConfigAndCorruptJSON() throws {
        let (_, _, config) = try makeTempSupport()

        // Missing config with no env lock -> unlocked
        XCTAssertFalse(JournalCLI.isPrivacyLocked(configURL: config, env: [:]))

        // Explicit env lock -> locked
        XCTAssertTrue(JournalCLI.isPrivacyLocked(configURL: config, env: ["YAP_PRIVACY_LOCK": "1"]))

        // Persisted privacyLockEnabled = true -> locked
        try Data("{\"privacyLockEnabled\": true}".utf8).write(to: config)
        XCTAssertTrue(JournalCLI.isPrivacyLocked(configURL: config, env: [:]))

        // Persisted privacyLockEnabled = false -> unlocked
        try Data("{\"privacyLockEnabled\": false}".utf8).write(to: config)
        XCTAssertFalse(JournalCLI.isPrivacyLocked(configURL: config, env: [:]))

        // Corrupt JSON -> fail closed (locked)
        try Data("{corrupt json".utf8).write(to: config)
        XCTAssertTrue(JournalCLI.isPrivacyLocked(configURL: config, env: [:]))
    }

    /// Which settings let this Mac answer a paired iPhone, and which the CLI: that one takes silence for "off", no more.
    func testOnlySettingsThatSayItIsOffAreNoLock() throws {
        let (_, _, config) = try makeTempSupport()
        func isLocked(_ env: [String: String] = [:]) -> [Bool] {
            [JournalCLI.isPersistedPrivacyLocked(configURL: config, env: env), JournalCLI.isPrivacyLocked(configURL: config, env: env)]
        }
        XCTAssertEqual(isLocked(), [true, false], "no file")
        let off = #""ambientEncryptWithSecureEnclave": false"#
        let cases: [(String, String, [Bool])] = [
            ("said so", "{\(off)}", [false, false]),
            ("both said so", #"{\#(off), "privacyLockEnabled": false, "privacyLocked": false}"#, [false, false]),
            ("not muted", #"{\#(off), "privacyMuted": false, "privacyMuteUntil": null}"#, [false, false]),
            ("nothing in it", "{}", [true, false]),
            ("the vault is not in it", #"{"privacyLockEnabled": false}"#, [true, false]),
            ("the vault", #"{"ambientEncryptWithSecureEnclave": true}"#, [true, true]),
            ("the lock", #"{\#(off), "privacyLockEnabled": true}"#, [true, true]),
            ("the lock by its other name", #"{\#(off), "privacyLocked": true}"#, [true, true]),
            ("muted", #"{\#(off), "privacyMuted": true}"#, [true, false]),
            ("muted for a while", #"{\#(off), "privacyMuteUntil": 12}"#, [true, false]),
            ("null for the vault", #"{"ambientEncryptWithSecureEnclave": null}"#, [true, true]),
            ("a number for the vault", #"{"ambientEncryptWithSecureEnclave": 0}"#, [true, true]),
            ("a word for the vault", #"{"ambientEncryptWithSecureEnclave": "false"}"#, [true, true]),
            ("null for the lock", #"{\#(off), "privacyLockEnabled": null}"#, [true, true]),
            ("a number for the lock", #"{\#(off), "privacyLockEnabled": 0}"#, [true, true]),
            ("a word for the lock", #"{\#(off), "privacyLockEnabled": "no"}"#, [true, true]),
            ("a list for the lock", #"{\#(off), "privacyLockEnabled": []}"#, [true, true]),
            ("twice, on last", #"{\#(off), "privacyLockEnabled": false, "privacyLockEnabled": true}"#, [true, true]),
            ("twice, on first", #"{\#(off), "privacyLockEnabled": true, "privacyLockEnabled": false}"#, [true, true]),
            ("twice, once with an escape", #"{\#(off), "privacyLock\u0045nabled": true, "privacyLockEnabled": false}"#, [true, true]),
            ("the vault twice", #"{\#(off), \#(off)}"#, [true, true]),
            ("cut off", "{\(off)", [true, true]), ("empty", "", [true, true]), ("a list", "[]", [true, true]),
            ("something after it", "{\(off)} {}", [true, true]),
        ]
        for (name, json, expected) in cases {
            try Data(json.utf8).write(to: config)
            XCTAssertEqual(isLocked(), expected, name)
        }
        try Data("{\(off)}".utf8).write(to: config)
        XCTAssertEqual(isLocked(["YAP_PRIVACY_LOCK": "1"]), [true, true])
        // There, and not to be read.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: config.path)
        XCTAssertEqual(isLocked(), [true, true])
        try FileManager.default.removeItem(at: config)

        // As the app saves it, when iPhone Sync is switched on for one.
        var saved = Config()
        saved.phoneSyncEnabled = true
        saved.save(to: config)
        XCTAssertEqual(isLocked(), [false, false])
        saved.ambientEncryptWithSecureEnclave = true
        saved.save(to: config)
        XCTAssertEqual(isLocked(), [true, true])
    }

    func testLoadSnapshotReadsFixtureRecordsAndRespectsSealedAndPrivacyLock() throws {
        let (_, support, config) = try makeTempSupport()
        try Data("{\"privacyLockEnabled\": false}".utf8).write(to: config)

        // Notes fixture
        let notesDir = support.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        let notesJSON = """
            [{"id":"n1","title":"Launch checklist","text":"Verify paywall","updatedAt":"2026-12-18T12:00:00Z"}]
            """
        try Data(notesJSON.utf8).write(to: notesDir.appendingPathComponent("notes.json"))

        // Photos fixture (one normal, one locked)
        let photosDir = support.appendingPathComponent("Photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        let photosJSON = """
            [
              {"id":"p1","kind":"photo","caption":"Parking","ocrText":"P3 · C-41","capturedAt":"2026-12-17T18:00:00Z","isLocked":false},
              {"id":"p2","kind":"photo","caption":"Private","ocrText":"SECRET","capturedAt":"2026-12-17T19:00:00Z","isLocked":true}
            ]
            """
        try Data(photosJSON.utf8).write(to: photosDir.appendingPathComponent("photos.json"))

        // Mesh chats fixture
        let meshDir = support.appendingPathComponent("Mesh", isDirectory: true)
        try FileManager.default.createDirectory(at: meshDir, withIntermediateDirectories: true)
        let chatsJSON = """
            [{"id":"c1","chatId":"kestrel","chatTitle":"Kestrel crew","sender":"Dev","isMine":false,"text":"Are we on for Friday?","at":"2026-12-18T16:00:00Z"}]
            """
        try Data(chatsJSON.utf8).write(to: meshDir.appendingPathComponent("chats.json"))

        // Open loops fixture (real path is `ambient/open-loops.json`)
        let ambientDir = support.appendingPathComponent("ambient", isDirectory: true)
        try FileManager.default.createDirectory(at: ambientDir, withIntermediateDirectories: true)
        let loopsJSON = """
            [{"id":"l1","text":"Send deck to Priya","completed":false,"withSpeaker":"Priya","sessionId":"m1","sessionTitle":"Launch Review","timestampSeconds":120.0,"createdAt":"2026-12-18T11:00:00Z"}]
            """
        try Data(loopsJSON.utf8).write(to: ambientDir.appendingPathComponent("open-loops.json"))

        let snapshot = try XCTUnwrap(JournalCLI.loadSnapshot(supportDir: support, configURL: config, env: [:]))
        XCTAssertEqual(snapshot.notes.map(\.title), ["Launch checklist"])
        XCTAssertEqual(snapshot.photos.map(\.id), ["p1"], "locked photos must be excluded")
        XCTAssertEqual(snapshot.chats.map(\.chatTitle), ["Kestrel crew"])
        XCTAssertEqual(snapshot.loops.map(\.text), ["Send deck to Priya"])

        // When locked, loadSnapshot must fail closed and return nil
        XCTAssertNil(JournalCLI.loadSnapshot(supportDir: support, configURL: config, env: ["YAP_PRIVACY_LOCK": "1"]))
    }

    func testResolvedClockHonorsFrozenEnvClock() {
        let (now, cal) = JournalCLI.resolvedClock(env: [
            "YAP_NOW_ISO": "2026-12-19T20:00:00+05:30",
            "YAP_TZ": "Asia/Kolkata",
        ])
        XCTAssertEqual(cal.timeZone.identifier, "Asia/Kolkata")
        let comps = cal.dateComponents([.year, .month, .day, .hour], from: now)
        XCTAssertEqual(comps.year, 2026)
        XCTAssertEqual(comps.month, 12)
        XCTAssertEqual(comps.day, 19)
        XCTAssertEqual(comps.hour, 20)
    }
}
