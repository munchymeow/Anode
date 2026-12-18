import ImageIO
import Observation
import os
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import Anode

/// Repeatable, account-free workload. Fixtures and instrumentation live only in this test bundle.
@MainActor
final class RefreshPerformanceTests: XCTestCase {
    func testInterruptedChannelReloadsImmediatelyOnReturn() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InterruptedChannelProtocol.self]
        let transport = ForumTransport(configuration: config)
        let workspace = Workspace(directory: directory, imageLoader: ImageLoader(transport: transport),
                                  community: Community(transport: transport))
        let state = PerformanceFeedState()
        let tech = try XCTUnwrap(Board.defaults.first { $0.id == "tech" })
        state.board = tech
        InterruptedChannelProtocol.requests.withLock { $0 = 0 }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // A standalone UIHostingController does not inherit SwiftUI App scene state.
        window.rootViewController = UIHostingController(rootView: PerformanceFeedHost(state: state)
            .environment(workspace).environment(\.scenePhase, .active))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<100 where InterruptedChannelProtocol.requests.withLock({ $0 }) == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(InterruptedChannelProtocol.requests.withLock { $0 }, 1)
        state.board = .all
        for _ in 0..<100 where workspace.library.feed == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(workspace.library.feed)
        state.board = tech
        for _ in 0..<100 where InterruptedChannelProtocol.requests.withLock({ $0 }) < 2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(InterruptedChannelProtocol.requests.withLock { $0 }, 2)
        await workspace.flushLibrary()
    }

    func testLongThreadFirstDisplayPreparation() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_PERFORMANCE_PROBE"] == "1")
        let prefix = UUID().uuidString
        let comments: [[String: Any]] = (0..<40).map { floor in
            let markdown = (0..<10).map { line in
                "**测试** \(prefix) \(floor)-\(line) 中文 English 😊 [站内](/post-42-1) \u{60}code\u{60} :xhj013:"
            }.joined(separator: "\n\n")
            return ["floorIndex": floor, "commentId": floor + 1, "markdown": markdown]
        }
        let post: [String: Any] = ["postId": 42, "title": "长帖", "comments": comments]
        let data = try JSONSerialization.data(withJSONObject: ["postData": post])
        let page = Data("<script id='temp-script'>\(data.base64EncodedString())</script>".utf8)
        let start = ContinuousClock.now
        let result = try await CommunityParsing.shared.thread(page, id: 42)
        print("PERFORMANCE_THREAD_PREPARE", start.duration(to: .now))
        XCTAssertEqual(result.floors.count, comments.count)
        XCTAssertEqual(result.floors.last?.markdown, comments.last?["markdown"] as? String)
        XCTAssertEqual(MarkdownCache.shared.blocks(for: result.floors[0].markdown).count, 10)
    }

    func testRefreshAndTabSwitchDuringNativeListScrolling() async throws {
        try await runWorkload(changing: false)
    }

    func testChangingCountersDuringRefreshAndTabSwitch() async throws {
        try await runWorkload(changing: true)
    }

    private func runWorkload(changing: Bool) async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_PERFORMANCE_PROBE"] == "1")
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let topics = (1...240).map { Topic(id: Int64($0), title: "原生滚动刷新测试 \($0) · 中文 English 😊",
                                         author: "社区用户", board: "tech", replies: Int64($0)) }
        let floor = Floor(id: 1, index: 0, author: "测试", authorID: nil, date: "", markdown: String(repeating: "正文数据 ", count: 20_000))
        let pages = Dictionary(uniqueKeysWithValues: (1...20).map { id in
            (Int64(id), ThreadPage(topic: topics[id - 1], page: 1, pages: 1, authorID: nil,
                                  rank: 0, locked: false, collected: nil, floors: [floor]))
        })
        try DiskStore(directory: directory).write(LocalLibrary(feed: topics, savedPages: pages), name: "library-guest.json")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = changing ? [ChangingFeedProtocol.self] : [PerformanceFeedProtocol.self]
        let initialRevision = ChangingFeedProtocol.counter.withLock { $0 }
        let transport = ForumTransport(configuration: config)
        let workspace = Workspace(directory: directory, imageLoader: ImageLoader(transport: transport), community: Community(transport: transport))
        let state = PerformanceFeedState()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: PerformanceFeedHost(state: state).environment(workspace))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(2))
        let samples = FrameGapSamples()
        let requestNative = ProcessInfo.processInfo.environment["ANODE_NATIVE_REFRESH"] == "1"
        let requestedHz = requestNative ? scene.screen.maximumFramesPerSecond : 60
        samples.start(maximum: requestedHz)
        defer { samples.stop() }
        let clock = ContinuousClock()
        let started = clock.now
        var scrollCount = 0
        for turn in 0..<8 {
            samples.turn = turn
            if turn == 3 || turn == 6 {
                state.tab = 1
                try await Task.sleep(for: .milliseconds(80))
                state.tab = 0
            }
            state.revision += 1
            if let scroll = findScroll(host.view) {
                scrollCount += 1
                let y = min(max(0, scroll.contentSize.height - scroll.bounds.height), CGFloat(turn % 3 + 1) * 300)
                scroll.setContentOffset(CGPoint(x: 0, y: y), animated: true)
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        samples.stop()
        let elapsed = started.duration(to: clock.now)
        await workspace.flushLibrary()
        XCTAssertGreaterThanOrEqual(scrollCount, 6)
        XCTAssertEqual(workspace.library.feed?.count, 80)
        if changing {
            let lastCount = try XCTUnwrap(workspace.library.feed?.first?.replies)
            XCTAssertGreaterThanOrEqual(lastCount - 1 - Int64(initialRevision), 6)
        }
        print("REFRESH_TURNS", samples.longGaps)
        let sorted = samples.gaps.sorted()
        _ = try XCTUnwrap(sorted.last, "Display-link recorder must observe live rendering")
        XCTAssertGreaterThan(sorted.count, 20)
        let summary: [String: Double] = ["requestedHz": Double(requestedHz),
            "medianGapMs": sorted[sorted.count / 2], "gapsOver50Ms": Double(sorted.filter { $0 > 50 }.count),
            "frames": Double(sorted.count), "maxGapMs": sorted.last ?? 0,
            "p95GapMs": sorted[Int(Double(sorted.count - 1) * 0.95)],
            "gapsOver34Ms": Double(sorted.filter { $0 > 34 }.count),
            "elapsedSeconds": Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = changing ? "changing-scroll-frame-gaps" : "refresh-scroll-frame-gaps"; attachment.lifetime = .keepAlways; add(attachment)
        print(changing ? "PERFORMANCE_CHANGING" : "PERFORMANCE_REFRESH", summary)
    }

    private func findScroll(_ root: UIView) -> UIScrollView? {
        if let scroll = root as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        return root.subviews.lazy.compactMap { self.findScroll($0) }.first
    }
}

@MainActor @Observable
private final class PerformanceFeedState {
    var revision = 0
    var tab = 0
    var board = Board.all
}

private struct PerformanceFeedHost: View {
    @Bindable var state: PerformanceFeedState
    @State private var scrollPosition = FeedScrollPosition()
    var body: some View {
        TabView(selection: $state.tab) {
            NavigationStack {
                FeedView(board: $state.board, isActive: state.tab == 0, refreshRevision: state.revision,
                         scrollPosition: scrollPosition)
            }.tabItem { Label("首页", systemImage: "rectangle.stack") }.tag(0)
            Text("其他页面").tabItem { Label("我的", systemImage: "person") }.tag(1)
        }
    }
}

@MainActor
private final class FrameGapSamples: NSObject {
    var gaps: [Double] = []
    var turn = 0
    var longGaps: [Int: [Int]] = [:]
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    func start(maximum: Int) {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, Float(maximum)), maximum: Float(maximum), preferred: Float(maximum))
        link.add(to: .main, forMode: .common)
        self.link = link
    }
    func stop() { link?.invalidate(); link = nil }
    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if let last {
            let ms = (now - last) * 1000
            gaps.append(ms)
            if ms > 50 { longGaps[turn, default: []].append(Int(ms)) }
        }
        last = now
    }
}

