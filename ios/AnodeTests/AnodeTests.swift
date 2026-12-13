import Foundation
import XCTest
@testable import Anode

final class TopicAccessTests: XCTestCase {
    private func html(_ config: String = "{}", _ body: String) -> Data {
        let encoded = Data(config.utf8).base64EncodedString()
        return Data("<script id='temp-script'>\(encoded)</script><div id='nsk-body-left'>\(body)</div>".utf8)
    }

    func testFeedAndSearchReadLockBadgeWithoutConfusingTitleOrAuthorLevel() throws {
        // Same lock/SVG structure used by the website and Android parser fixtures.
        let data = html("{}", """
        <li class="post-list-item"><div class="post-title"><a href="/post-1-1">2026 Lv99 标题</a>
        <span><svg><use href="#lock"></use></svg>Lv3</span></div><span>作者 Lv8</span></li>
        <li class="post-list-item"><div class="post-title"><a href="/post-2-1">普通 Lv5 主题</a></div>
        <span><svg><use href="#lock"></use></svg>Lv9</span></li>
        <li class="post-list-item"><div class="post-title"><a href="/post-3-1">私有主题</a>
        <span><svg><use xlink:href="#lock"></use></svg>Lv255</span></div></li>
        <li class="post-list-item"><div class="post-title"><a href="/post-4-1">未知要求</a>
        <span><svg><use href="#lock"></use></svg></span></div></li>
        """)
        for search in [false, true] {
            let topics = try ForumParser.feed(data, currentPage: 1, search: search).topics
            XCTAssertEqual(topics.map(\.requiredRank), [3, nil, 255, nil])
            XCTAssertEqual(topics[0].readingRequirement, "Lv.3+")
            XCTAssertEqual(topics[2].readingRequirement, "仅作者可见")
            XCTAssertNil(topics[1].readingRequirement)
        }
    }

