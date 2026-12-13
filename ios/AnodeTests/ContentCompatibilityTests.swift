import SwiftUI
import XCTest
@testable import Anode

@MainActor
final class LiveContentTests: XCTestCase {
    /// Reads the server twice with fresh stores. No markViewed call and no message text in attachments.
    func testExistingReadNoticeWithFreshStores() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_SIGNED_CONTENT"] == "1")
        var expected: Int64?
        for _ in 0..<2 {
            let workspace = Workspace()
            _ = try XCTUnwrap(workspace.account)
            let inbox = workspace.inbox
            for tab in InboxTab.allCases {
                await inbox.load(tab, viewer: workspace.account?.identity.memberID) { try await workspace.community.json($0) }
                let page = inbox.page(tab)
                XCTAssertNil(page.error)
                XCTAssertNotNil(page.loadedAt)
                guard tab == .replies else { continue }
                let read = page.notices.filter(\.read).compactMap(\.serverID)
                if expected == nil { expected = read.first }
                guard let expected else { throw XCTSkip("No previously read reply available") }
                XCTAssertTrue(read.contains(expected))
            }
        }
    }

    func testSignedFeedRankAndOrdinaryThread() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_SIGNED_CONTENT"] == "1")
        let workspace = Workspace()
        _ = try XCTUnwrap(workspace.account)
        let community = workspace.community
        var topics = [Topic]()
        for page in 1...3 {
            let feed = try await community.feed(board: .all, sort: .replyTime, page: page, guest: false)
            XCTAssertFalse(feed.rss)
            topics += feed.topics
            if topics.contains(where: { ($0.requiredRank ?? 0) >= 4 }) || !feed.more { break }
        }
        let ordinary = try XCTUnwrap(topics.first { !$0.pinned && $0.requiredRank == nil && ($0.replies ?? 0) >= 5 })
        let content = try await community.thread(ordinary.id, page: 1)
        XCTAssertEqual(content.topic.id, ordinary.id)
        XCTAssertFalse(content.floors.isEmpty)
        guard let topic = topics.filter({ $0.readingRequirement != nil }).max(by: {
            ($0.requiredRank ?? 0) < ($1.requiredRank ?? 0)
        }) else { throw XCTSkip("No ranked topic in sampled public feed") }
        let rank = try XCTUnwrap(topic.requiredRank)
        let hint = try XCTUnwrap(topic.readingRequirementDescription)
        do {
            let page = try await community.thread(topic.id, page: 1)
            XCTAssertEqual(page.topic.id, topic.id)
            print("DEVICE_RANK", rank, "readable")
        } catch let error as PostAccessError {
            XCTAssertFalse(ThreadFailure.message(error, topic: topic).isEmpty)
            print("DEVICE_RANK", rank, "explicit denial")
        } catch ForumError.http(404) {
            XCTAssertTrue(ThreadFailure.message(ForumError.http(404), topic: topic).contains(hint))
            print("DEVICE_RANK", rank, "404 with hint")
        }
    }

    func testSignedInStickersAndProfile() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_SIGNED_CONTENT"] == "1",
                          "Use only on a device with an existing login")
        let workspace = Workspace()
        _ = try XCTUnwrap(workspace.account, "A signed-in account is required")
        let community = workspace.community
        let response = try await community.json("/api/account/getInfo/51198", query: [.init(name: "readme", value: "1")])
        _ = try PublicProfile(response, expected: 51198)
        for replies in [false, true] {
            let value = try await community.json(replies ? "/api/content/list-comments" : "/api/content/list-discussions",
                query: [.init(name: "uid", value: "51198"), .init(name: "page", value: "1")])
            let page = try ProfileActivity.parse(value, replies: replies, page: 1)
            XCTAssertFalse(page.items.isEmpty)
        }
        for code in ["xhj001","xhj013","ac01","yct001","emoji00"] {
            let item = try XCTUnwrap(ForumSticker.lookup[code])
            let image = try await workspace.images.image(item.preview, maxPixel: 96)
            XCTAssertGreaterThan(image.size.width, 0)
            if code == "yct001" { XCTAssertGreaterThan(image.images?.count ?? 0, 1) }
            if let url = item.motion {
                let movie = try await workspace.images.image(url, maxPixel: 96)
                XCTAssertGreaterThan(movie.images?.count ?? 0, 1)
            }
        }
        try await capture(workspace, name: "device-stickers")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let content = VStack {
            if let topic = workspace.library.feed?.first {
                LinkPreviewCard(url: topic.webURL, compact: false).padding()
            }
            StickerPicker { _ in XCTFail("The read-only probe should not insert into a real draft") }
        }.environment(workspace)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: content)
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(3))
        let shot = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: shot)
        attachment.name = "device-catalog"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPublicMetadataOnDemand() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_PREVIEW_PROBE"] == "1",
                          "Requires public DNS and internet access")
        let url = try XCTUnwrap(URL(string: "https://github.com/swiftlang/swift"))
        let data = try await PreviewService.shared.metadata(for: url)
        XCTAssertTrue(data.title?.lowercased().contains("swift") == true)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await capture(Workspace(directory: folder), name: "preview-github", includeStickers: false)
    }

    func testReadingLayout() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await capture(Workspace(directory: folder), name: "reading", includeStickers: false)
    }

    private func capture(_ workspace: Workspace, name: String, includeStickers: Bool = true) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let sample = includeStickers ? "小黄鸡 :xhj001::xhj013: 中文与 English 😊\n洋葱头 :yct001: AC 娘 :ac01: Fluent :emoji00:" : "中文与 English 😊  ·  :unknown99:"
        let doc = """
        ## 论坛内容预览
        \(sample)

        > [#3](/post-825927-1#3) 引用与 **加粗**，~删除线~ 和 \u{60}:xhj001:\u{60}

        https://github.com/swiftlang/swift

        [作者保留的链接](https://www.nodeseek.com/space/51198) 与长网址
        https://example.org/\(String(repeating: "longPath", count: 30))
        """
        for dark in [false, true] {
            let width = scene.coordinateSpace.bounds.width
            let root = ScrollView {
                MarkdownBody(markdown: doc).padding()
            }
            .environment(workspace)
            .environment(\.dynamicTypeSize, dark ? .accessibility1 : .large)
            .transformEnvironment(\.colorScheme) { $0 = dark ? .dark : .light }
            let host = UIHostingController(rootView: root)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = host
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertLessThanOrEqual(host.sizeThatFits(in: window.bounds.size).width, width + 1)
            let shot = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: shot)
            attachment.name = name + (dark ? "-dark" : "-light")
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