private final class InterruptedChannelProtocol: PerformanceFeedProtocol, @unchecked Sendable {
    static let requests = OSAllocatedUnfairLock(initialState: 0)
    override func startLoading() {
        if request.url?.path == "/categories/tech",
           Self.requests.withLock({ $0 += 1; return $0 }) == 1 { return }
        super.startLoading()
    }
}

private final class ChangingFeedProtocol: PerformanceFeedProtocol, @unchecked Sendable {
    static let counter = OSAllocatedUnfairLock(initialState: 0)
    override var increment: Int { Self.counter.withLock { $0 += 1; return $0 } }
}

private class PerformanceFeedProtocol: URLProtocol, @unchecked Sendable {
    var increment: Int { 0 }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.path.hasPrefix("/avatar/") == true {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        let change = increment
        let rows = (1...80).map { id in
            "<li class='post-list-item'><div class='post-title'><a href='/post-\(id)-1'>原生滚动刷新测试 \(id) · 中文 English 😊</a></div><span class='info-author'><a href='/space/8'>社区用户</a></span><span class='post-category'>技术</span><span class='info-comments-count'><span>\(id + change)</span></span></li>"
        }.joined()
        let body = "<script id='temp-script'>\(Data("{}".utf8).base64EncodedString())</script><div id='nsk-body'>\(rows)</div>"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class FeedRefreshTests: XCTestCase {
    func testReloadKeepsPositionButExplicitFloorAndPageJumpsStillScroll() {
        let reply = Floor(id: 11, index: 20, author: "论坛", authorID: nil, date: "", markdown: "@甲 #1\n**回复**")
        let page = ThreadPage(topic: Topic(id: 7, title: "主题"), page: 2, pages: 3, authorID: nil,
                              rank: 0, locked: false, collected: nil, floors: [reply])
        XCTAssertNil(page.scrollTarget(previousPage: 2, requested: nil))
        XCTAssertNil(page.scrollTarget(previousPage: nil, requested: nil))
        XCTAssertEqual(page.scrollTarget(previousPage: 1, requested: nil), 20)
        XCTAssertEqual(page.scrollTarget(previousPage: 2, requested: 24), 24)
        XCTAssertEqual(reply.replyTarget?.remainder, "**回复**")
    }

    func testPresentationFiltersAndPartitionsOnceWithoutChangingIdentity() {
        let topics = [Topic(id: 1, title: "置顶", pinned: true), Topic(id: 2, title: "普通"),
                      Topic(id: 3, title: "已过滤 spam"), Topic(id: 4, title: "另一置顶", pinned: true)]
        let hidden = FeedPresentation(topics: topics, mutedTerms: ["SPAM"], hidePinned: true)
        XCTAssertEqual(hidden.topics.map(\.id), [2])
        XCTAssertEqual(hidden.pinnedCount, 2)
        XCTAssertEqual(hidden.paginationIDs, [2])
        let shown = FeedPresentation(topics: topics, mutedTerms: ["SPAM"], hidePinned: false)
        XCTAssertEqual(shown.topics.map(\.id), [1, 4, 2])
        XCTAssertEqual(shown.paginationIDs, [1, 4, 2])
        let many = FeedPresentation(topics: (1...100).map { Topic(id: Int64($0), title: "t") }, mutedTerms: [], hidePinned: false)
        XCTAssertEqual(many.paginationIDs, Set((95...100).map(Int64.init)))
    }

    func testSilentRefreshDefersAllRowChangesUntilTop() {
        let rows = [Topic(id: 2, title: "old"), Topic(id: 1, title: "first")]
        var state = FeedSnapshot(topics: rows, page: 3, more: true)
        let changed = Topic(id: 1, title: "updated")
        let new = Topic(id: 3, title: "new")
        state.stage(FeedPage(topics: [new, changed, new]))
        state.stage(FeedPage(topics: [Topic(id: 4, title: "latest"), changed]))
        XCTAssertEqual(state.topics, rows)
        XCTAssertEqual(state.pending.map(\.id), [4, 3])
        state.publishLatest()
        XCTAssertEqual(state.topics.map(\.id), [4, 1, 3, 2])
        XCTAssertEqual(state.topics[1], changed)
        XCTAssertEqual(state.page, 3)
        XCTAssertTrue(state.more)
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testRefreshKeepsOrderAndPaginationAndStagesNewTopics() {
        var state = FeedSnapshot(topics: [Topic(id: 2, title: "old"), Topic(id: 1, title: "first")], page: 3, more: true)
        let fresh = FeedPage(topics: [Topic(id: 3, title: "new"), Topic(id: 2, title: "updated")], more: false)
        state.stage(fresh)
        XCTAssertEqual(state.topics.map(\.id), [2, 1])
        XCTAssertEqual(state.topics.first?.title, "old")
        XCTAssertEqual(state.pending.map(\.id), [3])
        XCTAssertEqual(state.page, 3)
        XCTAssertTrue(state.more)
        state.publishLatest()
        XCTAssertEqual(state.topics[1].title, "updated")
        XCTAssertEqual(state.topics.map(\.id), [3, 2, 1])
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testUnchangedRefreshDoesNotMutateRowsAndAppendDeduplicates() {
        let rows = [Topic(id: 2, title: "two"), Topic(id: 1, title: "one")]
        var state = FeedSnapshot(topics: rows)
        state.accept(FeedPage(topics: rows, more: true), next: 1)
        XCTAssertEqual(state.topics, rows)
        XCTAssertTrue(state.pending.isEmpty)
        state.accept(FeedPage(topics: [rows[1], Topic(id: 4, title: "four"), Topic(id: 4, title: "duplicate")]), next: 2)
        XCTAssertEqual(state.topics.map(\.id), [2, 1, 4])
        XCTAssertEqual(state.page, 2)
        XCTAssertFalse(state.more)
    }

    func testFreshnessAndFailureDebounceKeepCachedRows() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = FeedSnapshot(topics: [Topic(id: 1, title: "cached")])
        XCTAssertTrue(state.needsRefresh(now: now))
        state.attempted = now
        XCTAssertFalse(state.needsRefresh(now: now.addingTimeInterval(9)))
        XCTAssertTrue(state.needsRefresh(now: now.addingTimeInterval(11)))
        XCTAssertEqual(state.topics.count, 1)
        state.refreshed = now
        XCTAssertFalse(state.needsRefresh(now: now.addingTimeInterval(59)))
        XCTAssertTrue(state.needsRefresh(now: now.addingTimeInterval(61)))
    }
}

@MainActor
final class LibraryPerformanceRegressionTests: XCTestCase {
    func testDraftAutosaveIsOrderedAndSessionBound() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory)
        let first = EditorDraft(key: "reply_42", content: "初稿")
        var latest = first
        latest.content = "最终稿"
        let writes = expectation(description: "both atomic writes confirmed")
        writes.expectedFulfillmentCount = 2
        for value in [first, latest] {
            workspace.autosaveDraft(value, remove: false, session: workspace.generation) { ok in
                XCTAssertTrue(ok); writes.fulfill()
            }
        }
        XCTAssertEqual(workspace.library.draft(for: latest.key), latest)
        workspace.cacheFeed([Topic(id: 1, title: "刷新")], boards: [])
        workspace.autosaveDraft(first, remove: true, session: UUID()) { XCTAssertFalse($0) }
        await workspace.flushLibrary()
        await fulfillment(of: [writes], timeout: 2)
        let saved = try XCTUnwrap(DiskStore(directory: directory).read("library-guest.json", as: LocalLibrary.self))
        XCTAssertEqual(saved.draft(for: latest.key), latest)
        XCTAssertEqual(saved.feed?.first?.id, 1)
    }

    func testDraftSaveFailureNeverReportsSuccess() async throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let workspace = Workspace(directory: path)
        let done = expectation(description: "surface disk failure")
        let draft = EditorDraft(key: "reply_1", content: "未保存")
        workspace.autosaveDraft(draft, remove: false, session: workspace.generation) { ok in
            XCTAssertFalse(ok); done.fulfill()
        }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertNotNil(workspace.failure)
        XCTAssertEqual(workspace.library.draft(for: draft.key), draft)
    }

