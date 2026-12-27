import Foundation

// What Yap does with what its keyboard knows of how the user writes.

public extension YapSharedStore {
    /// What the keyboard with Full Access knows, for Yap. Whatever only hands out or adds to it does
    /// nothing under Privacy Lock.
    func makeTypingIntelligence(now: @escaping @Sendable () -> Date = { Date() }) -> YapTypingIntelligence {
        YapTypingIntelligence(container: containerURL, isUnlocked: { [self] in isKeyboardLearningUnlocked }, now: now)
    }

    /// Read anew each time. Settings that cannot be read count as locked.
    var isKeyboardLearningUnlocked: Bool { !loadPrivacyLockEnabled() }

    /// "Forget Last 15 Minutes": the words, the pairs, the sentences, the follow-ups and the style the
    /// keyboard learned since then go, and no more. Under Privacy Lock as well: nothing is shown for it.
    /// Off the main thread.
    ///
    /// - Returns: whether all of it is gone. On `false` it can be tried again.
    @discardableResult
    func forgetRecentTyping(now: @escaping @Sendable () -> Date = { Date() }) -> Bool {
        let intelligence = YapTypingIntelligence(container: containerURL, now: now)
        guard let facts = try? intelligence.journal.recent() else { return false }
        guard !facts.isEmpty else { return true }
        var sentences: [UInt64: Int] = [:], followUps: [YapFollowUpPair.Key: Int] = [:]
        for (fact, count) in facts {
            if case .sentence(let id) = fact { sentences[id] = count }
            if case .followUp(let first, let next) = fact { followUps[.init(first: first, next: next)] = count }
        }
        let engine = YapSentencePredictionEngine(storageURL: sentenceModelURL, loadsNow: false, now: now)
        let messages = YapFollowUpStore(
            storageURL: YapFollowUpStore.storageURL(inContainer: containerURL), now: now, isUnlocked: { true }
        )
        // Each is asked, whatever became of the one before.
        let isDone = [intelligence.model.unlearn(facts), engine.unlearn(sentences), messages.unlearn(followUps)]
        guard isDone.allSatisfy({ $0 }) else { return false }
        return (try? intelligence.journal.forgetRecent()) != nil
    }

    /// The part of "Reset Keyboard Dictionary" that is the user's words and how they write. Off the
    /// main thread.
    @discardableResult
    func resetTypingIntelligence() -> Bool { YapTypingIntelligence(container: containerURL).resetAll() }

    /// Has the keyboard know the names and terms Yap has heard, on this iPhone only: from the dictations
    /// and meetings since the dictionary was last reset, and the people the user knows. Off the main
    /// thread. Does nothing under Privacy Lock.
    @discardableResult
    func shareVocabularyWithKeyboard(people: [String] = [], isOptedIn: Bool = true) -> Int {
        guard isOptedIn, isKeyboardLearningUnlocked else { return 0 }
        let since = loadKeyboardPreferences().dictionaryResetAt ?? .distantPast
        let dictations = loadHistory().filter { $0.createdAt > since }.map(\.formattedText)
        let turns = loadTurns().filter { $0.timestamp > since && $0.duplicateOfTurnID == nil }.reversed().map(\.text)
        let participants = loadMeetings().filter { $0.startedAt > since }.flatMap(\.participants)
        // The lock may have gone on while they were read.
        guard isKeyboardLearningUnlocked else { return 0 }
        return makeTypingIntelligence().learnVocabulary(
            from: dictations + turns, names: people + participants, isOptedIn: true
        )
    }

    /// The names and terms the user types, for the recognizers on this iPhone. None under Privacy Lock
    /// or in Private Mode. Off the main thread.
    func keyboardDictationHints(limit: Int = 40) -> [String] {
        guard isKeyboardLearningUnlocked, !YapKeyboardPrivateModeStore(store: self).isInEffect() else { return [] }
        let intelligence = makeTypingIntelligence()
        intelligence.model.refresh()
        return intelligence.model.ownTerms(limit: limit)
    }
}
