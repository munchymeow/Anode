import SwiftUI

@main
struct AnodeApp: App {
    @State private var workspace: Workspace
    private let preferences: UserDefaults
    @AppStorage(AppearanceSetting.storageKey) private var appearance = AppearanceSetting.system.rawValue

    init() {
        let isolated = ProcessInfo.processInfo.arguments.contains("--isolated-ui-state")
        preferences = isolated
            ? UserDefaults(suiteName: "org.munchymeow.anode.ios.uitests.\(UUID().uuidString)")!
            : .standard
        _appearance = AppStorage(wrappedValue: AppearanceSetting.system.rawValue, AppearanceSetting.storageKey, store: preferences)
        let testDirectory = isolated
            ? URL.temporaryDirectory.appending(path: "anode-ui-\(UUID().uuidString)")
            : URL.applicationSupportDirectory.appending(path: "Anode")
        let workspace = Workspace(directory: testDirectory)
#if DEBUG
        if isolated, ProcessInfo.processInfo.arguments.contains("--ui-fixture-feed") {
            workspace.updateLibrary { $0.feed = UITestFeedFixture.topics }
        }
#endif
        _workspace = State(initialValue: workspace)
    }

    var body: some Scene {
        WindowGroup {
            LockGate { AppTabs() }
                .environment(workspace)
                .defaultAppStorage(preferences)
                .tint(Palette.accent)
                .preferredColorScheme(AppearanceSetting(rawValue: appearance)?.scheme)
        }
    }
}

#if DEBUG
/// Deterministic feed rows for layout and scroll-position UI tests. These tests
/// exercise navigation state, not the public RSS service.
private enum UITestFeedFixture {
    static let topics: [Topic] = {
        var values: [Topic] = []
        for index in 1...24 {
            let number = Int64(index)
            values.append(Topic(
                id: 9_000_000 + number,
                title: "首页阅读位置测试 \(index) · 中文 English 😊",
                author: "测试用户 \(index)",
                board: "日常",
                excerpt: "这是用于验证详情返回、Tab 切换和前后台恢复时阅读位置保持的固定内容。",
                date: "刚刚",
                replies: number * 3,
                views: number * 127,
                activity: .now.addingTimeInterval(-Double(index * 60))
            ))
        }
        return values
    }()
}
#endif

struct AppTabs: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("anode.shortcut-route") private var shortcutRoute = -1
    @State private var tab = 0
    @State private var board: Board = .all
    @State private var feedRevision = 0
    @State private var compose = false
    @State private var login = false
    @State private var homeScrollPosition = FeedScrollPosition()

    private var selection: Binding<Int> {
        Binding(get: { tab }, set: { value in
            if value == 3 {
                if workspace.account == nil { login = true }
                else { compose = true }
            } else if value == 0 && tab == 0 {
                feedRevision += 1
            } else { tab = value }
        })
    }

    var body: some View {
        TabView(selection: selection) {
            CommunityHome(board: $board, isActive: tab == 0, refreshRevision: feedRevision,
                          scrollPosition: homeScrollPosition)
                .tabItem { Label("首页", systemImage: "rectangle.stack") }.tag(0)
            NavigationStack { SearchView() }
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }.tag(2)
            Color.clear
                .tabItem { Label("发帖", systemImage: "square.and.pencil") }.tag(3)
            NavigationStack { InboxView(isActive: tab == 4) }
                .tabItem { Label("消息", systemImage: "bell") }.tag(4)
                .badge(workspace.inbox.unreadTotal ?? 0)
            NavigationStack { AccountView() }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(1)
        }
        .id(workspace.generation)
        .onChange(of: workspace.generation) { _, _ in homeScrollPosition.reset() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            MarkdownCache.shared.releaseCachedContent()
            let images = workspace.images
            Task {
                await images.releaseCachedImages()
                await PreviewService.shared.releaseCachedMetadata()
            }
        }
        .task(id: "\(workspace.generation)-\(scenePhase == .active)") {
            if scenePhase != .active {
                let background = ReadingCacheBackgroundTask()
                await workspace.flushLibrary()
                background.end()
                return
            }
            guard workspace.account != nil else { return }
            await workspace.inbox.refreshUnread { try await workspace.community.json($0) }
        }
        .sheet(isPresented: $login) { LoginView() }
        .sheet(isPresented: $compose) {
            ComposerView(mode: .new(board.id)) {
                tab = 0
                feedRevision += 1
            }
        }
        .onChange(of: shortcutRoute, initial: true) { _, route in
            guard (0...2).contains(route) else { return }
            tab = route
            shortcutRoute = -1
        }
        .onOpenURL { url in
            guard url.scheme == "anode", url.user == nil, url.password == nil, url.port == nil,
                  url.path.isEmpty, url.query == nil, url.fragment == nil else { return }
            if url.host == "community" { tab = 0 }
            else if url.host == "search" { tab = 2 }
            else if url.host == "account" { tab = 1 }
            else if url.host == "messages" { tab = 4 }
        }
        .alert("Anode", isPresented: Binding(
            get: { workspace.failure != nil },
            set: { if !$0 { workspace.failure = nil } }
        )) {
            Button("好") { workspace.failure = nil }
        } message: { Text(workspace.failure ?? "") }
    }
}