    func testPresentationCacheTracksChannelChangesAndPreferences() {
        let store = FeedStore()
        let first = Topic(id: 1, title: "置顶", pinned: true)
        store.snapshot = FeedSnapshot(topics: [first, Topic(id: 2, title: "normal")])
        XCTAssertEqual(store.presentation(mutedTerms: [], hidePinned: true).topics.map(\.id), [2])
        XCTAssertEqual(store.presentation(mutedTerms: [], hidePinned: false).topics.map(\.id), [1,2])
        XCTAssertEqual(store.presentation(mutedTerms: ["normal"], hidePinned: false).topics, [first])
        store.snapshot = FeedSnapshot(topics: [Topic(id: 3, title: "换频道")])
        XCTAssertEqual(store.presentation(mutedTerms: ["normal"], hidePinned: false).topics.map(\.id), [3])
    }

    func testRefreshMetadataDoesNotInvalidateListWhileRealChangesDo() async {
        let store = FeedStore()
        let topic = Topic(id: 8, title: "帖子")
        store.snapshot = FeedSnapshot(topics: [topic])
        let unchanged = expectation(description: "no redraw for busy or timestamps")
        unchanged.isInverted = true
        withObservationTracking { _ = store.snapshot.topics } onChange: { unchanged.fulfill() }
        store.busy = true
        store.snapshot.attempted = .now
        store.snapshot.accept(FeedPage(topics: [topic]), next: 1)
        store.busy = false
        XCTAssertFalse(store.snapshot.needsRefresh())
        await fulfillment(of: [unchanged], timeout: 0.05)

        let changed = expectation(description: "updated rank is visible")
        withObservationTracking { _ = store.snapshot.topics } onChange: { changed.fulfill() }
        store.snapshot.accept(FeedPage(topics: [Topic(id: 8, title: "帖子", requiredRank: 4)]), next: 1)
        await fulfillment(of: [changed], timeout: 1)
        XCTAssertEqual(store.snapshot.topics.first?.requiredRank, 4)
    }

