import Foundation

/// Deterministic quality gate applied after every LLM response for open loops and meeting briefs.
enum OpenLoopQualityGate {
    /// Bare pronouns / vague nouns that mean the model failed to resolve context.
    private static let alwaysVague: Set<String> = [
        "that", "it", "them", "those", "these", "stuff", "thing", "things", "something", "whatever", "either",
    ]
    /// Temporal nouns that make `"this <unit>"` concrete ("this weekend", "this Friday").
    private static let temporalThisFollowers: Set<String> = [
        "morning", "afternoon", "evening", "tonight", "week", "weekend", "month", "quarter", "year",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    ]
    private static let fillers: Set<String> = [
        "um", "uh", "er", "hmm", "kinda", "sorta", "basically", "literally", "like",
    ]
    private static let dangling: Set<String> = [
        "to", "for", "with", "and", "or", "after", "before", "because", "about", "from", "of", "on", "in", "at", "by",
    ]
    private static let invalidPeople: Set<String> = [
        "-", "none", "n/a", "na", "empty", "null", "you", "me", "myself", "other", "someone", "person",
        "user", "the user", "the guy", "guy", "girl", "he", "she", "him", "her", "they", "them", "speaker",
    ]
    private static let invalidDue: Set<String> = [
        "-", "none", "n/a", "na", "empty", "null", "later", "soon", "asap", "eventually", "sometime",
        "now", "right now",
    ]
    private static let stopWords: Set<String> = [
        "the", "a", "an", "to", "for", "of", "on", "in", "at", "by", "with", "and", "or", "my", "our", "your",
    ]

    /// Returns a clean real person name, or `nil` for generic/placeholder labels (`"You"`, `"Speaker 1"`, `"the guy"`).
    /// Sanitizing `person` to `nil` never discards a valid task.
    static func sanitizePerson(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’•- ")),
              !value.isEmpty, value.count <= 40
        else { return nil }
        let lower = value.lowercased()
        if invalidPeople.contains(lower)
            || lower.range(of: #"^speaker\s*\d+$"#, options: .regularExpression) != nil
            || MeetingBriefGenerator.isGenericSpeakerLabel(value)
        {
            return nil
        }
        return value
    }

    /// Returns an explicit due phrase (`"Thursday"`, `"tomorrow morning"`), or `nil` for vague/empty values.
    static func sanitizeDue(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’•- ")),
              !value.isEmpty, value.count <= 40
        else { return nil }
        if invalidDue.contains(value.lowercased()) { return nil }
        return value
    }

    /// Validates and normalizes an LLM-extracted open-loop task into a crisp, self-contained imperative.
    static func validateTask(_ raw: String) -> String? {
        var t = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’`*_•- "))
        for prefix in ["remind me to ", "don't forget to ", "don’t forget to ", "action item: ", "task: ", "todo: "] {
            if t.lowercased().hasPrefix(prefix) {
                t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !t.isEmpty,
              !t.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !t.contains("?"), !t.contains("..."), !t.contains("…"),
              t.range(of: #"(?i)(?:https?://|www\.)"#, options: .regularExpression) == nil
        else { return nil }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: ".! "))
        guard !t.isEmpty, t.count <= 120 else { return nil }

        let words = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" })
            .map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "'’")) }
            .filter { !$0.isEmpty }
        guard words.count >= 3, words.count <= 16, let last = words.last, !dangling.contains(last) else { return nil }
        guard !words.contains(where: { alwaysVague.contains($0) || fillers.contains($0) }) else { return nil }

        // Reject bare "this" unless followed by a concrete temporal unit ("this weekend", "this Friday").
        for idx in words.indices where words[idx] == "this" {
            let next = idx + 1 < words.count ? words[idx + 1] : ""
            if !temporalThisFollowers.contains(next) { return nil }
        }
        // Reject generic unnamed-person phrases ("the guy", "some guy").
        let lower = t.lowercased()
        if lower.range(of: #"\b(?:the|some|that)\s+(?:guy|girl|person|dude)\b"#, options: .regularExpression) != nil {
            return nil
        }

        return t.prefix(1).uppercased() + t.dropFirst()
    }

    static func validate(task: String, withPerson: String? = nil) -> Bool {
        validateTask(task) != nil
    }

    /// Lightweight cleanup for `MeetingBriefGenerator` action items that filters spoken disfluencies
    /// and broken fragments while preserving short/minimal brief syntax expected by format-drift tests.
    static func cleanBriefAction(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains("?"), !t.contains("..."), !t.contains("…") else { return nil }
        let words = t.lowercased().split { !$0.isLetter }.map(String.init)
        guard !words.contains(where: { fillers.contains($0) }) else { return nil }
        if let last = words.last, ["because", "either", "to", "for", "with", "and", "or"].contains(last) {
            return nil
        }
        return t
    }

    /// Normalized content words for semantic deduplication across ASR revisions.
    static func contentWords(in text: String) -> Set<String> {
        Set(
            text.lowercased()
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init)
                .filter { $0.count >= 2 && !stopWords.contains($0) }
        )
    }

    /// True when two tasks express the same commitment (Jaccard similarity >= threshold).
    static func isDuplicate(_ a: String, _ b: String, threshold: Double = 0.65) -> Bool {
        let wa = contentWords(in: a), wb = contentWords(in: b)
        guard !wa.isEmpty, !wb.isEmpty else { return false }
        let inter = wa.intersection(wb).count
        let union = wa.union(wb).count
        guard union > 0 else { return false }
        return Double(inter) / Double(union) >= threshold
    }
}
