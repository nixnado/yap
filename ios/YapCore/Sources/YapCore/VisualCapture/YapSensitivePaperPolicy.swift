import Foundation

// "Paper That Locks Itself": whether what is written on a page is nobody else's to see. A bank card, an
// Aadhaar or PAN card, a one-time code, a password, the words that open a wallet.
//
// It goes by patterns and check digits, on this iPhone, and says what kind of thing it found and never
// what was written. It would rather lock one paper too many: a tap on the line takes that back.

public enum YapSensitivePaperPolicy {
    public enum Finding: String, CaseIterable, Sendable {
        case bankCard, aadhaar, pan, oneTimeCode, password, recoveryPhrase
    }

    /// How long a page has to have held still before its text is looked at, and how long until the next look.
    public static let settleTime: TimeInterval = 0.35
    public static let interval: TimeInterval = 1.2

    /// - Parameter lines: what was read, a line each, in any order.
    public static func findings(in lines: [String]) -> Set<Finding> {
        // Digits of other scripts are read as the ones the patterns know.
        let lines = lines.map(plainDigits)
        let text = lines.joined(separator: "\n")
        var found = Set<Finding>()
        for run in digitRuns(in: text) {
            if isBankCard(run) { found.insert(.bankCard) }
            if isAadhaar(run) { found.insert(.aadhaar) }
        }
        if matches(#"\b[A-Z]{3}[ABCFGHJLPTK][A-Z][0-9]{4}[A-Z]\b"#, in: text, ignoresCase: false) { found.insert(.pan) }
        if hasOneTimeCode(text) { found.insert(.oneTimeCode) }
        if matches(#"\b(pass\s?word|pass\s?code|pwd|passwort|contraseña)\b\s*(is\b|[:=\-])\s*\S{3,}"#, in: text)
            || matches(#"\b(atm\s+|upi\s+|card\s+)?pin\b\s*(is\b|[:=])\s*[0-9]{4,6}\b"#, in: text) {
            found.insert(.password)
        }
        if hasRecoveryPhrase(lines, text) { found.insert(.recoveryPhrase) }
        return found
    }

    public static func isSensitive(_ lines: [String]) -> Bool { !findings(in: lines).isEmpty }

    // MARK: Numbers

    /// Digits with nothing but single spaces or dashes between them, on one line.
    private static func digitRuns(in text: String) -> [[Int]] {
        guard let pattern = try? NSRegularExpression(pattern: #"(?<![0-9])[0-9](?:[ \-]?[0-9]){11,18}(?![0-9])"#) else { return [] }
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range, in: text).map { text[$0].compactMap(\.wholeNumberValue) }
        }
    }

    /// The check digit every payment card has (Luhn), and a first digit that cards begin with.
    static func isBankCard(_ digits: [Int]) -> Bool {
        guard (13...19).contains(digits.count), (2...6).contains(digits[0]), Set(digits).count > 1 else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, next in
            guard next.offset % 2 == 1 else { return sum + next.element }
            let doubled = next.element * 2
            return sum + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }

    /// Twelve digits, the first not 0 or 1, and the check digit Aadhaar numbers have (Verhoeff).
    static func isAadhaar(_ digits: [Int]) -> Bool {
        guard digits.count == 12, digits[0] > 1 else { return false }
        let check = digits.reversed().enumerated().reduce(0) { check, next in
            multiply[check][permute[next.offset % 8][next.element]]
        }
        return check == 0
    }

    private static let multiply = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 2, 3, 4, 0, 6, 7, 8, 9, 5], [2, 3, 4, 0, 1, 7, 8, 9, 5, 6],
        [3, 4, 0, 1, 2, 8, 9, 5, 6, 7], [4, 0, 1, 2, 3, 9, 5, 6, 7, 8], [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
        [6, 5, 9, 8, 7, 1, 0, 4, 3, 2], [7, 6, 5, 9, 8, 2, 1, 0, 4, 3], [8, 7, 6, 5, 9, 3, 2, 1, 0, 4],
        [9, 8, 7, 6, 5, 4, 3, 2, 1, 0]
    ]
    private static let permute = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 5, 7, 6, 2, 8, 3, 0, 9, 4], [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
        [8, 9, 1, 6, 0, 4, 3, 5, 2, 7], [9, 4, 5, 3, 1, 2, 6, 8, 7, 0], [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
        [2, 7, 9, 3, 8, 0, 6, 4, 1, 5], [7, 0, 4, 6, 9, 1, 3, 2, 5, 8]
    ]

    // MARK: Words

    /// The word and a code beside it: either alone is on many a poster.
    private static func hasOneTimeCode(_ text: String) -> Bool {
        let name = #"\b(otp|one[\s\-]?time\s+(pass\s?word|pass\s?code|code|pin)|verification\s+code|security\s+code|login\s+code)\b"#
        let code = #"(?<![0-9])[0-9]{3}[ \-]?[0-9]{1,5}(?![0-9])"#
        return matches(name + #"[^0-9]{0,40}"# + code, in: text) || matches(code + #"[^0-9]{0,24}"# + name, in: text)
    }

    /// It is called one, or it is twelve or more numbered words and nothing else beside the numbers.
    private static func hasRecoveryPhrase(_ lines: [String], _ text: String) -> Bool {
        if matches(#"\b(recovery|seed|secret|backup|mnemonic)\s+(recovery\s+)?phrase\b"#, in: text) { return true }
        guard let pattern = try? NSRegularExpression(pattern: #"(?<![0-9])([0-9]{1,2})\s*[.):\-]?\s*([a-z]{3,8})(?![a-z])"#) else { return false }
        var words: [Int: String] = [:]
        for line in lines {
            // A list of things to do has more than one word to a number.
            let range = NSRange(line.startIndex..., in: line)
            let found = pattern.matches(in: line, range: range)
            let covered = found.reduce(0) { $0 + $1.range.length }
            guard !found.isEmpty, line.filter({ !$0.isWhitespace }).count <= covered + found.count else { continue }
            for match in found {
                guard let number = Range(match.range(at: 1), in: line).flatMap({ Int(line[$0]) }),
                      let word = Range(match.range(at: 2), in: line) else { continue }
                words[number] = String(line[word])
            }
        }
        return (1...12).allSatisfy { words[$0] != nil }
    }

    private static func matches(_ pattern: String, in text: String, ignoresCase: Bool = true) -> Bool {
        text.range(of: pattern, options: ignoresCase ? [.regularExpression, .caseInsensitive] : .regularExpression) != nil
    }

    private static func plainDigits(_ line: String) -> String {
        String(line.map { character in
            guard !character.isASCII, character.isNumber, let value = character.wholeNumberValue, (0...9).contains(value) else { return character }
            return Character(String(value))
        })
    }
}

/// Whether the paper in the picture is private, over the looks that are taken at it. One look that finds
/// something is enough, and it takes two that find nothing to take it back: a hand passing over the page
/// does not open the lock as the shutter is pressed.
public struct YapSensitivePaperWatch: Equatable, Sendable {
    public private(set) var isSensitive = false
    private var clearLooks = 0

    public init() {}

    public mutating func see(isSensitive found: Bool) {
        clearLooks = found ? 0 : clearLooks + 1
        if found { isSensitive = true } else if clearLooks >= 2 { isSensitive = false }
    }

    /// The page is out of the picture.
    public mutating func pageLeft() { self = YapSensitivePaperWatch() }
}
