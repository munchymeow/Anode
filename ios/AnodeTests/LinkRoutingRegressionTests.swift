import XCTest
@testable import Anode

final class LinkRoutingRegressionTests: XCTestCase {
    func testAndroidCompatiblePathsAndFloorWinsOverStalePage() throws {
        func route(_ raw: String) -> ContentRoute? { ContentLinks.webURL(raw).flatMap { ContentLinks.route($0) } }
        XCTAssertEqual(route("/POST-42-1.html/#comment-22"), .post(42, 3, 22))
        XCTAssertEqual(route("/post-42-4#floor-0"), .post(42, 1, 0))
        XCTAssertEqual(route("/space/8/comments"), .profile(8))
        XCTAssertEqual(route("/categories/tech/page-2"), .channel("tech"))
        XCTAssertEqual(route("/categories/all/"), .channel(""))
        let inner = "https://www.nodeseek.com/jump?to=https%3A%2F%2Fwww.nodeseek.com%2Fspace%2F8"
        var wrapper = URLComponents(string: "https://www.nodeseek.com/jump")!
        wrapper.queryItems = [.init(name: "to", value: inner)]
        XCTAssertEqual(ContentLinks.route(try XCTUnwrap(wrapper.url)), .profile(8))
        for raw in ["javascript:alert(1)", "data:text/html,abc", "https://user:pass@example.org/", "file:///tmp/a"] {
            XCTAssertNil(ContentLinks.webURL(raw))
        }
    }

    @MainActor
    func testUniversalLinkSuccessFallbackAndUnsafeScheme() async throws {
        let url = URL(string: "https://x.com/i/status/123")!
        var opened = [URL](), fallback = [URL]()
        await ExternalLinkOpening.open(url, universal: { opened.append($0); return true }, browse: { fallback.append($0) })
        XCTAssertEqual(opened, [url]); XCTAssertTrue(fallback.isEmpty)
        await ExternalLinkOpening.open(url, universal: { _ in false }, browse: { fallback.append($0) })
        XCTAssertEqual(fallback, [url])
        await ExternalLinkOpening.open(URL(string: "javascript:alert(1)")!, universal: { _ in XCTFail(); return false }, browse: { _ in XCTFail() })
    }

    func testPreviewTransportIsolationAndResponseLimits() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PreviewFixtureProtocol.self]
        let base = URL(string: "https://preview.example.org")!
        let metadata = try await PreviewNetwork.fetch(base.appending(path: "ok"), configuration: config, resolve: { _ in })
        XCTAssertEqual(metadata.title, "真实页面标题")
        XCTAssertEqual(metadata.site, "测试站点")
        XCTAssertNil(metadata.thumbnail)
        for path in ["too-large", "stream-large", "redirect", "denied", "not-html", "challenge"] {
            do {
                _ = try await PreviewNetwork.fetch(base.appending(path: path), configuration: config, resolve: { _ in })
                XCTFail("Accepted " + path)
            } catch ForumError.invalidResponse { }
        }
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
    }

    @MainActor
    func testPreviewRefusalRetryAndMemoryPressure() async throws {
        actor Source {
            var calls = 0
            func next() throws -> PageMetadata {
                calls += 1
                if calls == 1 { throw ForumError.privateAddress }
                if calls == 2 { throw ForumError.noConnection }
                return PageMetadata(title: "试读")
            }
        }
        let source = Source()
        let service = PreviewService { _ in try await source.next() }
        let url = try XCTUnwrap(URL(string: "https://preview.example.org/retry"))
        for text in ["地址检查未通过，已停止预览", "无法加载网页预览"] {
            do { _ = try await service.metadata(for: url); XCTFail("Expected preview failure") }
            catch { XCTAssertEqual(LinkPreviewCard.failureMessage(error), text) }
            let cached = await service.cached(url)
            XCTAssertNil(cached)
        }
        let result = try await service.metadata(for: url)
        XCTAssertEqual(result.title, "试读")
        _ = try await service.metadata(for: url)
        await service.releaseCachedMetadata()
        let evicted = await service.cached(url)
        XCTAssertNil(evicted)
        _ = try await service.metadata(for: url)
        let count = await source.calls
        XCTAssertEqual(count, 4)
    }

    func testPreviewOnlyObserverCancellationAllowsFreshRetry() async throws {
        actor Probe {
            var calls = 0, cancellations = 0
            func fetch(_ url: URL) async throws -> PageMetadata {
                calls += 1
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { cancellations += 1; throw error }
                return PageMetadata(title: url.path)
            }
        }
        let probe = Probe()
        let service = PreviewService { try await probe.fetch($0) }
        let url = URL(string: "https://example.org/cancel")!
        let task = Task { try await service.metadata(for: url) }
        for _ in 0..<50 {
            if await probe.calls > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled observer returned metadata") } catch is CancellationError { }
        let result = try await service.metadata(for: url)
        XCTAssertEqual(result.title, "/cancel")
        let calls = await probe.calls, cancelled = await probe.cancellations
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(cancelled, 1)
    }
}

private final class PreviewFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard request.value(forHTTPHeaderField: "Cookie") == nil,
              request.value(forHTTPHeaderField: "Authorization") == nil,
              request.value(forHTTPHeaderField: "Referer") == nil else {
            client?.urlProtocol(self, didFailWithError: ForumError.rejected); return
        }
        let path = request.url!.lastPathComponent
        var headers = ["Content-Type": "text/html; charset=utf-8"]
        if path == "too-large" { headers["Content-Length"] = "9999999" }
        if path == "not-html" { headers["Content-Type"] = "application/json" }
        if path == "challenge" { headers["cf-mitigated"] = "challenge" }
        let status = path == "redirect" ? 302 : path == "denied" ? 403 : 200
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let data = path == "stream-large" ? Data(repeating: 65, count: 393_217) : Data(#"<title>真实页面标题</title><meta property="og:site_name" content="测试站点">"#.utf8)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}
