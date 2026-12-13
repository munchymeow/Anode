import SwiftUI

struct ProfileView: View {
    @Environment(Workspace.self) private var workspace
    let id: Int64
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var member: PublicProfile?
    @State private var section = ProfileSection.about
    @State private var refresh = 0
    @State private var avatar: GalleryRequest?
    @State private var error: String?
    @State private var updating = false
    @State private var request: UUID?
    @State private var loadedContext: ProfileContext?

    private struct ProfileContext: Equatable {
        let id: Int64
        let session: UUID
    }
    private var context: ProfileContext { ProfileContext(id: id, session: workspace.generation) }
    private var name: String { loadedContext == context ? member?.name ?? "" : "" }
    private var isFollowing: Bool { member?.followed ?? false }
    private var avatarURL: URL { member?.avatar ?? ForumURL.home.appending(path: "avatar/\(id).png") }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                if let error {
                    ErrorState(message: error) { Task { await load() } }
                        .padding(.horizontal, Space.page)
                }
                if let member, loadedContext == context {
                    profileHeader.padding(.horizontal, Space.page)
                    if let bio = member.bio {
                        ForumText(MarkdownInline.attributed(bio)).font(AnodeFont.body)
                            .foregroundStyle(Palette.secondaryText).textSelection(.enabled)
                            .padding(.horizontal, Space.page)
                    }
                    if !member.counts.isEmpty { statStrip.padding(.horizontal, Space.page) }
                    actions.padding(.horizontal, Space.page)
                    Picker("公开资料与动态", selection: $section) {
                        ForEach(ProfileSection.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("profile.sections")
                    .padding(.horizontal, Space.page)
                    if section == .about {
                        VStack(alignment: .leading, spacing: Space.s) {
                            if let joined = member.joined {
                                Label("加入时间：\(joined)", systemImage: "calendar").font(AnodeFont.footnote).textSelection(.enabled)
                            }
                            if let signature = member.signature, signature != member.bio {
                                SectionHeader(title: "个性签名")
                                MarkdownBody(markdown: signature)
                            }
                            if let readme = member.readme, readme != member.signature {
                                SectionHeader(title: "个人介绍")
                                MarkdownBody(markdown: readme)
                            }
                            Button {
                                UIApplication.shared.open(ForumURL.home.appending(path: "space/\(id)"))
                            } label: {
                                Label("在网站查看完整动态", systemImage: "safari").font(AnodeFont.secondary)
                            }
                        }.padding(.horizontal, Space.page)
                    } else {
                        ProfileActivityList(id: id, replies: section == .comments, refresh: refresh,
                                            total: section == .comments ? member.replyCount : member.topicCount)
                            .id(section).padding(.horizontal, Space.page)
                    }
                    Color.clear.frame(height: Space.xl)
                } else if error == nil {
                    LoadingState(title: "正在加载用户资料").padding(.top, Space.xxl)
                }
            }
        }
        .background(Palette.background)
        .contentLinks(profile: id)
        .navigationTitle(name.isEmpty ? "用户主页" : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task(id: context) {
            if loadedContext != context || member == nil { await load() }
        }
        .refreshable { await load(); refresh += 1 }
        .onDisappear { request = nil }
        .fullScreenCover(item: $avatar) { ForumImageView(urls: $0.urls, start: $0.start) }
    }

