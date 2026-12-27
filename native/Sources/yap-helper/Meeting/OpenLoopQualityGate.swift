import Foundation

enum OpenLoopQualityGate {
    private static let vague: Set<String> = ["this","that","it","them","those","these","stuff","thing","things","something","whatever","either"]
    private static let fillers: Set<String> = ["um","uh","er","hmm","kinda","sorta","basically","literally","like"]
    private static let dangling: Set<String> = ["to","for","with","and","or","after","before","because","about","from","of","on","in","at","by"]
    static func sanitizePerson(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        let lower = value.lowercased()
        let bad = ["-","none","n/a","you","me","myself","other","someone","person","user","the user","the guy","guy","girl","he","she","him","her","they","them"]
        if bad.contains(lower) || lower.range(of: #"^speaker\s*\d+$"#, options: .regularExpression) != nil || value.count > 40 || MeetingBriefGenerator.isGenericSpeakerLabel(value) { return nil }
        return value
    }
    static func sanitizeDue(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if ["-","none","n/a","empty","null","later","soon","asap","eventually","sometime"].contains(value.lowercased()) || value.count > 40 { return nil }
        return value
    }
    static func validateTask(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'•-"))
        for prefix in ["Remind me to ", "Action item: "] where t.lowercased().hasPrefix(prefix.lowercased()) { t = String(t.dropFirst(prefix.count)) }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        guard !t.unicodeScalars.contains(where: { $0.value < 32 }), !t.contains("?") && !t.contains("...") && !t.contains("…"), t.count <= 120, t.range(of: #"https?://|www\."#, options: .regularExpression) == nil else { return nil }
        let words = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.lowercased() }
        guard words.count >= 3, words.count <= 16, let last = words.last, !dangling.contains(last), !words.contains(where: { vague.contains($0) || fillers.contains($0) }) else { return nil }
        return t.prefix(1).uppercased() + t.dropFirst()
    }
    static func validate(task: String, withPerson: String? = nil) -> Bool { validateTask(task) != nil }
    static func cleanBriefAction(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains("?") && !t.contains("...") && !t.contains("…") else { return nil }
        let words = t.lowercased().split { !$0.isLetter }.map(String.init)
        guard !words.contains(where: { fillers.contains($0) }), !(words.last.map { ["because","either","to","for","with","and","or"].contains($0) } ?? false) else { return nil }
        return t
    }
}
