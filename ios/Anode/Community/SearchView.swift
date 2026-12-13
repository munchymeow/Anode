import SwiftUI

private struct SearchRequest: Equatable {
    let term: String
    let users: Bool
    let submission: UUID
}

struct SearchView: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage("anode.recent-searches") private var recentSearchStorage = ""
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var submitted = ""
    @State private var users = false
    @State private var submission = UUID()
    @State private var topics: [Topic] = []
    @State private var members: [ForumIdentity] = []
    @State private var page = 1
    @State private var more = false
    @State private var busy = false
    @State private var error: String?
    @State private var failedPage = 1
    @State private var requestID = UUID()
    @State private var displayedRequest: SearchRequest?
    @State private var paginationTask: Task<Void, Never>?

    init(initial: String = "", membersOnly: Bool = false) {
        _search = State(initialValue: initial)
        _submitted = State(initialValue: initial)
        _users = State(initialValue: membersOnly)
    }

    private var request: SearchRequest { SearchRequest(term: submitted, users: users, submission: submission) }
    private var recentSearches: [String] { recentSearchStorage.split(separator: "\n").map(String.init) }

    var body: some View {
        List {
            if submitted.isEmpty {
                recentSearchesSection
            } else {
                results
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, 96, for: .scrollContent)
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Palette.secondaryText)
                    TextField("搜索帖子或用户", text: $search)
                        .font(AnodeFont.secondary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searching)
                        .accessibilityLabel("搜索帖子或用户")
                        .accessibilityIdentifier("search.input")
                        .onSubmit(submitSearch)
                    if !search.isEmpty {
                        Button {
                            search = ""
                            submitted = ""
                            submission = UUID()
                        } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.tertiaryText) }
                            .accessibilityLabel("清除搜索关键词")
                            .accessibilityIdentifier("search.clear")
                    }
                }
                .padding(.horizontal, Space.s)
                .frame(minHeight: 44)
                .background(Palette.secondaryBackground, in: Capsule())
                HStack(spacing: Space.s) {
                    Picker("搜索范围", selection: $users) {
                        Text("帖子").tag(false)
                        Text("用户").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if searching {
                        Button("完成") { searching = false }
                            .font(AnodeFont.secondary)
                            .accessibilityLabel("收起搜索键盘")
                            .accessibilityIdentifier("search.dismiss-keyboard")
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.xs)
            .background(.bar)
        }
        .refreshable { await load(reset: true) }
        .task(id: request) {
            // Returning from a profile, thread or another tab keeps the loaded pages.
            if displayedRequest != request { await load(reset: true) }
        }
        .scrollDismissesKeyboard(.interactively)
        .onDisappear { searching = false; paginationTask?.cancel() }
    }

    @ViewBuilder private var recentSearchesSection: some View {
        if recentSearches.isEmpty {
            EmptyState(title: "搜索社区", systemImage: "magnifyingglass", message: "输入关键词查找帖子，或切换到用户搜索。")
                .listRowSeparator(.hidden)
        } else {
            Section {
                ForEach(recentSearches, id: \.self) { term in
                    Button {
                        search = term
                        submitSearch()
                    } label: {
                        Label(term, systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(Palette.text)
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) {
                            recentSearchStorage = recentSearches.filter { $0 != term }.joined(separator: "\n")
                        }
                    }
                }
            } header: {
                HStack {
                    Text("最近搜索")
                    Spacer()
                    Button("清除") { recentSearchStorage = "" }
                        .textCase(nil)
                        .accessibilityLabel("清除搜索历史")
                }
            }
        }
    }

    @ViewBuilder private var results: some View {
        let visibleTopics = workspace.mutedTerms.isEmpty ? topics : topics.filter { !workspace.isMuted($0.title + "\n" + $0.excerpt) }
        let paginationIDs = Set(visibleTopics.suffix(5).map(\.id))
        if let error {
            ErrorState(message: error) { Task { await load(reset: failedPage == 1) } }
                .listRowSeparator(.hidden)
        }
        if users {
            ForEach(members, id: \.memberID) { member in
                NavigationLink { ProfileView(id: member.memberID) } label: {
                    HStack(spacing: Space.s) {
                        UserAvatar(name: member.name, path: "/avatar/\(member.memberID).png", size: 34)
                        Text(member.name).font(AnodeFont.rowTitle)
                    }
                    .padding(.vertical, Space.xxs)
                }
                .accessibilityIdentifier("search.member.\(member.memberID)")
            }
        } else {
            ForEach(visibleTopics) { topic in
                let isTail = paginationIDs.contains(topic.id)
                TopicListRow(topic: topic)
                    .onAppear {
                        if isTail && more && !busy && error == nil {
                            loadNextPage()
                        }
                    }
            }
        }
        if busy {
            LoadingState(title: users ? "正在搜索用户" : "正在搜索帖子")
                .listRowSeparator(.hidden)
        } else if error == nil && (users ? members.isEmpty : visibleTopics.isEmpty) {
            EmptyState(title: !users && !topics.isEmpty ? "搜索结果已被过滤" : "没有搜索结果",
                       systemImage: "text.magnifyingglass",
                       message: more ? "可以加载更多结果，或换个关键词。" : "换个关键词试试，或检查内容过滤设置。")
                .listRowSeparator(.hidden)
        }
        if more && !busy {
            Button("加载更多结果") { loadNextPage() }
                .font(AnodeFont.secondary)
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
        }
    }

    private func submitSearch() {
        let term = search.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        submitted = term
        submission = UUID()
        guard !term.isEmpty else { return }
        searching = false
        let previous = recentSearches.filter { $0.localizedCaseInsensitiveCompare(term) != .orderedSame }
        recentSearchStorage = ([term] + previous).prefix(8).joined(separator: "\n")
    }

    private func loadNextPage() {
        guard paginationTask == nil, !busy, more else { return }
        let expected = request
        paginationTask = Task {
            defer { paginationTask = nil }
            guard !Task.isCancelled, request == expected else { return }
            await load(reset: false)
        }
    }

    private func load(reset: Bool) async {
        guard !Task.isCancelled else { return }
        if reset { paginationTask?.cancel() }
        if !reset && (busy || !more) { return }
        let id = UUID()
        requestID = id
        let input = request
        let generation = workspace.generation
        let next = reset ? 1 : page + 1
        failedPage = next
        if reset && displayedRequest != input {
            displayedRequest = nil
            topics = []
            members = []
            more = false
        }
        error = nil
        busy = !input.term.isEmpty
        defer { if requestID == id { busy = false } }
        guard !input.term.isEmpty else { return }
        do {
            let client = workspace.community
            if input.users {
                let matches = try await CommunityParsing.shared.members(client.transport.findMembers(input.term))
                guard !Task.isCancelled, requestID == id, request == input, workspace.generation == generation else { return }
                if members != matches { members = matches }
            } else {
                let result = try await client.search(input.term, page: next)
                guard !Task.isCancelled, requestID == id, request == input, workspace.generation == generation else { return }
                if reset {
                    if topics != result.topics { topics = result.topics }
                } else {
                    var current = Set(topics.map(\.id))
                    topics += result.topics.filter { current.insert($0.id).inserted }
                }
                page = next
                more = result.more
            }
            displayedRequest = input
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, requestID == id, request == input, workspace.generation == generation {
                self.error = error.localizedDescription
            }
        }
    }
}
