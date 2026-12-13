import SwiftUI
import XCTest
@testable import Anode

/// Site assets captured read-only on 2026-12-12. Only this test bundle serves these bytes.
@MainActor
final class OfflineContentVisualTests: XCTestCase {
    /// Sample the host's footprint, not the size of the compressed image bytes.
    private func footprintMiB() throws -> Double {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw XCTSkip("Footprint unavailable") }
        return Double(info.phys_footprint) / 1_048_576
    }

    func testLongThreadScrollAfterCacheRelease() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CapturedStickerProtocol.self]
        let transport = ForumTransport(configuration: config)
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let workspace = Workspace(directory: dir, imageLoader: ImageLoader(transport: transport),
                                  community: Community(transport: transport))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let root = NavigationStack { ThreadView(topic: Topic(id: 42, title: "长帖滚动测试")) }
            .environment(workspace)
            .environment(\.scenePhase, .active)
            .environment(\.colorScheme, .dark)
        let host = UIHostingController(rootView: root)
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .dark
        window.makeKeyAndVisible()
        for _ in 0..<100 where workspace.library.history.isEmpty { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertEqual(workspace.library.history.first?.topic.id, 42)
        try await Task.sleep(for: .milliseconds(500))

        func readingScroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height * 2 { return scroll }
            for child in view.subviews { if let found = readingScroll(child) { return found } }
            return nil
        }
        let scroll = try XCTUnwrap(readingScroll(host.view))
        let initial = scroll.contentOffset
        let stress = ProcessInfo.processInfo.environment["ANODE_LONG_SCROLL_PROBE"] == "1"
        var samples = [Double]()
        if stress {
            samples.append(try footprintMiB())
            let sticker = try XCTUnwrap(ForumSticker.lookup["yct001"])
            let gif = try await workspace.images.image(sticker.preview, maxPixel: 96)
            XCTAssertGreaterThan(gif.images?.count ?? 0, 1)
            for _ in 0..<5 {
                for step in Array(1...16) + Array((0..<16).reversed()) {
                    let bottom = max(0, scroll.contentSize.height - scroll.bounds.height)
                    scroll.setContentOffset(CGPoint(x: 0, y: bottom * CGFloat(step) / 16), animated: false)
                    try await Task.sleep(for: .milliseconds(80))
                }
                try await Task.sleep(for: .milliseconds(300))
                samples.append(try footprintMiB())
            }
        }
        for step in 1...8 {
            scroll.setContentOffset(CGPoint(x: 0, y: CGFloat(step) * 265), animated: false)
            try await Task.sleep(for: .milliseconds(70))
        }
        XCTAssertGreaterThan(scroll.contentOffset.y, 1600)
        let before = scroll.contentOffset.y
        MarkdownCache.shared.releaseCachedContent()
        await workspace.images.releaseCachedImages()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(scroll.contentOffset.y, before, accuracy: 8)
        scroll.setContentOffset(initial, animated: false)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(scroll.contentOffset.y, initial.y, accuracy: 8)
        XCTAssertEqual(workspace.library.history.count, 1)
        if stress {
            samples.append(try footprintMiB())
            print("THREAD_MEMORY_MIB", samples)
        }
        let shot = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: shot)
        attachment.name = "offline-thread-after-scroll"
        attachment.lifetime = .keepAlways
        add(attachment)
        await workspace.flushLibrary()
    }

    func testReadingRequirementsAndDeniedThreadUseNativeScreens() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RankVisualProtocol.self]
        let transport = ForumTransport(configuration: config)
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory, imageLoader: ImageLoader(transport: transport),
                                  community: Community(transport: transport))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let topics = [Topic(id: 42, title: "需要阅读等级的主题 · 中文 English 😊", author: "社区用户", board: "技术", replies: 88, views: 12834, activity: .now, requiredRank: 3),
                      Topic(id: 43, title: "作者设为私有的主题", author: "很长的社区用户昵称 LongAuthor123", board: "日常", replies: 128, pinned: true, views: 25600, activity: .now, requiredRank: 255),
                      Topic(id: 44, title: "普通公开主题 · 正文提到 Lv99 不代表限制", author: "社区用户")]
        for phase in 0..<4 {
            let dark = phase >= 2
            let detail = phase % 2 == 1
            let content = AnyView(Group {
                if detail { ThreadView(topic: topics[0]) }
                else { List(topics) { TopicListRow(topic: $0) }.listStyle(.plain).navigationTitle("阅读等级") }
            })
            let root = NavigationStack { content }
                .environment(workspace)
                .environment(\.dynamicTypeSize, dark ? .accessibility1 : .large)
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = UIHostingController(rootView: root)
            window.rootViewController = host
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(800))
            XCTAssertLessThanOrEqual(host.sizeThatFits(in: window.bounds.size).width, window.bounds.width + 1)
            let shot = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: shot)
            attachment.name = ["rank-feed-light", "rank-denied-light", "rank-feed-dark-large", "rank-denied-dark-large"][phase]
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testNativeInboxAcknowledgedReadAndBadgeWithoutLiveAccount() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CapturedStickerProtocol.self]
        let transport = ForumTransport(credentials: ForumCredentials(userAgent: "test", cookies: []), configuration: config)
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = CredentialVault(service: "org.munchymeow.anode.test.inbox.\(UUID())")
        let id = UUID()
        defer { try? vault.remove(id); try? FileManager.default.removeItem(at: directory) }
        try vault.set(ForumCredentials(userAgent: "test", cookies: []), for: id)
        try DiskStore(directory: directory).write(AccountIndex(accounts: [Account(id: id,
            identity: ForumIdentity(memberID: 8, name: "隔离测试账号"))], current: id), name: "accounts.json")
        let community = Community(transport: transport)
        let workspace = Workspace(directory: directory, vault: vault, imageLoader: ImageLoader(transport: transport), community: community)
        await workspace.inbox.load(.replies) { try await community.json($0) }
        await workspace.inbox.refreshUnread { _ in .object(["all": .integer(1)]) }
        XCTAssertFalse(workspace.inbox.page(.replies).notices[0].read)
        XCTAssertEqual(workspace.inbox.unreadTotal, 1)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        for phase in 0..<3 {
            if phase == 1 {
                await workspace.inbox.markRead(.replies, ids: [7], write: { try await community.write($0, $1) },
                                               fetch: { try await community.json($0) })
                XCTAssertTrue(workspace.inbox.page(.replies).notices[0].read)
                XCTAssertEqual(workspace.inbox.unreadTotal, 0)
            }
            let root = NavigationStack { InboxView(isActive: false) }
                .environment(workspace)
                .environment(\.dynamicTypeSize, phase == 2 ? .accessibility1 : .large)
                .environment(\.colorScheme, phase == 2 ? .dark : .light)
            let host = UIHostingController(rootView: root)
            window.rootViewController = host
            window.overrideUserInterfaceStyle = phase == 2 ? .dark : .light
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertLessThanOrEqual(host.sizeThatFits(in: window.bounds.size).width, window.bounds.width + 1)
            let shot = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: shot)
            attachment.name = ["offline-inbox-unread", "offline-inbox-read", "offline-inbox-read-dark-large"][phase]
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testFullAndPartialPublicProfilesUseNativeScreen() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CapturedStickerProtocol.self]
        let transport = ForumTransport(configuration: config)
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory, imageLoader: ImageLoader(transport: transport),
                                  community: Community(transport: transport))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        for id: Int64 in [8, 9] {
            let root = NavigationStack { ProfileView(id: id) }
                .environment(workspace)
                .environment(\.dynamicTypeSize, id == 9 ? .accessibility1 : .large)
            let host = UIHostingController(rootView: root)
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(1000))
            XCTAssertLessThanOrEqual(host.sizeThatFits(in: window.bounds.size).width, window.bounds.width + 1)
            let shot = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: shot)
            attachment.name = id == 8 ? "offline-profile-full" : "offline-profile-partial-large"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testRealCatalogAssetsDecodeAndRenderWithoutSession() async throws {
        let system = XCTAttachment(string: "ReduceMotion=" + String(UIAccessibility.isReduceMotionEnabled) +
            "; DynamicType=" + UIApplication.shared.preferredContentSizeCategory.rawValue)
        system.name = "system-accessibility-state"
        system.lifetime = .keepAlways
        add(system)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CapturedStickerProtocol.self]
        let loader = ImageLoader(transport: ForumTransport(configuration: config))
        for id in ["xhj001", "xhj013", "ac01", "yct001", "emoji00"] {
            let sticker = try XCTUnwrap(ForumSticker.lookup[id])
            let image = try await loader.image(sticker.preview, maxPixel: 96)
            XCTAssertGreaterThan(image.size.width, 0)
            if id == "yct001" { XCTAssertGreaterThan(image.images?.count ?? 0, 1) }
        }
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory, imageLoader: loader)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let markdown = """
        ## 社区内容兼容性
        中文 English 😊 :xhj001::xhj013: 连续表情
        四组资源 :ac01: :yct001: :emoji00: 未知 :unknown99:

        > **引用** :xhj001: 与 [用户主页](/space/51198)
        > > 嵌套内容和 ~~删除线~~

        - [x] 行内代码 `:xhj013:`
        - [ ] [保留作者链接](https://github.com/swiftlang/swift)

        https://github.com/swiftlang/swift

        | 资源 | 行为 |
        | --- | --- |
        | :yct001: | 动态与静态后备 |
        """
        for dark in [false, true] {
            let root = ScrollView { MarkdownBody(markdown: markdown).padding() }
                .environment(workspace)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.dynamicTypeSize, dark ? .accessibility1 : .large)
            let host = UIHostingController(rootView: root)
            window.rootViewController = host
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(800))
            XCTAssertLessThanOrEqual(host.sizeThatFits(in: window.bounds.size).width, window.bounds.width + 1)
            let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = dark ? "offline-stickers-dark-large" : "offline-stickers-light"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