    func testRotatingTopicsPreserveRankAndFillMissingRankFromDuplicateRow() throws {
        let data = html(#"{"rotateTopics":[{"postId":1,"titleText":"置顶","rank":"4"},{"postId":2,"titleText":"另一置顶"},{"postId":3,"titleText":"普通置顶","rank":0}]}"#, """
        <li class="post-list-item"><div class="post-title"><a href="/post-2-1">重复</a>
        <span><svg><use href="#lock"></use></svg>Lv2</span></div></li>
        """)
        let rows = try ForumParser.feed(data, currentPage: 1).topics
        XCTAssertEqual(rows.map(\.id), [1, 2, 3])
        XCTAssertEqual(rows.map(\.requiredRank), [4, 2, nil])
    }

    func testThreadAndProfileActivityCarryRankToNativeDestination() throws {
        let thread = try ForumParser.thread(html(#"{"postData":{"postId":42,"title":"受限主题","rank":"3","comments":[]}}"#, ""), id: 42)
        XCTAssertEqual(thread.topic.requiredRank, 3)
        XCTAssertEqual(thread.rank, 3)
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"success":true,"discussions":[{"post_id":42,"title":"私有主题","rank":255}]}"#.utf8))
        let activity = try ProfileActivity.parse(json, replies: false, page: 1).items[0]
        XCTAssertEqual(activity.topic.requiredRank, 255)
        XCTAssertEqual(activity.topic.readingRequirement, "仅作者可见")
    }

    func testExplicitPermissionNoticesDistinguishLevelPrivateAndLogin() throws {
        for (notice, expected): (String, PostAccessError) in [
            ("权限不足，查看本帖需要 Lv 4", .levelRequired(4)),
            ("查看本帖需要 lv 255", .authorOnly),
            ("本帖已经被用户设为私有", .authorOnly),
            ("本帖已被用户设为私有", .authorOnly),
            ("权限不足，请升级您的用户等级", .levelRequired(nil)),
            ("需要注册用户才能查看该主题", .signInRequired)
        ] {
            let data = html("{}", "<div class='notice'>\(notice)</div>")
            XCTAssertEqual(ForumParser.postAccessFailure(data), expected)
            XCTAssertThrowsError(try ForumParser.thread(data, id: 42)) { error in
                XCTAssertEqual(error as? PostAccessError, expected)
            }
        }
    }

    func testQuotedPermissionTextAndScriptsDoNotBlockReadablePosts() throws {
        XCTAssertNil(ForumParser.postAccessFailure(html("{}", "<article class='post-content'>查看本帖需要 Lv 4</article>")))
        let data = html(#"{"postData":{"postId":42,"title":"权限讨论","comments":[]}}"#, "查看本帖需要 Lv 4")
        XCTAssertNil(ForumParser.postAccessFailure(data))
        XCTAssertEqual(try ForumParser.thread(data, id: 42).topic.id, 42)
        XCTAssertNil(ForumParser.postAccessFailure(html("{}", "<script>查看本帖需要 Lv 4</script><p>404</p>")))
        XCTAssertNil(ForumParser.postAccessFailure(Data("<p>查看本帖需要 Lv 4</p>".utf8)))
    }

    func testBare404RemainsAmbiguousAndRankHintIsRetained() {
        let unknown = ThreadFailure.message(ForumError.http(404), topic: Topic(id: 1, title: "test"))
        XCTAssertTrue(unknown.contains("不存在或"))
        XCTAssertFalse(unknown.contains("等级不足"))
        let known = ThreadFailure.message(ForumError.http(404), topic: Topic(id: 1, title: "test", requiredRank: 3))
        XCTAssertTrue(known.contains("Lv.3"))
        XCTAssertTrue(known.contains("也可能帖子已删除"))
        XCTAssertEqual(ThreadFailure.message(PostAccessError.levelRequired(4), topic: Topic(id: 1, title: "test")),
                       PostAccessError.levelRequired(4).localizedDescription)
        XCTAssertEqual(ThreadFailure.message(ForumError.accessDenied, topic: Topic(id: 1, title: "test", requiredRank: 5)),
                       ForumError.accessDenied.localizedDescription)
    }

    func testOlderTopicCacheStillDecodesAndNewRequirementPersistsAcrossRefresh() throws {
        let old = Data(#"{"id":42,"title":"历史收藏","author":"a","board":"tech","excerpt":"","date":"","pinned":false}"#.utf8)
        let topic = try JSONDecoder().decode(Topic.self, from: old)
        XCTAssertNil(topic.requiredRank)
        var restricted = topic
        restricted.requiredRank = 4
        let saved = try JSONEncoder().encode(restricted)
        XCTAssertEqual(try JSONDecoder().decode(Topic.self, from: saved).requiredRank, 4)
        var snapshot = FeedSnapshot(topics: [topic], page: 3, more: true)
        snapshot.accept(FeedPage(topics: [restricted]), next: 1)
        XCTAssertEqual(snapshot.topics.first?.requiredRank, 4)
        XCTAssertEqual(snapshot.page, 3)
        XCTAssertTrue(snapshot.more)
    }

    func testTransportRecognizesNoticeBeforeHTTP404AndPreservesOtherErrors() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PostAccessProtocol.self]
        let transport = ForumTransport(configuration: config)
        let community = Community(transport: transport)
        for id: Int64 in [1, 2, 3] {
            do { _ = try await community.thread(id, page: 1); XCTFail("Expected access failure") }
            catch { XCTAssertEqual(error as? PostAccessError, .levelRequired(4)) }
        }
        for (path, code) in [("/post-4-1", 404), ("/api/test", 404), ("/post-6-1", 500)] {
            do { _ = try await transport.get(path); XCTFail("Expected HTTP failure") }
            catch { guard case ForumError.http(let actual) = error else { return XCTFail("Unexpected error: \(error)") }; XCTAssertEqual(actual, code) }
        }
        do { _ = try await transport.get("/post-5-1"); XCTFail("Expected challenge") }
        catch { guard case ForumError.accessDenied = error else { return XCTFail("Challenge was reclassified") } }
    }
}

private final class PostAccessProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        let code = path == "/post-1-1" ? 200 : path == "/post-2-1" ? 403 : path == "/post-6-1" ? 500 : 404
        let content = path == "/post-4-1" ? "帖子不存在" : "权限不足，查看本帖需要 Lv 4"
        let headers = path == "/post-5-1" ? ["cf-mitigated": "challenge"] : [:]
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("<div id='nsk-body-left'>\(content)</div>".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class AnodeTests: XCTestCase {
    func testFeedDeduplicatesPinnedTopicsAndHidesBlockedRows() throws {
        let config = """
        {"allCategory":[{"key":"tech","cn_text":"技术"}],
         "rotateTopics":[{"postId":"7","titleText":"置顶主题","comments":"1,200"}]}
        """
        let data = html(config, """
        <li class="post-list-item"><div class="post-title"><a href="/post-7-1">普通行</a></div></li>
        <li class="post-list-item"><div class="post-title"><a href="/post-12-1">普通主题</a></div></li>
        <li class="post-list-item blocked-post"><div class="post-title"><a href="/post-13-1">屏蔽</a></div></li>
        <nav aria-label="pagination"><a href="/page-2">2</a></nav>
        """)
        let feed = try ForumParser.feed(data, currentPage: 1)
        XCTAssertEqual(feed.topics.map(\.id), [7, 12])
        XCTAssertEqual(feed.topics.first?.replies, 1200)
        XCTAssertEqual(feed.boards.first?.name, "技术")
        XCTAssertTrue(feed.more)
    }

    func testSearchKeepsServerOrderingAndQueryPagination() throws {
        let data = html("{\"rotateTopics\":[{\"postId\":99,\"titleText\":\"首页公告\"}]}", """
        <li class="post-list-item"><div class="post-title"><a href="/post-12-1">较新结果</a></div></li>
        <li class="post-list-item"><span title="置顶"></span><div class="post-title"><a href="/post-7-1">较旧置顶</a></div></li>
        <nav aria-label="pagination"><a href="/search?q=C%2B%2B&amp;page=2">2</a></nav>
        """)
        let first = try ForumParser.feed(data, currentPage: 1, search: true)
        XCTAssertEqual(first.topics.map(\.id), [12, 7])
        XCTAssertTrue(first.more)
        XCTAssertFalse(try ForumParser.feed(data, currentPage: 2, search: true).more)
        XCTAssertEqual(try ForumParser.feed(data, currentPage: 1).topics.map(\.id), [99, 7, 12])
    }

    func testThreadIdentityFlagsAndMarkdown() throws {
        let data = html("""
        {"user":{"member_id":"66","member_name":"tester"},
         "postData":{"postId":"42","title":"标题","postPage":"2","postPageCount":5,"op":{"uid":66,"name":"tester"},
         "locked":"0","collected":1,"rank":"2","comments":[
           {"commentId":"900","floorIndex":"11","markdown":"**正文**","poster":{"member_id":66,"member_name":"tester"}},
           {"commentId":901,"floorIndex":12,"blocked":"true","poster":{"uid":78,"name":"muted"}}
         ]}}
        """)
        let result = try ForumParser.thread(data, id: 42)
        XCTAssertEqual(result.page, 2)
        XCTAssertEqual(result.pages, 5)
        XCTAssertEqual(result.floors.map(\.index), [11])
        XCTAssertEqual(result.floors.first?.markdown, "**正文**")
        XCTAssertEqual(result.collected, true)
        XCTAssertFalse(result.locked)
        XCTAssertThrowsError(try ForumParser.thread(data, id: 43))
        XCTAssertEqual(try ForumParser.identity(data), ForumIdentity(memberID: 66, name: "tester"))
    }

    func testRSSParsesCDATAAndDeduplicates() throws {
        let data = Data("""
        <rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>
          <item><title>测试 &amp; 测评</title><link>https://www.nodeseek.com/post-99-1</link>
          <dc:creator>alice</dc:creator><description><![CDATA[<b>摘要</b>]]></description></item>
          <item><title>重复</title><guid>99</guid></item>
        </channel></rss>
        """.utf8)
        let feed = try ForumParser.rss(data)
        XCTAssertTrue(feed.rss)
        XCTAssertEqual(feed.topics.map(\.id), [99])
        XCTAssertEqual(feed.topics.first?.title, "测试 & 测评")
        XCTAssertEqual(feed.topics.first?.excerpt, "摘要")
        XCTAssertEqual(feed.topics.first?.author, "alice")
    }

    func testChallengesAndMalformedDataAreDistinctFromEmptyFeed() throws {
        XCTAssertThrowsError(try ForumParser.feed(Data("<form id=challenge-form></form>".utf8), currentPage: 1))
        XCTAssertThrowsError(try ForumParser.rss(Data("<html>Forbidden</html>".utf8)))
        XCTAssertTrue(try ForumParser.feed(html("{}"), currentPage: 1).topics.isEmpty)
    }

    func testQueryEscapingAndInvalidOrigin() throws {
        let url = try ForumURL.make("/search", query: [.init(name: "q", value: "C++ & 技术")])
        XCTAssertTrue(url.absoluteString.contains("C%2B%2B%20%26%20"))
        XCTAssertThrowsError(try ForumURL.make("//another.example"))
        XCTAssertFalse(ForumURL.allowedOrigin(URL(string: "https://www.nodeseek.com:81")!, host: "www.nodeseek.com"))
    }

    func testCookieScopeAndExpiration() throws {
        let session = try cookie("first", path: "/api", expires: Date(timeIntervalSinceNow: 300))
        XCTAssertTrue(session.applies(to: try ForumURL.make("/api/content/new-comment")))
        XCTAssertFalse(session.applies(to: try ForumURL.make("/apiary")))
        XCTAssertFalse(session.applies(to: ForumURL.rss))
        XCTAssertFalse(session.applies(to: try ForumURL.make("/api"), now: Date(timeIntervalSinceNow: 600)))
    }

    func testTransportIsolatesSessionAndRSS() async throws {
        func transport(_ value: String) throws -> ForumTransport {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [RequestEcho.self]
            return ForumTransport(credentials: ForumCredentials(userAgent: "test-agent", cookies: [try cookie(value)]),
                                  configuration: config)
        }
        let first = try transport("first")
        let second = try transport("second")
        let one = try await first.get("/")
        let two = try await second.get("/")
        let rss = try await first.publicFeed()
        XCTAssertEqual(String(decoding: one, as: UTF8.self), "session=first")
        XCTAssertEqual(String(decoding: two, as: UTF8.self), "session=second")
        XCTAssertTrue(rss.isEmpty)
        await first.invalidate()
        do {
            _ = try await first.get("/")
            XCTFail("An invalidated account accepted a new request")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testPersistenceRoundTripAndKeychainIsolation() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DiskStore(directory: folder)
        let one = UUID(), two = UUID()
        let vault = CredentialVault(service: "org.munchymeow.anode.test.\(UUID())")
        defer { try? vault.remove(one); try? vault.remove(two) }
        let credentials = ForumCredentials(userAgent: "test", cookies: [try cookie("one")])
        try vault.set(credentials, for: one)
        try vault.set(ForumCredentials(userAgent: "test", cookies: [try cookie("two")]), for: two)
        try store.write(LocalLibrary(favorites: [Topic(id: 1, title: "保存")]), name: "one.json")
        let loaded = try XCTUnwrap(store.read("one.json", as: LocalLibrary.self))
        XCTAssertEqual(loaded.favorites.first?.id, 1)
        XCTAssertNil(try store.read("two.json", as: LocalLibrary.self))
        XCTAssertEqual(try vault.get(one)?.cookies.first?.value, "one")
        XCTAssertEqual(try vault.get(two)?.cookies.first?.value, "two")
        XCTAssertFalse(try String(contentsOf: folder.appending(path: "one.json"), encoding: .utf8).contains("Cookie"))
        try vault.remove(one)
        XCTAssertNil(try vault.get(one))
        XCTAssertEqual(try vault.get(two)?.cookies.first?.value, "two")
    }

    private func html(_ json: String, _ body: String = "") -> Data {
        let config = Data(json.utf8).base64EncodedString()
        return Data("<html><script id='temp-script' type='application/json'>\(config)</script><div id='nsk-body'>\(body)</div></html>".utf8)
    }

    private func cookie(_ value: String, path: String = "/", expires: Date? = nil) throws -> SessionCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: "session", .value: value, .domain: ".nodeseek.com", .path: path, .secure: "TRUE"
        ]
        if let expires { properties[.expires] = expires }
        return try XCTUnwrap(try XCTUnwrap(HTTPCookie(properties: properties)).flatMapCookie)
    }
}

private extension HTTPCookie {
    var flatMapCookie: SessionCookie? { SessionCookie(self) }
}

private final class RequestEcho: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((request.value(forHTTPHeaderField: "Cookie") ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
