import SwiftUI
import XCTest
@testable import Anode

final class MarkdownTests: XCTestCase {
    private func parse(_ text: String) -> [MarkdownBlock] { MarkdownParser.parse(text) }

    func testHeadingsParagraphsAndLineBreaks() {
        XCTAssertEqual(parse("# 标题\n正文第一行\n第二行\n\n## Sub ##\n#hashtag"), [
            .heading(level: 1, text: "标题"),
            .paragraph("正文第一行\n第二行"),
            .heading(level: 2, text: "Sub"),
            .paragraph("#hashtag")
        ])
        XCTAssertEqual(parse("# C#"), [.heading(level: 1, text: "C#")])
        XCTAssertEqual(parse("####### seven"), [.paragraph("####### seven")])
    }

    func testFencedCodeKeepsContentVerbatim() {
        let blocks = parse("前言\n```bash title=x\n# not heading\n- not list\n\n```\n后文\n~~~\nopen fence")
        XCTAssertEqual(blocks, [
            .paragraph("前言"),
            .code(language: "bash", text: "# not heading\n- not list\n"),
            .paragraph("后文"),
            .code(language: "", text: "open fence")
        ])
        XCTAssertEqual(parse("````\n```\ninner\n```\n````"), [.code(language: "", text: "```\ninner\n```")])
    }

    func testQuotesNestAndContinueLazily() {
        XCTAssertEqual(parse("> 引用\n继续\n> > 内层\n\n正文"), [
            .quote([.paragraph("引用\n继续"), .quote([.paragraph("内层")])]),
            .paragraph("正文")
        ])
    }