private final class RankVisualProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("<div id='nsk-body-left'><div class='notice'>权限不足，查看本帖需要 Lv 4</div></div>".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class CapturedStickerProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let url = request.url, url.path == "/post-42-1" {
            let comments: [[String: Any]] = (0..<40).map { index in
                let text = index == 0
                    ? "## 阅读与交流\n\n中文 English 😊 与自定义表情 :xhj001: :xhj013:\n\n> 滚动到回复区，再返回主帖。\n\n- [x] 保留阅读位置\n- [x] 重新加载图片"
                    : "@社区用户 #0\n**第 \(index) 条回复** · 继续阅读 :xhj013::yct001::yct001::yct001:\n\n引用、[站内链接](/post-42-1#0) 和行内 `code` 混排。"
                return ["commentId": index + 1, "floorIndex": index, "markdown": text,
                        "poster": ["name": index == 0 ? "社区用户" : "读者 \(index)"]]
            }
            let post: [String: Any] = ["postId": 42, "title": "长帖滚动测试", "comments": comments, "categoryWord": "技术"]
            guard let data = try? JSONSerialization.data(withJSONObject: ["postData": post]) else {
                client?.urlProtocol(self, didFailWithError: ForumError.invalidResponse)
                return
            }
            let html = "<script id='temp-script'>\(data.base64EncodedString())</script>"
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(html.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let url = request.url, url.path.hasPrefix("/api/notification/") {
            let raw: String
            if url.path.hasSuffix("/markViewed"), request.httpMethod == "POST" { raw = #"{"success":true}"# }
            else if url.path.hasSuffix("/unread-count") { raw = #"{"success":true,"unreadCount":{"all":0}}"# }
            else { raw = #"{"success":true,"data":[{"id":7,"post_id":42,"title":"测试通知：中文 English 😊 :xhj001:","commenter_name":"测试用户","created_at":"2026-12-12T08:00:00Z","viewed":false}]}"# }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(raw.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let url = request.url, url.path.hasPrefix("/api/account/getInfo/") {
            let full = url.lastPathComponent == "8"
            let raw = full ? #"{"detail":{"member_id":8,"member_name":"公开资料测试","rank":3,"roles":[{"display_text":"公开身份"}],"bio":"中文 English 😊 :xhj001: 混排简介","signature_markdown":"**个人网站** [公开链接](https://example.org/)\n:xhj013: 原始签名保留","created_at":"2026-11-16T01:02:03Z","nPost":12,"nComment":34,"coin":56,"stardust":78,"follows":2,"fans":3}}"# : #"{"detail":{"member_id":9,"member_name":"资料未公开"}}"#
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(raw.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        guard let url = request.url, let sticker = ForumSticker.asset(url), url.pathExtension != "mov",
              let resource = Bundle(for: OfflineContentVisualTests.self).url(forResource: sticker.group + "-" + sticker.stem,
                  withExtension: sticker.ext, subdirectory: "ContentAssets"),
              let data = try? Data(contentsOf: resource) else {
            client?.urlProtocol(self, didFailWithError: ForumError.invalidResponse); return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": sticker.ext == "gif" ? "image/gif" : "image/png"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}