    func testMemberMatchingPreservesOrderAndRejectsInvalidIDs() async throws {
        let json = #"{"success":true,"memberList":[{"uid":8,"name":"甲"},{"member_id":8},{"id":0},{"id":9,"username":"乙"}]}"#
        let members = try await CommunityParsing.shared.members(Data(json.utf8))
        XCTAssertEqual(members.map(\.memberID), [8,9])
        XCTAssertEqual(members.map(\.name), ["甲","乙"])
    }

    func testBackgroundWriteUsesWorkerAndExplicitSaveCannotBeOverwritten() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DiskStore(directory: directory)
        let writer = LibraryPersistence(disk: store)
        let written = expectation(description: "background worker")
        writer.enqueue(LocalLibrary(feed: [Topic(id: 1, title: "cache")]), name: "library.json") { error in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertNil(error)
            written.fulfill()
        }
        try writer.write(LocalLibrary(draft: "durable draft"), name: "library.json")
        await fulfillment(of: [written], timeout: 5)
        await writer.flush()
        let loaded = try XCTUnwrap(store.read("library.json", as: LocalLibrary.self))
        XCTAssertEqual(loaded.draft, "durable draft")
        XCTAssertNil(loaded.feed)
    }

    func testBackgroundCacheAndHistoryPreserveDraftsAndDoNotInvalidateRows() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory)
        workspace.updateLibrary { $0.draft = "原有草稿"; $0.favorites = [Topic(id: 7, title: "收藏")] }
        let rowChanged = expectation(description: "unrelated row remains unchanged")
        rowChanged.isInverted = true
        withObservationTracking {
            _ = workspace.favoriteIDs
            _ = workspace.boardNames
            _ = workspace.mutedTerms
            _ = workspace.availableBoards
        } onChange: { rowChanged.fulfill() }
        workspace.cacheFeed([Topic(id: 42, title: "刷新")], boards: [])
        workspace.remember(.rssPreview(Topic(id: 42, title: "阅读")), floor: 3)
        XCTAssertEqual(workspace.library.history.first?.floor, 3)
        XCTAssertEqual(workspace.library.feed?.first?.id, 42)
        await workspace.flushLibrary()
        await fulfillment(of: [rowChanged], timeout: 0.1)
        let saved = try XCTUnwrap(DiskStore(directory: directory).read("library-guest.json", as: LocalLibrary.self))
        XCTAssertEqual(saved.draft, "原有草稿")
        XCTAssertEqual(saved.favorites.first?.id, 7)
        XCTAssertEqual(saved.feed?.first?.id, 42)
        XCTAssertEqual(saved.history.first?.floor, 3)
        let changed = expectation(description: "favorite row does update")
        withObservationTracking { _ = workspace.favoriteIDs } onChange: { changed.fulfill() }
        workspace.favorite(Topic(id: 8, title: "新收藏"))
        await fulfillment(of: [changed], timeout: 2)
        XCTAssertEqual(workspace.favoriteIDs, [7, 8])
    }

    func testQueuedWritesRemainAccountScopedAcrossImmediateSwitch() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = CredentialVault(service: "org.munchymeow.anode.test.performance.\(UUID())")
        let a = UUID(), b = UUID()
        defer { try? FileManager.default.removeItem(at: directory); try? vault.remove(a); try? vault.remove(b) }
        try vault.set(ForumCredentials(userAgent: "test", cookies: []), for: a)
        try vault.set(ForumCredentials(userAgent: "test", cookies: []), for: b)
        let disk = DiskStore(directory: directory)
        try disk.write(AccountIndex(accounts: [Account(id: a, identity: ForumIdentity(memberID: 1, name: "A")),
                                               Account(id: b, identity: ForumIdentity(memberID: 2, name: "B"))], current: a), name: "accounts.json")
        let workspace = Workspace(directory: directory, vault: vault)
        workspace.cacheFeed([Topic(id: 1, title: "A")], boards: [])
        workspace.select(b)
        workspace.cacheFeed([Topic(id: 2, title: "B")], boards: [])
        workspace.select(a)
        XCTAssertEqual(workspace.library.feed?.first?.id, 1)
        XCTAssertEqual(workspace.account?.id, a)
        XCTAssertEqual(try disk.read("library-\(b.uuidString).json", as: LocalLibrary.self)?.feed?.first?.id, 2)
    }

    func testBackgroundSaveFailureIsReportedWithoutLosingInMemoryCache() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory)
        try FileManager.default.createDirectory(at: directory.appending(path: "library-guest.json"), withIntermediateDirectories: true)
        workspace.cacheFeed([Topic(id: 1, title: "cached")], boards: [])
        await workspace.flushLibrary()
        for _ in 0..<20 where workspace.failure == nil { await Task.yield() }
        XCTAssertNotNil(workspace.failure)
        XCTAssertEqual(workspace.library.feed?.first?.id, 1)
    }

    func testMarkdownRebuildAndCancellationPreserveRepeatedImageOrder() async throws {
        let text = "![one](https://example.com/a.png)\n\n![two](https://example.com/a.png)"
        let cache = MarkdownCache()
        let initial = cache.document(for: text)
        XCTAssertEqual(initial.gallery.map(\.lastPathComponent), ["a.png", "a.png"])
        cache.releaseCachedContent()
        XCTAssertEqual(initial.gallery, cache.document(for: text).gallery)
        let floor = Floor(id: 8, index: 1, author: "甲", authorID: nil, date: "", markdown: text)
        let task = Task { try await cache.prepareFloors(Array(repeating: floor, count: 500), firstPass: false) }
        task.cancel()
        do { try await task.value; XCTFail("Cancelled page preparation ran to completion") } catch is CancellationError {}
    }

    func testPrewarmedMarkdownPreservesEverySupportedBlock() throws {
        let text = """
        # 标题 :xhj001:
        **中 English** [链接](https://example.org) @user #3

        > 引用 ~~删除~~

        - [x] 任务

        | 列 | 值 |
        | --- | --- |
        | **粗体** | :xhj013: |
        """
        let expected = MarkdownParser.parse(text)
        try MarkdownCache.shared.prepare(text)
        XCTAssertEqual(MarkdownCache.shared.blocks(for: text), expected)
        XCTAssertEqual(String(MarkdownInline.attributed("**中 English**").characters), "中 English")
    }
}

