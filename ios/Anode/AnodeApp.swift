import SwiftUI

@main
struct AnodeApp: App {
    @State private var workspace: Workspace

    init() {
        let testDirectory = ProcessInfo.processInfo.arguments.contains("--isolated-ui-state")
            ? URL.temporaryDirectory.appending(path: "anode-ui-\(UUID().uuidString)")
            : URL.applicationSupportDirectory.appending(path: "Anode")
        _workspace = State(initialValue: Workspace(directory: testDirectory))
    }

    var body: some Scene {
        WindowGroup {
            LockGate { AppTabs() }
                .environment(workspace)
                .tint(Color(uiColor: UIColor { traits in
                    traits.userInterfaceStyle == .dark
                        ? UIColor(red: 0.60, green: 0.79, blue: 0.93, alpha: 1)
                        : UIColor(red: 0.18, green: 0.39, blue: 0.49, alpha: 1)
                }))
        }
    }
}

struct AppTabs: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage("anode.shortcut-route") private var shortcutRoute = -1
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            CommunityHome()
                .tabItem { Label("首页", systemImage: "rectangle.stack") }.tag(0)
            NavigationStack { ToolboxView() }
                .tabItem { Label("功能栏", systemImage: "square.grid.2x2") }.tag(1)
            NavigationStack { AccountView() }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(2)
        }
        .id(workspace.generation)
        .onChange(of: shortcutRoute, initial: true) { _, route in
            guard (0...2).contains(route) else { return }
            tab = route
            shortcutRoute = -1
        }
        .onOpenURL { url in
            guard url.scheme == "anode", url.user == nil, url.password == nil, url.port == nil,
                  url.path.isEmpty, url.query == nil, url.fragment == nil else { return }
            if url.host == "tools" { tab = 1 }
            else if url.host == "community" { tab = 0 }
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

    var body: some View {
        List {
            Section("NodeSeek 账号") {
                if workspace.account == nil { Label("访客", systemImage: "person.crop.circle") }
                ForEach(workspace.index.accounts) { account in
                    Button { workspace.select(account.id) } label: {
                        HStack {
                            Text(account.identity.name)
                            Spacer()
                            if workspace.account?.id == account.id { Image(systemName: "checkmark") }
                        }
                    }
                }
                Button("登录或添加账号", systemImage: "plus") { login = true }
                    .accessibilityIdentifier("account.login")
                if workspace.account != nil {
                    Button("切换到访客", systemImage: "person") { workspace.select(nil) }
                    Button("从此设备退出当前账号", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        removing = true
                    }
                }
            }
            Section("社区") {
                if workspace.account != nil {
                    NavigationLink { InboxView() } label: { Label("消息", systemImage: "tray") }
                    NavigationLink { CheckInView() } label: { Label("每日签到", systemImage: "calendar.badge.checkmark") }
                    NavigationLink { ImageKeyView() } label: { Label("图片上传", systemImage: "photo") }
                    if let identity = workspace.account?.identity {
                        NavigationLink { ProfileView(id: identity.memberID) } label: {
                            Label("用户主页", systemImage: "person.text.rectangle")
                        }
                    }
                }
                NavigationLink { LibraryView(history: false) } label: { Label("本地收藏", systemImage: "bookmark") }
                NavigationLink { LibraryView(history: true) } label: { Label("阅读足迹", systemImage: "clock") }
                NavigationLink { DraftsView() } label: {
                    Label("草稿", systemImage: "square.and.pencil")
                }
            }
            Section("数据") {
                NavigationLink { BackupView() } label: { Label("备份与恢复", systemImage: "externaldrive") }
                NavigationLink { ContentFilterView() } label: { Label("内容过滤", systemImage: "line.3.horizontal.decrease") }
                NavigationLink { AppLockSettings() } label: { Label("应用锁", systemImage: "lock.shield") }
            }
        }
        .navigationTitle("我的")
        .sheet(isPresented: $login) { LoginView() }
        .confirmationDialog("从此设备退出当前账号？", isPresented: $removing, titleVisibility: .visible) {
            Button("退出当前账号", role: .destructive) {
                Task {
                    do { try await workspace.removeCurrent() }
                    catch { workspace.failure = error.localizedDescription }
                }
            }
        }
    }
}

struct LibraryView: View {
    @Environment(Workspace.self) private var workspace
    let history: Bool

    var body: some View {
        List {
            if history {
                ForEach(workspace.library.history) { record in
                    NavigationLink {
                        ThreadView(topic: record.topic, startPage: record.page, startFloor: record.floor)
                    } label: { TopicRow(topic: record.topic) }
                }
            } else {
                ForEach(workspace.library.favorites) { topic in
                    NavigationLink { ThreadView(topic: topic) } label: { TopicRow(topic: topic) }
                        .swipeActions { Button("移除", role: .destructive) { workspace.favorite(topic) } }
                }
            }
        }
        .overlay {
            if history ? workspace.library.history.isEmpty : workspace.library.favorites.isEmpty {
                ContentUnavailableView(history ? "暂无阅读足迹" : "暂无本地收藏",
                                       systemImage: history ? "clock" : "bookmark")
            }
        }
        .navigationTitle(history ? "阅读足迹" : "本地收藏")
    }
}
