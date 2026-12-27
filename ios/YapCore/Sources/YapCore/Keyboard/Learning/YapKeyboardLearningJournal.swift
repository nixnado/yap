import Foundation

/// How a word came to be in the text.
public enum YapTypedWordOrigin: String, Codable, Sendable {
    case typed = "t"
    case swiped = "s"
    /// Autocorrect made it of something else that was typed.
    case corrected = "c"
}

/// One thing the keyboard learned from what was typed.
enum YapLearnedFact: Hashable, Sendable {
    case word(String, previous: String?, beforePrevious: String?, origin: YapTypedWordOrigin)
    case swipe(predicted: String, intended: String)
    case refusal(String)
    case emoji(String, after: String)
    /// A sentence, by its number in `YapSentencePredictionEngine`.
    case sentence(UInt64)
    /// Two messages, by their numbers in `YapFollowUpStore`.
    case followUp(first: UInt64, next: UInt64)
    /// A message was sent. How it began and ended, and the word it began with.
    case message(YapFieldStyleBucket, opener: String?, mark: YapChatMessageMark)

    private static let separator = "\u{1F}"

    var key: String {
        let parts: [String]
        switch self {
        case .word(let word, let previous, let beforePrevious, let origin):
            parts = ["w", word, previous ?? "", beforePrevious ?? "", origin.rawValue]
        case .swipe(let predicted, let intended): parts = ["x", predicted, intended]
        case .refusal(let word): parts = ["r", word]
        case .emoji(let emoji, let word): parts = ["e", emoji, word]
        case .sentence(let id): parts = ["s", String(id)]
        case .followUp(let first, let next): parts = ["f", String(first), String(next)]
        case .message(let bucket, let opener, let mark):
            parts = ["m", bucket.rawValue, opener ?? "", Self.letter(mark.isRelaxedStart), Self.letter(mark.isOpenEnding)]
        }
        return parts.joined(separator: Self.separator)
    }

    init?(key: String) {
        let parts = key.components(separatedBy: Self.separator)
        func some(_ text: String) -> String? { text.isEmpty ? nil : text }
        switch (parts.first, parts.count) {
        case ("w", 5):
            guard let origin = YapTypedWordOrigin(rawValue: parts[4]), !parts[1].isEmpty else { return nil }
            self = .word(parts[1], previous: some(parts[2]), beforePrevious: some(parts[3]), origin: origin)
        case ("x", 3): self = .swipe(predicted: parts[1], intended: parts[2])
        case ("r", 2): self = .refusal(parts[1])
        case ("e", 3): self = .emoji(parts[1], after: parts[2])
        case ("s", 2):
            guard let id = UInt64(parts[1]) else { return nil }
            self = .sentence(id)
        case ("f", 3):
            guard let first = UInt64(parts[1]), let next = UInt64(parts[2]) else { return nil }
            self = .followUp(first: first, next: next)
        case ("m", 5):
            guard let bucket = YapFieldStyleBucket(rawValue: parts[1]) else { return nil }
            self = .message(bucket, opener: some(parts[2]), mark: YapChatMessageMark(
                isRelaxedStart: Self.flag(parts[3]), isOpenEnding: Self.flag(parts[4])
            ))
        default: return nil
        }
    }

    private static func letter(_ flag: Bool?) -> String { flag.map { $0 ? "y" : "n" } ?? "" }
    private static func flag(_ letter: String) -> Bool? { letter.isEmpty ? nil : letter == "y" }

    /// Whether `word`, as the model files it, is in it.
    func mentions(_ word: String) -> Bool {
        func isIt(_ other: String?) -> Bool { other.map { YapKeyboardEditDistance.normalized($0) == word } ?? false }
        switch self {
        case .word(let word, let previous, let beforePrevious, _): return isIt(word) || isIt(previous) || isIt(beforePrevious)
        case .swipe(let predicted, let intended): return isIt(predicted) || isIt(intended)
        case .refusal(let word), .emoji(_, let word): return isIt(word)
        case .message(_, let opener, _): return isIt(opener)
        case .sentence, .followUp: return false
        }
    }
}

/// What was learned in the last fifteen minutes, so that it can be taken back: "Forget Last 15
/// Minutes".
///
/// The words are in `YapPersonalKeyboardModel` from the moment they are typed, and this says what to
/// take out of it again. How the user writes is kept here alone until it is old enough
/// (`settle`), and only then learned for good.
///
/// It says how often each thing was learned in each minute, and not in which order: there is no more
/// to read in it than in the model itself. What is older than `window` is dropped with every write.
///
/// **Threads and processes.** What is new is held in memory until `save`, which adds it to the file
/// under a lock. The file is what counts, so nothing one process takes out is put back by another.
public final class YapKeyboardLearningJournal: @unchecked Sendable {
    public static let window: TimeInterval = 15 * 60
    static let maximumFileBytes = 2_000_000
    /// How many words the user had forgotten are known, for `YapVocabularyBridge` to leave out.
    static let maximumForgotten = 500