final class RenderingImageTests: XCTestCase {
    func testCancelQueuedImageAndRetryAfterMemoryPressure() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageFixtureProtocol.self]
        let loader = ImageLoader(transport: ForumTransport(), configuration: config, concurrencyLimit: 1)
        let first = URL(string: "https://images.example.com/slow/\(UUID()).png")!
        let next = URL(string: "https://images.example.com/\(UUID()).png")!
        let active = Task { try await loader.image(first, maxPixel: 100) }
        for _ in 0..<100 where ImageFixtureProtocol.count(first) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(ImageFixtureProtocol.count(first), 1)
        let queued = Task { try await loader.image(next, maxPixel: 100) }
        try await Task.sleep(for: .milliseconds(40))
        queued.cancel()
        do { _ = try await queued.value; XCTFail("Queued image returned") } catch is CancellationError {}
        _ = try await active.value
        XCTAssertEqual(ImageFixtureProtocol.count(next), 0)
        _ = try await loader.image(next, maxPixel: 100)
        XCTAssertNotNil(loader.cached(next, maxPixel: 100))
        await loader.releaseCachedImages()
        XCTAssertNil(loader.cached(next, maxPixel: 100))
        _ = try await loader.image(next, maxPixel: 100)
        XCTAssertEqual(ImageFixtureProtocol.count(next), 1)
    }

    func testImageRejectsOversizedChunkedResponseAndReleasesSlot() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageFixtureProtocol.self]
        let loader = ImageLoader(transport: ForumTransport(), configuration: config, concurrencyLimit: 1)
        let huge = URL(string: "https://images.example.com/oversize/\(UUID()).png")!
        do { _ = try await loader.image(huge, maxPixel: 64); XCTFail("Accepted oversized response") }
        catch ForumError.invalidResponse {}
        XCTAssertNil(loader.cached(huge, maxPixel: 64))
        let small = URL(string: "https://images.example.com/\(UUID()).png")!
        let image = try await loader.image(small, maxPixel: 64)
        XCTAssertEqual(image.size.width, 2)
    }

    func testImageDiskReplacementBudgetAndNoStoreRemoval() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ImageDiskStore(directory: dir, limit: 100)
        let urls = (1...3).map { URL(string: "https://images.example.com/\($0).png")! }
        let response = HTTPURLResponse(url: urls[0], statusCode: 200, httpVersion: nil, headerFields: nil)!
        for (idx, count) in [(0, 60), (0, 30), (1, 60)] {
            _ = await cache.write(Data(count: count), response: response, url: urls[idx])
        }
        let first = await cache.read(urls[0])
        XCTAssertEqual(first?.data.count, 30)
        try await Task.sleep(for: .milliseconds(20))
        _ = await cache.write(Data(count: 55), response: response, url: urls[2])
        let retained = await cache.read(urls[2])
        XCTAssertEqual(retained?.data.count, 55)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let bytes = try files.filter { $0.pathExtension == "image" }.reduce(0) { try $0 + Data(contentsOf: $1).count }
        XCTAssertLessThanOrEqual(bytes, 100)
        let noStore = HTTPURLResponse(url: urls[2], statusCode: 200, httpVersion: nil,
                                      headerFields: ["Cache-Control":"no-store"])!
        _ = await cache.write(Data(count: 12), response: noStore, url: urls[2])
        let removed = await cache.read(urls[2])
        XCTAssertNil(removed)
    }

    func testImageBurstPerformance() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_PERFORMANCE_PROBE"] == "1")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageFixtureProtocol.self]
        let loader = ImageLoader(transport: ForumTransport(), configuration: config)
        let run = UUID().uuidString
        let urls = (0..<12).map { URL(string: "https://images.example.com/burst/no-store/\(run)/\($0).png")! }
        let start = ContinuousClock.now
        try await withThrowingTaskGroup(of: Void.self) { group in
            for url in urls {
                group.addTask {
                    let image = try await loader.image(url, maxPixel: 120)
                    XCTAssertEqual(image.size.width, 2)
                }
            }
            try await group.waitForAll()
        }
        XCTAssertTrue(urls.allSatisfy { ImageFixtureProtocol.count($0) == 1 })
        print("PERFORMANCE_IMAGE_BURST", start.duration(to: .now))
    }

    func testMemoryCacheDeduplicatesAndRetriesAndDoesNotSendCredentials() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageFixtureProtocol.self]
        let loader = ImageLoader(transport: ForumTransport(), configuration: config)
        let url = URL(string: "https://images.example.com/\(UUID()).png")!
        async let first = loader.image(url, maxPixel: 100)
        async let second = loader.image(url, maxPixel: 100)
        let pair = try await (first, second)
        XCTAssertTrue(pair.0 === pair.1)
        XCTAssertEqual(ImageFixtureProtocol.count(url), 1)
        _ = try await loader.image(url, maxPixel: 100)
        XCTAssertEqual(ImageFixtureProtocol.count(url), 1)
        let noStore = URL(string: "https://images.example.com/no-store/\(UUID()).png")!
        _ = try await loader.image(noStore, maxPixel: 100)
        XCTAssertNil(loader.cached(noStore, maxPixel: 100))
    }

    func testAspectRatioCachePersistsAndGenericBinaryMimeIsDecodeValidated() async throws {
        let suite = "org.munchymeow.anode.image-ratio.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ImageAspectRatioStore(defaults: defaults, storageKey: "ratios")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageFixtureProtocol.self]
        let loader = ImageLoader(transport: ForumTransport(), configuration: config, aspectRatios: store)
        let url = URL(string: "https://images.example.com/generic/\(UUID()).bin")!
        _ = try await loader.image(url, maxPixel: 100)
        XCTAssertEqual(try XCTUnwrap(store.ratio(for: url)), 1, accuracy: 0.001)

        let reloaded = ImageAspectRatioStore(defaults: defaults, storageKey: "ratios")
        XCTAssertEqual(try XCTUnwrap(reloaded.ratio(for: url)), 1, accuracy: 0.001)
        XCTAssertTrue(ImagePolicy.acceptsImageType("application/octet-stream"))
        XCTAssertTrue(ImagePolicy.acceptsImageType(nil))
        XCTAssertFalse(ImagePolicy.acceptsImageType("text/html"))
        reloaded.remove(url)
        XCTAssertNil(ImageAspectRatioStore(defaults: defaults, storageKey: "ratios").ratio(for: url))
    }

    func testNoCacheRevalidatesWithETagAndFailureCanRetry() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageFixtureProtocol.self]
        let loader = ImageLoader(transport: ForumTransport(), configuration: config)
        let url = URL(string: "https://images.example.com/revalidate/\(UUID()).png")!
        _ = try await loader.image(url, maxPixel: 100)
        XCTAssertNil(loader.cached(url, maxPixel: 100))
        _ = try await loader.image(url, maxPixel: 100)
        XCTAssertEqual(ImageFixtureProtocol.count(url), 2)
        XCTAssertNil(loader.cached(url, maxPixel: 100), "A 304 must preserve no-cache semantics")
        let broken = URL(string: "https://images.example.com/broken/\(UUID()).png")!
        for _ in 0..<2 {
            do { _ = try await loader.image(broken, maxPixel: 100); XCTFail("Broken image decoded") } catch { }
        }
        XCTAssertEqual(ImageFixtureProtocol.count(broken), 1, "Failure backoff must suppress repeated requests")
        XCTAssertTrue(loader.isBackingOff(broken, maxPixel: 100))
        XCTAssertFalse(loader.isBackingOff(broken, maxPixel: 200))
        await loader.forgetFailure(broken, maxPixel: 100)
        XCTAssertFalse(loader.isBackingOff(broken, maxPixel: 100))
        do { _ = try await loader.image(broken, maxPixel: 100); XCTFail("Broken image decoded") } catch { }
        XCTAssertEqual(ImageFixtureProtocol.count(broken), 2)
    }

    func testCancelledOnlyWaiterStopsRequestAndDoesNotPoisonRetry() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageFixtureProtocol.self]
        let loader = ImageLoader(transport: ForumTransport(), configuration: config)
        let url = URL(string: "https://images.example.com/slow/\(UUID()).png")!
        let task = Task { try await loader.image(url, maxPixel: 100) }
        for _ in 0..<50 where ImageFixtureProtocol.count(url) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled image returned") } catch { }
        XCTAssertNil(loader.cached(url, maxPixel: 100))
        let retry = try await loader.image(url, maxPixel: 100)
        XCTAssertGreaterThan(retry.size.width, 0)
        XCTAssertEqual(ImageFixtureProtocol.count(url), 2)
    }

    func testCancellingOneConsumerKeepsOtherConsumerAndHTTPDiskCache() async throws {
        func loader() -> ImageLoader {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [ImageFixtureProtocol.self]
            return ImageLoader(transport: ForumTransport(), configuration: config)
        }
        let firstLoader = loader()
        let url = URL(string: "https://images.example.com/slow/\(UUID()).png")!
        let first = Task { try await firstLoader.image(url, maxPixel: 100) }
        let second = Task { try await firstLoader.image(url, maxPixel: 100) }
        try await Task.sleep(for: .milliseconds(80))
        first.cancel()
        let image = try await second.value
        XCTAssertGreaterThan(image.size.width, 0)
        do { _ = try await first.value; XCTFail("Cancelled consumer returned an image") } catch { }
        XCTAssertEqual(ImageFixtureProtocol.count(url), 1)
        // A new loader has no decoded cache; it must reuse the HTTP response from disk.
        let nextLoader = loader()
        _ = try await nextLoader.image(url, maxPixel: 80)
        XCTAssertEqual(ImageFixtureProtocol.count(url), 1, "HTTP cache must survive a loader replacement")
    }
    func testImageOriginsAndDownsamplingBudget() {
        for address in ["http://example.com/a", "https://127.0.0.1/a", "https://user:pass@example.com/a", "https://example.com:81/a", "file:///a"] {
            XCTAssertFalse(ImagePolicy.allows(URL(string: address)!))
        }
        XCTAssertTrue(ImagePolicy.allows(URL(string: "https://reports.ibsgss.uk/r/test.png")!))
        let edge = ImagePolicy.thumbnailEdge(width: 1536, height: 5962, target: 1400)
        XCTAssertGreaterThan(edge, 2600)
        XCTAssertLessThanOrEqual(Double(edge * edge) * 1536 / 5962, 8_000_001)
        XCTAssertEqual(ImagePolicy.thumbnailEdge(width: 100, height: 50, target: 1400), 100)
    }

    func testRasterFormatsAndInvalidData() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 100)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 240, height: 100))
        }
        for data in [image.pngData()!, image.jpegData(compressionQuality: 0.8)!] {
            // Match the production loader's execution context for synchronous ImageIO.
            let decoded = try await Task.detached(priority: .utility) {
                XCTAssertFalse(Thread.isMainThread)
                return try ImageDecode.raster(data, target: 120)
            }.value
            XCTAssertEqual(decoded.size.width, 120)
            XCTAssertEqual(decoded.size.height, 50)
        }
        XCTAssertThrowsError(try ImageDecode.raster(Data("not an image".utf8), target: 100))
    }

    func testSmallGIFDecodesAsBoundedAnimation() throws {
        let bytes = NSMutableData()
        let output = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.gif.identifier as CFString, 2, nil))
        for color in [UIColor.red, UIColor.blue] {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
            CGImageDestinationAddImage(output, try XCTUnwrap(image.cgImage),
                                      [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(output))
        let image = try ImageDecode.raster(bytes as Data, target: 20)
        XCTAssertEqual(image.images?.count, 2)
        XCTAssertEqual(image.duration, 0.2, accuracy: 0.02)
    }

    func testSVGDimensionsAndEntityRejection() throws {
        let nq = Data(#"<svg width="133ch" height="108em"></svg>"#.utf8)
        XCTAssertEqual(try SVGImage.dimensions(nq).height, 1512)
        XCTAssertEqual(try SVGImage.dimensions(Data(#"<svg viewBox="0 0 815 970"></svg>"#.utf8)), CGSize(width: 815, height: 970))
        XCTAssertThrowsError(try SVGImage.dimensions(Data(#"<!DOCTYPE svg [<!ENTITY x SYSTEM "file:///etc/passwd">]><svg/>"#.utf8)))
        XCTAssertThrowsError(try SVGImage.dimensions(Data(#"<svg width="0" height="10"/>"#.utf8)))
    }

    @MainActor
    func testSVGActuallyRendersPixelsAndAspectRatio() async throws {
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="160" height="80"><rect width="160" height="80" fill="red"/></svg>"#.utf8)
        let rendered = try await SVGImage.render(svg, target: 160)
        XCTAssertEqual(rendered.size.width / rendered.size.height, 2, accuracy: 0.05)
        let pixel = try XCTUnwrap(rendered.cgImage?.dataProvider?.data)
        let data = pixel as Data
        XCTAssertTrue(data.contains { $0 > 200 }, "SVG snapshot must contain painted pixels")
    }

    func testActualNQAndTQAndWebP() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_LIVE_PROBE"] == "1", "Read-only public report probes are opt-in")
        let loader = ImageLoader(transport: ForumTransport())
        let samples: [(url: String, isPortrait: Bool)] = [
            ("https://report.check.place/net/2GZHHQ82M.svg", true),
            ("https://tcpquality.org/r/5096c17d26f4e820e511d4297377f503/svg/ipv4.svg", true),
            ("https://tcpquality.ibsgss.uk/r/7TvMz2r5jX.png?section=intl", true),
            ("https://www.gstatic.com/webp/gallery/1.webp", false)
        ]
        for (index, sample) in samples.enumerated() {
            let image = try await loader.image(URL(string: sample.url)!, maxPixel: 1400)
            XCTAssertGreaterThan(image.size.width, 100)
            XCTAssertGreaterThan(image.size.height, 100)
            if sample.isPortrait {
                XCTAssertGreaterThan(image.size.height, image.size.width)
            } else {
                XCTAssertGreaterThan(image.size.width, image.size.height)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "report-\(index)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

private final class ImageFixtureProtocol: URLProtocol, @unchecked Sendable {
    private final class Counts: @unchecked Sendable {
        let lock = NSLock()
        var counts: [URL: Int] = [:]
    }
    private static let state = Counts()
    private var work: DispatchWorkItem?
    static func count(_ url: URL) -> Int { state.lock.withLock { state.counts[url, default: 0] } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.state.lock.withLock { Self.state.counts[request.url!, default: 0] += 1 }
        let work = DispatchWorkItem { [self] in
            guard request.value(forHTTPHeaderField: "Cookie") == nil,
                  request.value(forHTTPHeaderField: "Authorization") == nil else { client?.urlProtocol(self, didFailWithError: ForumError.rejected); return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let png = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format).pngData { context in
                UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
            let burst = request.url!.path.contains("/burst/")
            let revalidate = request.url!.path.contains("revalidate")
            let second = revalidate && Self.count(request.url!) > 1
            if second && request.value(forHTTPHeaderField: "If-None-Match") != "test-etag" {
                client?.urlProtocol(self, didFailWithError: ForumError.invalidInput); return
            }
            let contentType = request.url!.path.contains("generic") ? "application/octet-stream" : "image/png"
            let headers = second ? [:] : ["Content-Type": contentType, "ETag": "test-etag",
                                          "Cache-Control": revalidate ? "no-cache" : request.url!.path.contains("no-store") ? "no-store" : "max-age=300"]
            let response = HTTPURLResponse(url: request.url!, statusCode: second ? 304 : 200, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
            if !second { client?.urlProtocol(self, didLoad: request.url!.path.contains("broken") ? Data("invalid image".utf8) : png) }
            // A valid small PNG with trailing bytes isolates transport costs from resizing.
            if request.url!.path.contains("/oversize/") {
                let chunk = Data(count: 1024 * 1024)
                for _ in 0..<12 { client?.urlProtocol(self, didLoad: chunk) }
            }
            if burst {
                let chunk = Data(repeating: 0, count: 32 * 1024)
                for _ in 0..<24 { client?.urlProtocol(self, didLoad: chunk) }
            }
            client?.urlProtocolDidFinishLoading(self)
        }
        self.work = work
        DispatchQueue.global().asyncAfter(deadline: .now() + (request.url!.path.contains("slow") ? 0.3 : 0.03), execute: work)
    }
    override func stopLoading() { work?.cancel() }
}

@MainActor
final class AdaptiveReadingTests: XCTestCase {
    func testNativePreviewZoomCentersAndResetsWithoutMotion() {
        let view = ZoomScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 700))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 500)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 100, height: 500))
        }
        view.reducedMotion = true
        view.display(image)
        view.layoutIfNeeded()
        XCTAssertEqual(view.picture.frame.height, 700, accuracy: 1)
        XCTAssertFalse(view.panGestureRecognizer.isEnabled)
        view.toggleZoom()
        XCTAssertEqual(view.zoomScale, 2.5)
        XCTAssertTrue(view.panGestureRecognizer.isEnabled)
        view.toggleZoom()
        XCTAssertEqual(view.zoomScale, 1)
        XCTAssertFalse(view.panGestureRecognizer.isEnabled)
    }

    func testLiveImageGalleryInLightAndDark() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_LIVE_PROBE"] == "1", "Read-only live images")
        let workspace = Workspace(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let urls = [URL(string: "https://report.check.place/net/2GZHHQ82M.svg")!,
                    URL(string: "https://tcpquality.org/r/5096c17d26f4e820e511d4297377f503/svg/ipv4.svg")!]
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (index, url) in urls.enumerated() {
            _ = try await workspace.images.image(url, maxPixel: 2600)
            let host = UIHostingController(rootView: ForumImageView(urls: urls, start: url).environment(workspace))
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
            window.overrideUserInterfaceStyle = index == 0 ? .light : .dark
            window.rootViewController = host
            window.makeKeyAndVisible()
            func hasImage(_ view: UIView) -> Bool {
                if let scroll = view as? ZoomScrollView, scroll.picture.image != nil { return true }
                return view.subviews.contains(where: hasImage)
            }
            for _ in 0..<100 where !hasImage(host.view) { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertTrue(hasImage(host.view), "The selected gallery page must render its image")
            let shot = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            let attachment = XCTAttachment(image: shot)
            attachment.name = "live-gallery-\(index)"; attachment.lifetime = .keepAlways; add(attachment)
            window.isHidden = true
        }
    }

    func testNarrowAndTabletWidthsWithLargeTypeAndUnbrokenURLs() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory)
        let longURL = "https://example.com/" + String(repeating: "verylongsegment", count: 18)
        let fence = String(repeating: "\u{0060}", count: 3)
        let source = """
        # 中文与English混排标题需要自然换行\(String(repeating: "很长的标题", count: 5))

        正文与长英文词 \(String(repeating: "abcdefghij", count: 30))

        \(longURL)

        > 第一层引用
        > > 第二层引用
        > > - 多层内容仍然使用父容器可用宽度

        | 名称 | 长内容 | 第三列 |
        | --- | --- | --- |
        | A | \(longURL) | 中文 |

        \(fence)swift
        let unchangedCode = "\(longURL)"
        \(fence)
        """
        for (width, large) in [(320.0, false), (320.0, true), (768.0, true)] {
            let view = ScrollView {
                MarkdownBlocksView(blocks: MarkdownParser.parse(source)) { _ in }.padding(16)
            }
            .environment(workspace)
            .environment(\.dynamicTypeSize, large ? .accessibility2 : .large)
            let host = UIHostingController(rootView: view)
            let fit = host.sizeThatFits(in: CGSize(width: width, height: 800))
            XCTAssertLessThanOrEqual(fit.width, width + 1, "Reading content must remain inside its proposed width")
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 800)
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(300))
            let screenshot = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: screenshot)
            attachment.name = "adaptive-\(Int(width))-\(large ? "large" : "default")"
            attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }
        XCTAssertEqual(String(MarkdownInline.attributed(longURL).characters), longURL)
        XCTAssertEqual(MarkdownInline.attributed(longURL).runs.compactMap(\.link).first?.absoluteString, longURL)
        XCTAssertNil(Motion.feedback(true))
        XCTAssertNil(Motion.content(true))
        XCTAssertNil(Motion.list(true))
    }
}
