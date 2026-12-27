import Foundation

/// A display-only subset. The wire message and the editor retain the original text.
public struct YapMeshRichText: Equatable, Sendable {
    public struct Style: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bold = Style(rawValue: 1)
        public static let italic = Style(rawValue: 2)
        public static let strike = Style(rawValue: 4)
        public static let code = Style(rawValue: 8)
    }

    public struct Run: Equatable, Sendable {
        public var text: String
        public var style: Style = []
        public var link: URL?
    }

    public enum Kind: Equatable, Sendable {
        case paragraph, heading(Int), item(String), quote, code(language: String?)
    }

    public struct Block: Equatable, Sendable {
        public let kind: Kind
        public let runs: [Run]
        public var text: String { runs.map(\.text).joined() }
    }

    public let blocks: [Block]
    public let isJumboEmoji: Bool
    public var plainText: String { blocks.map(\.text).joined(separator: "\n") }

    public init(_ source: String) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        isJumboEmoji = !trimmed.isEmpty && trimmed.prefix(4).count <= 3 && trimmed.allSatisfy { character in
            let scalars = character.unicodeScalars
            guard let first = scalars.first, first.properties.isEmoji else { return false }
            return first.properties.isEmojiPresentation || scalars.contains("\u{FE0F}") || scalars.contains("\u{20E3}")
        }
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var result: [Block] = [], paragraph: [Run] = [], index = 0
        func flush() {
            if !paragraph.isEmpty { result.append(Block(kind: .paragraph, runs: paragraph)) }
            paragraph = []
        }
        while index < lines.count {
            let line = lines[index]
            index += 1
            let start = line.drop(while: \.isWhitespace)
            guard !start.isEmpty else { flush(); continue }
            if start.hasPrefix("```") {
                flush()
                let info = start.dropFirst(3).trimmingCharacters(in: .whitespaces)
                if info.count > 3, info.hasSuffix("```") {
                    result.append(Block(kind: .code(language: nil), runs: [Run(text: String(info.dropLast(3)))]))
                } else if let end = lines[index...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "```" }) {
                    let body = lines[index..<end].joined(separator: "\n")
                    result.append(Block(kind: .code(language: info.isEmpty ? nil : info), runs: [Run(text: body)]))
                    index = end + 1
                } else {
                    result.append(Block(kind: .paragraph, runs: [Run(text: lines[(index - 1)...].joined(separator: "\n"))]))
                    break
                }
            } else if let (kind, body) = Self.prefix(start) {
                flush()
                result.append(Block(kind: kind, runs: Self.inline(body)))
            } else {
                if !paragraph.isEmpty { paragraph.append(Run(text: "\n")) }
                paragraph += Self.inline(line)
            }
        }
        flush()
        blocks = result
    }

    /// Keep the entire line for thread search and accessibility. The row controls truncation.
    public static func plainSnippet(_ source: String) -> String {
        Self(source).blocks.map(\.text).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func prefix(_ line: Substring) -> (Kind, Substring)? {
        let token = line.prefix(while: { !$0.isWhitespace })
        let body = line[token.endIndex...].drop(while: \.isWhitespace)
        guard !body.isEmpty else { return nil }
        switch token {
        case "#", "##", "###": return (.heading(token.count), body)
        case ">": return (.quote, body)
        case "-", "*", "•": return (.item("•"), body)
        default:
            if token.last == ".", (2...10).contains(token.count), token.dropLast().allSatisfy({ $0.isASCII && $0.isNumber }) {
                return (.item(String(token)), body)
            }
            return nil
        }
    }

    /// Exact delimiter runs. Openers stay literal until paired. Only one opener of each kind
    /// can be pending, bounding nesting and work even for long, unfinished peer input.
    private static func inline(_ line: Substring) -> [Run] {
        var runs: [Run] = [], open: [(marker: Substring, position: Int)] = []
        var cursor = line.startIndex, plain = cursor
        func flush() {
            if plain < cursor { runs.append(Run(text: String(line[plain..<cursor]))) }
        }
        while cursor < line.endIndex {
            let rest = line[cursor...], c = line[cursor]
            let previous = cursor == line.startIndex ? nil : line[line.index(before: cursor)]
            if c == "`", let close = rest.dropFirst().firstIndex(of: "`") {
                flush()
                runs.append(Run(text: String(rest.dropFirst()[..<close]), style: .code))
                cursor = line.index(after: close)
                plain = cursor
            } else if (c == "h" || c == "H"), previous?.isLetter != true,
                      let (text, url) = webLink(rest, marker: open.last?.marker) {
                flush()
                runs.append(Run(text: String(text), link: url))
                cursor = text.endIndex
                plain = cursor
            } else if c == "*" || c == "_" || c == "~" {
                let marker = rest.prefix(while: { $0 == c })
                let next = line[marker.endIndex...].first
                let style: Style
                switch marker {
                case "*", "_": style = .italic
                case "**": style = .bold
                case "***": style = [.bold, .italic]
                case "~~": style = .strike
                default: cursor = marker.endIndex; continue
                }
                func word(_ ch: Character?) -> Bool { ch?.isLetter == true || ch?.isNumber == true }
                if let last = open.last, last.marker == marker, previous?.isWhitespace == false, c != "_" || !word(next) {
                    flush()
                    open.removeLast()
                    runs[last.position].text = ""
                    for i in (last.position + 1)..<runs.count { runs[i].style.formUnion(style) }
                } else if next?.isWhitespace == false, !word(previous), !open.contains(where: { $0.marker == marker }) {
                    flush()
                    open.append((marker, runs.count))
                    runs.append(Run(text: String(marker)))
                } else {
                    cursor = marker.endIndex
                    continue
                }
                cursor = marker.endIndex
                plain = cursor
            } else {
                cursor = line.index(after: cursor)
            }
        }
        flush()
        return runs.filter { !$0.text.isEmpty }
    }

    public static func canOpen(_ url: URL, isLocked: () -> Bool) -> Bool {
        isWebLink(url) && !isLocked()
    }

    public static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    private static func webLink(_ rest: Substring, marker: Substring?) -> (Substring, URL)? {
        let scheme = rest.prefix(8).lowercased()
        guard scheme.hasPrefix("http://") || scheme == "https://" else { return nil }
        var text = rest.prefix { !$0.isWhitespace && !"<>\"“”‘’`".contains($0) }
        var balance = [Character: Int]()
        let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}"]
        for c in text {
            if let close = pairs[c] { balance[close, default: 0] += 1 }
            else if ")]}".contains(c) { balance[c, default: 0] -= 1 }
        }
        while let last = text.last, ".,!?;:'…。！？、，".contains(last) || balance[last, default: 0] < 0 {
            balance[last, default: 0] += 1
            text = text.dropLast()
        }
        if let marker, text.hasSuffix(marker) { text = text.dropLast(marker.count) }
        guard let url = URL(string: String(text)), isWebLink(url) else { return nil }
        return (text, url)
    }
}
