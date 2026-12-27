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
                      "`unclosed", "~~unfinished", "```swift", "```\n```", "a > b", String(repeating: "x", count: 16_384)] {
            XCTAssertEqual(YapMeshRichText(value).plainText, value)
        }
    }

    func testJumboCountsExtendedGraphemeClusters() {
        for value in ["👍🏿", "❤️👍", "👨‍👩‍👧‍👦🇺🇸1️⃣", "☝🏽", "👍🏽 ❤️", "❤\u{200D}🔥", "🏳️‍🌈\n🏴󠁧󠁢󠁥󠁮󠁧󠁿"] { XCTAssertTrue(YapMeshRichText(value).isJumboEmoji) }
        for value in ["", "12", "123", "#*", "1\u{FE0F}", "©", "*", "🙂!", "🙂🙂🙂🙂", "hi 🙂"] { XCTAssertFalse(YapMeshRichText(value).isJumboEmoji) }
    }

    /// By the words of each run: `b`, `i`, `s` and `c` in front of it for what it is set in.
    private func set(_ source: String) -> [String] {
        YapMeshRichText(source).blocks.flatMap(\.runs).map { run in
            let marks: [(YapMeshRichText.Style, String)] = [(.bold, "b"), (.italic, "i"), (.strike, "s"), (.code, "c")]
            return marks.filter { run.style.contains($0.0) }.map(\.1).joined() + ":" + run.text
        }
    }

    func testMarksInsideOfMarks() {
        XCTAssertEqual(set("- **`alo — Private Life Journal`** (26/30) — *Opus #1*"), ["bc:alo — Private Life Journal", ": (26/30) — ", "i:Opus #1"])
        XCTAssertEqual(YapMeshRichText("- **`alo — Private Life Journal`**").blocks.map(\.kind), [.item("•")])
        XCTAssertEqual(set("**App Store Name (`alo — …`):**"), ["b:App Store Name (", "bc:alo — …", "b:):"])
        XCTAssertEqual(set("***\"A journal for people who never keep one.\"*** *(Opus #1)*"),
                       ["bi:\"A journal for people who never keep one.\"", ": ", "i:(Opus #1)"])
        XCTAssertEqual(set("*\"quoted\"*"), ["i:\"quoted\""])
        XCTAssertEqual(set("**bold *both***"), ["b:bold ", "bi:both"])
        XCTAssertEqual(set("*it **both***"), ["i:it ", "bi:both"])
        XCTAssertEqual(set("***both** it*"), ["bi:both", "i: it"])
        XCTAssertEqual(set("~~**`all`**~~"), ["bsc:all"])
        XCTAssertEqual(set("**over\ntwo lines**"), ["b:over\ntwo lines"])
        XCTAssertEqual(set("这是**粗体**字"), [":这是", "b:粗体", ":字"])
        // One that never ends does not take the others with it.
        XCTAssertEqual(set("**note: *see below**"), ["b:note: *see below"])
        XCTAssertEqual(set("**open and then **real** text"), [":**open and then ", "b:real", ": text"])
        XCTAssertEqual(set("``a ` b`` and ```c```"), ["c:a ` b", ": and ", "c:c"])
    }

    func testWhatOnlyLooksLikeMarksIsLeftAlone() {
        for value in ["snake_case_identifier foo_bar", "_private_var and __init__.py", "f(**kwargs) and x**2", "**/*.swift and src/**/*.m", "5 * 3 * 2",
                      "¯\\_(ツ)_/¯", "-_- and -_-", "*_* (*^_^*)", ">_< T_T", "\\*not this\\*", "f**k this s**t", "*first\nand* second", "a `` b"] {
            XCTAssertEqual(set(value), [":" + value])
            XCTAssertEqual(YapMeshRichText.plainSnippet(value), value.replacingOccurrences(of: "\n", with: " "))
        }
    }

    func testAnAddressEndsWhereItEnds() {
        for (source, address) in [
            ("https://example.com/a_b_c", "https://example.com/a_b_c"), ("https://alo.raj.how.", "https://alo.raj.how"),
            ("(https://alo.raj.how)", "https://alo.raj.how"), ("(see https://alo.raj.how/a_b).", "https://alo.raj.how/a_b"),
            ("https://alo.raj.how/id#abc,", "https://alo.raj.how/id#abc"), ("[alo](https://alo.raj.how)", "https://alo.raj.how"),
            ("https://en.wikipedia.org/wiki/Rust_(language).", "https://en.wikipedia.org/wiki/Rust_(language)"),
            ("**https://alo.raj.how.**", "https://alo.raj.how"), ("*(https://alo.raj.how)*", "https://alo.raj.how"),
            ("_https://alo.raj.how/a_b_", "https://alo.raj.how/a_b"), ("**https://alo.raj.how**—yes", "https://alo.raj.how"),
            ("https://alo.raj.how，好", "https://alo.raj.how"),
        ] {
            let rich = YapMeshRichText(source)
            XCTAssertEqual(rich.links.map(\.absoluteString), [address], source)
            XCTAssertEqual(rich.blocks.flatMap(\.runs).first { $0.link != nil }?.text, address, "what is pressed is what is read")
        }
        XCTAssertEqual(YapMeshRichText("https://a@b.test/c_d_e file:///etc yap://x").links, [])
    }

    func testFencesLoseNothing() {
        func code(_ source: String) -> [String] { YapMeshRichText(source).code }
        XCTAssertEqual(code("```swift\nlet a = 1\n**b"), ["let a = 1\n**b"], "one that is still being written")
        XCTAssertEqual(YapMeshRichText("```swift\nlet a = 1").blocks.first?.kind, .code(language: "swift"))
        XCTAssertEqual(code("```\ncode```\nafter"), ["code"])
        XCTAssertEqual(code("```let a = 1\nlet b```"), ["let a = 1\nlet b"])
        XCTAssertEqual(code("````\n```\nin\n```\n````"), ["```\nin\n```"])
        XCTAssertEqual(code("- a\n  ```\n  x\n    y\n  ```"), ["x\n  y"])
        XCTAssertEqual(set("```one``` two"), ["c:one", ": two"])
        XCTAssertEqual(YapMeshRichText.plainSnippet("Run:\n```sh\nls  -la\n```\n\n**ok**"), "Run: ls -la ok")
    }

    func testListsAreSetInAndAQuoteIsOne() {
        XCTAssertEqual(YapMeshRichText("- a\n  - b\n    1) c\n- d").blocks.map(\.kind), [.item("•"), .item("•", depth: 1), .item("1)", depth: 2), .item("•")])
        XCTAssertEqual(YapMeshRichText("> a\n> **b**\n\nc").blocks.map(\.text), ["a\nb", "c"])
    }

    /// Somebody else writes it, and the page waits for it.
    func testNothingAPeerSendsTakesLong() {
        for hostile in [String(repeating: "http://a@", count: 1_800), String(repeating: "*a **b ", count: 2_300), "*" + String(repeating: "!*", count: 8_000),
                        String(repeating: "http://a.b/(((", count: 1_100), (1...180).map { String(repeating: "`", count: $0) }.joined(separator: " ")] {
            let start = ContinuousClock.now
            _ = YapMeshRichText(hostile)
            XCTAssertLessThan(ContinuousClock.now - start, .seconds(3), String(hostile.prefix(20)))
        }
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
