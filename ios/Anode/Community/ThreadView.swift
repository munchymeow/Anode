import SwiftUI

extension ThreadPage {
    /// Reloading the same page must not initiate a second, animated scroll.
    func scrollTarget(previousPage: Int?, requested: Int64?) -> Int64? {
        if let requested { return requested }
        guard let previousPage, previousPage != page else { return nil }
        return floors.first?.index
    }
}

struct ThreadView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let topic: Topic
    var startPage = 1
    var startFloor: Int64?
    @State private var loaded: ThreadPage?
    @State private var warmupID: UUID?
    @State private var preparedTarget: Int64?
    @State private var error: String?
    @State private var accessFailure: PostAccessError?
    @State private var onlyAuthor = false
    @State private var reversed = false
    @State private var editor: ComposeMode?
    @State private var login = false
    @State private var loading = false
    @State private var collected: Bool?
    @State private var changingCollection = false
    @State private var selectedReaction: Reaction?
    @State private var reactionBusy = false

    private struct Reaction {
        let floor: Floor
        let segment: String
        let title: String
    }
    @State private var jump = false
    @State private var targetPage = 1
    @State private var targetFloor = ""
    @State private var scrollToFloor: Int64?

    private var saved: Bool { workspace.favoriteIDs.contains(topic.id) }

    private var canReply: Bool { workspace.account != nil && loaded?.locked != true }

    private var replyTitle: String {
        if loaded?.locked == true { return "帖子已锁定" }
        if loaded == nil && error != nil { return "暂时无法回复" }
        return workspace.account == nil ? "登录后回复" : "写回复…"
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header
                    if let error { feedback(error) }
                    if let loaded {
                        let floors = visibleFloors(loaded)
                        ForEach(floors) { floor in
                            VStack(alignment: .leading, spacing: 0) {
                                FloorRow(floor: floor, isMain: floor.index == 0, ownerID: loaded.authorID,
                                         canReply: canReply, canReact: workspace.account != nil && floor.id > 0,
                                         actions: actions(for: floor, in: loaded, reader: reader))
                                Divider().padding(.leading, Space.page)
                            }
                            .id(floor.index)
                        }
                        if floors.isEmpty && !loading {
                            EmptyState(title: "没有可显示的楼层", systemImage: "text.bubble",
                                       message: onlyAuthor ? "关闭「只看楼主」查看全部回复。" : nil)
                                .padding(.vertical, Space.xl)
                        }
                        PageFooter(page: loaded.page, pages: loaded.pages, busy: loading) { target in
                            Task { await load(target) }
                        }
                    } else if loading {
                        LoadingState(title: "正在加载帖子")
                    }
                    Button { UIApplication.shared.open(topic.webURL) } label: {
                        Label("在网站打开", systemImage: "safari").font(AnodeFont.footnote)
                    }
                    .padding(.horizontal, Space.page)
                    .padding(.bottom, Space.l)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: scrollToFloor) { _, floor in
                if let floor {
                    withAnimation(Motion.content(reduceMotion)) { reader.scrollTo(floor, anchor: .top) }
                    scrollToFloor = nil
                }
            }
        }
        .background(Palette.background)
        .navigationTitle(loaded?.topic.board.isEmpty == false ? loaded?.topic.board ?? "帖子" : "帖子")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(sizeClass == .regular ? .visible : .hidden, for: .tabBar)
        .task { if loaded == nil { await load(startFloor.map(ContentLinks.page(for:)) ?? startPage, floor: startFloor) } }
        .contentLinks(topic: topic.id, participants: loaded?.floors ?? []) { page, floor in
            if page == loaded?.page {
                if let floor { scrollToFloor = floor }
            } else { Task { await load(page, floor: floor) } }
        }
        .task(id: warmupID, priority: .utility) {
            guard warmupID != nil, let loaded else { return }
            try? await MarkdownCache.shared.prepareFloors(loaded.floors, firstPass: false, target: preparedTarget)
        }
        .refreshable { await load(loaded?.page ?? startPage) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ThreadActionBar(replyTitle: replyTitle, replyEnabled: loaded != nil && loaded?.locked != true, saved: saved,
                            collected: collected, page: loaded?.page ?? 1, pages: loaded?.pages ?? 1,
                            shareURL: topic.webURL,
                            reply: { beginReply("") },
                            toggleSaved: { workspace.favorite(loaded?.topic ?? topic, page: loaded); Haptics.success() },
                            toggleCollected: { if let collected { Task { await collection(!collected) } } },
                            pickPage: { targetPage = loaded?.page ?? 1; targetFloor = ""; jump = true })
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(saved ? "移除本地收藏" : "保存到本地收藏", systemImage: saved ? "bookmark.slash" : "bookmark") {
                        workspace.favorite(loaded?.topic ?? topic, page: loaded)
                    }
                    if let collected, workspace.account != nil {
                        Button(collected ? "取消站点收藏" : "添加站点收藏", systemImage: collected ? "star.slash" : "star") {
                            Task { await collection(!collected) }
                        }.disabled(changingCollection)
                    }
                    Divider()
                    Toggle("只看楼主", isOn: $onlyAuthor).disabled(loaded?.authorID == nil)
                    Toggle("倒序", isOn: $reversed)
                    Divider()
                    ShareLink(item: topic.webURL) { Label("分享", systemImage: "square.and.arrow.up") }
                    Button("复制链接", systemImage: "link") { UIPasteboard.general.url = topic.webURL }
                } label: { Label("帖子操作", systemImage: "ellipsis.circle") }
            }
        }
        .sheet(item: $editor) { mode in
            ComposerView(mode: mode) { Task { await load(loaded?.page ?? 1) } }
        }
        .sheet(isPresented: $login) { LoginView() }
        .confirmationDialog("确认执行楼层操作？", isPresented: Binding(
            get: { selectedReaction != nil }, set: { if !$0 { selectedReaction = nil } }),
            titleVisibility: .visible, presenting: selectedReaction) { action in
                Button(action.title + " #\(action.floor.index)") { Task { await react(action) } }
            }
        .sheet(isPresented: $jump) {
            NavigationStack {
                Form {
                    Stepper("前往第 \(targetPage) 页", value: $targetPage, in: 1...max(1, loaded?.pages ?? 1))
                    TextField("页中楼层（选填）", text: $targetFloor).keyboardType(.numberPad)
                }
                .navigationTitle("跳转")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { jump = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("前往") {
                            jump = false
                            Task { await load(targetPage, floor: Int64(targetFloor)) }
                        }
                    }
                }
            }
            .presentationDetents([.height(240)])
        }
    }

    private var header: some View {
        let current = loaded?.topic ?? topic
        return ThreadHeader(title: current.title, board: current.board, views: loaded?.views ?? topic.views,
                            collections: loaded?.collections, replies: topic.replies,
                            pinned: topic.pinned, locked: loaded?.locked == true,
                            requiredRank: accessFailure?.requiredRank ?? current.requiredRank ?? topic.requiredRank)
    }

    @ViewBuilder
    private func feedback(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ErrorState(message: message) { Task { await load(startPage, floor: startFloor) } }
            if (workspace.account == nil || accessFailure == .signInRequired) && loaded == nil {
                Text("请登录 NodeSeek 并完成站点验证，阅读权限以当前账号为准。")
                    .font(AnodeFont.footnote).foregroundStyle(Palette.secondaryText)
                Button("登录", systemImage: "person.crop.circle.badge.checkmark") { login = true }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("thread.login")
            }
            if workspace.library.savedPages?[topic.id] != nil, loaded != nil {
                Label("正在显示本地收藏的快照", systemImage: "internaldrive").font(AnodeFont.metadata).foregroundStyle(Palette.secondaryText)
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.s)
    }

    private func beginReply(_ prefix: String) {
        if workspace.account == nil { login = true }
        else if loaded != nil && loaded?.locked != true { editor = .reply(topic.id, prefix) }
    }

    private func actions(for floor: Floor, in page: ThreadPage, reader: ScrollViewProxy) -> FloorActions {
        var result = FloorActions()
        result.react = { segment in
            let titles = ["upvote": "点赞", "like": "加鸡腿", "dislike": "反对"]
            selectedReaction = Reaction(floor: floor, segment: segment, title: titles[segment] ?? segment)
        }
        result.reply = { beginReply(floor.index == 0 ? "" : "@\(floor.author) #\(floor.index) ") }
        if floor.authorID != nil, floor.authorID == workspace.account?.identity.memberID, floor.index == 0 || floor.id > 0 {
            result.edit = {
                editor = floor.index == 0
                    ? .editTopic(page.topic, floor.markdown, page.rank)
                    : .editReply(topic.id, floor.id, floor.markdown)
            }
        }
        result.remember = {
            workspace.remember(page, floor: floor.index)
            Haptics.success()
        }
        result.jump = { target in
            guard page.floors.contains(where: { $0.index == target }) else {
                let number = ContentLinks.page(for: target)
                guard number != page.page, number <= page.pages else { return false }
                Task { await load(number, floor: target) }
                return true
            }
            withAnimation(Motion.content(reduceMotion)) { reader.scrollTo(target, anchor: .top) }
            return true
        }
        result.copy = { UIPasteboard.general.string = floor.markdown }
        return result
    }

    private func visibleFloors(_ page: ThreadPage) -> [Floor] {
        let terms = workspace.mutedTerms
        guard onlyAuthor || reversed || !terms.isEmpty else { return page.floors }
        var result = page.floors.filter { floor in
            (!onlyAuthor || floor.authorID == page.authorID) &&
                !terms.contains(where: { floor.markdown.localizedCaseInsensitiveContains($0) })
        }
        if reversed { result.reverse() }
        return result
    }

    private func load(_ page: Int, floor: Int64? = nil) async {
        guard !loading else { return }
        let previousPage = loaded?.page
        let generation = workspace.generation
        loading = true
        error = nil
        accessFailure = nil
        if loaded == nil, let saved = workspace.library.savedPages?[topic.id] {
            loaded = saved
            scrollToFloor = floor
        }
        defer { loading = false }
        do {
            let result = try await workspace.community.thread(topic.id, page: page, target: floor)
            guard !Task.isCancelled, generation == workspace.generation else { return }
            loaded = result
            preparedTarget = floor
            warmupID = UUID()
            collected = result.collected
            workspace.remember(result, floor: floor)
            scrollToFloor = result.scrollTarget(previousPage: previousPage, requested: floor)
        } catch is CancellationError {
        } catch {
            guard generation == workspace.generation else { return }
            accessFailure = error as? PostAccessError
            self.error = ThreadFailure.message(error, topic: loaded?.topic ?? topic)
        }
    }

    private func react(_ action: Reaction) async {
        guard !reactionBusy else { return }
        reactionBusy = true
        defer { reactionBusy = false }
        do {
            try await workspace.community.write("/api/statistics/\(action.segment)",
                                                ["commentId": .integer(action.floor.id), "action": .string("add")],
                                                referer: "/post-\(topic.id)-1")
            await load(loaded?.page ?? 1, floor: action.floor.index)
        } catch { self.error = error.localizedDescription }
    }

    private func collection(_ next: Bool) async {
        changingCollection = true
        defer { changingCollection = false }
        do {
            try await workspace.community.write("/api/statistics/collection",
                                                ["postId": .integer(topic.id), "action": .string(next ? "add" : "remove")],
                                                referer: "/post-\(topic.id)-1")
            collected = next
        } catch { self.error = error.localizedDescription }
    }
}

