import Foundation

// Name callouts on the live window: which of its words can be trusted yet, and which callouts have
// been told of already. A window is a cut out of somebody's sentence, and the same sentence comes by
// again when its utterance or slice is finished, seconds or minutes later.
//
// The iPhone and the Mac have the same file, but for the prefix and `public`.

extension YapLiveSpeechWindowEvent {
    /// Whether the words at `range`, out of `count`, are all there and have their neighbours.
    ///
    /// The last word of somebody who is still talking may be half a word ("Raj" of "Rajasthan"), and
    /// what follows it is not known ("Raj" of "Raj said…"). It is read again within half a second.
    ///
    /// - Parameter leading: how many words at a cut beginning are not to be trusted.
    public func isSettled(_ range: ClosedRange<Int>, of count: Int, leading: Int = 1) -> Bool {
        if startsInSpeech, range.lowerBound < leading { return false }
        if endsInSpeech, range.upperBound >= count - 1 { return false }
        return true
    }

    /// The words without those that may be cut in half.
    public var settledText: String {
        let words = text.split(whereSeparator: \.isWhitespace)
        return words.dropFirst(startsInSpeech ? 1 : 0).dropLast(endsInSpeech ? 1 : 0).joined(separator: " ")
    }
}

/// Which names were called, and where on the recording's clock. The names and the times: never what was said.
public struct YapLiveCalloutLedger: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        var name: String
        var heard: ClosedRange<TimeInterval>
    }

    /// Outlasts the longest slice there is, with a name called as often as the cooldown lets it.
    static let limit = 96
    private var entries: [Entry] = []

    public init() {}

    public mutating func note(_ name: String, heard: ClosedRange<TimeInterval>) {
        entries.append(Entry(name: name.lowercased(), heard: heard))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// Whether `name` was told of within `slack` seconds of `heard`: by when it was said, however much
    /// later this is asked.
    public func covers(_ name: String, heard: ClosedRange<TimeInterval>, slack: TimeInterval) -> Bool {
        let name = name.lowercased()
        return entries.contains {
            $0.name == name && $0.heard.lowerBound - slack < heard.upperBound && heard.lowerBound < $0.heard.upperBound + slack
        }
    }
}