struct AccountView: View {
    @Environment(Workspace.self) private var workspace
    @State private var login = false
    @State private var removing = false
    @State private var showChannels = false

    var body: some View {
        List {
            Section {
                accountHeader
                Button("登录或添加账号", systemImage: "plus.circle") { login = true }
                    .accessibilityIdentifier("account.login")
                if workspace.index.accounts.count > 1 || workspace.account != nil {
                    Menu {
                        ForEach(workspace.index.accounts) { account in
                            Button {
                                Haptics.selection()
                                workspace.select(account.id)
                            } label: {
                                if workspace.account?.id == account.id {
                                    Label(account.identity.name, systemImage: "checkmark")
                                } else {
                                    Text(account.identity.name)
                                }
                            }
                        }
                        Divider()
                        Button("切换到访客", systemImage: "person") { workspace.select(nil) }
                    } label: {
                        Label("切换账号", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                if workspace.account != nil {
                    Button("从此设备退出当前账号", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        removing = true
                    }
                }
            } header: {
                Text("NodeSeek 账号")
            } footer: {
                Text(workspace.account == nil ? "访客可以浏览公开内容，完整阅读和互动需要登录。" : "账号凭据保存在本机钥匙串中。")
            }
            Section("社区") {
                if workspace.account != nil {
                    NavigationLink { CheckInView() } label: { Label("每日签到", systemImage: "calendar.badge.checkmark") }
                    NavigationLink { ImageKeyView() } label: { Label("图片上传", systemImage: "photo.badge.plus") }
                    if let identity = workspace.account?.identity {
                        NavigationLink { ProfileView(id: identity.memberID) } label: {
                            Label("我的主页", systemImage: "person.text.rectangle")
                        }
                    }
                }
                NavigationLink { LibraryView(history: false) } label: {
                    Label("本地收藏", systemImage: "bookmark")
                }
                NavigationLink { LibraryView(history: true) } label: {
                    Label("阅读足迹", systemImage: "clock.arrow.circlepath")
                }
                NavigationLink { DraftsView() } label: {
                    Label("草稿", systemImage: "square.and.pencil")
                }
            }
            Section("设置") {
                Button { showChannels = true } label: { Label("管理频道", systemImage: "slider.horizontal.3") }
                    .accessibilityIdentifier("account.channels")
                NavigationLink { AppearanceSettings() } label: { Label("外观", systemImage: "circle.lefthalf.filled") }
                NavigationLink { ContentFilterView() } label: { Label("内容过滤", systemImage: "line.3.horizontal.decrease") }
                NavigationLink { AppLockSettings() } label: { Label("应用锁", systemImage: "lock.shield") }
                NavigationLink { BackupView() } label: { Label("导入 Android 备份", systemImage: "square.and.arrow.down") }
            }
        }
        .navigationTitle("我的")
        .sheet(isPresented: $login) { LoginView() }
        .sheet(isPresented: $showChannels) {
            ChannelSettings(boards: workspace.library.boards ?? Array(Board.defaults.dropFirst()))
        }
        .confirmationDialog("从此设备退出当前账号？", isPresented: $removing, titleVisibility: .visible) {
            Button("退出当前账号", role: .destructive) {
                Task {
                    do { try await workspace.removeCurrent() }
                    catch { workspace.failure = error.localizedDescription }
                }
            }
        }
    }

    @ViewBuilder private var accountHeader: some View {
        if let account = workspace.account {
            NavigationLink { ProfileView(id: account.identity.memberID) } label: {
                HStack(spacing: Space.s) {
                    UserAvatar(name: account.identity.name, path: "/avatar/\(account.identity.memberID).png", size: 54)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(account.identity.name)
                            .font(AnodeFont.pageTitle)
                            .foregroundStyle(Palette.text)
                        Text("Member #\(account.identity.memberID)")
                            .font(AnodeFont.metadata.monospacedDigit())
                            .foregroundStyle(Palette.secondaryText)
                        Text("已登录")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Palette.success)
                    }
                }
                .padding(.vertical, Space.xs)
            }
        } else {
            HStack(spacing: Space.s) {
                Image(systemName: "person.crop.circle.dashed")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(Palette.tertiaryText)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("访客模式").font(AnodeFont.pageTitle)
                    Text("登录后同步头像、消息和站点收藏。").font(AnodeFont.secondary).foregroundStyle(Palette.secondaryText)
                }
            }
            .padding(.vertical, Space.xs)
        }
    }
}

