import SwiftUI
import WidgetKit

struct CommunityHome: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selected: Topic?

    var body: some View {
        if sizeClass == .regular {
            NavigationSplitView {
                FeedView(onSelect: { selected = $0 })
            } detail: {
                NavigationStack {
                    if let selected { ThreadView(topic: selected).id(selected.id) }
                    else { ContentUnavailableView("选择帖子", systemImage: "doc.text") }
                }
            }
        } else {
            NavigationStack { FeedView() }
        }
    }
}

struct TopicRow: View {
    let topic: Topic

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if topic.pinned {
                Label("置顶", systemImage: "pin.fill").font(.caption).foregroundStyle(.tint)
            }
            Text(topic.title).font(.headline)
            if !topic.excerpt.isEmpty {
                Text(topic.excerpt).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            ViewThatFits(in: .horizontal) {
                HStack { metadata }
                VStack(alignment: .leading) { metadata }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var metadata: some View {
        if !topic.board.isEmpty { Text(topic.board).foregroundStyle(.tint) }
        if !topic.author.isEmpty { Text(topic.author) }
        if let replies = topic.replies { Label("\(replies)", systemImage: "bubble") }
    }
}

private struct FeedRequest: Equatable {
    let board: Board
    let sort: FeedSort
    let term: String
    let users: Bool
}

struct FeedView: View {
    @Environment(Workspace.self) private var workspace
    var onSelect: ((Topic) -> Void)?
    @State private var topics: [Topic] = []
    @State private var board: Board = .all
    @State private var sort: FeedSort = .replyTime
    @State private var search = ""
    @State private var submitted = ""
    @State private var users = false
    @State private var members: [ForumIdentity] = []
    @State private var page = 1
    @State private var more = false
    @State private var rss = false
    @State private var busy = false
    @State private var error: String?
    @State private var requestID = UUID()
    @State private var showChannels = false
    @State private var compose = false
    @State private var login = false

    private var request: FeedRequest { FeedRequest(board: board, sort: sort, term: submitted, users: users) }
    private var allBoards: [Board] { workspace.library.boards ?? Array(Board.defaults.dropFirst()) }
    private var visibleBoards: [Board] {
        [.all] + allBoards.filter { !(workspace.library.hiddenBoards ?? []).contains($0.id) }
    }

    var body: some View {
        List {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").font(.subheadline)
                    Button("重试") { Task { await load(reset: true) } }
                }
            }
            if rss { Text("访客 RSS").font(.footnote).foregroundStyle(.secondary) }
            if !submitted.isEmpty {
                Picker("搜索范围", selection: $users) {
                    Text("帖子").tag(false)
                    Text("用户").tag(true)
                }.pickerStyle(.segmented)
            }
            ForEach(members, id: \.memberID) { member in
                NavigationLink { ProfileView(id: member.memberID) } label: { Label(member.name, systemImage: "person") }
            }
            ForEach(topics.filter { !workspace.isMuted($0.title + "\n" + $0.excerpt) }) { topic in
                if let onSelect {
                    Button { onSelect(topic) } label: { TopicRow(topic: topic) }.buttonStyle(.plain)
                } else {
                    NavigationLink { ThreadView(topic: topic) } label: { TopicRow(topic: topic) }
                }
            }
            if more { Button("下一页") { Task { await load(reset: false) } }.disabled(busy) }
            if busy { ProgressView() }
            if topics.isEmpty && members.isEmpty && !busy && error == nil {
                ContentUnavailableView(submitted.isEmpty ? "暂无帖子" : "没有搜索结果", systemImage: "text.magnifyingglass")
            }
        }
        .navigationTitle("Anode")
        .searchable(text: $search, prompt: "搜索帖子或用户")
        .onSubmit(of: .search) { submitted = search.trimmingCharacters(in: .whitespacesAndNewlines) }
        .onChange(of: search) { _, value in if value.isEmpty { submitted = "" } }
        .refreshable { await load(reset: true) }
        .task(id: request) { await load(reset: true) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("排序", selection: $sort) {
                        ForEach(FeedSort.allCases) { Text($0.name).tag($0) }
                    }
                    Picker("频道", selection: $board) {
                        ForEach(visibleBoards) { Text($0.name).tag($0) }
                    }
                    Button("管理频道", systemImage: "slider.horizontal.3") { showChannels = true }
                } label: { Label(board.name, systemImage: "line.3.horizontal.decrease") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("发帖", systemImage: "square.and.pencil") {
                    if workspace.account == nil { login = true }
                    else { compose = true }
                }
            }
        }
        .sheet(isPresented: $showChannels) {
            ChannelSettings(boards: allBoards)
                .onDisappear {
                    if !visibleBoards.contains(board) { board = .all }
                }
        }
        .sheet(isPresented: $login) { LoginView() }
        .sheet(isPresented: $compose) {
            ComposerView(mode: .new(board.id)) {
                Task { await load(reset: true) }
            }
        }
    }

    private func load(reset: Bool) async {
        if !reset && (busy || !more) { return }
        let id = UUID()
        requestID = id
        let generation = workspace.generation
        let input = request
        let next = reset ? 1 : page + 1
        let isHome = input.board == .all && input.sort == .replyTime && input.term.isEmpty
        if reset {
            topics = isHome ? (workspace.library.feed ?? []) : []
            members = []
            more = false
            rss = false
        }
        busy = true
        error = nil
        defer { if requestID == id { busy = false } }
        do {
            let client = workspace.community
            if input.users && !input.term.isEmpty {
                let bytes = try await client.transport.findMembers(input.term)
                let response = try JSONDecoder().decode(JSONValue.self, from: bytes)
                if response["success"].flag == false { throw ForumError.rejected }
                guard !Task.isCancelled, requestID == id, workspace.generation == generation else { return }
                var seen = Set<Int64>()
                members = response["memberList"].values.compactMap { item in
                    guard let id = ForumParser.memberID(item), seen.insert(id).inserted else { return nil }
                    return ForumIdentity(memberID: id, name: ForumParser.memberName(item))
                }
                return
            }
            let result = if input.term.isEmpty {
                try await client.feed(board: input.board, sort: input.sort, page: next, guest: workspace.account == nil)
            } else {
                try await client.search(input.term, page: next)
            }
            guard !Task.isCancelled, requestID == id, workspace.generation == generation else { return }
            if reset { topics = result.topics }
            else {
                let current = Set(topics.map(\.id))
                topics += result.topics.filter { !current.contains($0.id) }
            }
            page = next
            more = result.more
            rss = result.rss
            if isHome && reset {
                WidgetSnapshot.save(WidgetSnapshot(count: result.topics.count, updated: .now), kind: WidgetSnapshot.forumKind)
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.forumKind)
            }
            if !result.boards.isEmpty || isHome && reset {
                workspace.updateLibrary { library in
                    if isHome && reset { library.feed = result.topics }
                    if !result.boards.isEmpty {
                        let existing = library.boards ?? Array(Board.defaults.dropFirst())
                        let known = Set(existing.map(\.id))
                        library.boards = existing + result.boards.filter { !known.contains($0.id) }
                    }
                }
            }
        } catch is CancellationError {
        } catch {
            if requestID == id && workspace.generation == generation { self.error = error.localizedDescription }
        }
    }
}

struct ChannelSettings: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    var boards: [Board]

    var body: some View {
        NavigationStack {
            List {
                ForEach(workspace.library.boards ?? boards) { board in
                    Toggle(board.name, isOn: Binding(
                        get: { !(workspace.library.hiddenBoards ?? []).contains(board.id) },
                        set: { shown in
                            workspace.updateLibrary {
                                var hidden = $0.hiddenBoards ?? []
                                if shown { hidden.remove(board.id) } else { hidden.insert(board.id) }
                                $0.hiddenBoards = hidden
                            }
                        }
                    ))
                }
                .onMove { from, to in
                    workspace.updateLibrary {
                        var order = $0.boards ?? boards
                        order.move(fromOffsets: from, toOffset: to)
                        $0.boards = order
                    }
                }
            }
            .navigationTitle("频道管理")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}
