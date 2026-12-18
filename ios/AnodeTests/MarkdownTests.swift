import SwiftUI
import XCTest
import UIKit
@testable import Anode

final class MarkdownTests: XCTestCase {
    private func parse(_ text: String) -> [MarkdownBlock] { MarkdownParser.parse(text) }

    func testForumContainers() {
        XCTAssertEqual(parse("<details><summary>标题</summary>正文</details>"), [.details("标题", [.paragraph("正文")])])
        XCTAssertEqual(parse("前文\n:::detail:::\n正文\n:::\n后文"), [
            .paragraph("前文"), .details("查看详情", [.paragraph("正文")]), .paragraph("后文")
        ])
        XCTAssertEqual(parse(":::spoiler 剧透内容:::"), [.details("展开隐藏内容", [.paragraph("剧透内容")])])
        XCTAssertEqual(parse(":::: tabs\n::: tab-item A\n::: details 展开\n```txt\n:::\n```\n:::\n:::\n::::"),
                       [.tabs([MarkdownTab(title: "A", blocks: [.details("展开", [.code(language: "txt", text: ":::")])])])])
        XCTAssertEqual(parse("::: warning\n提醒\n:::"), [.quote([.paragraph("**注意**"), .paragraph("提醒")])])
        XCTAssertEqual(parse("```\n:::detail:::\n```"), [.code(language: "", text: ":::detail:::")])
        XCTAssertEqual(parse(":::custom\n保留"), [.paragraph(":::custom\n保留")])
    }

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

    func testBenchmarkTabsKeepRichContentAndSurroundingParagraphs() {
        let source = """
        前言
        :::: tabs
        ::: tab-item 单线程测速
        ```ansi
        \u{1B}[32mPASS\u{1B}[0m
        ```
        :::
        ::: tab-item 多线程测速
        > 测试说明

        - 第一项

        | 节点 | 速度 |
        | --- | ---: |
        | 东京 | 100 |

        ![报告](https://example.com/report.svg)
        :::
        ::::
        后文
        """
        let blocks = parse(source)
        guard blocks.count == 3, case .tabs(let tabs) = blocks[1] else { return XCTFail("\(blocks)") }
        XCTAssertEqual(blocks.first, .paragraph("前言"))
        XCTAssertEqual(blocks.last, .paragraph("后文"))
        XCTAssertEqual(tabs.map(\.title), ["单线程测速", "多线程测速"])
        XCTAssertEqual(tabs[0].blocks, [.code(language: "ansi", text: "\u{1B}[32mPASS\u{1B}[0m")])
        XCTAssertEqual(tabs[1].blocks, [
            .quote([.paragraph("测试说明")]),
            .list(ordered: false, start: 1, items: [MarkdownListItem(blocks: [.paragraph("第一项")])]),
            .table(MarkdownTable(header: ["节点", "速度"], alignments: [.leading, .trailing], rows: [["东京", "100"]])),
            .image(alt: "报告", url: "https://example.com/report.svg")
        ])
    }

    func testTabDelimitersInsideBacktickAndTildeCodeRemainLiteral() {
        let code = ":::: tabs\n::: tab-item 假标签\n::: \n::::"
        for fence in ["````", "~~~"] {
            let source = "::::tabs\n:::tab-item 脚本\n\(fence)bash\n\(code)\n\(fence)\n:::\n::: tab-item 第二项\n正文\n:::\n::::"
            XCTAssertEqual(parse(source), [.tabs([
                MarkdownTab(title: "脚本", blocks: [.code(language: "bash", text: code)]),
                MarkdownTab(title: "第二项", blocks: [.paragraph("正文")])
            ])])
        }
        XCTAssertEqual(parse("```markdown\n:::: tabs\n::: tab-item 单线程测速\n```"),
                       [.code(language: "markdown", text: ":::: tabs\n::: tab-item 单线程测速")])
    }

