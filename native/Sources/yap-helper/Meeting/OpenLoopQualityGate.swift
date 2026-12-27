import Foundation

/// Deterministic safety filter applied after every model response.
enum OpenLoopQualityGate {
    private static let vague: Set<String> = ["this","that","it","them","those","these","stuff","thing","things","something","whatever","either"]
    private static let fillers: Set<String> = ["um","uh","er","hmm","kinda","sorta","basically","literally","like"]
    private static let dangling: Set<String> = ["to","for","with","and","or","after","before","because","about","from"]
    static func validate(task: String, withPerson: String? = nil) -> Bool {
        let t = task.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.lowercased() }
        guard words.count >= 3, words.count <= 16, t.count <= 120, !t.contains("?"), !t.contains("...") && !t.contains("…") else { return false }
        guard !words.contains(where: { vague.contains($0) || fillers.contains($0) }), !dangling.contains(words.last!) else { return false }
        if let p = withPerson?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            let l = p.lowercased()
            if l == "you" || l == "other" || l == "someone" || l == "the guy" || l == "guy" || l == "girl" || l == "they" || l == "them" || l.range(of: #"^speaker\s*\d+$"#, options: .regularExpression) != nil { return false }
        }
        return true
    }
    static func cleanBriefAction(_ text: String) -> String? { validate(task: text) ? text.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
}
