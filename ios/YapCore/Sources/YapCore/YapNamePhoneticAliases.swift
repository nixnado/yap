import Foundation

/// What this device's recognizer writes when it hears a name it does not know: "Myang" for "Mayank".
///
/// Learned by saying the name three times. A misspelling that is ordinary English is never one of them:
/// with "my" for a name, every other sentence would be a callout.
///
/// The iPhone and the Mac have the same file, but for the prefix and `public`.
public struct YapNamePhoneticAliases: Codable, Equatable, Sendable {
    /// How often the name is said before anything is learned.
    public static let takesNeeded = 3
    public static let maximumPerName = 6
    private static let maximumWords = 3

    private var spellings: [String: [String]]

    public init() { spellings = [:] }

    public var isEmpty: Bool { spellings.isEmpty }

    public func aliases(for name: String) -> [String] { spellings[Self.fold(name)] ?? [] }

    /// Learns from what was made out each time `name` was said, by itself or after "Hey".
    ///
    /// - Parameter isEveryday: whether a lowercased word is ordinary English, by the longest list there is.
    /// - Returns: the spellings that are new. None with fewer than three takes.
    @discardableResult
    public mutating func learn(_ name: String, from takes: [String], isEveryday: (String) -> Bool) -> [String] {
        let key = Self.fold(name)
        guard !key.isEmpty, takes.count >= Self.takesNeeded else { return [] }
        var known = spellings[key] ?? []
        var added: [String] = []
        for take in takes {
            guard let heard = Self.spelling(in: take, of: key), !known.contains(heard),
                  Self.isAllowed(heard, isEveryday: isEveryday) else { continue }
            known.append(heard)
            added.append(heard)
        }
        // The latest are the ones that fit the room and the microphone there are now.
        known = Array(known.suffix(Self.maximumPerName))
        if !known.isEmpty { spellings[key] = known }
        return added.filter(known.contains)
    }

    public mutating func forget(_ name: String) { spellings[Self.fold(name)] = nil }

    /// Whether `spelling` can stand for a name. One word of a phrase has to be out of the ordinary:
    /// "my ang" is, "my can" is not.
    public static func isAllowed(_ spelling: String, isEveryday: (String) -> Bool = { _ in false }) -> Bool {
        let words = words(of: spelling)
        guard !words.isEmpty, words.count <= maximumWords, words.reduce(0, { $0 + $1.count }) >= 3 else { return false }
        return words.contains { $0.count >= 2 && !commonWords.contains($0) && !isEveryday($0) }
    }

    /// The part of a take that stands for the name. Nil when the name was made out as it is.
    private static func spelling(in take: String, of name: String) -> String? {
        var heard = words(of: take)
        while let first = heard.first, heard.count > 1, first.count == 1 || greetings.contains(first) { heard.removeFirst() }
        let spelling = heard.joined(separator: " ")
        guard !spelling.isEmpty, !" \(spelling) ".contains(" \(name) ") else { return nil }
        return spelling
    }

    private static func words(of text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Saved

    /// Looked over again as they are read: a file that was edited cannot make "the" a name.
    public init(from decoder: Decoder) throws {
        let saved = try decoder.singleValueContainer().decode([String: [String]].self)
        spellings = [:]
        for (name, aliases) in saved {
            let allowed = aliases.map(Self.fold).filter { Self.isAllowed($0) }
            if !allowed.isEmpty { spellings[Self.fold(name)] = Array(allowed.suffix(Self.maximumPerName)) }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(spellings)
    }

    // MARK: Ordinary Words

    private static let greetings: Set<String> = ["hey", "hi", "hello", "hay", "eh", "yo", "oi", "ok", "okay", "arre"]

    /// The words there is no conversation without. Counts also where the system has no word list.
    private static let commonWords: Set<String> = Set("""
        a about above after again against ago all almost alone along already also always am an and another any anyone \
        anything are around as ask at away back bad be because been before behind being below best better between big \
        both boy but buy by call came can can't cannot come could day did didn't do does doesn't doing don't done door \
        down each early eat eight else end enough even ever every everyone everything eye face fact far feel few find \
        fine first five for four friend from front full gave get getting girl give go goes going gone good got great \
        guess guy guys had half hand hard has have having he he's head hear heard hello help her here hey hi high him \
        his hold home hope hour house how i i'd i'll i'm i've idea if in inside instead into is isn't it it's its job \
        just keep kind knew know last late later least leave left less let let's life like line little live long look \
        looking lot love made make man many march mark may maybe me mean men might mind mine minute money month more \
        morning most move much must my name near need never new next nice night nine no none nor not nothing now number \
        of off oh ok okay old on once one only open or other our out over own page part pay people place play please \
        point pull put question quite raise range ranch rage rather reach read ready real really red rich ride right \
        road room run said same saw say says second see seem seen send set seven she she's should show side since sit \
        six small so some someone something soon sorry sound start stay still stop such sure take talk tell ten than \
        thank thanks that that's the their them then there there's these they they're thing things think this those \
        though thought three through time to today together told tomorrow too took top try turn two under until up us \
        use used very wait walk want wanted was wasn't watch water way we we'll we're we've week well went were what \
        what's when where which while who who's why will wish with without won't word words work world would yeah year \
        years yes yet you you'll you're you've young your yours
        """.split(separator: " ").map(String.init))
}
