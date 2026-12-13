import Foundation
import XCTest
@testable import Anode

/// Offline fixtures matching Android's public-profile and user-content DTOs.
/// Add this independent file to the test target; it performs no network requests or writes.
final class PublicProfileAuditTests: XCTestCase {
    private func json(_ raw: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    }

    private func activities(_ raw: String, replies: Bool = false, page: Int = 1) throws -> (items: [ProfileActivity], more: Bool) {
        try ProfileActivity.parse(json(raw), replies: replies, page: page)
    }

    func testPublicFieldAliasesAndUnknownRelationship() throws {
        let value = try PublicProfile(json(##"{"data":{"uid":"8","username":" A ","avatar_url":"/avatar/8.png","introduction":"简介","signatureMarkdown":"**签名**","read_me":"# README","postCount":"0","commentCount":"2","chicken_count":"300","star_count":"4","follows":5,"fans":6}}"##), expected: 8)
        XCTAssertEqual(value.name, "A")
        XCTAssertEqual(value.avatar?.absoluteString, "https://www.nodeseek.com/avatar/8.png")
        XCTAssertEqual(value.bio, "简介")
        XCTAssertEqual(value.signature, "**签名**")
        XCTAssertEqual(value.readme, "# README")
        XCTAssertEqual(value.topicCount, 0)
        XCTAssertEqual(value.replyCount, 2)
        XCTAssertEqual(value.counts.map { $0.1 }, [0, 2, 300, 4, 5, 6])
        XCTAssertNil(value.followed)
    }

    func testEveryProfileEnvelopeAndNamelessPartialResponse() throws {
        for key in ["detail", "data", "user", "account", "result"] {
            let response: JSONValue = .object([key: .object(["readme": .string("public")])])
            let value = try PublicProfile(response, expected: 8)
            XCTAssertEqual(value.name, "")
            XCTAssertEqual(value.readme, "public")
            XCTAssertTrue(value.counts.isEmpty)
        }
    }

    func testProfileRejectsWrongIdentityAndMalformedEnvelopes() throws {
        for raw in [#"{"detail":{"member_id":9,"member_name":"A"}}"#,
                    #"{"detail":{"member_id":0,"member_name":"A"}}"#,
                    #"{"detail":{"message":"failure"}}"#, #"{"detail":[]}"#, #"{}"#] {
            XCTAssertThrowsError(try PublicProfile(json(raw), expected: 8), raw)
        }
        XCTAssertThrowsError(try PublicProfile(json(#"{"detail":{"name":"A"}}"#), expected: 0))
    }

    func testBusinessFailuresPreserveServerMessage() throws {
        let response = try json(#"{"success":false,"message":"USER NOT FOUND","detail":{"name":"A"},"list":[]}"#)
        XCTAssertThrowsError(try PublicProfile(response, expected: 8)) {
            XCTAssertEqual($0.localizedDescription, "USER NOT FOUND")
        }
        XCTAssertThrowsError(try ProfileActivity.parse(response, replies: false, page: 1)) {
            XCTAssertEqual($0.localizedDescription, "USER NOT FOUND")
        }
        XCTAssertThrowsError(try activities(#"{"data":{"success":false,"message":"权限不足","comments":[]}}"#, replies: true)) {
            XCTAssertEqual($0.localizedDescription, "权限不足")
        }
    }

    func testBooleanRelationshipAndAbsentCountsStayDistinct() throws {
        for (flag, expected) in [("true", true), ("1", true), ("false", false), ("0", false)] {
            let response: JSONValue = .object(["detail": .object(["name": .string("A"), "followed": try json(flag)])])
            let value = try PublicProfile(response, expected: 8)
            XCTAssertEqual(value.followed, expected)
            XCTAssertTrue(value.counts.isEmpty)
            XCTAssertNil(value.topicCount)
        }
    }

    func testJoinedRelativeAndUnknownDatesStayReadable() throws {
        let value = try PublicProfile(json(#"{"detail":{"name":"A","created_at_str":"506days ago"}}"#), expected: 8)
        XCTAssertEqual(value.joined, "506 天前")
        XCTAssertEqual(ProfileDate.display("站点原始时间"), "站点原始时间")
        XCTAssertNil(ProfileDate.parse("not a date"))
        XCTAssertNil(ProfileDate.parse("2026-02-30 01:00:00"))
    }

    func testDatesMatchShanghaiWallClockAndEpochUnits() throws {
        let date = try XCTUnwrap(ProfileDate.parse("2026-11-16T01:02:03Z"))
        XCTAssertEqual(ProfileDate.parse("2026-11-16 09:02:03"), date)
        XCTAssertEqual(ProfileDate.parse("2026-11-16T09:02:03+08:00"), date)
        let seconds = String(Int64(date.timeIntervalSince1970))
        XCTAssertEqual(ProfileDate.parse(seconds), date)
        XCTAssertEqual(ProfileDate.parse(seconds + "000"), date)
        XCTAssertEqual(ProfileDate.parse("2026-11-16 09:02:03.125")?.timeIntervalSince(date) ?? 0, 0.125, accuracy: 0.001)
    }

    func testHTMLSignatureKeepsHeadingsLinksStickersAndDropsScripts() {
        let result = ProfileMarkup.markdown(#"<h2>介绍</h2><p><b>加粗</b><a href="/space/9">作者</a><img src="/static/image/sticker/xhj/001.png"></p><script>evil()</script><style>.secret{}</style>"#)
        XCTAssertTrue(result.contains("## 介绍"))
        XCTAssertTrue(result.contains("**加粗**"))
        XCTAssertTrue(result.contains("[作者](https://www.nodeseek.com/space/9)"))
        XCTAssertTrue(result.contains(":xhj001:"))
        XCTAssertFalse(result.contains("evil"))
        XCTAssertFalse(result.contains("secret"))
        XCTAssertFalse(result.contains("<h2>"))
    }

    func testMarkupKeepsMarkdownAndUsesExistingStickerVideoCatalog() {
        let original = "**中文😊** :xhj013: [链接](/post-8-2#17)"
        XCTAssertEqual(ProfileMarkup.markdown(original), original)
        let video = ProfileMarkup.markdown(#"<video><source src="/static/image/sticker/emoji/00.mov"></video>"#)
        XCTAssertEqual(video, ":emoji00:")
        let unsafe = ProfileMarkup.markdown(#"<a href="javascript:alert(1)">保留文字</a>"#)
        XCTAssertEqual(unsafe, "保留文字")
    }

    func testActivityAliasesDatesAndPermissionMetadata() throws {
        let result = try activities(#"{"data":{"postList":[{"pid":"42","post_title":"标题","body":"摘要","category_slug":"tech","category_name":"技术","user_name":"作者","reply_count":"7","view_count":"12","created_at_str":"2026-11-16 09:02:03","rank":2}],"total_page":2}}"#)
        let row = try XCTUnwrap(result.items.first)
        XCTAssertEqual(row.id, "42")
        XCTAssertEqual(row.topic.title, "标题")
        XCTAssertEqual(row.topic.author, "作者")
        XCTAssertEqual(row.topic.board, "tech")
        XCTAssertEqual(row.categoryTitle, "技术")
        XCTAssertEqual(row.topic.replies, 7)
        XCTAssertEqual(row.topic.views, 12)
        XCTAssertEqual(row.topic.activity, ProfileDate.parse("2026-11-16T01:02:03Z"))
        XCTAssertEqual(row.requiredRank, 2)
        XCTAssertTrue(result.more)
    }

    func testNestedNonemptyRowsOverrideEmptyTopLevelArray() throws {
        let result = try activities(#"{"discussions":[],"data":{"list":[{"id":42}],"has_more":true}}"#)
        XCTAssertEqual(result.items.first?.topic.title, "帖子 #42")
        XCTAssertTrue(result.more)
    }

    func testPaginationAliasesAndExplicitFlagPrecedence() throws {
        for key in ["hasNext", "has_next", "hasMore", "has_more"] {
            let response: JSONValue = .object(["list": .array([.object(["id": .integer(1)])]), key: .bool(false),
                                               "data": .object(["hasNext": .bool(true), "pages": .integer(8)])])
            XCTAssertFalse(try ProfileActivity.parse(response, replies: false, page: 1).more)
        }
        for key in ["totalPage", "total_page", "totalPages", "pages"] {
            let response: JSONValue = .object(["list": .array([.object(["id": .integer(1)])]), key: .integer(2)])
            XCTAssertTrue(try ProfileActivity.parse(response, replies: false, page: 1).more)
            XCTAssertFalse(try ProfileActivity.parse(response, replies: false, page: 2).more)
        }
    }

    func testEmptyAndMalformedActivitiesDoNotPretendToHaveMore() throws {
        XCTAssertFalse(try activities(#"{"list":[],"hasNext":true}"#).more)
        XCTAssertThrowsError(try activities(#"{"list":[{"title":"missing id"}]}"#))
        XCTAssertThrowsError(try activities(#"{"list":"invalid"}"#))
        XCTAssertThrowsError(try activities(#"{"list":[]}"#, page: 0))
        let response: JSONValue = .object(["list": .array((1...15).map { .object(["id": .integer(Int64($0))]) })])
        XCTAssertTrue(try ProfileActivity.parse(response, replies: false, page: 1).more)
    }

    func testMissingOrInvalidFloorsDoNotMergeDistinctReplies() throws {
        let result = try activities(#"{"comments":[{"postId":8,"floor":0,"comment":"one"},{"postId":8,"floor":-2,"comment":"two"},{"postId":8,"floor":17,"comment":"three"},{"postId":8,"floor":17,"comment":"four"}]}"#, replies: true)
        XCTAssertEqual(Set(result.items.map(\.id)).count, 4)
        XCTAssertNil(result.items[0].floor)
        XCTAssertNil(result.items[1].floor)
        XCTAssertEqual(result.items[2].floor, 17)
        XCTAssertEqual(ContentLinks.page(for: 17), 2)
        XCTAssertEqual(ContentLinks.page(for: 10), 1)
        XCTAssertEqual(ContentLinks.page(for: 11), 2)
    }

    func testReplyIdentityUsesFullContentAndCreationDate() throws {
        let prefix = String(repeating: "中", count: 650)
        let rows: [JSONValue] = ["one", "two"].map { suffix in
            .object(["post_id": .integer(8), "content": .string(prefix + suffix)])
        }
        let result = try ProfileActivity.parse(.object(["comments": .array(rows)]), replies: true, page: 1)
        XCTAssertEqual(result.items[0].topic.excerpt, result.items[1].topic.excerpt)
        XCTAssertNotEqual(result.items[0].id, result.items[1].id)
        let dated = try activities(#"{"comments":[{"post_id":8,"floor_id":1,"created_at":"a","text":"same"},{"post_id":8,"floor_id":1,"created_at":"b","text":"same"}]}"#, replies: true)
        XCTAssertNotEqual(dated.items[0].id, dated.items[1].id)
    }

    func testFailedPageRetriesWithoutSkippingAndRetainsRows() throws {
        var state = ProfileActivityState()
        let first = try XCTUnwrap(state.begin())
        state.accept(try activities(#"{"list":[{"id":1}],"hasNext":true}"#), for: first, total: nil)
        let second = try XCTUnwrap(state.begin())
        XCTAssertNil(state.begin(), "Rapid load-more taps must coalesce")
        state.fail(PublicProfileFailure(message: "network failed"), for: second)
        XCTAssertEqual(state.page, 1)
        XCTAssertEqual(state.items.map(\.topic.id), [1])
        XCTAssertEqual(state.error, "network failed")
        let retry = try XCTUnwrap(state.begin())
        XCTAssertEqual(retry.page, 2)
        state.accept(try activities(#"{"list":[{"id":2}]}"#), for: retry, total: nil)
        XCTAssertEqual(state.items.map(\.topic.id), [1, 2])
        XCTAssertEqual(state.page, 2)
        XCTAssertNil(state.error)
    }

    func testDuplicateOnlyPagesStopAndTotalsCapPagination() throws {
        let rows = try activities(#"{"list":[{"id":1},{"id":1}],"hasNext":true}"#)
        var state = ProfileActivityState()
        let initial = try XCTUnwrap(state.begin())
        state.accept(rows, for: initial, total: nil)
        XCTAssertEqual(state.items.count, 1)
        let next = try XCTUnwrap(state.begin())
        state.accept(rows, for: next, total: nil)
        XCTAssertFalse(state.more)
        XCTAssertNil(state.begin())
        var capped = ProfileActivityState()
        let ticket = try XCTUnwrap(capped.begin())
        capped.accept(rows, for: ticket, total: 1)
        XCTAssertFalse(capped.more)
    }

    func testRefreshSupersedesOldPageAndCancellationCannotClobberNewRequest() throws {
        var state = ProfileActivityState()
        let old = try XCTUnwrap(state.begin())
        let fresh = try XCTUnwrap(state.begin(refresh: true))
        state.cancel(old)
        state.fail(PublicProfileFailure(message: "stale"), for: old)
        state.accept(try activities(#"{"list":[{"id":9}]}"#), for: old, total: nil)
        XCTAssertEqual(state.request, fresh)
        XCTAssertTrue(state.items.isEmpty)
        XCTAssertNil(state.error)
        state.accept(try activities(#"{"list":[{"id":2}]}"#), for: fresh, total: nil)
        XCTAssertEqual(state.items.map(\.topic.id), [2])
        XCTAssertFalse(state.loading)
    }

    func testFailedRefreshRetriesFirstPageAndReplacesOldRows() throws {
        var state = ProfileActivityState()
        let initial = try XCTUnwrap(state.begin())
        state.accept(try activities(#"{"list":[{"id":1}],"hasNext":true}"#), for: initial, total: nil)
        let refresh = try XCTUnwrap(state.begin(refresh: true))
        state.fail(PublicProfileFailure(message: "retry refresh"), for: refresh)
        XCTAssertEqual(state.items.map(\.topic.id), [1])
        let retry = try XCTUnwrap(state.begin())
        XCTAssertEqual(retry.page, 1)
        state.accept(try activities(#"{"list":[{"id":2}]}"#), for: retry, total: nil)
        XCTAssertEqual(state.items.map(\.topic.id), [2])
    }
}
