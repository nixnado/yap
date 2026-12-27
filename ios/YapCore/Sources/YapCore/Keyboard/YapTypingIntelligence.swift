import Foundation

/// What the keyboard knows of how this user writes, in one place: their words
/// (`YapPersonalKeyboardModel`), their style (`YapTextingStyleProfile`, `YapChatStyleProfile`), and
/// what of it is from the last fifteen minutes (`YapKeyboardLearningJournal`).
///
/// All of it is on this iPhone, in the folder of one container, and goes nowhere else: no sync reads
/// these files. The keyboard learns. Yap adds the names it has heard, and takes back what the user
/// wants forgotten.
///
/// Nothing is learned or handed out while the model may not (`YapPersonalKeyboardModel.isPrivacyLocked`
/// and `.isLearningEnabled`, which Private Mode turns off), and the files are neither read nor written
/// unless `isUnlocked` says right then that Privacy Lock is off.
///
/// **Threads.** `load`, `save` and everything that forgets use the disk: off the main thread.
public final class YapTypingIntelligence: @unchecked Sendable {
    /// What a keyboard with nowhere to keep anything holds until it goes away.
    static let memoryOnlyLimits = YapPersonalKeyboardModel.Limits(
        unigrams: 1_000, bigrams: 2_000, trigrams: 500, swipeCorrections: 64, refusals: 64, emoji: 16
    )

    public let model: YapPersonalKeyboardModel
    public let journal: YapKeyboardLearningJournal
    private let styleURL: URL?
    private let isUnlocked: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    /// Made when it is first read: making it reads the file.
    private var style: YapTextingStyleProfile?

    /// Reads nothing: `load` does.
    ///
    /// - Parameters:
    ///   - container: the App Group's, or without Full Access the keyboard's own. `nil` keeps
    ///     everything in memory.
    ///   - isUnlocked: whether Privacy Lock is off, as it is saved right now.
    public init(
        container: URL?, isUnlocked: @escaping @Sendable () -> Bool = { true },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        journal = YapKeyboardLearningJournal(
            storageURL: container.map(YapKeyboardLearningJournal.storageURL(inContainer:)), now: now
        )
        model = YapPersonalKeyboardModel(
            storageURL: container.map(YapPersonalKeyboardModel.storageURL(inContainer:)),
            limits: container == nil ? Self.memoryOnlyLimits : YapPersonalKeyboardModel.Limits(),
            loadsNow: false, isUnlocked: isUnlocked, now: now
        )
        model.journal = journal
        styleURL = container?.appendingPathComponent(YapTextingStyleProfile.fileName, isDirectory: false)
        self.isUnlocked = isUnlocked
        self.now = now
    }

    public var isPersistent: Bool { model.storageURL != nil }

    /// Has the sentences and the follow-ups that are learned beside the words in the journal too.
    public func follow(_ sentences: YapSentencePredictionEngine) { sentences.journal = journal }
    @MainActor public func follow(_ followUps: YapFollowUpModel) { followUps.store.journal = journal }

    // MARK: - Without Full Access

    /// Where a keyboard on `store` keeps what it learns while it may not write there: with itself.
    public static func localContainer(for store: YapSharedStore) -> URL {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("YapKeyboardLocal", isDirectory: true)
            .appendingPathComponent(store.containerURL.lastPathComponent, isDirectory: true)
    }

    /// The user has allowed Full Access: the words learned without it are taken in, and nothing is left
    /// where neither Yap nor "Reset Keyboard Dictionary" gets to.
    public func takeOver(from container: URL) {
        guard FileManager.default.fileExists(atPath: container.path), load() else { return }
        let local = YapTypingIntelligence(container: container, isUnlocked: isUnlocked, now: now)
        guard local.load() else { return }
        model.takeIn(local.model)
        guard (try? save()) != nil else { return }
        Self.discard(container)
    }

    public static func discard(_ container: URL) { try? FileManager.default.removeItem(at: container) }

    // MARK: - Reading and Writing

    /// Takes in what is saved, and learns for good how the user wrote up to fifteen minutes ago.
    ///
    /// - Returns: whether it was read. Not under Privacy Lock.
    @discardableResult
    public func load() -> Bool {
        guard isPersistent, !model.isPrivacyLocked, isUnlocked() else { return false }
        model.refresh()
        settleStyle()
        return true
    }

    private func openStyle() -> YapTextingStyleProfile? {
        guard let styleURL else { return nil }
        if let style = lock.withLock({ style }) {
            style.syncWithDisk(now: now())
            return style
        }
        let opened = YapTextingStyleProfile(fileURL: styleURL, gate: .open, now: now())
        lock.withLock { style = opened }
        return opened
    }

    private func settleStyle() {
        guard let settled = try? journal.settle(), let style = openStyle() else { return }
        for minute in settled {
            for (fact, count) in minute.facts {
                for _ in 0..<count { Self.learn(fact, at: minute.date, into: style) }
            }
        }
        if style.hasUnsavedChanges { style.save(now: now()) }
    }

