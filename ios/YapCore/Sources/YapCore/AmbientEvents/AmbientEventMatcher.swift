import Foundation

// MARK: - Words

/// How rules and what was said are cut into words, so that both are cut the same.
public enum AmbientEventText {
    /// What a word is compared by. Two words of 64 random bits do not meet by chance in practice, and
    /// one that did would only open the second look.
    typealias Key = UInt64

    /// The words of `text`, folded: "Pooja's CHOCOLATES!" is "pooja", "chocolate".
    public static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var word = ""
        func push() {
            if let folded = fold(word) { out.append(folded) }
            word = ""
        }
        for character in text {
            if character.isLetter || character.isNumber || character == "'" || character == "’" {
                word.append(character == "’" ? "'" : character)
            } else {
                push()
            }
        }
        push()
        return out
    }

    /// "chocolate, cocoa; Lindt" as a list, without blanks and repeats.
    public static func terms(_ line: String) -> [String] {
        var seen = Set<[String]>()
        return line.split(whereSeparator: { ",;\n،、".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”…"))) }
            .filter { !$0.isEmpty && seen.insert(tokens($0)).inserted && !tokens($0).isEmpty }
    }

    private static func fold(_ raw: String) -> String? {
        var word = raw.lowercased()
        if !word.utf8.allSatisfy({ $0 < 0x80 }) {
            word = word.precomposedStringWithCanonicalMapping
            // Accents are taken off Latin letters only: in Devanagari the marks are the vowels.
            if word.unicodeScalars.allSatisfy({ $0.value < 0x250 }) {
                word = word.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            }
        }
        while word.hasPrefix("'") { word.removeFirst() }
        while word.hasSuffix("'") { word.removeLast() }
        if word.hasSuffix("'s") { word.removeLast(2) }
        guard !word.isEmpty else { return nil }
        return stem(word)
    }

    /// One and many are the same word. Nothing cleverer: "chocolatey" may be added by hand.
    private static func stem(_ word: String) -> String {
        guard word.utf8.count > 3, word.hasSuffix("s"), word.utf8.allSatisfy({ $0 < 0x80 }) else { return word }
        if word.hasSuffix("ss") || word.hasSuffix("us") || word.hasSuffix("is") { return word }
        if word.hasSuffix("ies"), word.utf8.count > 4 { return word.dropLast(3) + "y" }
        for ending in ["sses", "shes", "ches", "xes", "zes"] where word.hasSuffix(ending) { return String(word.dropLast(2)) }
        return String(word.dropLast())
    }

    /// `tokens` as keys. Speech is mostly plain letters, which are folded here without making a
    /// `String` of each: this runs on everything that is said.
    static func keys(_ text: String) -> [Key] {
        var text = text
        let fast: [Key]? = text.withUTF8 { bytes in
            var out: [Key] = []
            out.reserveCapacity(bytes.count / 5 + 1)
            var word = [UInt8](repeating: 0, count: 64), count = 0, index = 0
            while index <= bytes.count {
                var byte: UInt8 = index < bytes.count ? bytes[index] : 0x20
                index += 1
                if byte >= 0x80 { return nil }
                if byte >= 0x41, byte <= 0x5A { byte |= 0x20 }
                if (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39) || byte == 0x27 {
                    if count == word.count { word += [UInt8](repeating: 0, count: 64) }
                    word[count] = byte
                    count += 1
                } else if count > 0 {
                    if let key = word.withUnsafeMutableBufferPointer({ key(ascii: $0, count) }) { out.append(key) }
                    count = 0
                }
            }
            return out
        }
        return fast ?? tokens(text).map(key)
    }

    private static let seed: Key = 0xcbf2_9ce4_8422_2325, prime: Key = 0x100_0000_01b3

    static func key(_ token: String) -> Key { token.utf8.reduce(seed) { ($0 ^ Key($1)) &* prime } }

    /// `fold` for plain letters. A test holds the two to each other.
    private static func key(ascii word: UnsafeMutableBufferPointer<UInt8>, _ length: Int) -> Key? {
        let quote: UInt8 = 0x27, s: UInt8 = 0x73, e: UInt8 = 0x65
        var start = 0, end = length
        while start < end, word[start] == quote { start += 1 }
        while end > start, word[end - 1] == quote { end -= 1 }
        if end - start >= 2, word[end - 1] == s, word[end - 2] == quote { end -= 2 }
        guard start < end else { return nil }
        let count = end - start
        if count > 3, word[end - 1] == s {
            let before = word[end - 2], third = word[end - 3], fourth = word[end - 4]
            switch before {
            case s, 0x75, 0x69: break // -ss, -us, -is
            case e where third == 0x69 && count > 4: // -ies
                word[end - 3] = 0x79
                end -= 2
            case e where third == 0x78 || third == 0x7A || (third == s && fourth == s) || (third == 0x68 && (fourth == s || fourth == 0x63)):
                end -= 2 // -xes, -zes, -sses, -shes, -ches
            default: end -= 1
            }
        }
        var key = seed
        while start < end {
            key = (key ^ Key(word[start])) &* prime
            start += 1
        }
        return key
    }
}

// MARK: - What was heard

/// A stretch of audio, as far as it is known what was in it.
public struct AmbientEventWindow: Sendable {
    public var text: String
    /// When it was heard, not when it was made out: that can be minutes later on the Mac, and the
    /// same words may come twice, live and once more with the finished transcript.
    public var heardAt: Date
    /// How long it is, in seconds. Two that overlap are the same moment, however often it is read.
    public var duration: Double
    /// A few seconds, read while somebody still talks. The sentence may go on, and comes once more when
    /// it is over: only a clear yes counts here, and nothing is held against what comes later.
    public var isLive: Bool
    /// What the speaker's voice measured. Nil when it was not measured: then no rule about somebody fires.
    public var voiceprint: [Float]?
    /// The user said it.
    public var isSelf: Bool
    public var sound: AmbientSoundFeatures?
    /// The audio `sound` was made from, at 16 kHz. In memory only, and only for the second look.
    public var clip: [Float]?
    /// Nil when it is not known, and then no rule that asks for it fires.
    public var headphones: Bool?
    public var sessionID: String?
    public var segmentID: String?
    var endedAt: Date { heardAt.addingTimeInterval(duration) }
    /// It is from a conversation that was sealed: treated as with Privacy Lock on, whatever that says now.
    public var isSealed: Bool

    public init(
        text: String = "", heardAt: Date = Date(), duration: Double = 0, isLive: Bool = false, voiceprint: [Float]? = nil, isSelf: Bool = false, sound: AmbientSoundFeatures? = nil, clip: [Float]? = nil,
        headphones: Bool? = nil, sessionID: String? = nil, segmentID: String? = nil, isSealed: Bool = false
    ) {
        self.isSealed = isSealed
        self.text = text
        self.heardAt = heardAt
        self.duration = max(0, duration)
        self.isLive = isLive
        self.voiceprint = voiceprint
        self.isSelf = isSelf
        self.sound = sound
        self.clip = clip
        self.headphones = headphones
        self.sessionID = sessionID
        self.segmentID = segmentID
    }
}

/// Text as numbers, from whatever this device has for it. Nothing of it may leave the device.
public protocol AmbientEventMeaning: Sendable {
    func vector(for text: String) -> [Float]?
}

/// A rule that the first look lets through.
public struct AmbientEventMatch: Equatable, Sendable {
    public var rule: AmbientEventRule
    /// The word of the rule that was said. Nil for a sound, for "anything", and for a match by meaning.
    public var term: String?
    public var speakerCosine: Double?
    public var soundScore: Double?
}

// MARK: - The First Look

/// Tier 1: every approved rule at once, against every word that is said. The words of all rules are
/// in one table, so a thousand rules cost what one does until a word of theirs is spoken. A phrase is
/// filed under the word the fewest rules have: "some" is said all the time, "some truffles" is not.
public struct AmbientEventMatcher: Sendable {
    private struct Entry: Sendable {
        var rule: Int
        var term: String
        /// All its words, for one of several. Empty for a single one.
        var keys: [AmbientEventText.Key] = []
        /// Where in them the one is that it is filed under.
        var anchor = 0
    }

    public let rules: [AmbientEventRule]
    private var table: [AmbientEventText.Key: [Entry]] = [:]
    /// Rules about a voice and no word.
    private var anySpeech: [Int] = []
    private var sounds: [Int] = []
    private var voices: [String: [Float]] = [:]
    private var templates: [String: AmbientSoundTemplate] = [:]
    private var meanings: [(rule: Int, vector: [Float])] = []
    private let meaning: (any AmbientEventMeaning)?
    private let nameCall: NameCall?
    /// Rules about the user's name, where `nameCall` finds it.
    private var names: [Int] = []

    /// Which of the names somebody is called by in a text: "Hey Raj", and not "I told Raj". For a
    /// device that can tell; elsewhere a name is a word like any other.
    public typealias NameCall = @Sendable (_ text: String, _ names: [String]) -> String?

    /// - Parameters:
    ///   - rules: only those that are approved.
    ///   - voiceprints: everybody Yap knows by voice, by the id of their voiceprint.
    public init(
        rules: [AmbientEventRule], voiceprints: [String: [Float]] = [:], templates: [AmbientSoundTemplate] = [],
        meaning: (any AmbientEventMeaning)? = nil, nameCall: NameCall? = nil
    ) {
        self.rules = rules
        self.nameCall = nameCall
        self.meaning = meaning
        voices = voiceprints.compactMapValues(Self.unit)
        self.templates = Dictionary(templates.map { ($0.id, $0) }) { first, _ in first }
        var phrases: [(rule: Int, term: String, keys: [AmbientEventText.Key])] = []
        var uses: [AmbientEventText.Key: Int] = [:]
        for (index, rule) in rules.enumerated() {
            guard rule.kind != .sound else {
                sounds.append(index)
                continue
            }
            guard rule.kind != .name || nameCall == nil else {
                names.append(index)
                continue
            }
            let terms = rule.words + rule.phrases
            if terms.isEmpty { anySpeech.append(index) }
            for term in terms {
                let keys = AmbientEventText.keys(term)
                for key in keys { uses[key, default: 0] += 1 }
                if keys.count == 1 { table[keys[0], default: []].append(Entry(rule: index, term: term)) }
                if keys.count > 1 { phrases.append((index, term, keys)) }
            }
            if rule.meaning != nil, let vector = meaning?.vector(for: rule.termsLine).flatMap(Self.unit) { meanings.append((index, vector)) }
        }
        for (rule, term, keys) in phrases {
            let anchor = keys.indices.min { uses[keys[$0], default: 0] < uses[keys[$1], default: 0] } ?? 0
            table[keys[anchor], default: []].append(Entry(rule: rule, term: term, keys: keys, anchor: anchor))
        }
    }

    public var listensForSounds: Bool { !sounds.isEmpty }
    /// There is a rule that words alone can meet. One about a voice waits for the finished sentence, which
    /// is what a voice is measured from.
    public var listensForLiveWords: Bool { rules.contains { $0.kind != .sound && $0.speaker == nil } }
    /// A sound is to be heard by a model as well: its audio has to come along.
    public var needsClips: Bool { sounds.contains { rules[$0].verify != nil } }
    public var isEmpty: Bool { rules.isEmpty }

    /// The rules `window` meets, each at most once and in their order. `isCoolingDown` is asked only
    /// of those everything else is right with.
    public func matches(
        _ window: AmbientEventWindow, now: Date = Date(), isCoolingDown: (AmbientEventRule) -> Bool = { _ in false }
    ) -> [AmbientEventMatch] {
        var found: [Int: AmbientEventMatch] = [:]
        if !window.text.isEmpty { matchWords(window, now: now, into: &found) }
        if let sound = window.sound {
            for index in sounds where isOpen(rules[index], window, now: now) {
                guard let wanted = rules[index].sound,
                      let score = AmbientSoundTemplateMatcher.score(sound, rule: wanted, templates: templates) else { continue }
                found[index] = AmbientEventMatch(rule: rules[index], soundScore: score)
            }
        }
        guard !found.isEmpty else { return [] }
        return found.sorted { $0.key < $1.key }.map(\.value).filter { !isCoolingDown($0.rule) }
    }

    private func matchWords(_ window: AmbientEventWindow, now: Date, into found: inout [Int: AmbientEventMatch]) {
        /// Who it was, worked out once and only when a rule asks.
        var heard: (id: String, cosine: Double)??
        func take(_ index: Int, term: String?) {
            guard found[index] == nil else { return }
            let rule = rules[index]
            guard isOpen(rule, window, now: now) else { return }
            var match = AmbientEventMatch(rule: rule, term: term)
            if let speaker = rule.speaker {
                if heard == nil { heard = .some(closestVoice(to: window.voiceprint)) }
                // Near enough, and nearer than anybody else Yap knows.
                guard case .some(.some(let voice)) = heard, voice.id == speaker.voiceprintId, voice.cosine >= speaker.minCosine else { return }
                match.speakerCosine = voice.cosine
            } else if rule.kind == .name, window.isSelf {
                return // Nobody calls themselves.
            }
            found[index] = match
        }

        let keys = AmbientEventText.keys(window.text)
        for position in keys.indices {
            guard let entries = table[keys[position]] else { continue }
            for entry in entries {
                if !entry.keys.isEmpty {
                    let first = position - entry.anchor
                    guard first >= 0, first + entry.keys.count <= keys.count,
                          entry.keys.indices.allSatisfy({ keys[first + $0] == entry.keys[$0] }) else { continue }
                }
                take(entry.rule, term: entry.term)
            }
        }
        if !keys.isEmpty { for index in anySpeech { take(index, term: nil) } }
        if let nameCall, !names.isEmpty {
            // Most such rules are about the same name.
            var asked: [[String]: String?] = [:]
            for index in names {
                let wanted = rules[index].words + rules[index].phrases
                let called = asked[wanted] ?? nameCall(window.text, wanted)
                asked[wanted] = .some(called)
                if let called { take(index, term: called) }
            }
        }
        guard !meanings.isEmpty, let said = meaning?.vector(for: window.text).flatMap(Self.unit) else { return }
        for (index, vector) in meanings where found[index] == nil && Self.dot(said, vector) >= rules[index].meaning?.minCosine ?? 1 {
            take(index, term: nil)
        }
    }

    private func isOpen(_ rule: AmbientEventRule, _ window: AmbientEventWindow, now: Date) -> Bool {
        // What was said before anybody asked is not what they asked for. On the Mac a transcript can
        // come ten minutes after the words.
        if rule.isExpired(at: now) || window.endedAt < rule.createdAt { return false }
        if let wanted = rule.when.headphones, window.headphones != wanted { return false }
        return true
    }

    private func closestVoice(to raw: [Float]?) -> (id: String, cosine: Double)? {
        guard let voice = raw.flatMap(Self.unit) else { return nil }
        var best: (id: String, cosine: Double)?
        for (id, known) in voices where known.count == voice.count {
            let cosine = Self.dot(voice, known)
            if cosine > best?.cosine ?? -2 { best = (id, cosine) }
        }
        return best
    }

    static func unit(_ raw: [Float]) -> [Float]? {
        raw.withUnsafeBufferPointer { raw in
            var sum = 0.0, index = 0
            while index < raw.count {
                sum += Double(raw[index]) * Double(raw[index])
                index += 1
            }
            // Of one that is not a number, neither is the sum.
            guard sum.isFinite, sum > 1e-12 else { return nil }
            let scale = Float(1 / sum.squareRoot())
            return raw.map { $0 * scale }
        }
    }

    /// Of two at unit length: their cosine.
    static func dot(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count else { return -1 }
        return a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                var sum: Float = 0, index = 0
                while index < a.count {
                    sum += a[index] * b[index]
                    index += 1
                }
                return Double(sum)
            }
        }
    }
}
