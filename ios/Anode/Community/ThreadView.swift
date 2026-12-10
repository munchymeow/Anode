import SwiftUI

struct ThreadView: View {
    @Environment(Workspace.self) private var workspace
    let topic: Topic
    var startPage = 1
    var startFloor: Int64?
    @State private var loaded: ThreadPage?
    @State private var error: String?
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

    private var saved: Bool { workspace.library.favorites.contains { $0.id == topic.id } }

    var body: some View {
        ScrollViewReader { reader in
            List {
                Section {
                    Text(loaded?.topic.title ?? topic.title).font(.title2.bold())
                    if let error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote) }
                    if workspace.library.savedPages?[topic.id] != nil, error != nil && loaded != nil {
                        Label("本地收藏快照", systemImage: "internaldrive").font(.caption).foregroundStyle(.secondary)
                    }
                    if loaded == nil && !topic.excerpt.isEmpty { Text(topic.excerpt).foregroundStyle(.secondary) }
                    if loading { ProgressView() }
                }
                if let loaded {
                    ForEach(visibleFloors(loaded)) { floor in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                if let id = floor.authorID {
                                    NavigationLink {
                                        ProfileView(id: id)
                                    } label: { Text(floor.author).font(.subheadline.weight(.semibold)) }
                                    .buttonStyle(.plain).foregroundStyle(.tint)
                                } else {
                                    Text(floor.author).font(.subheadline.weight(.semibold))
                                }
                                Spacer()
                                Button("#\(floor.index)") {
                                    workspace.remember(loaded, floor: floor.index)
                                }
                                .buttonStyle(.borderless)
                                .font(.caption.monospacedDigit())
                                .accessibilityLabel("记住第 \(floor.index) 楼")
                            }
                            if !floor.date.isEmpty { Text(floor.date).font(.caption).foregroundStyle(.secondary) }
                            MarkdownBody(markdown: floor.markdown)
                        }
                        .padding(.vertical, 8)
                        .id(floor.index)
                        .contextMenu {
                            if floor.authorID != nil && floor.authorID == workspace.account?.identity.memberID && (floor.index == 0 || floor.id > 0) {
                                Button("编辑", systemImage: "pencil") {
                                    editor = floor.index == 0
                                        ? .editTopic(loaded.topic, floor.markdown, loaded.rank)
                                        : .editReply(topic.id, floor.id, floor.markdown)
                                }
                            }
                            if workspace.account != nil, floor.id > 0 {
                                Button("点赞", systemImage: "hand.thumbsup") {
                                    selectedReaction = Reaction(floor: floor, segment: "upvote", title: "点赞")
                                }.disabled(reactionBusy)
                                Button("加鸡腿", systemImage: "gift") {
                                    selectedReaction = Reaction(floor: floor, segment: "like", title: "加鸡腿")
                                }.disabled(reactionBusy)
                                Button("反对", systemImage: "hand.thumbsdown") {
                                    selectedReaction = Reaction(floor: floor, segment: "dislike", title: "反对")
                                }.disabled(reactionBusy)
                            }
                            if !loaded.locked {
                                Button("回复此楼", systemImage: "arrowshape.turn.up.left") {
                                    if workspace.account == nil { login = true }
                                    else { editor = .reply(topic.id, "@\(floor.author) ") }
                                }
                            }
                        }
                    }
                    Section {
                        HStack {
                            Button("上一页") { Task { await load(loaded.page - 1) } }
                                .disabled(loaded.page <= 1 || loading)
                            Spacer()
                            Button("\(loaded.page) / \(loaded.pages)") {
                                targetPage = loaded.page
                                targetFloor = ""
                                jump = true
                            }.monospacedDigit()
                            Spacer()
                            Button("下一页") { Task { await load(loaded.page + 1) } }
                                .disabled(loaded.page >= loaded.pages || loading)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Link("在网站打开", destination: topic.webURL)
            }
            .onChange(of: scrollToFloor) { _, floor in
                if let floor {
                    withAnimation { reader.scrollTo(floor, anchor: .top) }
                    scrollToFloor = nil
                }
            }
        }
        .navigationTitle("帖子")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(startPage, floor: startFloor) }
        .refreshable { await load(loaded?.page ?? startPage) }
        .safeAreaInset(edge: .bottom) {
            if let loaded, !loaded.locked {
                Button {
                    if workspace.account == nil { login = true } else { editor = .reply(topic.id, "") }
                } label: {
                    Label("写回复", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(.bar)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(saved ? "移除本地收藏" : "保存到本地收藏", systemImage: saved ? "bookmark.slash" : "bookmark") {
                        workspace.favorite(loaded?.topic ?? topic, page: loaded)
                    }
                    if let collected, workspace.account != nil {
                        Button(collected ? "取消站点收藏" : "添加站点收藏", systemImage: "star") {
                            Task { await collection(!collected) }
                        }.disabled(changingCollection)
                    }
                    Toggle("只看楼主", isOn: $onlyAuthor).disabled(loaded?.authorID == nil)
                    Toggle("倒序", isOn: $reversed)
                    ShareLink(item: topic.webURL)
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
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("前往") {
                            jump = false
                            Task { await load(targetPage, floor: Int64(targetFloor)) }
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func visibleFloors(_ page: ThreadPage) -> [Floor] {
        let visible = page.floors.filter { !workspace.isMuted($0.markdown) }
        var result = onlyAuthor ? visible.filter { $0.authorID == page.authorID } : visible
        if reversed { result.reverse() }
        return result
    }

    private func load(_ page: Int, floor: Int64? = nil) async {
        guard !loading else { return }
        let generation = workspace.generation
        loading = true
        error = nil
        if loaded == nil, let saved = workspace.library.savedPages?[topic.id] {
            loaded = saved
            scrollToFloor = floor ?? saved.floors.first?.index
        }
        defer { loading = false }
        do {
            let result = try await workspace.community.thread(topic.id, page: page)
            guard !Task.isCancelled, generation == workspace.generation else { return }
            loaded = result
            collected = result.collected
            workspace.remember(result, floor: floor)
            scrollToFloor = floor ?? result.floors.first?.index
        } catch is CancellationError {
        } catch {
            guard generation == workspace.generation else { return }
            self.error = error.localizedDescription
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
    @State private var viewing: Photo?
    @State private var vote: PollPlayback?

    private struct Photo: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private struct Block: Identifiable {
        let id: Int
        let code: Bool
        let text: String
    }

    private var blocks: [Block] {
        let lines = markdown.components(separatedBy: .newlines)
        var code = false
        var result: [Block] = []
        var current: [String] = []
        for line in lines {
            if line.hasPrefix("```") {
                if !current.isEmpty {
                    result.append(Block(id: result.count, code: code, text: current.joined(separator: "\n")))
                    current = []
                }
                code.toggle()
            } else { current.append(line) }
        }
        if !current.isEmpty {
            result.append(Block(id: result.count, code: code, text: current.joined(separator: "\n")))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks) { block in
                if block.code {
                    ScrollView(.horizontal) {
                        Text(block.text).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding(10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                } else {
                    ForEach(Array(block.text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                        if let url = imageURL(line) {
                            Button("查看图片", systemImage: "photo") { viewing = Photo(url: url) }
                                .buttonStyle(.bordered)
                        } else if !line.isEmpty {
                            Text((try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnly)))
                                 ?? AttributedString(line))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .sheet(item: $viewing) { ForumImageView(url: $0.url) }
        .sheet(item: $vote) { PollView(poll: $0) }
        .environment(\.openURL, OpenURLAction { url in
            if let poll = PollPlayback(url) {
                vote = poll
                return .handled
            }
            return ["https", "http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
    }

    private func imageURL(_ line: String) -> URL? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("!["), trimmed.hasSuffix(")"), let start = trimmed.range(of: "](") else { return nil }
        let rawURL = String(trimmed[start.upperBound..<trimmed.index(before: trimmed.endIndex)])
        guard let url = URL(string: rawURL, relativeTo: ForumURL.home)?.absoluteURL, url.scheme == "https" else { return nil }
        return url
    }

}
