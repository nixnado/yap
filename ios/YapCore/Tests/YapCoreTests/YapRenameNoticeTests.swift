import XCTest

@testable import YapCore

/// "Yap is now alo": for people who had Yap, once, and never under Privacy Lock.
final class YapRenameNoticeTests: XCTestCase {
    private func makeStore() throws -> YapSharedStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("yap-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "com.yap.tests.rename.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        return YapSharedStore(customContainerURL: folder, customDefaults: defaults, enableDarwinNotifications: false)
    }

    private func setLock(_ isOn: Bool, in store: YapSharedStore) {
        var settings = store.loadSettings()
        settings.privacyLockEnabled = isOn
        // Only the user turns the lock off. A save that merely says so leaves it on.
        store.saveSettings(settings, explicitUnlock: !isOn)
    }

    func testSomebodyWhoHadYapSeesItOnce() throws {
        let traces: [(String, (YapSharedStore) -> Void)] = [
            ("finished the guide", { $0.markOnboardingCompleted() }),
            ("history", { $0.appendDictation(YapDictationItem(rawText: "hi", formattedText: "Hi.")) }),
            ("the keyboard", { $0.saveKeyboardSetupStatus(YapKeyboardSetupStatus(hasFullAccess: true)) }),
        ]
        for (name, leave) in traces {
            let store = try makeStore()
            setLock(false, in: store)
            leave(store)
            XCTAssertFalse(store.takeRenameNotice(), "nothing is decided yet")
            store.settleRenameNotice()
            XCTAssertEqual(store.loadRenameNoticeState(), .pending, name)
            XCTAssertTrue(store.takeRenameNotice(), name)
            XCTAssertFalse(store.takeRenameNotice(), "once")
            store.settleRenameNotice()
            XCTAssertFalse(store.takeRenameNotice(), "not at the next launch either")
            XCTAssertEqual(store.loadRenameNoticeState(), .done)
        }
    }

    func testANewInstallNeverSeesIt() throws {
        let store = try makeStore()
        setLock(false, in: store)
        store.settleRenameNotice()
        XCTAssertEqual(store.loadRenameNoticeState(), .done)
        // By the second launch there is everything somebody who had Yap has.
        store.markOnboardingCompleted()
        store.appendDictation(YapDictationItem(rawText: "hi", formattedText: "Hi."))
        store.settleRenameNotice()
        XCTAssertFalse(store.takeRenameNotice())
    }

    func testItWaitsForPrivacyLock() throws {
        let store = try makeStore()
        store.markOnboardingCompleted()
        setLock(true, in: store)
        store.settleRenameNotice()
        XCTAssertFalse(store.takeRenameNotice())
        XCTAssertEqual(store.loadRenameNoticeState(), .pending, "asking under the lock does not use it up")
        setLock(false, in: store)
        XCTAssertTrue(store.takeRenameNotice())
        XCTAssertFalse(store.takeRenameNotice())
    }

    /// Settings nobody can read count as locked.
    func testItWaitsWhenTheLockCannotBeRead() throws {
        let store = try makeStore()
        store.markOnboardingCompleted()
        setLock(false, in: store)
        store.settleRenameNotice()
        for file in try FileManager.default.contentsOfDirectory(at: store.containerURL, includingPropertiesForKeys: nil)
        where file.lastPathComponent.contains("settings") {
            try Data("not settings".utf8).write(to: file)
        }
        guard store.isPrivacyLockOnOrUnknown else { return XCTFail("damaged settings read as unlocked") }
        XCTAssertFalse(store.takeRenameNotice())
        XCTAssertEqual(store.loadRenameNoticeState(), .pending)
    }

    func testTheNoticeSaysTheNameAndNothingOfTheUsers() {
        XCTAssertEqual(YapRenameNotice.title, "Yap is now alo")
        XCTAssertFalse(YapRenameNotice.detail.isEmpty)
    }

    /// `alo://` leads where `yap://` does, and nothing else is touched.
    func testLinksWorkUnderBothNames() throws {
        for (link, same) in [
            ("alo://vibes?day=2026-12-26", "yap://vibes?day=2026-12-26"), ("ALO://notes", "yap://notes"), ("yap://camera", "yap://camera"),
            ("https://alo.raj.how/id#x", "https://alo.raj.how/id#x"), ("tel:123", "tel:123"),
        ] {
            XCTAssertEqual(YapWidgetLink.canonical(try XCTUnwrap(URL(string: link))).absoluteString, same)
        }
        let ambient = try XCTUnwrap(URL(string: "alo://ambient"))
        XCTAssertNotNil(YapWidgetLink.destination(for: YapWidgetLink.canonical(ambient)))
        XCTAssertEqual(YapWidgetLink.dictate.scheme, "yap", "links are made as before, so that no widget or shortcut goes stale")
    }
}