struct LibraryView: View {
    @Environment(Workspace.self) private var workspace
    let history: Bool

    var body: some View {
        Group {
            if history {
                if workspace.library.history.isEmpty {
                    EmptyState(title: "暂无阅读足迹", systemImage: "clock.arrow.circlepath",
                               message: "打开帖子后会自动记住最后阅读位置。")
                } else {
                    List(workspace.library.history) { record in
                        NavigationLink {
                            ThreadView(topic: record.topic, startPage: record.page, startFloor: record.floor)
                        } label: {
                            PostRow(topic: record.topic)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: 0, trailing: Space.page))
                    }
                    .listStyle(.plain)
                }
            } else {
                if workspace.library.favorites.isEmpty {
                    EmptyState(title: "暂无本地收藏", systemImage: "bookmark",
                               message: "在首页或帖子页保存帖子，离线也能找到阅读位置。")
                } else {
                    List(workspace.library.favorites) { topic in
                        NavigationLink { ThreadView(topic: topic) } label: { PostRow(topic: topic, saved: true) }
                            .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: 0, trailing: Space.page))
                            .swipeActions {
                                Button("移除", role: .destructive) {
                                    workspace.favorite(topic)
                                    Haptics.success()
                                }
                            }
                    }
                    .listStyle(.plain)
                }
            }
        }
        .contentMargins(.bottom, Space.xl, for: .scrollContent)
        .navigationTitle(history ? "阅读足迹" : "本地收藏")
        .toolbar(.hidden, for: .tabBar)
    }
}

/// Finish exactly once, even if iOS expires a slow disk write before the queue drains.
@MainActor
private final class ReadingCacheBackgroundTask {
    private var token = UIBackgroundTaskIdentifier.invalid

    init() {
        token = UIApplication.shared.beginBackgroundTask(withName: "Save reading cache") { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard token != .invalid else { return }
        let current = token
        token = .invalid
        UIApplication.shared.endBackgroundTask(current)
    }
}
