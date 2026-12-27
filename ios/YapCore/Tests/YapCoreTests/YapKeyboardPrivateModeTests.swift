import XCTest
@testable import YapCore

/// A clock a test moves on.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date = Date(timeIntervalSince1970: 1_798_000_020)) { self.date = date }
    var now: Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
    var read: @Sendable () -> Date { { self.now } }
}

private final class LockFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isLocked: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

private struct NoSpellChecker: YapSpellChecking {
    /// Everything but these is misspelled, and is close to one of them.
    var words: Set<String> = ["the", "pride", "hello", "there", "good", "morning"]
    func isMisspelled(_ word: String, language: String) -> Bool { !words.contains(word.lowercased()) }
    func guesses(forWord word: String, language: String) -> [String] { word.lowercased().hasPrefix("pri") ? ["pride"] : [] }
    func completions(forPartialWord partial: String, language: String) -> [String] { [] }
}

final class YapKeyboardPrivateModeTests: XCTestCase {
    private var folders: [URL] = []
    private var suites: [String] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        super.tearDown()
    }

    private func makeFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("yap-private-\(UUID().uuidString)")
        folders.append(folder)
        return folder
    }

    private func makeDefaults() -> UserDefaults {
        let name = "yap.tests.private.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func makeStore() -> YapSharedStore {
        let store = YapSharedStore(
            customContainerURL: makeFolder(), customDefaults: makeDefaults(), enableDarwinNotifications: false
        )
        store.saveSettings(YapSettings())
        return store
    }

    private func setLock(_ isOn: Bool, in store: YapSharedStore) {
        var settings = store.loadSettings()
        settings.privacyLockEnabled = isOn
        XCTAssertTrue(store.saveSettings(settings, explicitUnlock: !isOn))
    }

    private func type(_ sentence: String, times: Int = 1, into model: YapPersonalKeyboardModel) {
        for _ in 0..<times {
            var previous: String?, beforePrevious: String?
            for word in sentence.split(separator: " ").map(String.init) {
                model.recordWord(word, previous: previous, beforePrevious: beforePrevious, isSensitiveField: false)
                (previous, beforePrevious) = (word, previous)
            }
        }
    }

    // MARK: - On and off

    func testItIsOffUntilItIsTurnedOnAndStaysAsItWasLeft() {
        let (shared, local) = (makeDefaults(), makeDefaults())
        let store = YapKeyboardPrivateModeStore(shared: shared, local: local)
        XCTAssertFalse(store.isEnabled)
        store.setEnabled(true)
        XCTAssertTrue(YapKeyboardPrivateModeStore(shared: shared, local: local).isEnabled, "another keyboard")
        XCTAssertTrue(YapKeyboardPrivateModeStore(shared: shared, local: makeDefaults()).isEnabled, "and Yap")
        store.setEnabled(false)
        XCTAssertFalse(YapKeyboardPrivateModeStore(shared: shared, local: local).isEnabled)
    }

    func testItWorksWithoutFullAccess() {
        let local = makeDefaults()
        YapKeyboardPrivateModeStore(shared: nil, local: local).setEnabled(true)
        XCTAssertTrue(YapKeyboardPrivateModeStore(shared: nil, local: local).isEnabled)
        // Full Access comes on, and the App Group has an older answer.
        let shared = makeDefaults()
        YapKeyboardPrivateModeStore(shared: shared, local: makeDefaults()).setEnabled(false, now: Date(timeIntervalSinceNow: -60))
        XCTAssertTrue(YapKeyboardPrivateModeStore(shared: shared, local: local).isEnabled, "what was saved last counts")
    }

    func testWhatCannotBeReadCountsAsOn() {
        let garbage: [Any] = [
            Data("nonsense".utf8), "true", 0, Data(#"{"isEnabled":false}"#.utf8), Data(#"{"savedAt":1}"#.utf8)
        ]
        for value in garbage {
            for isShared in [true, false] {
                let (shared, local) = (makeDefaults(), makeDefaults())
                let store = YapKeyboardPrivateModeStore(shared: shared, local: local)
                store.setEnabled(false)
                (isShared ? shared : local).set(value, forKey: YapKeyboardPrivateModeStore.key)
                XCTAssertTrue(store.isEnabled, "\(value)")
                XCTAssertTrue(store.keyboardAppeared(now: Date(timeIntervalSinceNow: 86_400)), "and does not go off by itself")
                store.setEnabled(false)
                XCTAssertFalse(store.isEnabled, "the user can turn it off")
            }
        }
    }

    func testItGoesOffTenMinutesAfterTheKeyboardWasPutAway() {
        func isOn(after seconds: TimeInterval) -> Bool {
            let store = YapKeyboardPrivateModeStore(shared: makeDefaults(), local: makeDefaults())
            let start = Date(timeIntervalSince1970: 1_798_000_000)
            store.setEnabled(true, now: start)
            store.keyboardDismissed(now: start)
            XCTAssertTrue(store.isEnabled, "putting the keyboard away changes nothing")
            return store.keyboardAppeared(now: start + seconds)
        }
        XCTAssertTrue(isOn(after: 0))
        XCTAssertTrue(isOn(after: 599))
        XCTAssertFalse(isOn(after: 600))
        XCTAssertFalse(isOn(after: 86_400))
        XCTAssertTrue(isOn(after: -3_600), "a clock that was set back says nothing")
    }

    func testAnEndedKeyboardIsNotTakenForOneThatWasPutAwayLongAgo() {
        let store = YapKeyboardPrivateModeStore(shared: makeDefaults(), local: makeDefaults())
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        store.setEnabled(true, now: start)
        store.keyboardDismissed(now: start)
        XCTAssertTrue(store.keyboardAppeared(now: start + 60))
        // Up for an hour, and ended by iOS without a word.
        XCTAssertTrue(store.isInEffect(now: start + 3_600))
        XCTAssertTrue(store.keyboardAppeared(now: start + 3_600))
        store.keyboardDismissed(now: start + 3_600)
        XCTAssertTrue(store.isInEffect(now: start + 3_700))
        XCTAssertFalse(store.isInEffect(now: start + 4_200))
    }

    // MARK: - Precedence

    func testTheStrictestComesFirst() {
        typealias State = YapKeyboardPrivacyState
        for isPrivate in [true, false] {
            for isSensitive in [true, false] {
                XCTAssertEqual(
                    State.resolve(isPrivacyLocked: true, isSensitiveField: isSensitive, isPrivateMode: isPrivate), .privacyLocked
                )
            }
            XCTAssertEqual(
                State.resolve(isPrivacyLocked: false, isSensitiveField: true, isPrivateMode: isPrivate), .sensitiveField
            )
        }
        XCTAssertEqual(State.resolve(isPrivacyLocked: false, isSensitiveField: false, isPrivateMode: true), .privateMode)
        XCTAssertEqual(State.resolve(isPrivacyLocked: false, isSensitiveField: false, isPrivateMode: false), .normal)
        XCTAssertEqual(State.allCases.filter(\.allowsLearning), [.normal])
        XCTAssertEqual(Set(State.allCases.filter(\.isKeyLocked)), [.privacyLocked, .sensitiveField])
    }

    func testPrivateModePausesLearningInTheFieldsProfile() {
        func learning(isPrivate: Bool, isSensitive: Bool = false, isLocked: Bool = false) -> YapLearningLamp {
            YapFieldProfileEngine.resolve(
                field: .init(
                    fingerprint: YapFieldFingerprint(keyboardType: .default, returnKeyType: .default), isSensitive: isSensitive
                ),
                config: .default,
                conditions: .init(isPrivacyLocked: isLocked, isLearningEnabled: !isPrivate)
            ).learning
        }
        XCTAssertEqual(learning(isPrivate: false), .active)
        XCTAssertEqual(learning(isPrivate: true), .paused)
        XCTAssertEqual(learning(isPrivate: true, isSensitive: true), .off)
        XCTAssertEqual(learning(isPrivate: true, isLocked: true), .off)
    }

    // MARK: - How it looks

    func testTheThemeIsDarkAndReadsWell() {
        let theme = YapKeyboardTheme.privateMode
        XCTAssertTrue(theme.isDark)
        XCTAssertTrue(theme.trayIsDark)
        XCTAssertFalse(theme.themeID.isGlass)
        XCTAssertLessThan(theme.trayBackdrop.luminance, 0.01, "obsidian")
        XCTAssertLessThan(theme.alpha.fill.luminance, 0.10)
        for role in YapKeycapRoleStyle.allCases {
            let cap = theme.finish(role)
            XCTAssertGreaterThanOrEqual(cap.legend.contrast(against: cap.fill), YapKeyboardLegibility.text, "\(role)")
            XCTAssertGreaterThanOrEqual(cap.legend.contrast(against: cap.pressedFill), YapKeyboardLegibility.symbol, "\(role)")
        }
        XCTAssertGreaterThanOrEqual(YapThemeColor.white.contrast(against: theme.accent), YapKeyboardLegibility.text, "Private")
        XCTAssertGreaterThanOrEqual(theme.accent.contrast(against: theme.trayBackdrop), YapKeyboardLegibility.symbol)
        XCTAssertGreaterThan(theme.accent.blue, theme.accent.green + 0.3, "violet")
        for id in YapKeyboardThemeID.allCases {
            for isDark in [true, false] {
                let other = YapKeyboardTheme.variant(id, isDark: isDark)
                XCTAssertNotEqual(other.trayBackdrop, theme.trayBackdrop, "\(id)")
                XCTAssertNotEqual(other.space.fill, theme.space.fill, "\(id)")
            }
        }
    }

    // MARK: - Gap 1: emoji

    @MainActor
    func testNoEmojiIsRememberedInPrivateMode() {
        let store = makeStore()
        let model = YapKeyboardDrawerModel(store: store, worker: { $0() })
        model.setPrivateMode(true)
        model.picked("👍", tone: .dark)
        XCTAssertTrue(model.recents.entries.isEmpty)
        XCTAssertEqual(model.skinTones, YapEmojiSkinTones())
        XCTAssertTrue(model.favourites.uses.isEmpty)
        XCTAssertFalse(model.canPinEmoji)
        XCTAssertFalse(model.setPinned(true, YapEmojiCatalog.shared.emoji(for: "👍")!))
        XCTAssertTrue(YapEmojiRecentsStore(store: store).load().entries.isEmpty)
        XCTAssertTrue(YapEmojiFavouritesStore(store: store).load().uses.isEmpty)
        XCTAssertTrue(YapEmojiFavouritesStore(store: store).load().pinned.isEmpty)

        model.setPrivateMode(false)
        model.picked("👍")
        XCTAssertEqual(model.recents.entries.count, 1)
        XCTAssertEqual(YapEmojiRecentsStore(store: store).load().entries.count, 1)
        XCTAssertFalse(YapEmojiFavouritesStore(store: store).load().uses.isEmpty)
    }

    // MARK: - Gap 3: the pace

    func testNoPaceIsTimedWhileItIsBlocked() {
        // Private Mode blocks the tracker, as Privacy Lock does (`cadenceField`).
        var tracker = YapTypingCadenceTracker()
        tracker.isBlocked = false
        for second in 0..<6 { _ = tracker.typed(10, at: Double(second) * 2) }
        tracker.isBlocked = true
        XCTAssertNil(tracker.finish(), "what was being timed is forgotten")
        for second in 0..<6 { XCTAssertNil(tracker.typed(10, at: Double(second) * 2)) }
        XCTAssertNil(tracker.finish())
    }

    // MARK: - Gap 4: dictation

    /// Yap's side of it is in the app, which no test here can run: how it is written is what there is to
    /// hold it to.
    func testYapKeepsNothingOfAPrivateDictation() throws {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let bridge = try String(contentsOf: ios.appendingPathComponent("Yap/Services/YapDictationBridge.swift"), encoding: .utf8)
        let start = try XCTUnwrap(bridge.range(of: "    private func deliverDictation("))
        let end = try XCTUnwrap(bridge.range(of: "\n    }\n", range: start.upperBound..<bridge.endIndex))
        let deliver = bridge[start.lowerBound..<end.lowerBound]
        func place(_ text: String) throws -> String.Index { try XCTUnwrap(deliver.range(of: text), text).lowerBound }

        let decided = try place("store.isPrivateKeyboardDictation(requestId: context.requestId, isMarked: context.isPrivateMode)")
        XCTAssertTrue(deliver.contains("if !isPrivate {\n            store.appendDictation(item)\n        }"))
        XCTAssertTrue(deliver.contains("if !isPrivate {\n            history = store.loadHistory()\n            YapWidgetReloader"))
        XCTAssertTrue(deliver.contains("if !context.isSandbox, !isPrivate {\n            currentRawText = rawText"))
        XCTAssertEqual(deliver.components(separatedBy: "appendDictation(").count, 2)
        XCTAssertLessThan(decided, try place("store.appendDictation(item)"))
        // The keyboard is handed it, and then it is over: no clipboard and no Mac.
        let isOver = try place("if isPrivate {\n            context.onSandboxResult?(delivered)\n            YapHaptics.success()\n            return")
        XCTAssertLessThan(try place("finalText: delivered"), isOver)
        for later in ["copyAutomatically(", "deliverToMac(", "deliverIslandDictation(", "sync.requestAutoSync("] {
            XCTAssertLessThan(isOver, try place(later), later)
        }
        XCTAssertTrue(bridge.contains("usesPairedMac: !isForNote && onMurmur == nil && !isPrivateMode,"))
    }

    func testEitherSideSayingSoMakesADictationPrivate() {
        let store = makeStore()
        let mode = YapKeyboardPrivateModeStore(store: store)
        defer { UserDefaults.standard.removeObject(forKey: YapKeyboardPrivateModeStore.key + "." + store.containerURL.lastPathComponent) }
        let id = UUID()
        XCTAssertFalse(store.isPrivateKeyboardDictation(requestId: id, isMarked: false))
        XCTAssertTrue(store.isPrivateKeyboardDictation(requestId: id, isMarked: true), "the command said so")
        store.savePendingKeyboardRequest(YapKeyboardPendingRequest(id: id, isPrivateMode: true))
        XCTAssertTrue(store.isPrivateKeyboardDictation(requestId: id, isMarked: false), "it went on in the middle of it")
        XCTAssertFalse(store.isPrivateKeyboardDictation(requestId: UUID(), isMarked: false), "of another one")
        mode.setEnabled(true)
        XCTAssertTrue(store.isPrivateKeyboardDictation(requestId: UUID(), isMarked: false))
        XCTAssertFalse(store.isPrivateKeyboardDictation(requestId: nil, isMarked: false), "Yap's own is none of the keyboard's")
        UserDefaults.standard.set("damaged", forKey: YapKeyboardPrivateModeStore.key + "." + store.containerURL.lastPathComponent)
        XCTAssertTrue(store.isPrivateKeyboardDictation(requestId: UUID(), isMarked: false), "no telling")
    }

    func testTheCommandAndTheRequestCarryItAndOlderOnesStillRead() throws {
        let command = YapKeyboardCommand(action: .startDictation, requestId: UUID(), isPrivateMode: true)
        let decoded = try JSONDecoder().decode(YapKeyboardCommand.self, from: JSONEncoder().encode(command))
        XCTAssertEqual(decoded.isPrivateMode, true)
        let request = YapKeyboardPendingRequest(isPrivateMode: true)
        XCTAssertEqual(
            try JSONDecoder().decode(YapKeyboardPendingRequest.self, from: JSONEncoder().encode(request)).isPrivateMode, true
        )
        let older = Data(#"{"id":"6F1B0B0E-0B57-4C56-9A0B-0C6A6B1E7F11","action":"startDictation","timestamp":0}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(YapKeyboardCommand.self, from: older).isPrivateMode)
    }

    // MARK: - Remember your words

    func testWordsAreThereTheNextTimeTheKeyboardComesUp() throws {
        let folder = makeFolder()
        let first = YapTypingIntelligence(container: folder)
        XCTAssertEqual(first.model.limits.unigrams, 10_000)
        type("namaste Priyanka", times: 2, into: first.model)
        try first.save()

        let next = YapTypingIntelligence(container: folder)
        XCTAssertFalse(next.model.knows("priyanka"), "nothing is read as it is made")
        XCTAssertTrue(next.load())
        XCTAssertEqual(Set(next.model.frequentWords(limit: 10)), ["namaste", "Priyanka"])
        XCTAssertEqual(next.model.nextWords(after: "namaste"), ["Priyanka"])
    }

    func testTenThousandWordsAreKept() throws {
        let folder = makeFolder()
        let first = YapTypingIntelligence(container: folder)
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        func word(_ number: Int) -> String {
            var rest = number, word = "zq"
            for _ in 0..<4 { word.append(letters[rest % 26]); rest /= 26 }
            return word
        }
        for number in 0..<10_000 { first.model.recordWord(word(number), isSensitiveField: false) }
        XCTAssertEqual(first.model.counts.unigrams, 10_000)
        XCTAssertLessThan(first.model.approximateByteCount, 1_500_000, "in a keyboard's memory")
        try first.save()
        let next = YapTypingIntelligence(container: folder)
        next.load()
        XCTAssertEqual(next.model.counts.unigrams, 10_000)
    }

    func testAKeyboardWithNowhereToKeepAnythingKeepsNothing() {
        let intelligence = YapTypingIntelligence(container: nil)
        XCTAssertFalse(intelligence.isPersistent)
        type("namaste", times: 2, into: intelligence.model)
        XCTAssertTrue(intelligence.model.knows("namaste"))
        XCTAssertFalse(intelligence.load())
    }

    func testNothingIsLearnedInPrivateModeUnderTheLockOrInASensitiveField() throws {
        let folder = makeFolder()
        let intelligence = YapTypingIntelligence(container: folder)
        let model = intelligence.model
        model.isLearningEnabled = false // As `resolveFieldProfile` has it in Private Mode.
        type("secret plan", times: 3, into: model)
        intelligence.messageWasSent("secret plan")
        model.isLearningEnabled = true
        XCTAssertFalse(model.recordWord("hunter", isSensitiveField: true))
        model.isPrivacyLocked = true
        type("secret plan", times: 3, into: model)
        intelligence.messageWasSent("secret plan")
        model.isPrivacyLocked = false
        XCTAssertEqual(model.counts.unigrams, 0)
        XCTAssertFalse(intelligence.journal.hasPending)
        XCTAssertEqual(intelligence.journal.chatStyle, YapChatStyleProfile())
        try intelligence.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: YapPersonalKeyboardModel.storageURL(inContainer: folder).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: YapKeyboardLearningJournal.storageURL(inContainer: folder).path))
    }

    func testTheSavedLockIsAskedBeforeAnythingIsReadOrWritten() throws {
        let folder = makeFolder(), flag = LockFlag()
        let intelligence = YapTypingIntelligence(container: folder, isUnlocked: { !flag.isLocked })
        type("namaste", times: 2, into: intelligence.model)
        flag.isLocked = true
        try intelligence.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: YapPersonalKeyboardModel.storageURL(inContainer: folder).path))
        XCTAssertEqual(intelligence.model.counts.unigrams, 0, "and it is gone from memory")

        flag.isLocked = false
        XCTAssertTrue(intelligence.load())
        type("namaste", times: 2, into: intelligence.model)
        try intelligence.save()
        flag.isLocked = true
        let next = YapTypingIntelligence(container: folder, isUnlocked: { !flag.isLocked })
        XCTAssertFalse(next.load())
        XCTAssertFalse(next.model.knows("namaste"))
        flag.isLocked = false
        next.load()
        XCTAssertTrue(next.model.knows("namaste"), "it was only hidden")
    }

    func testWhatWasLearnedIsStillSavedWhileTheLockIsAwaited() throws {
        let folder = makeFolder()
        let intelligence = YapTypingIntelligence(container: folder)
        type("namaste", times: 2, into: intelligence.model)
        intelligence.model.suspendUntilLockIsKnown()
        XCTAssertTrue(intelligence.model.isPrivacyLocked)
        XCTAssertFalse(intelligence.model.recordWord("later", isSensitiveField: false))
        XCTAssertEqual(intelligence.model.completions(for: "nam"), [])
        try intelligence.save()
        intelligence.model.isPrivacyLocked = false
        XCTAssertEqual(intelligence.model.completions(for: "nam"), ["namaste"])
        let next = YapTypingIntelligence(container: folder)
        next.load()
        XCTAssertTrue(next.model.knows("namaste"))

        intelligence.model.suspendUntilLockIsKnown()
        intelligence.model.isPrivacyLocked = true
        XCTAssertEqual(intelligence.model.counts.unigrams, 0, "it was on after all")
    }

    // MARK: - Forget a word

    func testAForgottenWordIsGoneEverywhereAndForEveryProcess() throws {
        let folder = makeFolder()
        let keyboard = YapTypingIntelligence(container: folder), other = YapTypingIntelligence(container: folder)
        type("call Priyanka now", times: 3, into: keyboard.model)
        keyboard.model.recordEmoji("🎉", after: "Priyanka", isSensitiveField: false)
        keyboard.model.recordSwipeCorrection(predicted: "pride", intended: "Priyanka", isSensitiveField: false)
        try keyboard.save()
        other.load()
        XCTAssertTrue(other.model.knows("priyanka"))

        XCTAssertTrue(keyboard.forget(word: "Priyanka"))
        XCTAssertFalse(keyboard.model.knows("priyanka"))
        XCTAssertEqual(keyboard.model.nextWords(after: "call"), [])
        XCTAssertEqual(keyboard.model.emoji(after: "Priyanka"), [])
        XCTAssertEqual(keyboard.model.glideCorrections(forPredicted: ["pride"]), [])
        XCTAssertTrue(keyboard.model.knows("call"), "the others stay")

        // One that still had it in memory does not write it back.
        type("another", into: other.model)
        try other.save()
        let next = YapTypingIntelligence(container: folder)
        next.load()
        XCTAssertFalse(next.model.knows("priyanka"))
        XCTAssertTrue(next.model.knows("now"))
        let recent = try String(contentsOf: YapKeyboardLearningJournal.storageURL(inContainer: folder), encoding: .utf8)
        XCTAssertFalse(recent.lowercased().contains("priyanka"))
        XCTAssertEqual(
            next.learnVocabulary(from: ["I met Priyanka today"], names: ["Priyanka Rao"], isOptedIn: true), 1,
            "Rao is new, and what was forgotten is not learned from a dictation again"
        )
        XCTAssertFalse(next.model.knows("priyanka"))
    }

    // MARK: - Forget the last 15 minutes

    func testTheLastFifteenMinutesGoAndNoMore() throws {
        let store = makeStore(), clock = TestClock()
        let keyboard = store.makeTypingIntelligence(now: clock.read)
        let sentences = YapSentencePredictionEngine(storageURL: store.sentenceModelURL, now: clock.read)
        sentences.journal = keyboard.journal
        let messages = YapFollowUpStore(
            storageURL: YapFollowUpStore.storageURL(inContainer: store.containerURL), now: clock.read, isUnlocked: { true }
        )
        messages.journal = keyboard.journal
        func followUp(_ next: String) {
            messages.record(YapFollowUpMessage(next)!, after: YapFollowUpMessage("are you coming")!)
        }

        type("good morning Meera", times: 2, into: keyboard.model)
        sentences.recordSentence("see you at the station")
        followUp("on my way")
        keyboard.messageWasSent("on my way")
        try keyboard.save()
        try sentences.flush()
        try messages.flush()

        clock.advance(20 * 60)
        type("good morning Arjun", times: 3, into: keyboard.model)
        keyboard.model.recordRefusedCorrection(of: "arjn", isSensitiveField: false)
        sentences.recordSentence("the password is under the mat")
        sentences.recordSentence("see you at the station")
        followUp("not tonight")
        for _ in 0..<6 { keyboard.messageWasSent("Not tonight.") }
        try keyboard.save()
        try sentences.flush()
        try messages.flush()
        XCTAssertEqual(messages.learnedCount, 2)

        clock.advance(60)
        XCTAssertTrue(store.forgetRecentTyping(now: clock.read))

        let next = store.makeTypingIntelligence(now: clock.read)
        next.load()
        XCTAssertFalse(next.model.knows("Arjun"))
        XCTAssertTrue(next.model.knows("Meera"))
        XCTAssertEqual(next.model.weight(of: "good"), 2, accuracy: 0.1, "typed twice before, and three times since")
        XCTAssertEqual(next.model.nextWords(after: "morning"), ["Meera"])
        XCTAssertFalse(next.model.isAllowlisted("arjn"))
        XCTAssertEqual(next.journal.chatStyle.capitalStarts, 0)
        XCTAssertEqual(next.journal.chatStyle.relaxedStarts, 1)
        XCTAssertEqual(try next.journal.recent(), [:])

        let saved = try String(contentsOf: store.sentenceModelURL, encoding: .utf8)
        XCTAssertFalse(saved.contains("password"))
        XCTAssertTrue(saved.contains("station"))
        messages.refresh()
        XCTAssertEqual(messages.learnedCount, 1)

        // The keyboard still had all of it in memory.
        type("later", into: keyboard.model)
        try keyboard.save()
        sentences.recordSentence("one more for the road")
        try sentences.flush()
        next.model.refresh()
        XCTAssertFalse(next.model.knows("Arjun"))
        XCTAssertFalse(try String(contentsOf: store.sentenceModelURL, encoding: .utf8).contains("password"))
        XCTAssertTrue(store.forgetRecentTyping(now: clock.read), "again, with next to nothing there")
    }

    func testItCanBeForgottenUnderPrivacyLockToo() throws {
        let store = makeStore(), clock = TestClock()
        let keyboard = store.makeTypingIntelligence(now: clock.read)
        type("Meera", times: 2, into: keyboard.model)
        clock.advance(20 * 60)
        type("Arjun", times: 2, into: keyboard.model)
        try keyboard.save()
        setLock(true, in: store)
        XCTAssertTrue(store.forgetRecentTyping(now: clock.read))
        setLock(false, in: store)
        let next = store.makeTypingIntelligence(now: clock.read)
        next.load()
        XCTAssertFalse(next.model.knows("Arjun"))
        XCTAssertTrue(next.model.knows("Meera"), "and nothing else is lost for it")
    }

    func testTheJournalSaysNothingOfTheOrderAndDropsWhatIsOld() throws {
        let folder = makeFolder(), clock = TestClock()
        let intelligence = YapTypingIntelligence(container: folder, now: clock.read)
        for word in ["zebra", "apple", "mango"] { intelligence.model.recordWord(word, isSensitiveField: false) }
        try intelligence.save()
        let url = YapKeyboardLearningJournal.storageURL(inContainer: folder)
        let text = try String(contentsOf: url, encoding: .utf8)
        let places = ["apple", "mango", "zebra"].map { text.range(of: $0)!.lowerBound }
        XCTAssertEqual(places, places.sorted(), "by name")
        clock.advance(17 * 60)
        intelligence.load()
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("apple"))
        XCTAssertTrue(intelligence.model.knows("apple"))
        XCTAssertEqual(try intelligence.journal.recent(), [:])
    }

    func testFactsSurviveTheirKeys() {
        let facts: [YapLearnedFact] = [
            .word("Zoë", previous: "hi", beforePrevious: nil, origin: .swiped), .word("a", previous: nil, beforePrevious: nil, origin: .typed),
            .swipe(predicted: "a", intended: "b"), .refusal("teh"), .emoji("👨‍👩‍👧", after: "home"), .sentence(.max),
            .followUp(first: 1, next: .max), .message(.chatSend, opener: "hey", mark: .init(isRelaxedStart: true, isOpenEnding: nil)),
            .message(.composeReturn, opener: nil, mark: .init(isRelaxedStart: nil, isOpenEnding: false))
        ]
        for fact in facts { XCTAssertEqual(YapLearnedFact(key: fact.key), fact) }
        for key in ["", "w", "w\u{1F}a", "s\u{1F}x", "q\u{1F}1", "m\u{1F}nowhere\u{1F}\u{1F}\u{1F}"] { XCTAssertNil(YapLearnedFact(key: key)) }
    }

    // MARK: - Reset

    func testResetWipesAllOfIt() throws {
        let store = makeStore(), clock = TestClock()
        let keyboard = store.makeTypingIntelligence(now: clock.read)
        type("cuz I said so", times: 4, into: keyboard.model)
        for _ in 0..<6 { keyboard.messageWasSent("cuz i said so") }
        try keyboard.save()
        store.appendDictation(YapDictationItem(rawText: "", formattedText: "Ask Priyanka about it", createdAt: Date(timeIntervalSinceNow: -60)))
        XCTAssertGreaterThan(store.shareVocabularyWithKeyboard(), 0)
        clock.advance(17 * 60)
        keyboard.load()
        XCTAssertEqual(YapTextingStyleProfile(store: store).preferredForm(for: "because", now: clock.now), "cuz")
        XCTAssertEqual(keyboard.journal.chatStyle.prefersRelaxedCaps, true)
        XCTAssertTrue(keyboard.model.knows("Priyanka"), "bridged")

        store.resetKeyboardLearning()
        XCTAssertTrue(store.resetTypingIntelligence())
        let next = store.makeTypingIntelligence(now: clock.read)
        next.load()
        XCTAssertEqual(next.model.counts.unigrams, 0)
        XCTAssertEqual(next.journal.chatStyle, YapChatStyleProfile())
        XCTAssertEqual(try next.journal.recent(), [:])
        XCTAssertNil(YapTextingStyleProfile(store: store).preferredForm(for: "because", now: clock.now))
        XCTAssertEqual(store.shareVocabularyWithKeyboard(), 0, "what was said before the reset does not bring it back")

        // Nor does a keyboard that still had it.
        type("more", into: keyboard.model)
        try keyboard.save()
        next.load()
        XCTAssertFalse(next.model.knows("cuz"))
    }

    // MARK: - Write like you

    func testAChatDictationReadsAsTheUserTypes() throws {
        let folder = makeFolder(), clock = TestClock()
        let intelligence = YapTypingIntelligence(container: folder, now: clock.read)
        func written(
            _ text: String = "Sounds good. See you there.", register: YapOwnHandFieldStyle.Register = .chat,
            before: String? = nil, state: YapKeyboardPrivacyState = .normal
        ) -> String {
            intelligence.inTheirOwnHand(text, contextBefore: before, register: register, state: state)
        }
        XCTAssertEqual(written(), "Sounds good. See you there.", "nothing is known yet")
        for _ in 0..<6 { intelligence.messageWasSent("yeah on my way") }
        XCTAssertEqual(written(), "sounds good. see you there", "from the messages of the last minutes too")
        XCTAssertEqual(written(register: .formal), "Sounds good. See you there.")
        XCTAssertEqual(written(register: .unspecified), "Sounds good. See you there.", "chats say nothing of a document")
        XCTAssertEqual(written(register: .unspecified, before: "yeah im coming\nwhere are you\n"), "sounds good. see you there")
        for state in YapKeyboardPrivacyState.allCases where state != .normal {
            XCTAssertEqual(written(state: state), "Sounds good. See you there.", "\(state)")
        }
        try intelligence.save()
        clock.advance(20 * 60)
        let next = YapTypingIntelligence(container: folder, now: clock.read)
        next.load()
        XCTAssertEqual(next.journal.chatStyle.relaxedStarts, 6, "learned for good, once")
        next.load()
        XCTAssertEqual(next.journal.chatStyle.relaxedStarts, 6)
        XCTAssertEqual(next.inTheirOwnHand("Okay.", contextBefore: nil, register: .chat, state: .normal), "okay")
    }

    func testTheUsersOwnNamesKeepTheirCapitals() {
        let intelligence = YapTypingIntelligence(container: makeFolder())
        for _ in 0..<6 { intelligence.messageWasSent("ok cool") }
        XCTAssertEqual(
            intelligence.inTheirOwnHand("Mark called.", contextBefore: nil, register: .chat, properNames: ["Mark"], state: .normal),
            "Mark called"
        )
        intelligence.model.isPrivacyLocked = true
        XCTAssertEqual(
            intelligence.inTheirOwnHand("Okay.", contextBefore: "yeah\nok\n", register: .chat, state: .normal), "Okay.",
            "the lock, whatever the caller thinks"
        )
    }

    func testTheStyleIsLearnedOnlyOnceItIsOldEnough() throws {
        let store = makeStore(), clock = TestClock()
        let intelligence = store.makeTypingIntelligence(now: clock.read)
        type("cuz", times: 4, into: intelligence.model)
        intelligence.model.recordWord("because", origin: .corrected, isSensitiveField: false)
        try intelligence.save()
        intelligence.load()
        XCTAssertNil(YapTextingStyleProfile(store: store).preferredForm(for: "because", now: clock.now), "it may be taken back yet")
        clock.advance(17 * 60)
        intelligence.load()
        XCTAssertEqual(YapTextingStyleProfile(store: store).preferredForm(for: "because", now: clock.now), "cuz")
    }

    /// Through the typing engine, as the keys do it.
    func testTypedWordsGoFromTheKeysToTheModel() {
        let intelligence = YapTypingIntelligence(container: makeFolder())
        let field = TestField()
        let coordinator = YapTypingSessionCoordinator(
            bridge: field, spellChecker: NoSpellChecker(), traits: YapTextFieldTraits(), language: "en_US", now: 0
        )
        coordinator.personalModel = intelligence.model
        func type(_ text: String) {
            for character in text {
                if character == " " { _ = coordinator.handleSpace(now: 1) } else { _ = coordinator.handleCharacter(String(character), now: 1) }
            }
        }
        type("hello there ")
        intelligence.model.isLearningEnabled = false
        type("good morning ")
        intelligence.model.isLearningEnabled = true
        _ = coordinator.handleDisappear()
        XCTAssertTrue(intelligence.model.knows("hello"))
        XCTAssertFalse(intelligence.model.knows("morning"), "typed in Private Mode")
        XCTAssertFalse(intelligence.model.knows("good"))
        XCTAssertTrue(intelligence.journal.hasPending)
    }

    // MARK: - Know your people

    func testNamesYapHasHeardCanBeTypedAndSwiped() throws {
        let store = makeStore()
        store.appendDictation(YapDictationItem(rawText: "", formattedText: "Send it to Priyanka and Zoheb tonight."))
        store.saveMeetings([YapMeetingSession(title: "Standup", isActive: false, participants: ["You", "Speaker 2", "Mark", "Ishaan Verma"])])
        XCTAssertGreaterThan(store.shareVocabularyWithKeyboard(people: ["Meenakshi Iyer"]), 0)
        XCTAssertEqual(store.shareVocabularyWithKeyboard(people: ["Meenakshi Iyer"]), 0, "the same again")

        let keyboard = store.makeTypingIntelligence()
        keyboard.load()
        for name in ["Priyanka", "Zoheb", "Ishaan", "Verma", "Meenakshi", "Iyer"] {
            XCTAssertTrue(keyboard.model.frequentWords(limit: 200).contains(name), "\(name) can be swiped")
        }
        XCTAssertFalse(keyboard.model.knows("speaker"))
        XCTAssertFalse(keyboard.model.knows("mark"), "an everyday word")

        var corrector = YapKeyboardCorrectorEngine(spellChecker: NoSpellChecker())
        func decision(_ text: String) -> YapCorrectionDecision? {
            corrector.autoCorrection(in: YapCorrectorContext(contextBefore: text, traits: YapTextFieldTraits()))
        }
        XCTAssertEqual(decision("the priyanka")?.replacement == "Priyanka", false, "nobody told it yet")
        corrector.personalModel = keyboard.model
        XCTAssertEqual(decision("the priyanka")?.replacement, "Priyanka")
        XCTAssertNil(decision("the Priyanka"))
        XCTAssertTrue(corrector.isKnownWord("priyanka"))
        // Its beginning is misspelled, and close to a word. That word does not crowd it out.
        let bar = corrector.barState(in: YapCorrectorContext(contextBefore: "the priy", traits: YapTextFieldTraits()))
        XCTAssertTrue(bar.slots.contains { $0?.text == "Priyanka" }, "\(bar.slots)")
    }

    func testTheWordsOfAKeyboardWithoutFullAccessMoveOnceItHasIt() throws {
        let store = makeStore()
        let place = YapTypingIntelligence.localContainer(for: store)
        folders.append(place)
        let local = YapTypingIntelligence(container: place)
        type("namaste", times: 3, into: local.model)
        try local.save()
        let shared = store.makeTypingIntelligence()
        type("arrey", times: 2, into: shared.model)
        shared.takeOver(from: place)
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path), "nothing is left where no reset gets to")
        let next = store.makeTypingIntelligence()
        next.load()
        XCTAssertEqual(next.model.weight(of: "namaste"), 3, accuracy: 0.1)
        XCTAssertTrue(next.model.knows("arrey"))
    }

    func testNothingIsBridgedUnderPrivacyLockOrWithoutTheUsersSayingSo() {
        let store = makeStore()
        store.appendDictation(YapDictationItem(rawText: "", formattedText: "Send it to Priyanka."))
        XCTAssertEqual(store.shareVocabularyWithKeyboard(isOptedIn: false), 0)
        setLock(true, in: store)
        XCTAssertEqual(store.shareVocabularyWithKeyboard(), 0)
        setLock(false, in: store)
        XCTAssertGreaterThan(store.shareVocabularyWithKeyboard(), 0)
        try? Data("damaged".utf8).write(to: store.containerURL.appendingPathComponent("yap.shared.settings.v1.json"))
        XCTAssertFalse(store.isKeyboardLearningUnlocked, "no telling")
        XCTAssertEqual(store.keyboardDictationHints(), [])
    }

    func testWhatTheUserTypesHelpsDictationOnThisIPhone() throws {
        let store = makeStore()
        let mode = YapKeyboardPrivateModeStore(store: store)
        defer { UserDefaults.standard.removeObject(forKey: YapKeyboardPrivateModeStore.key + "." + store.containerURL.lastPathComponent) }
        let keyboard = store.makeTypingIntelligence()
        type("hello Kaveri", times: 2, into: keyboard.model)
        try keyboard.save()
        XCTAssertEqual(store.keyboardDictationHints(), ["Kaveri"], "no everyday words")
        mode.setEnabled(true)
        XCTAssertEqual(store.keyboardDictationHints(), [])
        mode.setEnabled(false)
        setLock(true, in: store)
        XCTAssertEqual(store.keyboardDictationHints(), [])
    }

    /// "Nothing you type leaves this iPhone."
    func testNoSyncKnowsOfTheseFiles() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        for path in ["Yap/Services/YapSyncManager.swift", "YapCore/Sources/YapCore/YapPeerSync.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            for name in [
                "YapTypingIntelligence", "makeTypingIntelligence", "YapPersonalKeyboardModel", "YapKeyboardLearningJournal",
                "keyboardDictationHints", "KeyboardLearning", "YapSpeechVocabulary"
            ] { XCTAssertFalse(text.contains(name), "\(path) has \(name)") }
        }
    }
}

/// A plain text field.
private final class TestField: YapTextInputBridge {
    var text = ""
    var documentContextBeforeInput: String? { text }
    var documentContextAfterInput: String? { "" }
    var selectedText: String? { nil }
    var hasText: Bool { !text.isEmpty }
    var documentIdentifier: String? { "field" }
    func insertText(_ text: String) { self.text += text }
    func deleteBackward() { _ = text.popLast() }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
}
