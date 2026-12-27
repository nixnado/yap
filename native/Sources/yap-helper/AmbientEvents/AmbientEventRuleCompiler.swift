import Foundation

/// Somebody Yap knows by voice.
public struct AmbientEventPerson: Equatable, Sendable {
    public var voiceprintId: String
    public var name: String
    public var isSelf: Bool

    public init(voiceprintId: String, name: String, isSelf: Bool = false) {
        self.voiceprintId = voiceprintId
        self.name = name
        self.isSelf = isSelf
    }
}

/// A line made into a rule. Nothing is saved yet.
public struct AmbientEventDraft: Equatable, Sendable {
    public var rule: AmbientEventRule
    /// Yap has no name for this sound: it has to be recorded first.
    public var needsRecording: Bool
}

/// Other words for the same thing, from a model on this device. Only ever offered to the user, who
/// adds them or does not. What kind of rule a line is, is not a model's to say.
public protocol AmbientEventWordExpander: Sendable {
    func related(to terms: [String]) async -> [String]
}

public enum AmbientEventWords {
    public static let suggestionLimit = 8
    public static let instructions = """
        List up to 8 single words people say when they talk about the topic: what it is also called, kinds of it, \
        well-known brands of it. Only words that are clearly about the topic. Answer with the words alone, \
        separated by commas.
        Example: shoes: sneakers, boots, sandals, heels, Nike, Adidas, Bata
        """

    /// The words of an answer like "1. cocoa\n2. Lindt" or "cocoa, Lindt".
    public static func read(_ answer: String) -> [String] {
        answer.split(whereSeparator: { $0 == "," || $0 == "\n" }).map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " .)-•*\"").union(.decimalDigits))
        }.filter { !$0.isEmpty }
    }

    /// What of a model's answer can be offered: single terms the rule does not have yet.
    public static func suggestions(_ raw: [String], besides rule: AmbientEventRule) -> [String] {
        var known = Set((rule.words + rule.phrases).map(AmbientEventText.tokens))
        return Array(raw.flatMap(AmbientEventText.terms).filter { term in
            let tokens = AmbientEventText.tokens(term)
            return tokens.count <= 3 && term.count <= AmbientEventRule.maxTermLength && known.insert(tokens).inserted
        }.prefix(suggestionLimit))
    }
}

/// Makes a rule of a line, by plain reading and nothing else: the same line is the same rule every
/// time. Asked to do this in one go, a language model took "someone calls my name" for an alarm.
///
/// Read in this order: what is said around the event (headphones, for how long, how often, what to
/// do), then the user's name, then a sound, then somebody talking.
public struct AmbientEventRuleCompiler: Sendable {
    public enum Problem: LocalizedError, Equatable {
        case empty
        case tooLong
        case notUnderstood
        case unknownVoice(String)
        case twoVoices(String)
        case noOwnName

        public var errorDescription: String? {
            switch self {
            case .empty: return "Write what to listen for, like “When Pooja talks about chocolates”."
            case .tooLong: return "That is too long. One short sentence is enough."
            case .notUnderstood:
                return "Yap didn’t understand that. Try “When Pooja talks about chocolates”, “When someone calls my name” or “When you hear the doorbell”."
            case .unknownVoice(let name): return "Yap doesn’t know \(name)’s voice yet. Name them in a transcript first."
            case .twoVoices(let name): return "Yap knows more than one \(name). Use the full name."
            case .noOwnName: return "Yap doesn’t know your name yet. Write it out, like “When someone says Raj”."
            }
        }
    }

    public struct Options: Equatable, Sendable {
        /// Nil: what the line says, or a notification.
        public var actions: [AmbientEventRule.Action]?
        public var timeToLive: TimeInterval?
        public var cooldownSeconds: Double?
        public var includeText: Bool
        /// Have a model listen to a sound before it counts. A topic is always checked.
        public var checksSound: Bool
        public var createdBy: String