struct MarkdownBody: View {
    let markdown: String
    var font: Font = AnodeFont.body
    var lineSpacing: CGFloat = Leading.reading
    @State private var viewing: GalleryRequest?

    var body: some View {
        let document = MarkdownCache.shared.document(for: markdown)
        let gallery = document.gallery
        MarkdownBlocksView(blocks: document.blocks, font: font, lineSpacing: lineSpacing, gallery: gallery) { tapped in
            viewing = GalleryRequest(urls: gallery.isEmpty ? [tapped] : gallery, start: tapped)
        }
        .fullScreenCover(item: $viewing) { ForumImageView(urls: $0.urls, start: $0.start) }
    }

    nonisolated static func imageURLs(in blocks: [MarkdownBlock]) -> [URL] {
        blocks.flatMap { block -> [URL] in
            switch block {
            case .image(_, let address): return MarkdownBlocksView.imageURL(address).map { [$0] } ?? []
            case .quote(let inner), .details(_, let inner): return imageURLs(in: inner)
            case .tabs(let tabs): return tabs.flatMap { imageURLs(in: $0.blocks) }
            case .list(_, _, let items): return items.flatMap { imageURLs(in: $0.blocks) }
            default: return []
            }
        }
    }
}

struct GalleryRequest: Identifiable {
    let urls: [URL]
    let start: URL
    var id: URL { start }
}