    func testNestedTabsUseTheirOwnClosingFences() {
        let source = """
        ::::: tabs
        :::: tab-item 外层
        外层前文
        :::: tabs
        ::: tab-item 内层一
        内容一
        :::
        ::: tab-item 内层二
        内容二
        :::
        ::::
        外层后文
        ::::
        :::: tab-item 外层二
        内容三
        ::::
        :::::
        """
        XCTAssertEqual(parse(source), [.tabs([
            MarkdownTab(title: "外层", blocks: [.paragraph("外层前文"), .tabs([
                MarkdownTab(title: "内层一", blocks: [.paragraph("内容一")]),
                MarkdownTab(title: "内层二", blocks: [.paragraph("内容二")])
            ]), .paragraph("外层后文")]),
            MarkdownTab(title: "外层二", blocks: [.paragraph("内容三")])
        ])])
    }

    func testIncompleteAndMalformedTabsRetainContent() {
        XCTAssertEqual(parse(":::: tabs\n::: tab-item 单线程测速\n测速正文"),
                       [.tabs([MarkdownTab(title: "单线程测速", blocks: [.paragraph("测速正文")])])])
        XCTAssertEqual(parse(":::: tabs\n::: tab-item\n:::\n:::tab-item\n::::"), [.tabs([
            MarkdownTab(title: "选项 1", blocks: []), MarkdownTab(title: "选项 2", blocks: [])
        ])])
        XCTAssertEqual(parse(":::: tabs\n无标签正文\n::::\n后文"), [.paragraph("无标签正文"), .paragraph("后文")])
        XCTAssertEqual(parse(":::: tabs\n无标签正文"), [.paragraph("无标签正文")])
        XCTAssertEqual(parse(":::: tabs\n前文\n::: tab-item A\n内容\n:::\n后文\n::::"), [
            .paragraph("前文"), .tabs([MarkdownTab(title: "A", blocks: [.paragraph("内容")])]), .paragraph("后文")
        ])
        XCTAssertEqual(parse(":::: tabs\n::: tab-item A\n一\n:::tab-item B\n二\n::::"), [.tabs([
            MarkdownTab(title: "A", blocks: [.paragraph("一")]), MarkdownTab(title: "B", blocks: [.paragraph("二")])
        ])])
    }

    func testTabsInsideQuotesAndListsAndUnrecognizedDirectives() {
        let tabs: MarkdownBlock = .tabs([MarkdownTab(title: "标题", blocks: [.paragraph("内容")])])
        XCTAssertEqual(parse("> :::: tabs\n> ::: tab-item 标题\n> 内容\n> ::: \n> :::: \n\n后文"),
                       [.quote([tabs]), .paragraph("后文")])
        XCTAssertEqual(parse("- 列表\n  :::: tabs\n  ::: tab-item 标题\n  内容\n  ::: \n  :::: \n- 下一项"),
                       [.list(ordered: false, start: 1, items: [
                        MarkdownListItem(blocks: [.paragraph("列表"), tabs]), MarkdownListItem(blocks: [.paragraph("下一项")])
                       ])])
        XCTAssertEqual(parse(":::: tabs-extra\n::: tab-itemish 标题\n::::"),
                       [.paragraph(":::: tabs-extra\n::: tab-itemish 标题\n::::")])
        XCTAssertEqual(parse(":::: tabs\n::: tab-itemish 保留原文\n::::"), [.paragraph("::: tab-itemish 保留原文")])
    }

    func testDeepTabsAreBoundedAndLeaveTheTailReadable() {
        let source = String(repeating: ":::: tabs\n::: tab-item 嵌套\n", count: 1000)
            + "底部正文\n" + String(repeating: ":::\n::::\n", count: 1000)
        let blocks = parse(source)
        var current = blocks
        var depth = 0
        while current.count == 1, case .tabs(let tabs) = current[0], let first = tabs.first {
            depth += 1
            current = first.blocks
        }
        XCTAssertLessThanOrEqual(depth, MarkdownParser.maximumDepth + 1)
        guard case .paragraph(let tail) = current.first else { return XCTFail("Expected depth fallback") }
        XCTAssertTrue(tail.contains("底部正文"))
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
final class MarkdownTextEditorTests: XCTestCase {
    func testBoundTextNeverOverwritesActiveIMEComposition() {
        let editor = UITextView()
        editor.text = ""
        editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0))

        XCTAssertNotNil(editor.markedTextRange, "The test must enter an active IME composition")
        XCTAssertFalse(MarkdownTextEditor.synchronizeBoundText("旧绑定值", to: editor))
        XCTAssertEqual(editor.text, "zhong")

        editor.insertText("中")
        XCTAssertEqual(editor.text, "中")
        XCTAssertFalse(MarkdownTextEditor.synchronizeBoundText("中", to: editor))
    }
}

