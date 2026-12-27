import AppKit
import XCTest
@testable import yap_helper

/// The marks that ⌘B, ⌘I, ⌘E and ⇧⌘X put around what is selected in the field of a chat.
@MainActor
final class ChatMarkupTests: XCTestCase {
    /// `[` and `]` stand for what is selected, before and after.
    private func press(_ markup: ChatMarkup, _ marked: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let text = marked.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "") as NSString
        let start = (marked as NSString).range(of: "[").location, end = (marked as NSString).range(of: "]").location - 1
        guard let change = markup.change(text as String, NSRange(location: start, length: end - start)) else { return "nil" }
        let result = NSMutableString(string: text.replacingCharacters(in: change.range, with: change.text))
        result.insert("]", at: NSMaxRange(change.selected))
        result.insert("[", at: change.selected.location)
        return result as String
    }

    func testAroundWordsAndOffAgain() {
        XCTAssertEqual(press(.bold, "a [word] b"), "a **[word]** b")
        XCTAssertEqual(press(.bold, "a **[word]** b"), "a [word] b")
        XCTAssertEqual(press(.bold, "a [**word**] b"), "a [word] b")
        XCTAssertEqual(press(.italic, "a **[word]** b"), "a ***[word]*** b", "bold is not italic")
        XCTAssertEqual(press(.bold, "a ***[word]*** b"), "a *[word]* b")
        XCTAssertEqual(press(.italic, "a ***[word]*** b"), "a **[word]** b")
        XCTAssertEqual(press(.code, "[a_b]"), "`[a_b]`")
        XCTAssertEqual(press(.strike, "~~[old]~~"), "[old]")
        XCTAssertEqual(press(.bold, "say[ word ]now"), "say **[word]** now", "the marks stand close to the words")
        XCTAssertEqual(press(.italic, "👍🏽 [ज़रूर] 👍🏽"), "👍🏽 *[ज़रूर]* 👍🏽")
    }

    func testWithNothingSelectedTheCaretStandsBetweenThem() {
        XCTAssertEqual(press(.bold, "a []"), "a **[]**")
        XCTAssertEqual(press(.bold, "a **[]**"), "a []")
        XCTAssertNil(ChatMarkup.bold.change("a", NSRange(location: 5, length: 0)))
        XCTAssertNil(ChatMarkup.bold.change("a", NSRange(location: NSNotFound, length: 0)))
    }

    func testEachLineForItselfAndCodeBetweenFences() {
        XCTAssertEqual(press(.bold, "[- one\n\n2. two]"), "[- **one**\n\n2. **two**]")
        XCTAssertEqual(press(.bold, "[- **one**\n\n2. **two**]"), "[- one\n\n2. two]")
        XCTAssertEqual(press(.code, "[let a\nlet b]"), "[```\nlet a\nlet b\n```]")
        XCTAssertEqual(press(.code, "[```\nlet a\nlet b\n```]"), "[let a\nlet b]")
    }

    /// What they make is what the bubble reads.
    func testTheBubbleReadsWhatTheyMake() throws {
        for (markup, style) in [(ChatMarkup.bold, YapMeshRichText.Style.bold), (.italic, .italic), (.code, .code), (.strike, .strike)] {
            let change = try XCTUnwrap(markup.change("one two three", NSRange(location: 4, length: 3)))
            let runs = YapMeshRichText(("one two three" as NSString).replacingCharacters(in: change.range, with: change.text)).blocks.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text), ["one ", "two", " three"])
            XCTAssertEqual(runs.map(\.style), [[], style, []])
        }
    }

    func testUndoTakesItBack() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        editor.allowsUndo = true
        window.contentView = editor
        window.makeFirstResponder(editor)
        editor.insertText("one two", replacementRange: NSRange(location: 0, length: 0))
        // Undo takes back what was done in one turn.
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        editor.setSelectedRange(NSRange(location: 4, length: 3))
        ChatMarkup.bold.press(in: editor)
        XCTAssertEqual(editor.string, "one **two**")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 6, length: 3))
        editor.undoManager?.undo()
        XCTAssertEqual(editor.string, "one two")
        editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 7, length: 0))
        let before = editor.string
        ChatMarkup.bold.press(in: editor)
        XCTAssertEqual(editor.string, before, "not in the middle of a letter")
    }
}
