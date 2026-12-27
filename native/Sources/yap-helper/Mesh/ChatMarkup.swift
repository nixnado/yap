import AppKit

/// ⌘B, ⌘I, ⌘E and ⇧⌘X in the field: the marks that `YapMeshRichText` reads, put around what is selected or taken off
/// again. What is typed stays plain text.
enum ChatMarkup: String, CaseIterable {
    case bold = "**", italic = "*", code = "`", strike = "~~"

    /// The one that these keys are for. Nil with any other key held down as well.
    init?(_ event: NSEvent) {
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let letters = [event.characters, event.charactersIgnoringModifiers].compactMap { $0?.lowercased() }
        let known: [(letter: String, held: NSEvent.ModifierFlags, markup: ChatMarkup)] = [
            ("b", .command, .bold), ("i", .command, .italic), ("e", .command, .code), ("x", [.command, .shift], .strike),
        ]
        guard let one = known.first(where: { $0.held == held && letters.contains($0.letter) }) else { return nil }
        self = one.markup
    }

    /// What takes the place of `range`, and what is selected then, counted from the start of the text.
    struct Change: Equatable {
        let range: NSRange
        let text: String
        let selected: NSRange
    }

    func change(_ text: String, _ selected: NSRange) -> Change? {
        let all = text as NSString
        guard selected.location != NSNotFound, NSMaxRange(selected) <= all.length else { return nil }
        // The marks stand close to the words, or they are none.
        var range = selected
        func isSpace(_ at: Int) -> Bool { UnicodeScalar(all.character(at: at)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
        while range.length > 0, isSpace(NSMaxRange(range) - 1) { range.length -= 1 }
        while range.length > 0, isSpace(range.location) { (range.location, range.length) = (range.location + 1, range.length - 1) }
        if range.length == 0 { range = selected.length == 0 ? selected : NSRange(location: selected.location, length: 0) }
        let words = all.substring(with: range), size = rawValue.count
        if words.contains(where: \.isNewline) { return lines(words, range) }

        // Marks around it already: beside it, or selected with it.
        let before = run(all, endingAt: range.location), after = run(all, from: NSMaxRange(range))
        if holds(before), holds(after) {
            return Change(
                range: NSRange(location: range.location - size, length: range.length + size * 2), text: words,
                selected: NSRange(location: range.location - size, length: range.length))
        }
        if let bare = bare(words) { return Change(range: range, text: bare, selected: NSRange(location: range.location, length: (bare as NSString).length)) }
        return Change(range: range, text: rawValue + words + rawValue, selected: NSRange(location: range.location + size, length: range.length))
    }

    /// Whether a run of this many marks has this one in it: three are bold and italic, two are not italic.
    private func holds(_ run: Int) -> Bool {
        switch self {
        case .bold: return run == 2 || run == 3
        case .italic: return run == 1 || run == 3
        case .code: return run == 1
        case .strike: return run == 2
        }
    }

    private func run(_ text: NSString, endingAt end: Int) -> Int {
        var at = end
        while at > 0, text.character(at: at - 1) == rawValue.utf16.first { at -= 1 }
        return end - at
    }

    private func run(_ text: NSString, from start: Int) -> Int {
        var at = start
        while at < text.length, text.character(at: at) == rawValue.utf16.first { at += 1 }
        return at - start
    }

    /// Without the marks at both of its ends.
    private func bare(_ words: String) -> String? {
        let all = words as NSString, size = rawValue.count
        guard all.length > size * 2, holds(run(all, from: 0)), holds(run(all, endingAt: all.length)) else { return nil }
        return all.substring(with: NSRange(location: size, length: all.length - size * 2))
    }

    /// Each line for itself, behind the mark of a list. Code of more than one line stands between fences.
    private func lines(_ words: String, _ range: NSRange) -> Change {
        let all = words.components(separatedBy: "\n"), result: String
        if self == .code {
            let isFenced = all.count > 2 && all.first?.hasPrefix("```") == true && all.last == "```"
            result = isFenced ? all.dropFirst().dropLast().joined(separator: "\n") : "```\n\(words)\n```"
        } else {
            let parts = all.map { line -> (mark: String, words: String) in
                let mark = line.range(of: #"^\s*(?:(?:[-*•>]|#{1,6}|\d{1,9}[.)])\s+)?"#, options: .regularExpression).map { String(line[$0]) } ?? ""
                return (mark, String(line.dropFirst(mark.count)))
            }
            let isOn = parts.allSatisfy { $0.words.isEmpty || bare($0.words) != nil }
            result = parts.map { $0.words.isEmpty ? $0.mark : $0.mark + (isOn ? bare($0.words) ?? $0.words : rawValue + $0.words + rawValue) }.joined(separator: "\n")
        }
        return Change(range: range, text: result, selected: NSRange(location: range.location, length: (result as NSString).length))
    }

    /// In the field that is typed in, as if it had been typed: Undo takes it back, and the field's own words follow.
    /// Not in the middle of a letter that an input method is still making.
    @MainActor func press(in editor: NSTextView) {
        guard editor.isEditable, !editor.hasMarkedText(), let change = change(editor.string, editor.selectedRange()) else { return }
        editor.breakUndoCoalescing()
        editor.insertText(change.text, replacementRange: change.range)
        editor.setSelectedRange(change.selected)
    }
}
