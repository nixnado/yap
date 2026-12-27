import XCTest
@testable import yap_helper

final class YapMeshRichTextTests: XCTestCase {
    func testRunsPreserveCombinedEmphasisAndLiteralCode() {
        let rich = YapMeshRichText("**bold** *a* _b_ ***both*** ~~gone~~ `**raw**`")
        let runs = rich.blocks.flatMap(\.runs).filter { $0.text != " " }
        XCTAssertEqual(runs.map(\.text), ["bold", "a", "b", "both", "gone", "**raw**"])
        XCTAssertEqual(runs.map(\.style), [.bold, .italic, .italic, [.bold, .italic], .strike, .code])
        XCTAssertEqual(YapMeshRichText("**strong _inside_ here**").blocks.first?.runs.map(\.style),
                       [.bold, [.bold, .italic], .bold])
    }

    func testListsPreserveExplicitNumbersAndSnippetDropsOnlyMarkup() {
        let source = "# One\n## Two\n### Three\n- a\n* b\n• c\n12. **d**\n> _e_\n\n1 - 2 = -1"
        XCTAssertEqual(YapMeshRichText(source).blocks.map(\.kind), [
            .heading(1), .heading(2), .heading(3), .item("•"), .item("•"), .item("•"), .item("12."), .quote, .paragraph
        ])
        XCTAssertEqual(YapMeshWords.line(.text(source), isMine: false, name: "").text, "One Two Three a b c d e 1 - 2 = -1")
    }

    func testCodeIsVerbatimAndNeverLinked() {
        let body = "  let x = **2**\n\n  https://example.test/a"
        let rich = YapMeshRichText("```swift\n\(body)\n```\n```one line```")
        XCTAssertEqual(rich.blocks.map(\.kind), [.code(language: "swift"), .code(language: nil)])
        XCTAssertEqual(rich.blocks.map(\.text), [body, "one line"])
        XCTAssertTrue(rich.blocks.flatMap(\.runs).compactMap(\.link).isEmpty)
        XCTAssertEqual(YapMeshRichText.plainSnippet("```\ncode\n```"), "code")
    }

    func testLinksKeepBalancedParenthesesAndDropProsePunctuation() {
        let rich = YapMeshRichText("See (https://example.test/a_(b)), http://alo.test/x?y=1! `https://code.test` **https://bold.test**.")
        let urls = rich.blocks.flatMap(\.runs).compactMap(\.link).map(\.absoluteString)
        XCTAssertEqual(urls, ["https://example.test/a_(b)", "http://alo.test/x?y=1", "https://bold.test"])
        XCTAssertTrue(rich.plainText.hasSuffix("https://bold.test."))
        for raw in ["file:///tmp/x", "yap://test", "https://user@example.test"] {
            XCTAssertFalse(YapMeshRichText.isWebLink(URL(string: raw)!))
        }
    }

    func testUnfinishedAndOrdinarySyntaxSurvive() {
        for value in ["*", "a * b ** c", "2*3*4", "a_b_c", "a_1_b", "snake_case", "**unfinished", "***partial**",
                      "`unclosed", "~~unfinished", "```swift\n**unfinished", "a > b", String(repeating: "x", count: 16_384)] {
            XCTAssertEqual(YapMeshRichText(value).plainText, value)
        }
    }

    func testJumboCountsExtendedGraphemeClusters() {
        for value in ["👍🏿", "❤️👍", "👨‍👩‍👧‍👦🇺🇸1️⃣"] { XCTAssertTrue(YapMeshRichText(value).isJumboEmoji) }
        for value in ["", "12", "*", "🙂!", "🙂🙂🙂🙂", "hi 🙂"] { XCTAssertFalse(YapMeshRichText(value).isJumboEmoji) }
    }

    func testRichActionsFailClosedAndRecheckAtUse() {
        let unreadable = YapMeshGate(isPrivacyLocked: { true })
        unreadable.say(false)
        let gate = YapMeshGate(isPrivacyLocked: { false })
        let url = URL(string: "https://example.test")!
        XCTAssertFalse(YapMeshRichText.canOpen(url, isLocked: { unreadable.isLocked }))
        XCTAssertFalse(YapMeshRichText.canOpen(url, isLocked: { gate.isLocked }))
        gate.say(false)
        XCTAssertTrue(YapMeshRichText.canOpen(url, isLocked: { gate.isLocked }))
        gate.say(true)
        XCTAssertFalse(YapMeshRichText.canOpen(url, isLocked: { gate.isLocked }))
    }
}
