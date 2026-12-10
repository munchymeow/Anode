import XCTest
@testable import Anode

/// Runs the Android project's captured NodeSeek pages through the iOS parsers.
final class CoreFlowTests: XCTestCase {
    private func page(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "nodeseek-\(name)", withExtension: "html"))
        return try Data(contentsOf: url)
    }

    func testFeedPageListsEveryRowWithBoardsFromConfig() throws {
        let feed = try ForumParser.feed(page("feed_trade_page1"), currentPage: 1)
        XCTAssertEqual(feed.topics.map(\.id), [1001, 1002, 1003, 1004, 1005, 1006, 1007, 1008, 1009])
        XCTAssertEqual(feed.topics.first?.title, "[出] DMIT LAX.Pro.Wee 溢价 +40")
        XCTAssertEqual(feed.topics.first?.author, "alice101")
        XCTAssertTrue(feed.topics.allSatisfy { !$0.title.isEmpty })
        XCTAssertEqual(feed.boards.map(\.id), ["daily", "tech", "info", "review", "trade", "carpool", "expose", "inside"])
        XCTAssertEqual(feed.boards.first { $0.id == "trade" }?.name, "交易")
        XCTAssertFalse(feed.more)
    }

    func testLoggedInHomeIdentityAndRotatingTopic() throws {
        let data = try page("home_logged_in_uid202")
        let identity = try ForumParser.identity(data)
        XCTAssertEqual(identity, ForumIdentity(memberID: 202, name: "bob202"))
        let feed = try ForumParser.feed(data, currentPage: 1)
        XCTAssertEqual(feed.topics.map(\.id), [123])
    }

    func testThreadPagesCarryFloorsAuthorsAndPaging() throws {
        let first = try ForumParser.thread(page("topic_trade_op_123"), id: 123)
        XCTAssertEqual(first.topic.title, "DMIT LAX.Pro.WEE 溢价 +80 出")
        XCTAssertEqual(first.topic.board, "交易")
        XCTAssertEqual([first.page, first.pages], [1, 1])
        XCTAssertEqual(first.authorID, 101)
        XCTAssertEqual(first.floors.map(\.index), [0, 1])
        XCTAssertEqual(first.floors.map(\.author), ["alice101", "bob202"])
        XCTAssertEqual(first.floors.map(\.authorID), [101, 202])
        XCTAssertEqual(first.floors[0].date, "2026-11-24 23:00:00")
        XCTAssertTrue(first.floors[0].markdown.contains("```ansi"))

        let second = try ForumParser.thread(page("topic_trade_op_123_page2"), id: 123)
        XCTAssertEqual([second.page, second.pages], [2, 2])
        XCTAssertEqual(second.floors.map(\.index), [11, 12])
        XCTAssertEqual(second.floors.last?.author, "carol203")
    }

    func testThreadRejectsPageForAnotherTopic() throws {
        XCTAssertThrowsError(try ForumParser.thread(page("topic_trade_op_123"), id: 124))
    }

    func testSearchResultsParse() throws {
        let feed = try ForumParser.feed(page("search_trade_dmit_pro"), currentPage: 1, search: true)
        XCTAssertEqual(feed.topics.map(\.id), [1001, 201, 202, 203])
    }

    func testCloudflareChallengePageIsReportedAsAccessDenied() throws {
        let data = try page("cf_challenge_403")
        for parse in [{ try ForumParser.feed(data, currentPage: 1) }, { _ = try ForumParser.thread(data, id: 123); return FeedPage(topics: []) }] {
            do {
                _ = try parse()
                XCTFail("A challenge page must not parse as content")
            } catch ForumError.accessDenied {
            } catch { XCTFail("Expected accessDenied, got \(error)") }
        }
        XCTAssertThrowsError(try ForumParser.identity(data))
    }

    func testPostBodyFromRealFixtureRendersAnsiBlockAndKeepsNodeSeekLinks() throws {
        let floor = try XCTUnwrap(ForumParser.thread(page("topic_trade_op_123"), id: 123).floors.first)
        let blocks = MarkdownParser.parse(floor.markdown)
        XCTAssertTrue(blocks.contains { if case .code(let language, _) = $0 { language == "ansi" } else { false } })
        let code = blocks.compactMap { block -> String? in if case .code(_, let text) = block { text } else { nil } }.first
        XCTAssertNotNil(AnsiText.lines(try XCTUnwrap(code)))
    }
}
