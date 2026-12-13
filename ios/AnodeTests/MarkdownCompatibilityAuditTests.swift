import XCTest
@testable import Anode

/// Offline regression cases for the iOS/Android Markdown compatibility audit.
final class MarkdownCompatibilityAuditTests: XCTestCase {
    func testMultiBacktickAndMultilineCodeNeverExtractImages() {
        for source in [
            "``a ` :xhj001: ![图](https://example.org/a.png) <b>x</b>``",
            "`前文\n![图](https://example.org/a.png) <img src='/static/image/sticker/xhj/001.png'>\n后文`"
        ] {
            XCTAssertEqual(MarkdownParser.parse(source), [.paragraph(source)])
            let inline = MarkdownInline.attributed(source)
            XCTAssertTrue(inline.runs.compactMap(\.link).isEmpty)
            XCTAssertTrue(stickers(inline).isEmpty)
        }
    }

    func testFencedAndIndentedCodeKeepEntitiesStickersAndTabsLiteral() {
        let body = "\t:xhj001: &amp; <img src='https://example.org/a.png'>"
        XCTAssertEqual(MarkdownParser.parse("```html\n" + body + "\n```"), [.code(language: "html", text: body)])
        XCTAssertEqual(MarkdownParser.parse("    :xhj001: &amp;\n    ![图](https://example.org/a.png)"),
                       [.code(language: "", text: ":xhj001: &amp;\n![图](https://example.org/a.png)")])
    }

    func testHTMLCodeProtectsEmbeddedBackticksTagsAndSoftBreaks() {
        let source = "<code class='language-html'>&lt;b&gt; `tick`\n:xhj001: ![图](https://example.org/a.png) &amp;</code>"
        let blocks = MarkdownParser.parse(source)
        XCTAssertEqual(blocks.count, 1)
        guard case .paragraph(let text) = blocks.first else { return XCTFail("Expected code paragraph") }
        let value = MarkdownInline.attributed(text)
        XCTAssertTrue(String(value.characters).contains("<b> `tick`"))
        XCTAssertTrue(String(value.characters).hasSuffix(" &"))
        XCTAssertTrue(stickers(value).isEmpty)
        XCTAssertTrue(value.runs.compactMap(\.link).isEmpty)
    }