    func testBulletOrderedTaskAndNestedLists() {
        let blocks = parse("- a\n- b\n  - b1\n  - b2\n- [x] done\n- [ ] todo\n\n3. three\n4. four")
        guard case .list(let ordered, _, let items) = blocks[0] else { return XCTFail("\(blocks)") }
        XCTAssertFalse(ordered)
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items[0].blocks, [.paragraph("a")])
        guard case .list(_, _, let nested) = items[1].blocks[1] else { return XCTFail("\(items[1])") }
        XCTAssertEqual(nested.map(\.blocks), [[.paragraph("b1")], [.paragraph("b2")]])
        XCTAssertEqual(items[2].checked, true)
        XCTAssertEqual(items[2].blocks, [.paragraph("done")])
        XCTAssertEqual(items[3].checked, false)
        XCTAssertEqual(blocks[1], .list(ordered: true, start: 3, items: [
            MarkdownListItem(checked: nil, blocks: [.paragraph("three")]),
            MarkdownListItem(checked: nil, blocks: [.paragraph("four")])
        ]))
    }

    func testListItemsHoldCodeAndLazyContinuation() {
        let blocks = parse("1. 安装\n   ```sh\n   apt install x\n   ```\n2. 配置\n继续")
        guard case .list(_, _, let items) = blocks[0] else { return XCTFail("\(blocks)") }
        XCTAssertEqual(items[0].blocks, [.paragraph("安装"), .code(language: "sh", text: "apt install x")])
        XCTAssertEqual(items[1].blocks, [.paragraph("配置\n继续")])
    }

    func testTablesWithAlignmentEscapedPipesAndShortRows() {
        let source = "| 套餐 | 价格 | 备注 |\n|:--|--:|:-:|\n| A | 10 | `a|b` |\n| B \\| C | 20 |\n\n后文"
        XCTAssertEqual(parse(source), [
            .table(MarkdownTable(header: ["套餐", "价格", "备注"], alignments: [.leading, .trailing, .center],
                                 rows: [["A", "10", "`a|b`"], ["B | C", "20", ""]])),
            .paragraph("后文")
        ])
        XCTAssertEqual(parse("a | b\n--- | ---\n1 | 2"), [
            .table(MarkdownTable(header: ["a", "b"], alignments: [.leading, .leading], rows: [["1", "2"]]))
        ])
        XCTAssertEqual(parse("| a | b |\n| --- |\n| 1 | 2 |"), [.paragraph("| a | b |\n| --- |\n| 1 | 2 |")],
                       "a delimiter with another column count is not a table")
    }

    func testRulesImagesAndTabs() {
        XCTAssertEqual(parse("上\n\n---\n\n* * *\n下"), [.paragraph("上"), .rule, .rule, .paragraph("下")])
        XCTAssertEqual(parse("![图](https://x.test/a.png)\n文字\n![](/b.jpg)"), [
            .image(alt: "图", url: "https://x.test/a.png"),
            .paragraph("文字"),
            .image(alt: "", url: "/b.jpg")
        ])
        XCTAssertEqual(parse("- a\n\t- b"), [.list(ordered: false, start: 1, items: [
            MarkdownListItem(checked: nil, blocks: [.paragraph("a"), .list(ordered: false, start: 1, items: [
                MarkdownListItem(checked: nil, blocks: [.paragraph("b")])
            ])])
        ])])
    }

    func testWindowsLineEndingsAndHostileDepth() {
        XCTAssertEqual(parse("# a\r\n\r\ntext\r\nmore"), [.heading(level: 1, text: "a"), .paragraph("text\nmore")])
        let deep = String(repeating: "> ", count: 5000) + "bottom"
        XCTAssertFalse(parse(deep).isEmpty)
        XCTAssertLessThanOrEqual(parse(String(repeating: "x", count: 500_000)).count, 1)
        XCTAssertEqual(parse(""), [])
    }

    func testInlineLinksAndBareAddresses() {
        let linked = MarkdownInline.attributed("见 [官网](https://example.com/a) 与 https://example.org/path 以及 **粗体**")
        let links = linked.runs.compactMap(\.link).map(\.absoluteString)
        XCTAssertEqual(links, ["https://example.com/a", "https://example.org/path"])
        XCTAssertEqual(String(linked.characters), "见 官网 与 https://example.org/path 以及 粗体")
        XCTAssertTrue(MarkdownInline.attributed("ftp://example.com").runs.compactMap(\.link).isEmpty)
        XCTAssertEqual(String(MarkdownInline.attributed("a\nb").characters), "a\nb")
    }

    func testAnsiCodeBlocksRenderColorsAndPlainBlocksDoNot() throws {
        XCTAssertNil(AnsiText.lines("plain text"))
        let lines = try XCTUnwrap(AnsiText.lines("\u{1B}[31mfail\u{1B}[0m ok\n\u{1B}[1;32mpass\u{1B}[0m\n"))
        XCTAssertEqual(lines.map { String($0.characters) }, ["fail ok", "pass"])
        XCTAssertEqual(lines[0].runs.count, 2)
    }
}

@MainActor
final class MarkdownSnapshotTests: XCTestCase {
    func testRenderedPostIncludesTablesListsQuotesAndColoredCode() async throws {
        let post = """
        # 机器测评

        正文支持 **粗体**、`行内代码` 与 [链接](https://example.com)。
        裸地址 https://example.org/path 也能点击。

        > 引用一段
        > > 内层引用

        - 第一项
          - 嵌套项
        - [x] 已完成
        - [ ] 待办

        | 套餐 | 价格 | 备注 |
        |:--|--:|:-:|
        | 小鸡 | 10 | 年付 |
        | 大鸡 | 25 | 季付 |

        ```
        \u{1B}[1;32mPASS\u{1B}[0m speedtest \u{1B}[31mfail\u{1B}[0m ok
        ```

        ---
        ![图](https://example.com/a.png)
        """
        let view = ScrollView { MarkdownBlocksView(blocks: MarkdownParser.parse(post)) { _ in }.padding() }
        let host = UIHostingController(rootView: view)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 760)
        window.backgroundColor = .systemBackground
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(600))
        let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "markdown-post"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThan(image.size.height, 100)
    }
}
