import XCTest
@testable import Anode

@MainActor
final class InboxStateTests: XCTestCase {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }
    private var empty: JSONValue { .object(["success": .bool(true), "data": .array([])]) }

    func testNoticesPreserveFloorAliasesReadStateAndDeduplicate() throws {
        let response = try json(#"{"data":[{"id":1,"postId":42,"floor":22,"title":"中文 :xhj001:","commenterName":"A","createdAt":"2026-12-12","viewed":"1"},{"id":1,"post_id":42},{"id":2,"title":"公开通知"}]}"#)
        let rows = try InboxNotice.parse(response)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].postID, 42)
        XCTAssertEqual(rows[0].floor, 22)
        XCTAssertEqual(rows[0].author, "A")
        XCTAssertTrue(rows[0].read)
        XCTAssertNil(rows[1].postID)
        XCTAssertFalse(rows[1].read)
    }

    func testNoticeReadAliasesAndInvalidFloors() throws {
        let rows = try InboxNotice.parse(json(#"{"data":[{"id":1,"floor":-1,"is_viewed":"1"},{"id":2,"floor":10000001,"is_read":true},{"id":3,"floor":22,"read":true}]}"#))
        XCTAssertNil(rows[0].floor)
        XCTAssertNil(rows[1].floor)
        XCTAssertEqual(rows[2].floor, 22)
        XCTAssertTrue(rows.allSatisfy(\.read))
    }

    func testUnreadCounterMatchesAndroidEnvelopesAndDoesNotCountErrorText() throws {
        for (raw, expected) in [
            (#"{"unreadCount":{"all":2,"replys":"3","atMe":1,"messages":2,"sys":1}}"#, 7),
            (#"{"unViewedCount":"9"}"#, 9),
            (#"{"data":{"reply":2},"at":3,"message":"permission denied"}"#, 5),
            (#"{"total":0}"#, 0),
            (#"{"unreadCount":-2}"#, 0)
        ] { XCTAssertEqual(try InboxResponse.unread(json(raw)), expected) }
        XCTAssertThrowsError(try InboxResponse.unread(json(#"{"message":"not logged in"}"#)))
        XCTAssertThrowsError(try InboxResponse.unread(json(#"{"success":false,"all":10}"#)))
    }

    func testMalformedOrRejectedListsAreErrorsInsteadOfEmptySuccess() async throws {
        let state = InboxState()
        await state.load(.replies) { _ in try self.json(#"{"success":false,"message":"需要验证"}"#) }
        XCTAssertEqual(state.page(.replies).error, "需要验证")
        XCTAssertNil(state.page(.replies).loadedAt)
        await state.load(.replies) { _ in .object(["success": .bool(true)]) }
        XCTAssertNotNil(state.page(.replies).error)
        await state.load(.messages) { _ in .object(["success": .bool(true)]) }
        XCTAssertNotNil(state.page(.messages).error)
    }

    func testCategoryCachesDoNotLeakRowsAndFreshVisitsDoNotRefetch() async throws {
        let state = InboxState()
        let response = try json(#"{"data":[{"id":1,"post_id":42,"title":"回复"}]}"#)
        var calls = [String]()
        let fetch: (String) async throws -> JSONValue = { path in calls.append(path); return response }
        await state.load(.replies, fetch: fetch)
        XCTAssertTrue(state.page(.mentions).isEmpty)
        await state.load(.mentions) { _ in self.empty }
        await state.load(.replies, fetch: fetch)
        XCTAssertEqual(calls, ["/api/notification/reply-to-me/list"])
        XCTAssertEqual(state.page(.replies).notices.first?.title, "回复")
        XCTAssertTrue(state.page(.mentions).isEmpty)
    }

    func testFailedRefreshKeepsCachedRowsAndCanRetrySameCategory() async throws {
        let state = InboxState()
        let response = try json(#"{"data":[{"id":1,"post_id":42}]}"#)
        await state.load(.replies) { _ in response }
        await state.load(.replies, force: true) { _ in throw ForumError.noConnection }
        XCTAssertEqual(state.page(.replies).notices.count, 1)
        XCTAssertNotNil(state.page(.replies).error)
        XCTAssertFalse(state.page(.replies).busy)
        await state.load(.replies, force: true) { _ in self.empty }
        XCTAssertNil(state.page(.replies).error)
        XCTAssertTrue(state.page(.replies).isEmpty)
    }

    func testAccountResetRejectsOldResponseAndClearsUnread() async throws {
        let state = InboxState()
        await state.refreshUnread { _ in .object(["all": .integer(3)]) }
        XCTAssertEqual(state.unreadTotal, 3)
        let response = try json(#"{"data":[{"id":1,"post_id":42}]}"#)
        await state.load(.replies) { _ in state.reset(); return response }
        XCTAssertNil(state.unreadTotal)
        XCTAssertNil(state.page(.replies).loadedAt)
        XCTAssertTrue(state.page(.replies).isEmpty)
        await state.refreshUnread { _ in state.reset(); return .object(["all": .integer(7)]) }
        XCTAssertNil(state.unreadTotal)
    }

    func testOverlappingRefreshOnlyCommitsNewestResponse() async throws {
        let state = InboxState()
        let response = try json(#"{"data":[{"id":1,"post_id":42}]}"#)
        await state.load(.replies) { _ in
            await state.load(.replies, force: true) { _ in self.empty }
            return response
        }
        XCTAssertTrue(state.page(.replies).isEmpty)
        XCTAssertNotNil(state.page(.replies).loadedAt)
        XCTAssertFalse(state.page(.replies).busy)
    }

    func testCancelledLoadDoesNotLeaveSpinnerOrErrorAndCanRetry() async throws {
        let state = InboxState()
        var started = false
        let task = Task {
            await state.load(.mentions) { _ in
                started = true
                try await Task.sleep(for: .seconds(5))
                return self.empty
            }
        }
        while !started { await Task.yield() }
        task.cancel()
        await task.value
        XCTAssertFalse(state.page(.mentions).busy)
        XCTAssertNil(state.page(.mentions).error)
        XCTAssertNil(state.page(.mentions).loadedAt)
        await state.load(.mentions) { _ in self.empty }
        XCTAssertNotNil(state.page(.mentions).loadedAt)
    }

    func testUnreadFailureKeepsLastKnownCountAndRefreshIsThrottled() async throws {
        let state = InboxState()
        var calls = 0
        await state.refreshUnread { _ in calls += 1; return .object(["all": .integer(8)]) }
        await state.refreshUnread { _ in calls += 1; throw ForumError.noConnection }
        XCTAssertEqual(calls, 1)
        await state.refreshUnread(force: true) { _ in throw ForumError.noConnection }
        XCTAssertEqual(state.unreadTotal, 8)
    }

    func testPrivateMessageAliasesAndSystemLinksArePreserved() throws {
        let response = try json(#"{"msgArray":[{"pm_id":5,"from":8,"to":9,"notice":"你好 :xhj013:","created":"2026-12-12"},{"pm_id":5}],"sys_array":[{"notice_id":6,"sender_id":123,"subject":"系统通知","notice":"获赞","postId":42,"floor":22}]}"#)
        let messages = PrivateMessage.list(response)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].sender, 8)
        XCTAssertEqual(messages[0].recipient, 9)
        XCTAssertEqual(messages[0].body, "你好 :xhj013:")
        XCTAssertNil(messages[1].sender)
        XCTAssertTrue(messages[1].body.contains("系统通知\n获赞"))
        XCTAssertTrue(messages[1].body.contains("/post-42-1#22"))
    }
    func testOpeningNoticeUpdatesCachedReadAndBadgeAfterServerAcknowledgement() async throws {
        let state = InboxState()
        await state.load(.replies) { _ in try self.json(#"{"data":[{"id":7,"post_id":42,"viewed":false}]}"#) }
        await state.refreshUnread { _ in .object(["all": .integer(3)]) }
        var calls = 0
        await state.markRead(.replies, ids: [7, 7, 0, -1], write: { path, body in
            calls += 1
            XCTAssertEqual(path, "/api/notification/reply-to-me/markViewed")
            XCTAssertEqual(body["replys"]?.values.compactMap(\.integer), [7])
            XCTAssertFalse(state.page(.replies).notices[0].read, "Do not claim success before the server accepts")
        }, fetch: { _ in throw ForumError.noConnection })
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(state.page(.replies).notices[0].read)
        XCTAssertEqual(state.unreadTotal, 2, "Failed count refresh retains the confirmed local decrement")
        await state.markRead(.replies, ids: [7], write: { _, _ in XCTFail("Duplicate write") }, fetch: { _ in self.empty })
        XCTAssertEqual(state.unreadTotal, 2)
    }

    func testReadFailurePreservesUnreadAndAllowsRetry() async throws {
        let state = InboxState()
        await state.load(.mentions) { _ in try self.json(#"{"data":[{"id":7,"viewed":false}]}"#) }
        await state.refreshUnread { _ in .object(["all": .integer(1)]) }
        await state.markRead(.mentions, ids: [7], write: { _, _ in throw ForumError.noConnection }, fetch: { _ in self.empty })
        XCTAssertFalse(state.page(.mentions).notices[0].read)
        XCTAssertNotNil(state.page(.mentions).error)
        XCTAssertEqual(state.unreadTotal, 1)
        await state.markRead(.mentions, ids: [7], write: { path, body in
            XCTAssertEqual(path, "/api/notification/at-me/markViewed")
            XCTAssertEqual(body["atMe"]?.values.first?.integer, 7)
        }, fetch: { _ in .object(["all": .integer(0)]) })
        XCTAssertTrue(state.page(.mentions).notices[0].read)
        XCTAssertNil(state.page(.mentions).error)
        XCTAssertEqual(state.unreadTotal, 0)
    }

    func testStaleListCannotUndoConfirmedReadAndOtherCategoriesRemainUnread() async throws {
        let state = InboxState()
        let stale = try json(#"{"data":[{"id":7,"viewed":false}]}"#)
        await state.load(.replies) { _ in stale }
        await state.load(.mentions) { _ in stale }
        await state.load(.replies, force: true) { _ in
            await state.markRead(.replies, ids: [7], write: { _, _ in }, fetch: { _ in .object(["all": .integer(1)]) })
            return stale
        }
        XCTAssertTrue(state.page(.replies).notices[0].read)
        XCTAssertFalse(state.page(.mentions).notices[0].read)
        await state.load(.replies, force: true) { _ in stale }
        XCTAssertTrue(state.page(.replies).notices[0].read)
    }

    func testOldUnreadCountCannotRestoreBadgeAfterRead() async throws {
        let state = InboxState()
        await state.refreshUnread { _ in
            await state.markRead(.replies, ids: [7], write: { _, _ in }, fetch: { _ in .object(["all": .integer(0)]) })
            return .object(["all": .integer(5)])
        }
        XCTAssertEqual(state.unreadTotal, 0)
    }

    func testConcurrentOpeningDeduplicatesWriteAndAccountResetDiscardsAcknowledgement() async throws {
        let state = InboxState()
        await state.markRead(.replies, ids: [7], write: { _, _ in
            await state.markRead(.replies, ids: [7], write: { _, _ in XCTFail("Overlapping write") }, fetch: { _ in self.empty })
            state.reset()
        }, fetch: { _ in XCTFail("Old account must not refresh current badge"); return self.empty })
        XCTAssertNil(state.unreadTotal)
        XCTAssertTrue(state.page(.replies).isEmpty)
        await state.markRead(.replies, ids: [7], write: { _, _ in }, fetch: { _ in .object(["all": .integer(0)]) })
        XCTAssertEqual(state.unreadTotal, 0)
    }

    func testMessageGroupingSurvivesReadAndOldServerSnapshot() async throws {
        let state = InboxState()
        let response = try json(#"{"msgArray":[{"id":1,"sender_id":8,"receiver_id":9,"created_at":"2026-01-01"},{"id":2,"sender_id":9,"receiver_id":8,"receiver_name":"乙","created_at":"2026-01-02"}],"sysArray":[{"id":3,"created_at":"2026-01-03"}]}"#)
        await state.load(.messages, viewer: 9) { _ in response }
        let threads = state.page(.messages).threads
        XCTAssertEqual(threads.map(\.id), [0, 8])
        XCTAssertEqual(threads[0].systemMessages.map(\.serverID), [3])
        XCTAssertEqual(threads[1].name, "乙")
        XCTAssertEqual(threads[1].first.serverID, 2)
        XCTAssertTrue(threads[1].unread)
        await state.markRead(.messages, ids: [1], write: { _, _ in }, fetch: { _ in .object(["count": .integer(1)]) })
        XCTAssertFalse(state.page(.messages).threads[1].unread)
        await state.load(.messages, force: true, viewer: 9) { _ in response }
        XCTAssertEqual(state.page(.messages).threads.map(\.unread), [true, false])
    }

    func testPrivateAndSystemMessagesShareReadStateWithoutMarkingSentMessages() async throws {
        let state = InboxState()
        await state.load(.messages) { _ in try self.json(#"{"msgArray":[{"id":1,"sender_id":8,"receiver_id":9},{"id":2,"sender_id":9,"receiver_id":8}],"sysArray":[{"id":3}]}"#) }
        await state.refreshUnread { _ in .object(["all": .integer(2)]) }
        await state.markRead(.messages, ids: [1, 3], write: { path, body in
            XCTAssertEqual(path, "/api/notification/message/markViewed")
            XCTAssertEqual(body["messages"]?.values.compactMap(\.integer), [1, 3])
        }, fetch: { _ in .object(["all": .integer(0)]) })
        let messages = state.page(.messages).messages
        XCTAssertTrue(messages[0].read)
        XCTAssertFalse(messages[1].read)
        XCTAssertTrue(messages[2].read)
        XCTAssertEqual(state.unreadTotal, 0)
    }

    func testQuickBackDoesNotCancelUserRequestedReadAcknowledgement() async throws {
        let state = InboxState()
        await state.load(.replies) { _ in try self.json(#"{"data":[{"id":7,"viewed":false}]}"#) }
        await state.refreshUnread { _ in .object(["all": .integer(1)]) }
        var started = false
        let destination = Task {
            await state.markRead(.replies, ids: [7], write: { _, _ in
                started = true
                try await Task.sleep(for: .milliseconds(30))
            }, fetch: { _ in .object(["all": .integer(0)]) })
        }
        while !started { await Task.yield() }
        destination.cancel()
        await destination.value
        XCTAssertTrue(state.page(.replies).notices[0].read)
        XCTAssertEqual(state.unreadTotal, 0)
    }

}