    /// What was learned in one minute, and how often.
    struct Minute: Codable, Equatable, Sendable {
        /// Minutes since 1970.
        var minute: Int
        var counts: [String: Int]

        var date: Date { Date(timeIntervalSince1970: Double(minute) * 60) }
        var facts: [(fact: YapLearnedFact, count: Int)] {
            counts.sorted { $0.key < $1.key }.compactMap { key, count in
                count > 0 ? YapLearnedFact(key: key).map { ($0, min(count, 1_000)) } : nil
            }
        }
    }

    private struct File: Codable, Equatable {
        var minutes: [Minute] = []
        /// How the user writes in chats, up to the oldest of `minutes`.
        var chat = YapChatStyleProfile()
        /// Of each word that was to be forgotten, a number it cannot be read from.
        var forgotten: [String] = []

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            minutes = (try? c.decode([Minute].self, forKey: .minutes)) ?? []
            chat = (try? c.decode(YapChatStyleProfile.self, forKey: .chat)) ?? YapChatStyleProfile()
            forgotten = (try? c.decode([String].self, forKey: .forgotten)) ?? []
        }
    }

    /// `nil` keeps it in memory only.
    public let storageURL: URL?
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    /// Held for the whole of a read or write of the file, and taken before `lock`.
    private let diskLock = NSLock()
    var fileLockTimeout: TimeInterval = 2

    // Guarded by `lock`.
    private var pending: [Int: [String: Int]] = [:]
    /// The file as it was last seen.
    private var known = File()

    public init(storageURL: URL?, now: @escaping @Sendable () -> Date = { Date() }) {
        self.storageURL = storageURL
        self.now = now
    }

    public static func storageURL(inContainer container: URL) -> URL {
        container
            .appendingPathComponent("KeyboardLearning", isDirectory: true)
            .appendingPathComponent("recent.json", isDirectory: false)
    }

    // MARK: - Noting

    /// Something was learned just now.
    func note(_ fact: YapLearnedFact, count: Int = 1) {
        let minute = Self.minute(of: now())
        lock.withLock { pending[minute, default: [:]][fact.key, default: 0] += count }
    }

    /// There is something that is not in the file yet.
    public var hasPending: Bool { lock.withLock { !pending.isEmpty } }

    /// What is not saved goes: it was never learned, or another process had it forgotten.
    func dropPending() { lock.withLock { pending = [:] } }

    /// Lets go of everything in memory. The file is as it was.
    func wipeMemory() {
        lock.withLock {
            pending = [:]
            known = File()
        }
    }

    private static func minute(of date: Date) -> Int {
        let seconds = date.timeIntervalSince1970
        return seconds.isFinite ? Int(min(max(seconds, 0), 4_000_000_000)) / 60 : 0
    }

    /// The last minute that is over long enough.
    private var lastSettledMinute: Int { Self.minute(of: now().addingTimeInterval(-Self.window)) - 1 }

    // MARK: - Reading

    /// How the user writes in chats, the last fifteen minutes included.
    public var chatStyle: YapChatStyleProfile {
        lock.withLock {
            var chat = known.chat
            for minute in Self.merged(known.minutes, pending) { Self.learn(minute, into: &chat) }
            return chat
        }
    }

    /// Whether the user had this word forgotten, by the last look at the file.
    func isForgotten(_ word: String) -> Bool {
        let hash = Self.hash(word)
        return lock.withLock { known.forgotten.contains(hash) }
    }

    /// What was learned in the last fifteen minutes, added up. Left where it is: once it is taken out
    /// of everything else, `forgetRecent` takes it out of here.
    func recent() throws -> [YapLearnedFact: Int] {
        try change { _ in }
        let last = lastSettledMinute
        var found: [YapLearnedFact: Int] = [:]
        for minute in lock.withLock({ known.minutes }) where minute.minute > last {
            for (fact, count) in minute.facts { found[fact, default: 0] += count }
        }
        return found
    }

    // MARK: - Changing

    /// Adds what is new to the file.
    public func save() throws {
        guard hasPending else { return }
        try change { _ in }
    }

    /// Hands over what is older than fifteen minutes, once, to be learned for good.
    func settle() throws -> [Minute] {
        let last = lastSettledMinute
        var settled: [Minute] = []
        try change { file in
            settled = file.minutes.filter { $0.minute <= last }
            file.minutes.removeAll { $0.minute <= last }
            for minute in settled { Self.learn(minute, into: &file.chat) }
        }
        return settled
    }

    func forgetRecent() throws {
        let last = lastSettledMinute
        try change { $0.minutes.removeAll { $0.minute > last } }
    }

    /// Everything about one word goes, and it is not taken from the user's dictations again.
    func forget(word: String) throws {
        let key = YapKeyboardEditDistance.normalized(word), hash = Self.hash(word)
        try change { file in
            for index in file.minutes.indices {
                file.minutes[index].counts = file.minutes[index].counts.filter { YapLearnedFact(key: $0.key)?.mentions(key) != true }
            }
            file.minutes.removeAll { $0.counts.isEmpty }
            file.forgotten = Array((file.forgotten.filter { $0 != hash } + [hash]).suffix(Self.maximumForgotten))
        }
    }

    /// "Reset Keyboard Dictionary". Whatever is in the file goes, readable or not.
    public func reset() -> Bool {
        diskLock.lock()
        defer { diskLock.unlock() }
        wipeMemory()
        return (try? withFile { url in try Self.write(File(), to: url) }) != nil || storageURL == nil
    }

    /// Reads the file, adds what is new, makes `change` and writes it if it is another now.
    private func change(_ change: (inout File) -> Void) throws {
        diskLock.lock()
        defer { diskLock.unlock() }
        func apply(to file: File) -> (file: File, added: [Int: [String: Int]]) {
            let added = lock.withLock { pending }
            var next = file
            next.minutes = Self.merged(file.minutes, added)
            change(&next)
            return (next, added)
        }
        func adopt(_ next: File, _ added: [Int: [String: Int]]) {
            lock.withLock {
                known = next
                // Something may have been noted since.
                for (minute, counts) in added {
                    for (key, count) in counts {
                        let left = (pending[minute]?[key] ?? 0) - count
                        pending[minute]?[key] = left > 0 ? left : nil
                    }
                    if pending[minute]?.isEmpty == true { pending[minute] = nil }
                }
            }
        }
        guard storageURL != nil else {
            let (next, added) = apply(to: lock.withLock { known })
            return adopt(next, added)
        }
        _ = try withFile { url in
            let file = try Self.read(url)
            let (next, added) = apply(to: file)
            if next != file { try Self.write(next, to: url) }
            adopt(next, added)
        }
    }

    private static func merged(_ minutes: [Minute], _ pending: [Int: [String: Int]]) -> [Minute] {
        var counts = Dictionary(minutes.map { ($0.minute, $0.counts) }, uniquingKeysWith: { $0.merging($1, uniquingKeysWith: +) })
        for (minute, added) in pending { counts[minute, default: [:]].merge(added, uniquingKeysWith: +) }
        return counts.sorted { $0.key < $1.key }.map { Minute(minute: $0.key, counts: $0.value) }
    }

    private static func learn(_ minute: Minute, into chat: inout YapChatStyleProfile) {
        for (fact, count) in minute.facts {
            guard case .message(.chatSend, _, let mark) = fact else { continue }
            for _ in 0..<count { chat.observe(mark) }
        }
    }

    private static func hash(_ word: String) -> String {
        YapDocumentAnchor.hash("yap.keyboard.forgotten|" + YapKeyboardEditDistance.normalized(word))
    }

    // MARK: - Disk

    private func withFile<T>(_ work: (URL) throws -> T) throws -> T? {
        guard let storageURL else { return nil }
        return try YapLearningFileLock.withLock(
            for: storageURL, and: [], timeout: fileLockTimeout, setUpFolder: YapPersonalKeyboardModel.setUpFolder
        ) { try work(storageURL) }
    }

    /// An empty one where there is none, or one that makes no sense: what it said cannot be had back.
    private static func read(_ url: URL) throws -> File {
        do {
            let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
            guard (size?.intValue ?? 0) <= maximumFileBytes else { return File() }
            return (try? JSONDecoder().decode(File.self, from: Data(contentsOf: url))) ?? File()
        } catch CocoaError.fileReadNoSuchFile {
            return File()
        } catch {
            throw YapPersonalKeyboardModel.StorageError.unreadable
        }
    }

    private static func write(_ file: File, to url: URL) throws {
        let encoder = JSONEncoder()
        // By name, and so in no order that says what was typed after what.
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(file).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