        public init(
            actions: [AmbientEventRule.Action]? = nil, timeToLive: TimeInterval? = nil, cooldownSeconds: Double? = nil,
            includeText: Bool = false, checksSound: Bool = false, createdBy: String = "user"
        ) {
            self.checksSound = checksSound
            self.actions = actions
            self.timeToLive = timeToLive
            self.cooldownSeconds = cooldownSeconds
            self.includeText = includeText
            self.createdBy = createdBy
        }
    }

    public var people: [AmbientEventPerson]
    /// What the user is called.
    public var ownNames: [String]
    /// How alike a voice has to be.
    public var speakerCosine: Double
    public var calendar: Calendar

    public init(people: [AmbientEventPerson] = [], ownNames: [String] = [], speakerCosine: Double = 0.62, calendar: Calendar = .current) {
        self.people = people
        self.ownNames = ownNames.filter { !AmbientEventText.tokens($0).isEmpty }
        self.speakerCosine = max(AmbientEventRule.minSpeakerCosine, min(1, speakerCosine))
        self.calendar = calendar
    }

    public func compile(_ line: String, options: Options = Options(), now: Date = Date()) throws -> AmbientEventDraft {
        let source = Self.tidy(line)
        guard !source.isEmpty else { throw Problem.empty }
        guard source.count <= AmbientEventRule.maxSourceLength else { throw Problem.tooLong }
        var rest = source

        let headphones = Self.takeHeadphones(&rest)
        let cooldown = Self.takeCooldown(&rest)
        let expiry = takeExpiry(&rest, now: now)
        var actions = Self.takeActions(&rest)
        rest = Self.replacing(#"^(?:when(?:ever)?|if|once|as soon as|every ?time|each time|any ?time)\s+"#, in: rest)
        rest = Self.tidy(rest)
        guard !rest.isEmpty else { throw Problem.notUnderstood }
        if let asked = options.actions, !asked.isEmpty { actions = asked }

        var event = try event(rest)
        if event.kind == .sound, options.checksSound {
            event.question = AmbientEventQuestion.sound(Self.replacing("^\(Self.hear) ", in: rest))
        }
        let rule = AmbientEventRule(
            source: source, kind: event.kind, speaker: event.speaker, words: event.words, phrases: event.phrases,
            sound: event.sound, when: .init(headphones: headphones), verify: event.question.map { .init(question: $0) },
            actions: actions.isEmpty ? [.notify] : actions,
            cooldownSeconds: options.cooldownSeconds ?? cooldown ?? 60,
            expiresAt: options.timeToLive.map(now.addingTimeInterval) ?? expiry,
            privacy: .init(includeText: options.includeText), createdBy: options.createdBy, createdAt: now)
        return AmbientEventDraft(rule: rule, needsRecording: event.kind == .sound && event.sound == nil)
    }

    // MARK: - The Event

    private struct Event {
        var kind: AmbientEventRule.Kind
        var speaker: AmbientEventRule.Speaker?
        var words: [String] = []
        var phrases: [String] = []
        var sound: AmbientEventRule.Sound?
        var question: String?
    }

    private static let somebody = "(?:someone|somebody|anyone|anybody|everyone|everybody|people|they|he|she|we|you|one of them)"
    /// One to three words, as few as will do.
    private static let subject = #"(?:[\p{L}\p{M}'.\-]+(?: [\p{L}\p{M}'.\-]+){0,2}?)"#
    private static let hear = "(?:you|yap|i|we|it) (?:hears?|heard|detects?|notices?|recogni[sz]es?)"

    private func event(_ clause: String) throws -> Event {
        // 1. The user's own name.
        let calls = #"(?:is |are |starts? )?(?:calls?|calling|says?|saying|shouts?|shouting|yells?|yelling|screams?|mentions?|mentioning|uses?|asks?|asking|looks?|looking)(?: out)?(?: for)?"#
        if let found = Self.match("^(?:\(Self.hear) )?(\(Self.subject)) \(calls) (?:my name|me)$", in: clause) {
            return try nameEvent(speaker: speaker(found[0]))
        }
        if Self.match(#"^(?:\#(Self.hear) )?my name(?:(?:'s| is| gets| was)? (?:called|said|mentioned|heard|shouted|used|spoken)(?: out)?| comes up)?$"#, in: clause) != nil {
            return try nameEvent(speaker: nil)
        }
        if let found = Self.match("^(?:\(Self.hear) )?\(Self.somebody) (?:calls?|calling|says?|shouts?|yells?|mentions?)(?: out)?(?: for)? (.+)$", in: clause),
           ownNames.contains(where: { AmbientEventText.tokens($0) == AmbientEventText.tokens(found[0]) }) {
            return try nameEvent(speaker: nil)
        }

        // 2. A sound. Hearing somebody talk is not one.
        if let found = Self.match("^\(Self.hear) (.+)$", in: clause) {
            let heard = found[0]
            if let about = Self.match("^(?:anything |something |talk |people talk )?about (.+)$", in: heard) { return try topicEvent(about[0], speaker: nil) }
            if heard.hasPrefix("\"") || Self.match("^the (?:words?|phrase|name|sentence) .+$", in: heard) != nil { return try said(heard, speaker: nil) }
            if let speaking = try spoken(heard) { return speaking }
            if let person = try person(heard) { return Event(kind: .topic, speaker: voice(person)) }
            return soundEvent(heard)
        }
        if let found = Self.match("^(?:there(?:'s| is|'re| are) )?(?:the |a |an |my |our )?(.+?) sounds?$", in: clause), Self.soundLabels(found[0]) != nil {
            return soundEvent(found[0])
        }
        let sounding = #"(?:is |are |starts? )?(?:rings?|ringing|goes off|going off|beeps?|beeping|buzz(?:es|ing)?|barks?|barking|cr(?:y|ies|ying)|chimes?|chiming|dings?|knocks?|knocking|sounds?|sounding|plays?|playing|breaks?|breaking)(?: (?:at|on|in) .+| the (?:bell|doorbell|buzzer))?"#
        if let found = Self.match("^((?:the |a |an |my |our )?\(Self.subject) \(sounding))$", in: clause), Self.soundLabels(found[0]) != nil {
            return soundEvent(found[0])
        }

        // 3. Somebody talking.
        if let speaking = try spoken(clause) { return speaking }
        if let found = Self.match(#"^(?:the |our )?(?:conversation|talk|discussion|topic|subject|chat) (?:is|turns|goes|moves|comes|gets|shifts)(?: on)?(?: to| about| around)? (.+)$"#, in: clause) {
            return try topicEvent(found[0], speaker: nil)
        }
        if let found = Self.match(#"^(.+?) (?:(?:is|are|gets?|was) (?:mentioned|said|discussed|brought up|talked about|spoken about)|comes? up)$"#, in: clause) {
            return try topicEvent(found[0], speaker: nil)
        }

        // 4. Two or three words and nothing else: "chocolates", "the doorbell".
        let words = clause.split(separator: " ")
        if words.count <= 3 || clause.hasPrefix("\"") {
            if Self.soundLabels(clause) != nil { return soundEvent(clause) }
            return try topicEvent(clause, speaker: nil)
        }
        throw Problem.notUnderstood
    }

    private func nameEvent(speaker: AmbientEventRule.Speaker?) throws -> Event {
        guard !ownNames.isEmpty else { throw Problem.noOwnName }
        let single = ownNames.filter { AmbientEventText.tokens($0).count == 1 }
        return Event(kind: .name, speaker: speaker, words: single, phrases: ownNames.filter { !single.contains($0) })
    }

    private func soundEvent(_ text: String) -> Event {
        Event(kind: .sound, sound: Self.soundLabels(text).map { .init(cedClassHints: $0.labels, minCosine: $0.sure, reliabilityScore: 1) })
    }

    /// "Pooja talks about chocolates", "someone says 'ship it'", "Pooja promises to send the deck".
    private func spoken(_ clause: String) throws -> Event? {
        let about = #"(?:is |are |starts? |keeps? )?(?:talks?|talking|speaks?|speaking|chats?|chatting|complains?|complaining|asks?|asking|jokes?|joking|says? (?:something|anything)|tells? \w+)(?: (?:to|with) \w+)? (?:about|of|on|regarding)"#
        if let found = Self.match("^(\(Self.subject)) \(about) (.+)$", in: clause) {
            return try topicEvent(found[1], speaker: speaker(found[0]))
        }
        if let found = Self.match("^(\(Self.subject)) (?:is |starts? )?(?:mentions?|mentioning|brings? up|bringing up|discuss(?:es|ing)?) (.+)$", in: clause) {
            return try topicEvent(found[1], speaker: speaker(found[0]))
        }
        if let found = Self.match("^(\(Self.subject)) (?:says?|saying|shouts?|yells?|uses?) (.+)$", in: clause),
           Self.match("^(?:that|if|whether|something|anything) .+$", in: found[1]) == nil {
            return try said(found[1], speaker: speaker(found[0]))
        }
        if let found = Self.match("^(\(Self.subject)) (?:is |starts? )?(?:talks?|talking|speaks?|speaking|says? (?:something|anything))$", in: clause) {
            // Somebody, about anything: that would be always.
            guard let speaker = try speaker(found[0]) else { throw Problem.notUnderstood }
            return Event(kind: .topic, speaker: speaker)
        }
        // Whatever else somebody does with words is a question for the second look.
        var who: AmbientEventRule.Speaker?
        let doing: String
        if let found = Self.match("^\(Self.somebody) (.+)$", in: clause) {
            doing = found[0]
        } else if let person = try person(startOf: clause) {
            who = voice(person.person)
            doing = person.rest
        } else {
            return nil
        }
        let words = AmbientEventText.terms(doing.split(separator: " ").joined(separator: ",")).filter(Self.isTelling)
        guard !words.isEmpty else { return nil }
        return Event(kind: .topic, speaker: who, words: words, question: "Is it true of what was said that the speaker \(doing)?")
    }

    /// These very words: there is nothing to look at twice.
    private func said(_ text: String, speaker: AmbientEventRule.Speaker?) throws -> Event {
        let bare = Self.replacing("^the (?:words?|phrase|name|sentence) ", in: text)
        let (words, phrases) = Self.split(bare, heads: false)
        guard !(words + phrases).isEmpty else { throw Problem.notUnderstood }
        return Event(kind: .topic, speaker: speaker, words: words, phrases: phrases)
    }

    private func topicEvent(_ text: String, speaker: AmbientEventRule.Speaker?) throws -> Event {
        let (words, phrases) = Self.split(text, heads: true)
        guard !(words + phrases).isEmpty else { throw Problem.notUnderstood }
        let topic = text.replacingOccurrences(of: "\"", with: "")
        return Event(kind: .topic, speaker: speaker, words: words, phrases: phrases, question: AmbientEventQuestion.about(topic))
    }

    // MARK: Who

    /// Nil for anybody at all.
    private func speaker(_ text: String) throws -> AmbientEventRule.Speaker? {
        if Self.match("^(?:\(Self.somebody)|the conversation|yap)$", in: text) != nil { return nil }
        guard let person = try person(text) else { throw Problem.unknownVoice(text) }
        return voice(person)
    }

    private func voice(_ person: AmbientEventPerson) -> AmbientEventRule.Speaker {
        .init(voiceprintId: person.voiceprintId, minCosine: speakerCosine, name: person.name)
    }

    /// By their whole name, or by a first name only one of them has.
    private func person(_ text: String) throws -> AmbientEventPerson? {
        let asked = AmbientEventText.tokens(text)
        guard !asked.isEmpty else { return nil }
        if ["i", "me", "myself"].contains(text.lowercased()) { return people.first(where: \.isSelf) }
        if let exact = people.first(where: { AmbientEventText.tokens($0.name) == asked }) { return exact }
        let first = people.filter { AmbientEventText.tokens($0.name).starts(with: asked) }
        if first.count > 1 { throw Problem.twoVoices(text) }
        return first.first
    }

    private func person(startOf clause: String) throws -> (person: AmbientEventPerson, rest: String)? {
        let words = clause.split(separator: " ").map(String.init)
        for count in stride(from: min(3, words.count - 1), to: 0, by: -1) {
            if let person = try person(words[..<count].joined(separator: " ")) { return (person, words[count...].joined(separator: " ")) }
        }
        return nil
    }

    // MARK: Words

    private static let filler: Set<String> = [
        "the", "a", "an", "my", "our", "his", "her", "their", "your", "some", "any", "this", "that", "these", "those", "to", "of", "in", "on",
        "at", "for", "with", "and", "or", "is", "are", "be", "it", "its", "about", "something", "anything", "stuff", "again", "me", "us",
        "them", "him", "will", "would", "he", "she", "they", "we", "i", "you", "if", "whether", "not", "has", "have", "had", "do", "does",
        "from", "by", "up", "out", "off", "going", "go", "get", "gets", "very", "really", "how", "what", "when", "say", "talk", "tell", "ask",
    ]

    private static func isTelling(_ word: String) -> Bool {
        let token = AmbientEventText.tokens(word).first ?? ""
        return token.count >= 3 && !filler.contains(word.lowercased()) && !filler.contains(token)
    }

    /// "the quarterly budget or 'ship it'": budget; quarterly budget, ship it.
    /// - Parameter heads: also listen for the last word of an unquoted phrase, on its own.
    private static func split(_ text: String, heads: Bool) -> (words: [String], phrases: [String]) {
        var words: [String] = [], phrases: [String] = [], loose = ""
        func add(_ term: String) {
            let count = AmbientEventText.tokens(term).count
            guard count > 0 else { return }
            if count == 1 { if !words.contains(term) { words.append(term) } } else if !phrases.contains(term) { phrases.append(term) }
        }
        for (index, part) in text.split(separator: "\"", omittingEmptySubsequences: false).enumerated() {
            if index % 2 == 1 { add(tidy(String(part))) } else { loose += part + "," }
        }
        loose = replacing(#"\s+(?:or|and|and/or|&)\s+|/"#, in: loose, with: ",")
        for piece in AmbientEventText.terms(loose) {
            var parts = piece.split(separator: " ").map(String.init)
            while let first = parts.first, filler.contains(first.lowercased()), parts.count > 1 { parts.removeFirst() }
            while let last = parts.last, filler.contains(last.lowercased()), parts.count > 1 { parts.removeLast() }
            guard let last = parts.last, parts.count > 1 || !filler.contains(last.lowercased()) else { continue }
            add(parts.joined(separator: " "))
            if heads, parts.count > 1, last.count >= 4, isTelling(last) { add(last) }
        }
        return (words, phrases)
    }

    // MARK: Sounds

    /// What CED-Tiny calls the sounds people name, and how sure it has to be of one.
    static let vocabulary: [(pattern: String, labels: [String], sure: Double)] = [
        (#"\b(?:smoke|fire) (?:alarm|detector)s?\b"#, ["Smoke detector", "Fire alarm"], 0.3),
        (#"\balarm clocks?\b"#, ["Alarm clock"], 0.3),
        (#"\bcar alarms?\b"#, ["Car alarm"], 0.3),
        (#"\bdoor ?bells?\b|\brings the bell\b"#, ["Doorbell", "Ding-dong"], 0.3),
        (#"\bbuzzers?\b"#, ["Buzzer"], 0.3),
        (#"\b(?:tele)?phones?\b|\bring ?tones?\b"#, ["Telephone bell ringing", "Ringtone"], 0.3),
        (#"\bsirens?\b|\bambulance\b"#, ["Siren", "Police car (siren)", "Ambulance (siren)"], 0.35),
        (#"\balarms?\b"#, ["Alarm", "Fire alarm", "Smoke detector", "Alarm clock"], 0.35),
        (#"\bbaby\b.*\bcr(?:y|ies|ying)\b|\bcrying baby\b|\bcrying\b"#, ["Baby cry", "Crying"], 0.45),
        (#"\bbark(?:s|ing)?\b|\bdogs?\b"#, ["Bark", "Dog"], 0.45),
        (#"\bknock(?:s|ing)?\b"#, ["Knock"], 0.4),
        (#"\b(?:glass|window)\b.*\b(?:break|shatter|smash)|\b(?:break|shatter)ing glass\b"#, ["Shatter", "Glass"], 0.45),
        (#"\blaugh(?:s|ing|ter)?\b"#, ["Laughter"], 0.5),
        (#"\bapplause\b|\bclapping\b"#, ["Applause", "Clapping"], 0.45),
        (#"\bchimes?\b"#, ["Chime", "Ding"], 0.35),
        (#"\bbells?\b"#, ["Bell", "Ding"], 0.35),
        (#"\bbeep(?:s|ing)?\b"#, ["Beep"], 0.4),
    ]

    static func soundLabels(_ text: String) -> (labels: [String], sure: Double)? {
        // "The intercom buzzer downstairs" is one of its kind and "a buzzer" is any: the first is
        // better recorded, but is found by its kind as well.
        vocabulary.first { match($0.pattern, in: text) != nil }.map { ($0.labels, $0.sure) }
    }

    // MARK: - Around the Event

    private static let worn = "(?:head ?phones|air ?pods|ear ?buds|ear ?phones|headset)"

    private static func takeHeadphones(_ text: inout String) -> Bool? {
        let on = #"(?:on|in|are on|are in)"#
        if take(#"[,\s]*\b(?:but )?(?:only )?(?:when|while|if|and)\s+(?:i'm|i am)\s+not\s+(?:wearing|using)\s+(?:my |the |any )?\#(worn)\b"#, from: &text) != nil
            || take(#"[,\s]*\b(?:but )?(?:only )?without\s+(?:my |the |any )?\#(worn)(?: \#(on))?\b"#, from: &text) != nil {
            return false
        }
        if take(#"[,\s]*\b(?:but )?(?:only )?(?:when|while|if|and)\s+(?:(?:i'm|i am)\s+(?:wearing|using)|(?:i have|i've got|i've))\s+(?:my |the )?\#(worn)(?: \#(on))?\b"#, from: &text) != nil
            || take(#"[,\s]*\b(?:but )?(?:only )?(?:when|while|if)\s+(?:my |the )?\#(worn)\s+\#(on)\b"#, from: &text) != nil
            || take(#"[,\s]*\b(?:but )?(?:only )?with\s+(?:my |the )?\#(worn)(?: \#(on))?\b"#, from: &text) != nil {
            return true
        }
        return nil
    }

    private static let unit = "(seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|weeks?)"
    private static let number = #"(\d+(?:\.\d+)?|half an|an?|one|two|three|four|five|six|eight|ten|twelve|fifteen|twenty|thirty|a couple of|a few)"#

    private static func seconds(_ count: String?, _ unit: String) -> TimeInterval {
        let words: [String: Double] = [
            "half an": 0.5, "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "eight": 8, "ten": 10, "twelve": 12,
            "fifteen": 15, "twenty": 20, "thirty": 30, "a couple of": 2, "a few": 3,
        ]
        let each: Double
        switch unit.lowercased().prefix(1) {
        case "s": each = 1
        case "m": each = 60
        case "h": each = 3_600
        case "d": each = 86_400
        default: each = 604_800
        }
        return each * (count.map { Double($0) ?? words[$0.lowercased()] ?? 1 } ?? 1)
    }

    private static func takeCooldown(_ text: inout String) -> Double? {
        guard let found = take(#"[,\s]*\b(?:but )?(?:(?:at most|no more than|only|not more than) )?once (?:every|an|a|per|in)(?: \#(number))? \#(unit)\b"#, from: &text)
        else { return nil }
        return min(604_800, seconds(found[0].isEmpty ? nil : found[0], found[1]))
    }

    private func takeExpiry(_ text: inout String, now: Date) -> Date? {
        if let found = Self.take(#"[,\s]*\b(?:for|in|during|over) the next(?: \#(Self.number))? \#(Self.unit)\b"#, from: &text)
            ?? Self.take(#"[,\s]*\bfor \#(Self.number) \#(Self.unit)$"#, from: &text) {
            return now.addingTimeInterval(Self.seconds(found[0].isEmpty ? nil : found[0], found[1]))
        }
        if let found = Self.take(#"[,\s]*\b(?:until|till) (\d{1,2})(?::(\d{2}))? ?(am|pm)?$"#, from: &text), var hour = Int(found[0]), hour < 24 {
            if found[2].lowercased() == "pm", hour < 12 { hour += 12 }
            if found[2].lowercased() == "am", hour == 12 { hour = 0 }
            return calendar.nextDate(
                after: now, matching: DateComponents(hour: hour, minute: Int(found[1]) ?? 0), matchingPolicy: .nextTime)
        }
        if Self.take(#"[,\s]*\b(?:for |only )?(?:today|tonight)$"#, from: &text) != nil {
            return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        }
        return nil
    }

    private static let doing: [(pattern: String, action: AmbientEventRule.Action)] = [
        (#"(?:tell|notify|alert|ping|warn|remind|inform|text) me|let me know|send (?:me )?a notification"#, .notify),
        (#"(?:wake(?: up)?|ping|start|call|run|tell) (?:my |the |an |a )?(?:coding )?agent"#, .agentWake),
        (#"(?:run|trigger|start|fire) (?:my |the |a )?hook"#, .hook),
        (#"(?:bookmark|mark|save) (?:it|that|this|the moment|the spot)"#, .bookmarkMoment),
        (#"whisper(?: it| that)?(?: to me)?(?: in(?:to)? my (?:ear|ears|airpods))?"#, .airpodsWhisper),
        (#"show (?:me )?a banner"#, .liveActivityBanner),
    ]

    private static func takeActions(_ text: inout String) -> [AmbientEventRule.Action] {
        text = replacing(#"^please\s+"#, in: text)
        var actions: [AmbientEventRule.Action] = []
        var isLooking = true
        while isLooking {
            isLooking = false
            for (pattern, action) in doing
            where take("^(?:and |then )*(?:\(pattern))[,\\s]+(?=(?:and |then |when|whenever|if|once|as soon as|every ?time|any ?time|each time))", from: &text) != nil
                || take("[,\\s]+(?:and |then |please )*(?:\(pattern))$", from: &text) != nil {
                if !actions.contains(action) { actions.append(action) }
                isLooking = true
            }
        }
        text = replacing(#"^and\s+"#, in: text)
        return actions
    }

    // MARK: - Reading

    private static func tidy(_ text: String) -> String {
        var text = text
        for (from, to) in [("“", "\""), ("”", "\""), ("„", "\""), ("«", "\""), ("»", "\""), ("’", "'"), ("‘", "'")] {
            text = text.replacingOccurrences(of: from, with: to)
        }
        // 'ship it' in single quotes, but not the apostrophe of "don't".
        text = replacing(#"(?<![\p{L}\p{N}])'([^']+)'(?![\p{L}\p{N}])"#, in: text, with: "\"$1\"")
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?"))
    }

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    /// The groups of the first match, "" for one that is not in it. Nil without a match.
    private static func groups(_ regex: NSRegularExpression, in text: String) -> (range: Range<String.Index>, groups: [String])? {
        guard let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(found.range, in: text) else { return nil }
        return (range, (1..<max(1, found.numberOfRanges)).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" })
    }

    private static func match(_ pattern: String, in text: String) -> [String]? {
        regex(pattern).flatMap { groups($0, in: text) }?.groups
    }

    /// Cuts the match out of `text`.
    private static func take(_ pattern: String, from text: inout String) -> [String]? {
        guard let regex = regex(pattern), let (range, groups) = groups(regex, in: text) else { return nil }
        text = tidyEdges(text.replacingCharacters(in: range, with: " "))
        return groups
    }

    private static func tidyEdges(_ text: String) -> String {
        text.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;"))
    }

    private static func replacing(_ pattern: String, in text: String, with template: String = "") -> String {
        regex(pattern)?.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template) ?? text
    }
}
