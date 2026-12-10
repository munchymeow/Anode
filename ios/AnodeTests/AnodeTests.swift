import Foundation
import XCTest
@testable import Anode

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

    func testValuationLeapYearAndFeeRounding() throws {
        let calendar = ValuationEngine.calendar
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 2, day: 1)))
        let ends = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 3, day: 1)))
        let result = try ValuationEngine.calculate(ValuationInput(amount: 29, rate: 1, expiry: ends, asOf: now,
                                                                   cycle: .calendar, months: 1))
        XCTAssertEqual(result.days, 29)
        XCTAssertEqual(result.valueCNY, 29)
        let fee = FeePayer.split.split(Decimal(string: "0.01")!)
        XCTAssertEqual(fee.buyer, Decimal(string: "0.01")!)
        XCTAssertEqual(fee.seller, 0)
        let transaction = try result.transfer(price: 4, bySpread: true, push: 2, pushPayer: .split,
                                              fee: 0, feeIsPercent: false, feePayer: .buyer)
        XCTAssertEqual(transaction.asking, 33)
        XCTAssertEqual(transaction.buyer, 34)
        XCTAssertEqual(transaction.seller, 32)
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