final class ContentCompatibilityTests: XCTestCase {
    func testCatalogAndMixedStickers() throws {
        XCTAssertEqual(ForumSticker.lookup.count, 252)
        XCTAssertEqual(ForumSticker.lookup["xhj013"]?.ext, "gif")
        XCTAssertEqual(ForumSticker.lookup["xhj001"]?.ext, "png")
        for item in ForumSticker.catalog { XCTAssertEqual(ForumSticker.asset(item.preview), item) }
        let text = MarkdownInline.attributed("A😊中:xhj001::xhj013::yct001::ac2055::emoji48::unknown00: \u{60}:ac01:\u{60}")
        var found = [String](), other = ""
        for piece in ForumSticker.pieces(text) {
            switch piece {
            case .text(let raw): other += String(raw.characters)
            case .sticker(let item,_): found.append(item.id)
            }
        }
        XCTAssertEqual(found, ["xhj001","xhj013","yct001","ac2055","emoji48"])
        XCTAssertTrue(other.contains(":unknown00:"))
        XCTAssertTrue(other.contains(":ac01:"))
    }

    func testImagesHTMLAndCode() {
        let sample = #"前<img class="sticker" src="/static/image/sticker/xhj/013.gif">![图](https://example.org/1.png)后"#
        XCTAssertEqual(MarkdownParser.parse(sample), [.paragraph("前:xhj013:"), .image(alt: "图", url: "https://example.org/1.png"), .paragraph("后")])
        let code = "\u{60}https://example.org/ @user #3\u{60}"
        XCTAssertTrue(MarkdownInline.attributed(code).runs.compactMap(\.link).isEmpty)
        XCTAssertEqual(MarkdownParser.parse("\u{60}![alt](https://example.org/a.png)\u{60}").count, 1)
        let markup = InlineContent.expand(#"<b>原文</b><br><a href="/space/7">成员</a>"#)
        XCTAssertEqual(markup, [.paragraph("**原文**\n[成员](https://www.nodeseek.com/space/7)")])
        XCTAssertEqual(String(MarkdownInline.attributed("A &amp; B").characters), "A & B")
        XCTAssertFalse(MarkdownInline.attributed("[投票](nsapp://vote?id=8)").runs.compactMap(\.link).isEmpty)
    }

    func testForumAndExternalRoutes() throws {
        func route(_ raw: String) -> ContentRoute? {
            ContentLinks.webURL(raw).flatMap { ContentLinks.route($0, current: 4) }
        }
        XCTAssertEqual(route("/post-825927-1#3"), .post(825927, 1, 3))
        XCTAssertEqual(route("#22"), .post(4,3,22))
        XCTAssertEqual(route("https://nodeseek.com/post-30?page=2&floor=12"), .post(30,2,12))
        XCTAssertEqual(route("/space/51198#/comments"), .profile(51198))
        XCTAssertEqual(route("/categories/daily"), .channel("daily"))
        XCTAssertEqual(route("/search?q=中文"), .search("中文",false))
        XCTAssertEqual(route("/jump?to=https%3A%2F%2Fwww.nodeseek.com%2Fspace%2F9"), .profile(9))
        XCTAssertNil(route("javascript:alert(1)"))
        XCTAssertNil(route("file:///etc/hosts"))
        XCTAssertNil(route("https://www.nodeseek.com@invalid.com/"))
        let links = MarkdownInline.attributed("[帖子](/post-42-2#13) @用户 #1").runs.compactMap(\.link)
        XCTAssertEqual(links.compactMap { ContentLinks.route($0, current: 55) },
                       [.post(42,2,13), .search("用户",true), .post(55,1,1)])
        for host in ["x.com/i/status/123","youtu.be/a","github.com/a","reddit.com/r/a","t.me/a",
                     "discord.com","bilibili.com","xiaohongshu.com","www.nodeseek.com.example.org/space/7"] {
            let url = try XCTUnwrap(URL(string: "https://" + host))
            XCTAssertEqual(ContentLinks.route(url), .web(url))
        }
    }

    @MainActor
    func testPreviewPolicyAndMetadata() throws {
        for address in ["::1","::ffff:127.0.0.1","10.1.1.2","192.168.0.1","169.254.1.1","127.0.0.1","fc00::1","fe80::a"] {
            XCTAssertFalse(PreviewNetwork.isPublicIP(address))
        }
        for raw in ["https://localhost","http://github.com","https://my.lan","https://www.nodeseek.com/","https://192.168.1.1/a"] {
            XCTAssertFalse(PreviewNetwork.allowed(try XCTUnwrap(URL(string: raw))))
        }
        let url = try XCTUnwrap(LinkPreviewCard.standalone("https://github.com/swiftlang/swift"))
        XCTAssertNil(LinkPreviewCard.standalone("[保留](https://github.com/)"))
        XCTAssertNil(LinkPreviewCard.standalone("https://example.org\nhttps://example.net"))
        let meta = try PageMetadata.parse(#"<title>old</title><meta property="og:title" content="Repo"><meta property="og:image" content="/cover.jpg"><script>evil()</script>"#, base: url)
        XCTAssertEqual(meta.title, "Repo")
        XCTAssertEqual(meta.cover?.absoluteString,"https://github.com/cover.jpg")
        let bare = try PageMetadata.parse(#"<title>M</title><meta property="og:image" content="https://unrelated.example/img.png">"#, base: url)
        XCTAssertNil(bare.cover)
        XCTAssertNil(bare.summary)
    }

    func testProfileAndActivities() throws {
        let short: JSONValue = .object(["detail": .object(["member_name": .string("A"), "created_at_str": .string("506days ago")])])
        let empty = try PublicProfile(short, expected: 8)
        XCTAssertNil(empty.bio)
        XCTAssertEqual(empty.joined, "506 天前")
        XCTAssertTrue(empty.counts.isEmpty)
        let signature = String(repeating: "中文:xhj001: A😊", count: 80)
        let full: JSONValue = .object(["detail": .object(["member_id": .integer(8), "member_name": .string("A"),
            "signature_markdown": .string(signature), "nPost": .integer(0), "roles": .array([.object(["display_text": .string("公开")])])])])
        let value = try PublicProfile(full, expected: 8)
        XCTAssertEqual(value.signature, signature)
        XCTAssertEqual(value.roles, ["公开"])
        XCTAssertEqual(value.counts.first?.1, 0)
        XCTAssertThrowsError(try PublicProfile(full, expected: 99))
        let comments: JSONValue = .object(["data": .object(["hasNext": .bool(true), "comments": .array([
            .object(["post_id": .integer(8), "floor_id": .integer(17), "title": .string("测试"),
                     "text": .string(#"<p>混排<img src="/static/image/sticker/xhj/001.png"></p>"#)])])])])
        let page = try ProfileActivity.parse(comments, replies: true, page: 1)
        XCTAssertTrue(page.more)
        XCTAssertEqual(page.items.first?.floor,17)
        XCTAssertTrue(page.items.first?.topic.excerpt.contains(":xhj001:") == true)
        XCTAssertThrowsError(try ProfileActivity.parse(.null, replies: false, page: 1))
    }

    func testPreviewCacheCoalescingConcurrencyCancellationAndFailure() async throws {
        actor Tracker {
            var active = 0, maxActive = 0, requests = 0
            func fetch(_ url: URL) async throws -> PageMetadata {
                active += 1
                requests += 1
                maxActive = max(maxActive, active)
                defer { active -= 1 }
                try await Task.sleep(for: .milliseconds(100))
                if url.path == "/failed" { throw ForumError.noConnection }
                return PageMetadata(title: url.path)
            }
        }
        let tracker = Tracker()
        let service = PreviewService { try await tracker.fetch($0) }
        let url = URL(string: "https://example.org/a")!
        let a = Task { try await service.metadata(for: url) }
        let b = Task { try await service.metadata(for: url) }
        try await Task.sleep(for: .milliseconds(35))
        a.cancel()
        do { _ = try await a.value; XCTFail() } catch is CancellationError {}
        _ = try await b.value
        _ = try await service.metadata(for: url)
        let requests = await tracker.requests
        XCTAssertEqual(requests, 1)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0...6 {
                group.addTask { _ = try await service.metadata(for: url.appending(path: String(i))) }
            }
            try await group.waitForAll()
        }
        let peak = await tracker.maxActive
        XCTAssertEqual(peak, 3)
        do { _ = try await service.metadata(for: URL(string:"https://example.org/failed")!); XCTFail() }
        catch ForumError.noConnection {}
    }
}