@MainActor
final class MarkdownSnapshotTests: XCTestCase {
    func testCapturedPublicBenchmarkTabSource() async throws {
        let encoded = ProcessInfo.processInfo.environment["ANODE_TABS_SOURCE"] ?? ""
        try XCTSkipIf(encoded.isEmpty, "Provide a captured public Markdown report to verify its actual containers")
        let data = try XCTUnwrap(Data(base64Encoded: encoded))
        let source = try XCTUnwrap(String(data: data, encoding: .utf8))
        let blocks = MarkdownParser.parse(source)
        let groups = blocks.compactMap { block -> [MarkdownTab]? in
            if case .tabs(let tabs) = block { return tabs }; return nil
        }
        XCTAssertEqual(groups.map(\.count), [4, 7])
        let tabs = try XCTUnwrap(groups.last)
        XCTAssertEqual(tabs.last?.title, "单线程测速")
        let urls = MarkdownBody.imageURLs(in: blocks)
        XCTAssertGreaterThanOrEqual(urls.count, 7)
        let selectedURL = try XCTUnwrap(MarkdownBody.imageURLs(in: tabs[6].blocks).first)
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory)
        let report = try await workspace.images.image(selectedURL, maxPixel: 1400)
        XCTAssertGreaterThan(report.size.width, 100)
        XCTAssertGreaterThan(report.size.height, 100)
        let host = UIHostingController(rootView: ScrollView {
            MarkdownTabsPanel(tabs: tabs, selection: .constant(6)) { _ in }.padding(16)
        }.environment(workspace))
        let window = try makeWindow(host, width: 390)
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "tabs-captured-single-thread"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testTabLayoutAtNarrowAndTabletWidthsWithLargeType() async throws {
        let source = """
        :::: tabs
        ::: tab-item 单线程测速
        ## 单线程测速
        选择上方标签查看不同测试结果。
        ```ansi
        \u{1B}[32mPASS\u{1B}[0m    Download 1000 Mbps
        ```
        :::
        ::: tab-item 多线程测速与中文 English 混排的超长完整标签标题
        ## 多线程测速
        长标题应完整换行，正文保持父容器宽度。

        | 节点 | 下载 | 上传 |
        | --- | ---: | ---: |
        | Tokyo | 1000 Mbps | 500 Mbps |
        :::
        ::::
        """
        guard case .tabs(let tabs) = MarkdownParser.parse(source).first else { return XCTFail("Missing tabs") }
        for (width, large, selected) in [(320.0, false, 0), (320.0, true, 1), (768.0, true, 1)] {
            let root = ScrollView {
                MarkdownTabsPanel(tabs: tabs, selection: .constant(selected)) { _ in }.padding(16)
            }
            .environment(\.dynamicTypeSize, large ? .accessibility2 : .large)
            let host = UIHostingController(rootView: root)
            let fit = host.sizeThatFits(in: CGSize(width: width, height: 800))
            XCTAssertLessThanOrEqual(fit.width, width + 1)
            let window = try makeWindow(host, width: width)
            window.overrideUserInterfaceStyle = large ? .dark : .light
            defer { window.isHidden = true }
            try await Task.sleep(for: .milliseconds(300))
            let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "tabs-\(Int(width))-\(large ? "large-dark" : "default")"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func makeWindow<Content: View>(_ host: UIHostingController<Content>, width: CGFloat) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 800)
        window.backgroundColor = .systemBackground
        window.rootViewController = host
        window.makeKeyAndVisible()
        return window
    }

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
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory)
        let view = ScrollView { MarkdownBlocksView(blocks: MarkdownParser.parse(post)) { _ in }.padding() }
            .environment(workspace)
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