    func testHTMLAttributesDecodeOnceBeforeValidation() {
        XCTAssertEqual(InlineContent.decodeEntities("&copy; &mdash; &hellip; &eacute;"), "© — … é")
        XCTAssertEqual(MarkdownParser.parse(#"前<img SRC=/static/image/sticker/xhj/001.png>后"#), [.paragraph("前:xhj001:后")])
        XCTAssertEqual(MarkdownParser.parse(#"<img alt='A &quot;图&quot; &#x4E2D;' src='https://example.org/a.png?a=1&amp;b=2'>"#),
                       [.image(alt: "A \"图\" 中", url: "https://example.org/a.png?a=1&b=2")])
        XCTAssertEqual(InlineContent.decodeEntities("&amp;lt; &#x1F60A; &#20013; &unknown; &#xD800;"),
                       "&lt; 😊 中 &unknown; &#xD800;")
        let link = MarkdownInline.attributed(#"<a href='https://example.org/?a=1&amp;b=2'>保留标签</a>"#)
        XCTAssertEqual(String(link.characters), "保留标签")
        XCTAssertEqual(link.runs.compactMap(\.link).first?.absoluteString, "https://example.org/?a=1&b=2")
        XCTAssertEqual(String(MarkdownInline.attributed("A &amp; &#x4E2D; &#128522;").characters), "A & 中 😊")
        let encoded = MarkdownInline.attributed("&lt;img src='https://example.org' alt=':xhj001:'&gt;")
        XCTAssertTrue(encoded.runs.compactMap(\.link).isEmpty)
        XCTAssertTrue(stickers(encoded).isEmpty)
    }

    func testEmptyAndTabSeparatedTasksAndNestedItems() {
        let source = "- [ ]\n- [X]\n- [x]\t完成\n  - [ ] 子任务\n-\t普通项\n- [x]不是任务"
        guard case .list(_, _, let items) = MarkdownParser.parse(source).first else { return XCTFail("Missing list") }
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(items.map(\.checked), [false, true, true, nil, nil])
        XCTAssertEqual(items[0].blocks, [])
        XCTAssertEqual(items[1].blocks, [])
        XCTAssertEqual(items[2].blocks.first, .paragraph("完成"))
        guard case .list(_, _, let nested) = items[2].blocks.last else { return XCTFail("Missing nested task") }
        XCTAssertEqual(nested.first?.checked, false)
        XCTAssertEqual(items[3].blocks, [.paragraph("普通项")])
        XCTAssertEqual(items[4].blocks, [.paragraph("[x]不是任务")])
    }

    func testMixedUnicodeAndStyledStickersKeepCodeAndLinks() {
        let value = MarkdownInline.attributed("中文👩🏽‍💻é **:xhj001:** :XHJ013: [:ac01:](https://example.org/) `:yct001:` :unknown00: 后")
        XCTAssertEqual(stickers(value), ["xhj001", "xhj013"])
        let plain = ForumSticker.pieces(value).reduce("") { result, piece in
            switch piece {
            case .text(let text), .sticker(_, let text): return result + String(text.characters)
            }
        }
        XCTAssertEqual(plain, String(value.characters))
        XCTAssertEqual(value.runs.compactMap(\.link).count, 1)
    }

    func testInvalidTokensDoNotConsumeStickerBudget() {
        let value = MarkdownInline.attributed(String(repeating: ":unknown00: ", count: 130) + ":xhj001:")
        XCTAssertEqual(stickers(value), ["xhj001"])
        XCTAssertEqual(stickers(MarkdownInline.attributed(String(repeating: ":xhj001:", count: 140))).count, 128)
    }

    @MainActor
    func testRejectedMarkupStaysReadableWithoutActiveTagContents() {
        let source = #"<img src='javascript:alert(1)' alt=':xhj001: @user https://example.org'>"#
        guard case .paragraph(let text) = MarkdownParser.parse(source).first else { return XCTFail("Missing fallback") }
        let value = MarkdownInline.attributed(text)
        XCTAssertEqual(String(value.characters), source)
        XCTAssertTrue(value.runs.compactMap(\.link).isEmpty)
        XCTAssertTrue(stickers(value).isEmpty)
        for destination in ["javascript:alert(1)", "file:///a.png", "https://user@example.org/a.png", "https://example.org:444/a.png"] {
            XCTAssertNil(MarkdownBlocksView.imageURL(destination))
            XCTAssertFalse(MarkdownParser.parse("![图](\(destination))").contains { if case .image = $0 { true } else { false } })
        }
    }

    func testSiteVideoStickersAndPublicVideoFallback() {
        XCTAssertEqual(MarkdownParser.parse(#"前<video autoplay><source src="/static/image/sticker/emoji/00.mov"></video>后"#),
                       [.paragraph("前:emoji00:后")])
        XCTAssertEqual(MarkdownParser.parse(#"<video src="https://example.org/demo.mp4"></video>"#),
                       [.paragraph("[视频](https://example.org/demo.mp4)")])
        XCTAssertEqual(MarkdownParser.parse(#"<video src="javascript:alert(1)"></video>"#),
                       [.paragraph("[无法显示的视频]")])
    }

    func testMultiBacktickTableCellsAndUnmatchedTicks() {
        XCTAssertEqual(MarkdownParser.cells(of: "| ``a `b|c` d`` | 后 |"), ["``a `b|c` d``", "后"])
        XCTAssertEqual(MarkdownParser.cells(of: "| `未闭合 | 后 |"), ["`未闭合", "后"])
        XCTAssertEqual(MarkdownParser.parse(#"\![保留](https://example.org/a.png)"#).count, 1)
    }

    func testStickerAssetCaseMatchingStillRequiresTrustedOrigin() {
        XCTAssertEqual(ForumSticker.asset(URL(string: "https://www.nodeseek.com/static/image/sticker/XHJ/001.PNG")!)?.id, "xhj001")
        for url in ["https://evil.example/static/image/sticker/xhj/001.png",
                    "https://www.nodeseek.com:444/static/image/sticker/xhj/001.png",
                    "https://www.nodeseek.com/static/image/sticker/xhj/999.png"] {
            XCTAssertNil(ForumSticker.asset(URL(string: url)!))
        }
    }

    private func stickers(_ text: AttributedString) -> [String] {
        ForumSticker.pieces(text).compactMap { if case .sticker(let item, _) = $0 { item.id } else { nil } }
    }
}
