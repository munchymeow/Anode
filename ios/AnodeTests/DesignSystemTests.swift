import Foundation
import XCTest
@testable import Anode

final class DesignSystemTests: XCTestCase {
    func testSpacingAndAppearanceTokensStayStable() {
        XCTAssertEqual([Space.xxs, Space.xs, Space.s, Space.m, Space.l, Space.xl, Space.xxl],
                       [4, 8, 12, 16, 20, 24, 32])
        XCTAssertEqual(AppearanceSetting.allCases.map(\.title), ["跟随系统", "浅色", "深色"])
        XCTAssertNil(AppearanceSetting.system.scheme)
        XCTAssertEqual(AppearanceSetting.dark.rawValue, 2)
    }

    func testReplyTargetRecognizesSiteRepliesOnlyAtTheStart() {
        XCTAssertEqual(ReplyTarget.parse("@alice #42\n正文内容"),
                       ReplyTarget(name: "alice", floor: 42, remainder: "正文内容"))
        XCTAssertEqual(ReplyTarget.parse("@张三 #7: 收到"),
                       ReplyTarget(name: "张三", floor: 7, remainder: "收到"))
        XCTAssertEqual(ReplyTarget.parse("\u{feff}\u{00a0}@alice #9\n正文"),
                       ReplyTarget(name: "alice", floor: 9, remainder: "正文"))
        XCTAssertNil(ReplyTarget.parse("回复 @alice #42\n正文"))
        XCTAssertNil(ReplyTarget.parse("@alice #not-a-floor"))
        XCTAssertEqual(ReplyTarget.parse("@alice #4\n    let value = 1")?.remainder, "    let value = 1")
    }

    func testForumDateAcceptsSiteAndRSSFormats() throws {
        XCTAssertNotNil(ForumDate.parse("2026-12-10T08:00:00.123Z"))
        XCTAssertNotNil(ForumDate.parse("2026-12-10T08:00:00Z"))
        XCTAssertNotNil(ForumDate.parse("Thu, 10 Dec 2026 08:00:00 +0000"))
        XCTAssertNil(ForumDate.parse(""))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ForumDate.display(now.addingTimeInterval(-10), now: now), "刚刚")
    }

    func testCompactCountsAndLongDraftState() {
        XCTAssertEqual(CountFormat.short(999), "999")
        XCTAssertEqual(CountFormat.short(12_000), "1.2万")
        XCTAssertEqual(CountFormat.short(100_000_000), "1.0亿")
        XCTAssertTrue(EditorDraft(key: "new_topic", title: " ", content: "\n").isEmpty)
        XCTAssertFalse(EditorDraft(key: "new_topic", title: "标题").isEmpty)
    }

    func testMarkdownCacheReturnsTheSameSemanticBlocks() {
        let source = "## 标题\n\n- 第一项\n- 第二项\n\n```swift\nlet x = 1\n```"
        let first = MarkdownCache.shared.blocks(for: source)
        let second = MarkdownCache.shared.blocks(for: source)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.contains { if case .code(let language, _) = $0 { language == "swift" } else { false } })
    }

    @MainActor
    func testMarkdownGalleryCollectsNestedImagesWithoutDuplicatingLogic() throws {
        let blocks = MarkdownParser.parse("""
        ![一](https://example.com/1.jpg)

        > ![二](https://example.com/2.jpg)

        - ![三](https://example.com/3.jpg)

        :::: tabs
        ::: tab-item 当前页
        ![四](https://example.com/4.svg)
        :::
        ::: tab-item 隐藏页
        > ![五](https://example.com/5.webp)

        :::: tabs
        ::: tab-item 内层
        - ![六](https://example.com/6.png)
        :::
        ::::
        :::
        ::::
        """)
        let urls = MarkdownBody.imageURLs(in: blocks)
        XCTAssertEqual(urls.map(\.absoluteString), [
            "https://example.com/1.jpg",
            "https://example.com/2.jpg",
            "https://example.com/3.jpg",
            "https://example.com/4.svg",
            "https://example.com/5.webp",
            "https://example.com/6.png"
        ])
    }
}