    private static func learn(_ fact: YapLearnedFact, at date: Date, into style: YapTextingStyleProfile) {
        switch fact {
        case .word(let word, let previous, let beforePrevious, let origin):
            // What autocorrect made of a word is not how the user writes it.
            guard origin != .corrected else { return style.recordAutocorrectAccepted(now: date) }
            let before = [beforePrevious, previous].compactMap { $0 }.joined(separator: " ")
            style.recordTypedWord(word, after: before, swiped: origin == .swiped, now: date)
        case .emoji(let emoji, let word):
            style.recordReaction(emoji, after: word, now: date)
        case .swipe(let predicted, let intended):
            style.recordSwipeCorrection(intended: intended, misdecoded: predicted, now: date)
        case .message(let bucket, let opener, let mark):
            if let opener { style.recordOpener(opener, in: bucket, now: date) }
            if mark.isRelaxedStart == true { style.recordPunctuation(.typedLowercaseStart, in: bucket, now: date) }
            if let isOpen = mark.isOpenEnding {
                style.recordPunctuation(isOpen ? .sentWithoutPeriod : .typedTrailingPeriod, in: bucket, now: date)
            }
            style.recordSend(in: bucket, now: date)
        case .refusal, .sentence, .followUp:
            break
        }
    }

    /// Writes what was learned. In an extension `YapPersonalKeyboardModel.flushInBackground` does it.
    public func save() throws { try model.flush() }

    // MARK: - Write Like You

    /// The user typed this message by hand, every word of it, and sent it.
    public func messageWasSent(_ text: String, in bucket: YapFieldStyleBucket = .chatSend) {
        guard model.allowsLearning(isSensitiveField: false), text.contains(where: { !$0.isWhitespace }) else { return }
        let opener = text.split(whereSeparator: \.isWhitespace).first.flatMap { YapPersonalKeyboardModel.term(String($0)) }
        journal.note(.message(bucket, opener: opener?.key, mark: YapChatMessageMark(of: text)))
    }

    /// What was dictated, the way the user types in fields like this one. As it was said unless the
    /// keyboard may learn here too: under Privacy Lock, in a sensitive field and in Private Mode
    /// nothing of theirs is looked at.
    public func inTheirOwnHand(
        _ dictated: String, contextBefore: String?, register: YapOwnHandFieldStyle.Register,
        properNames: Set<String> = [], state: YapKeyboardPrivacyState
    ) -> String {
        guard state == .normal, !model.isPrivacyLocked, isUnlocked() else { return dictated }
        let style = lock.withLock { self.style }
        return YapInYourOwnHandFormatter.format(
            dictated, contextBefore: contextBefore,
            style: YapOwnHandFieldStyle(
                register: register,
                prefersRelaxedCaps: register == .chat && style?.prefersRelaxedCaps(in: .chatSend, now: now()) == true,
                prefersNoTrailingPeriod: register == .chat && style?.prefersNoTrailingPeriod(in: .chatSend, now: now()) == true
            ),
            profile: journal.chatStyle,
            properNames: properNames.union(model.ownTerms(limit: 300))
        )
    }

    // MARK: - Know Your People

    /// Has the keyboard know the names and terms of `dictations`, newest first, and of `names`. What the
    /// user had forgotten stays out.
    ///
    /// - Returns: how many were new to it.
    @discardableResult
    public func learnVocabulary(from dictations: [String], names: [String], isOptedIn: Bool) -> Int {
        guard isOptedIn, load() else { return 0 }
        let count = YapVocabularyBridge.learn(
            from: dictations, names: names, into: model, isOptedIn: true, isForgotten: journal.isForgotten
        )
        if count > 0 { try? save() }
        return count
    }

    // MARK: - Forgetting

    /// "Forget" on a suggestion.
    ///
    /// - Returns: whether it holds on the disk too.
    @discardableResult
    public func forget(word: String) -> Bool {
        // The model first: with it changed, what it had not saved of the word is gone too.
        let isGone = model.forget(word: word)
        return (try? journal.forget(word: word)) != nil && isGone
    }

    /// At once and in memory, for "Reset Keyboard Dictionary". `resetAll` has to follow.
    public func forgetForReset() {
        model.forgetForReset()
        lock.withLock { style = nil }
    }

    /// Forgets all of it, whatever the privacy settings are.
    ///
    /// - Returns: whether it holds on the disk and for every other process.
    @discardableResult
    public func resetAll() -> Bool {
        let isModelReset = model.resetAllLearnedData()
        let isJournalReset = journal.reset()
        let profile = lock.withLock { () -> YapTextingStyleProfile? in
            defer { style = nil }
            return style
        } ?? styleURL.map { YapTextingStyleProfile(fileURL: $0, now: now()) }
        return profile?.resetAll() != false && isModelReset && isJournalReset
    }

    /// Lets go of what is in memory: Privacy Lock went on.
    public func wipeMemory() {
        journal.wipeMemory()
        lock.withLock { style = nil }
    }
}

public extension YapFieldLexiconPlan {
    /// How a dictation into this field may be written.
    ///
    /// - Parameter isChat: a message was sent from it before, whatever its Return key says.
    func register(returnKeyType: YapReturnKeyType, isChat: Bool) -> YapOwnHandFieldStyle.Register {
        switch purpose {
        case .prose: return returnKeyType == .send || isChat ? .chat : .unspecified
        case .search: return .unspecified
        case .email, .webAddress, .verbatim, .meetingNotes: return .formal
        }
    }
}