    private var profileHeader: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Button {
                let url = avatarURL
                avatar = GalleryRequest(urls: [url], start: url)
            } label: {
                RemoteImage(url: avatarURL, maxPixel: 300, offersRetry: false) {
                    UserAvatar(name: name, path: nil, size: 72)
                } failure: {
                    UserAvatar(name: name, path: nil, size: 72)
                }
                .scaledToFill().frame(width: 72, height: 72).clipShape(Circle())
            }.accessibilityLabel("预览头像")
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(name.isEmpty ? "用户 \(id)" : name)
                    .font(AnodeFont.largeTitle)
                    .foregroundStyle(Palette.text)
                    .textSelection(.enabled)
                Text("Member #\(String(id))")
                    .font(AnodeFont.metadata.monospacedDigit())
                    .foregroundStyle(Palette.tertiaryText)
                    .contextMenu { Button("复制 UID") { UIPasteboard.general.string = String(id) } }
                if let rank = member?.rank { UserBadge(title: "Lv. \(rank)") }
                ForEach(Array((member?.roles ?? []).enumerated()), id: \.offset) { _, role in UserBadge(title: role) }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, Space.s)
    }

    private var statStrip: some View {
        let count = member?.counts.count ?? 0
        let columns = typeSize.isAccessibilitySize ? 2 : (count == 4 ? 4 : min(3, max(1, count)))
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: columns), spacing: Space.s) {
            ForEach(member?.counts ?? [], id: \.0) { title, value in stat(title, value: value) }
        }
        .padding(.vertical, Space.s)
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
    }

    private func stat(_ title: String, value: Int64) -> some View {
        VStack(spacing: Space.xxs) {
            Text(CountFormat.short(value))
                .font(AnodeFont.secondary.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.text)
            Text(title)
                .font(AnodeFont.metadata)
                .foregroundStyle(Palette.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var actions: some View {
        if let viewer = workspace.account?.identity.memberID, viewer != id {
            HStack(spacing: Space.s) {
                Button {
                    Task { await follow(!isFollowing) }
                } label: {
                    Label(member?.followed == nil ? "关注状态未知" : (isFollowing ? "取消关注" : "关注"),
                          systemImage: isFollowing ? "person.badge.minus" : "person.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(updating || member?.followed == nil)
                NavigationLink {
                    ConversationView(peer: id, name: name)
                } label: {
                    Label("私信", systemImage: "envelope").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func load() async {
        let current = context
        let stamp = UUID()
        request = stamp
        if loadedContext != current {
            member = nil
            avatar = nil
            updating = false
            section = .about
        }
        loadedContext = current
        error = nil
        defer { if request == stamp { request = nil } }
        do {
            guard current.id > 0 else { throw ForumError.invalidInput }
            // signature=1 is self-only on Android; this screen always requests public fields.
            let response = try await workspace.community.json("/api/account/getInfo/\(current.id)", query: [.init(name: "readme", value: "1")])
            try Task.checkCancellation()
            let value = try await PublicProfile.prepared(response, expected: current.id)
            try Task.checkCancellation()
            guard request == stamp, context == current else { return }
            member = value
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, request == stamp, context == current else { return }
            self.error = error.localizedDescription
        }
    }

    private func follow(_ enable: Bool) async {
        guard !updating, loadedContext == context, member?.followed != nil,
              let viewer = workspace.account?.identity.memberID, viewer != id else { return }
        let current = context
        updating = true
        defer { if context == current { updating = false } }
        do {
            try await workspace.community.write(enable ? "/api/fans/add" : "/api/fans/del",
                                                ["followed_member_id": .integer(id)])
            try Task.checkCancellation()
            guard context == current else { return }
            await load()
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, context == current else { return }
            self.error = error.localizedDescription
        }
    }
}

struct PrivateMessage: Identifiable, Sendable {
    let id: String
    let serverID: Int64?
    let sender: Int64?
    let recipient: Int64?
    let senderName: String
    let recipientName: String
    let date: String
    let body: String
    let markdown: Bool
    var read: Bool

    static func parse(_ model: JSONValue, index: Int, system: Bool) -> Self {
        func first(_ keys: [String]) -> String { keys.compactMap { model[$0].string }.first ?? "" }
        func number(_ keys: [String]) -> Int64? { keys.compactMap { model[$0].integer }.first }
        let id = number(["id", "msg_id", "message_id", "mid", "pm_id", "notice_id"])
        let senderName = first(["sender_name", "senderName", "from_name", "fromName"])
        let text = first(["content", "message", "msg", "text", "body", "notice"])
        let title = first(["title", "subject"])
        var body = text.isEmpty ? title : (!title.isEmpty && !text.contains(title) ? title + "\n" + text : text)
        let link = first(["link", "url", "target_url", "targetUrl"])
        let post = number(["post_id", "postId"]) ?? 0
        let floor = number(["floor_id", "floorId", "floor"])
        let target = ContentLinks.webURL(link) ?? (post > 0 ? ContentLinks.webURL("/post-\(post)-1" + (floor.map { "#\($0)" } ?? "")) : nil)
        if let target, !body.contains(target.absoluteString), link.isEmpty || !body.contains(link) {
            body += "\n\(target.absoluteString)"
        }
        let isSystem = system || ["is_system", "isSystem", "sys", "system"].contains { model[$0].flag == true }
        return Self(id: id.map(String.init) ?? "local-\(index)", serverID: id,
                    sender: isSystem ? nil : number(["sender_id", "senderId", "from_id", "fromId", "from"]),
                    recipient: number(["receiver_id", "receiverId", "to_id", "toId", "to"]),
                    senderName: senderName.isEmpty && isSystem ? "系统通知" : senderName,
                    recipientName: first(["receiver_name", "receiverName", "to_name", "toName"]),
                    date: first(["created_at", "createdAt", "time", "created", "created_at_str"]),
                    body: body,
                    markdown: ["is_markdown", "isMarkdown", "markdown"].contains { model[$0].flag == true },
                    read: ["viewed", "is_viewed", "isViewed", "read", "is_read"].contains { model[$0].flag == true })
    }

    @concurrent static func conversation(_ response: JSONValue) async throws -> [Self] {
        try Task.checkCancellation()
        try InboxResponse.validate(response)
        return list(response).sorted { $0.date < $1.date }
    }

    static func list(_ response: JSONValue) -> [Self] {
        let direct = response["msgArray"].values
        let system = ["sysArray", "systemArray", "system_array", "sys_array", "systemMessages", "system_messages"]
            .map { response[$0].values }.first { !$0.isEmpty } ?? []
        let regular = direct.isEmpty && system.isEmpty ? response["data"].values : direct
        let combined = regular.enumerated().map { parse($0.element, index: $0.offset, system: false) }
            + system.enumerated().map { parse($0.element, index: regular.count + $0.offset, system: true) }
        var seen = Set<String>()
        return combined.filter { seen.insert($0.id).inserted }
    }
}

struct InboxView: View {
    @Environment(Workspace.self) private var workspace
    var isActive = true
    @State private var tab = InboxTab.replies
    @State private var login = false

    private var page: InboxState.Page { workspace.inbox.page(tab) }
    private var notices: [InboxNotice] { page.notices }

    var body: some View {
        Group {
            if workspace.account == nil {
                VStack(spacing: Space.m) {
                    EmptyState(title: "登录后查看消息", systemImage: "bell",
                               message: "查看回复、提及和私信，继续社区对话。")
                    Button("登录 NodeSeek") { login = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("inbox.login")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    Picker("消息类别", selection: $tab) {
                        ForEach(InboxTab.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("inbox.categories")
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.xs)
                    .background(Palette.background)
                    Divider()
                    if page.isEmpty {
                        ScrollView {
                            Group {
                                if page.busy {
                                    LoadingState(title: "正在加载消息")
                                } else if let error = page.error {
                                    ErrorState(message: error) { Task { await load(tab, force: true) } }
                                } else {
                                    EmptyState(title: "暂无\(tab.title)", systemImage: emptyIcon, message: emptyMessage)
                                        .accessibilityIdentifier("inbox.empty")
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(Space.page)
                        }
                        .refreshable { await load(tab, force: true) }
                    } else { content }
                }
            }
        }
        .background(Palette.background)
        .contentLinks()
        .navigationTitle("消息")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $login) { LoginView() }
        .task(id: "\(workspace.generation)-\(tab.rawValue)-\(isActive)") {
            guard isActive, workspace.account != nil else { return }
            await load(tab)
        }
    }

    @ViewBuilder private var content: some View {
        List {
            if let error = page.error {
                ErrorState(message: error) { Task { await load(tab, force: true) } }
                    .listRowSeparator(.hidden)
            }
            if tab == .messages {
                messageThreads
            } else {
                noticeRows
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, Space.xl, for: .scrollContent)
        .accessibilityIdentifier("inbox.list.\(tab.rawValue)")
        .refreshable { await load(tab, force: true) }
    }

    @ViewBuilder private var messageThreads: some View {
        ForEach(page.threads) { thread in
            NavigationLink {
                if thread.id > 0 { ConversationView(peer: thread.id, name: thread.name) }
                else { SystemNoticeList(messages: thread.systemMessages) }
            } label: {
                ConversationSummaryRow(name: thread.name, memberID: thread.id > 0 ? thread.id : nil,
                                       preview: thread.first.body, date: thread.first.date,
                                       unread: thread.unread, system: thread.id == 0)
            }
        }
    }

    @ViewBuilder private var noticeRows: some View {
        ForEach(notices) { notice in
            let selected = tab
            if let postID = notice.postID {
                NavigationLink {
                    ThreadView(topic: Topic(id: postID, title: notice.title), startFloor: notice.floor)
                        .task {
                            if !notice.read, let id = notice.serverID { await mark(id, selected: selected) }
                        }
                } label: {
                    NoticeSummaryRow(title: notice.title, detail: notice.author, date: notice.date, unread: !notice.read)
                }
                .accessibilityIdentifier("inbox.notice.\(notice.id)")
                .accessibilityValue(notice.read ? "已读" : "未读")
                .swipeActions {
                    if let id = notice.serverID, !notice.read {
                        Button("标为已读", systemImage: "checkmark.circle") { Task { await mark(id, selected: selected) } }
                            .tint(Palette.accent)
                    }
                }
            } else {
                NoticeSummaryRow(title: notice.title, detail: notice.author, date: notice.date, unread: !notice.read)
            }
        }
    }

    private var emptyIcon: String {
        switch tab {
        case .replies: "text.bubble"
        case .mentions: "at"
        case .messages: "envelope"
        }
    }

    private var emptyMessage: String {
        switch tab {
        case .replies: "有人回复你的帖子时会出现在这里。"
        case .mentions: "帖子里提到你时会出现在这里。"
        case .messages: "私信消息会显示在这里。"
        }
    }

    private func load(_ selected: InboxTab, force: Bool = false) async {
        guard workspace.account != nil else { return }
        let community = workspace.community
        let generation = workspace.generation
        await workspace.inbox.load(selected, force: force, viewer: workspace.account?.identity.memberID) { try await community.json($0) }
        guard !Task.isCancelled, generation == workspace.generation else { return }
        await workspace.inbox.refreshUnread(force: force) { try await community.json($0) }
    }

    private func mark(_ id: Int64, selected: InboxTab) async {
        let community = workspace.community
        await workspace.inbox.markRead(selected, ids: [id], write: { path, body in
            try await community.write(path, body)
        }, fetch: { try await community.json($0) })
    }
}

private struct ConversationSummaryRow: View {
    let name: String
    let memberID: Int64?
    let preview: String
    let date: String
    let unread: Bool
    var system = false

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            if system {
                Image(systemName: "bell.badge")
                    .font(.title3)
                    .foregroundStyle(Palette.accent)
                    .frame(width: 38, height: 38)
                    .background(Palette.accent.opacity(0.1), in: Circle())
            } else {
                UserAvatar(name: name, path: memberID.map { "/avatar/\($0).png" }, size: 38)
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.xs) {
                    Text(name).font(AnodeFont.rowTitle).lineLimit(1)
                    if unread {
                        Circle().fill(Palette.accent).frame(width: 7, height: 7)
                            .accessibilityLabel("未读")
                    }
                    Spacer(minLength: Space.xxs)
                    Text(displayDate).font(AnodeFont.metadata).foregroundStyle(Palette.tertiaryText)
                }
                ForumText(preview.replacingOccurrences(of: "\n", with: " "))
                    .font(AnodeFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, Space.xs)
        .accessibilityElement(children: .combine)
    }

    private var displayDate: String {
        ForumDate.parse(date).map { ForumDate.display($0) } ?? date
    }
}

private struct NoticeSummaryRow: View {
    let title: String
    let detail: String
    let date: String
    let unread: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            Image(systemName: "bubble.left.and.bubble.right")
                .foregroundStyle(unread ? Palette.accent : Palette.tertiaryText)
                .frame(width: 34, height: 34)
                .background(Palette.secondaryBackground, in: Circle())
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.xs) {
                    ForumText(title).font(AnodeFont.rowTitle).lineLimit(2)
                    if unread {
                        Circle().fill(Palette.accent).frame(width: 7, height: 7)
                            .accessibilityLabel("未读")
                    }
                }
                if !detail.isEmpty {
                    Text(detail).font(AnodeFont.metadata).foregroundStyle(Palette.secondaryText)
                }
                if !date.isEmpty {
                    Text(ForumDate.parse(date).map { ForumDate.display($0) } ?? date)
                        .font(AnodeFont.metadata).foregroundStyle(Palette.tertiaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.xs)
        .accessibilityElement(children: .combine)
    }
}

private struct SystemNoticeList: View {
    @Environment(Workspace.self) private var workspace
    let messages: [PrivateMessage]
    var body: some View {
        List(messages) { MessageRow(message: $0) }
            .listStyle(.plain)
            .contentLinks()
            .navigationTitle("系统通知")
            .toolbar(.hidden, for: .tabBar)
            .task {
                let community = workspace.community
                await workspace.inbox.markRead(.messages, ids: messages.filter { !$0.read }.compactMap(\.serverID),
                    write: { try await community.write($0, $1) }, fetch: { try await community.json($0) })
            }
    }
}

private struct MessageRow: View {
    let message: PrivateMessage
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Label(message.senderName.isEmpty ? "系统通知" : message.senderName, systemImage: "bell")
                    .font(AnodeFont.secondary.weight(.semibold))
                Spacer()
                if !message.date.isEmpty {
                    Text(ForumDate.parse(message.date).map { ForumDate.display($0) } ?? message.date)
                        .font(AnodeFont.metadata).foregroundStyle(Palette.tertiaryText)
                }
            }
            if message.markdown { MarkdownBody(markdown: message.body, font: AnodeFont.secondary) }
            else { ForumText(MarkdownInline.attributed(message.body)).font(AnodeFont.secondary).textSelection(.enabled) }
        }
        .padding(.vertical, Space.xs)
    }
}

struct ConversationView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let peer: Int64
    let name: String
    @State private var messages: [PrivateMessage] = []
    @State private var requestID: UUID?
    @State private var bodyText = ""
    @State private var error: String?
    @State private var sending = false
    @State private var markdown = false

    private var viewer: Int64? { workspace.account?.identity.memberID }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Space.s) {
                    if let error {
                        ErrorState(message: error) { Task { await load() } }
                    }
                    if messages.isEmpty && error == nil {
                        EmptyState(title: "还没有私信", systemImage: "bubble.left",
                                   message: "发送第一条消息开始对话。")
                            .padding(.top, Space.xxl)
                    }
                    ForEach(messages) { message in
                        ConversationMessageRow(message: message, isMine: message.sender == viewer)
                            .id(message.id)
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.s)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { _, _ in
                guard let id = messages.last?.id else { return }
                withAnimation(Motion.content(reduceMotion)) { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
        .background(Palette.background)
        .contentLinks()
        .navigationTitle(name.isEmpty ? "私信" : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task { await load() }
        .onDisappear { requestID = nil }
        .refreshable { await load() }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: Space.xs) {
            Button {
                markdown.toggle()
                Haptics.selection()
            } label: {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .frame(width: 34, height: 34)
                    .background(markdown ? Palette.accent.opacity(0.14) : Color.clear, in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(markdown ? Palette.accent : Palette.secondaryText)
            .accessibilityLabel(markdown ? "关闭 Markdown" : "使用 Markdown")
            .accessibilityAddTraits(markdown ? .isSelected : [])
            TextField("发送私信", text: $bodyText, axis: .vertical)
                .font(AnodeFont.body)
                .lineLimit(1...5)
                .padding(.horizontal, Space.s)
                .padding(.vertical, 8)
                .background(Palette.secondaryBackground, in: RoundedRectangle(cornerRadius: Radius.input))
            Button { Task { await send() } } label: {
                if sending { ProgressView().controlSize(.small).frame(width: 34, height: 34) }
                else { Image(systemName: "arrow.up.circle.fill").font(.title2).frame(width: 34, height: 34) }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.accent)
            .disabled(sending || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("发送私信")
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.xs)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func load() async {
        let stamp = UUID()
        let generation = workspace.generation
        let api = workspace.community
        requestID = stamp
        error = nil
        defer { if requestID == stamp { requestID = nil } }
        do {
            let response = try await api.json("/api/notification/message/with/\(peer)")
            let rows = try await PrivateMessage.conversation(response)
            try Task.checkCancellation()
            guard requestID == stamp, generation == workspace.generation else { return }
            messages = rows
            let ids = rows.filter { !$0.read && $0.sender == peer }.compactMap(\.serverID)
            if !ids.isEmpty {
                await workspace.inbox.markRead(.messages, ids: ids,
                    write: { try await api.write($0, $1) }, fetch: { try await api.json($0) })
            }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, requestID == stamp, generation == workspace.generation else { return }
            self.error = error.localizedDescription
        }
    }

    private func send() async {
        guard !sending else { return }
        sending = true
        let generation = workspace.generation
        let sentText = bodyText
        defer { sending = false }
        do {
            try await workspace.community.write("/api/notification/message/send",
                                                ["receiverUid": .integer(peer), "content": .string(bodyText),
                                                 "markdown": .bool(markdown)])
            guard generation == workspace.generation else { return }
            if bodyText == sentText { bodyText = "" }
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

private struct ConversationMessageRow: View {
    let message: PrivateMessage
    let isMine: Bool

    var body: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: Space.xxs) {
            HStack(spacing: Space.xs) {
                if isMine { Spacer(minLength: 40) }
                Text(message.senderName.isEmpty ? (isMine ? "我" : "对方") : message.senderName)
                    .font(AnodeFont.metadata.weight(.medium))
                    .foregroundStyle(Palette.secondaryText)
                if !message.date.isEmpty {
                    Text(ForumDate.parse(message.date).map { ForumDate.display($0) } ?? message.date)
                        .font(AnodeFont.metadata)
                        .foregroundStyle(Palette.tertiaryText)
                }
                if !isMine { Spacer(minLength: 40) }
            }
            Group {
                if message.markdown {
                    MarkdownBody(markdown: message.body, font: AnodeFont.secondary)
                } else {
                    ForumText(MarkdownInline.attributed(message.body)).font(AnodeFont.body).textSelection(.enabled)
                }
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xs)
            .background(isMine ? Palette.accent.opacity(0.12) : Palette.secondaryBackground,
                        in: RoundedRectangle(cornerRadius: Radius.input))
            .overlay(RoundedRectangle(cornerRadius: Radius.input).stroke(Palette.separator.opacity(0.35), lineWidth: 0.5))
            .frame(maxWidth: 560, alignment: isMine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .accessibilityElement(children: .contain)
    }
}
