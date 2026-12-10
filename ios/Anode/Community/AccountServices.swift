import SwiftUI

struct ProfileView: View {
    @Environment(Workspace.self) private var workspace
    let id: Int64
    @State private var member: JSONValue?
    @State private var error: String?
    @State private var updating = false

    private var name: String { member.map(ForumParser.memberName) ?? "" }

    var body: some View {
        List {
            if let error { Label(error, systemImage: "exclamationmark.triangle") }
            if let member {
                Section {
                    Text(name).font(.title2.bold())
                    if let bio = member["bio"].string, !bio.isEmpty { Text(bio) }
                    if let readme = member["readme"].string, !readme.isEmpty { MarkdownBody(markdown: readme) }
                }
                Section("社区") {
                    if let coins = member["coin"].integer { LabeledContent("鸡腿", value: String(coins)) }
                    if let dust = member["stardust"].integer { LabeledContent("星尘", value: String(dust)) }
                    if let posts = member["nPost"].integer { LabeledContent("帖子", value: String(posts)) }
                    if let comments = member["nComment"].integer { LabeledContent("回复", value: String(comments)) }
                }
                if let viewer = workspace.account?.identity.memberID, viewer != id {
                    Section {
                        let following = member["followed"].flag ?? false
                        Button(following ? "取消关注" : "关注", systemImage: following ? "person.badge.minus" : "person.badge.plus") {
                            Task { await follow(!following) }
                        }.disabled(updating)
                        NavigationLink {
                            ConversationView(peer: id, name: name)
                        } label: { Label("私信", systemImage: "envelope") }
                    }
                }
            } else if error == nil { ProgressView() }
            Link("在网站查看主页", destination: ForumURL.home.appending(path: "space/\(id)"))
        }
        .navigationTitle(name.isEmpty ? "用户主页" : name)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        error = nil
        do {
            let response = try await workspace.community.json("/api/account/getInfo/\(id)", query: [.init(name: "readme", value: "1")])
            guard let detail = ["detail", "data", "user", "account", "result"].map({ response[$0] })
                .first(where: { !ForumParser.memberName($0).isEmpty }) else { throw ForumError.invalidResponse }
            member = detail
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func follow(_ enable: Bool) async {
        updating = true
        defer { updating = false }
        do {
            try await workspace.community.write(enable ? "/api/fans/add" : "/api/fans/del",
                                                ["followed_member_id": .integer(id)])
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

private struct PrivateMessage: Identifiable {
    let id: String
    let serverID: Int64?
    let sender: Int64?
    let recipient: Int64?
    let senderName: String
    let recipientName: String
    let date: String
    let body: String
    let markdown: Bool
    let read: Bool

    static func parse(_ model: JSONValue, index: Int, system: Bool) -> Self {
        func first(_ keys: [String]) -> String { keys.compactMap { model[$0].string }.first ?? "" }
        func number(_ keys: [String]) -> Int64? { keys.compactMap { model[$0].integer }.first }
        let id = number(["id", "msg_id", "message_id", "mid"])
        let senderName = first(["sender_name", "senderName", "from_name", "fromName"])
        let body = first(["content", "message", "msg", "text", "body", "title"])
        return Self(id: id.map(String.init) ?? "local-\(index)", serverID: id,
                    sender: system ? nil : number(["sender_id", "senderId", "from_id", "fromId"]),
                    recipient: number(["receiver_id", "receiverId", "to_id", "toId"]),
                    senderName: senderName.isEmpty && system ? "系统通知" : senderName,
                    recipientName: first(["receiver_name", "receiverName", "to_name", "toName"]),
                    date: first(["created_at", "createdAt", "time"]),
                    body: body,
                    markdown: ["is_markdown", "isMarkdown", "markdown"].contains { model[$0].flag == true },
                    read: ["viewed", "is_viewed", "isViewed", "read", "is_read"].contains { model[$0].flag == true })
    }

    static func list(_ response: JSONValue) -> [Self] {
        let direct = response["msgArray"].values
        let system = ["sysArray", "systemArray", "system_array", "systemMessages", "system_messages"]
            .map { response[$0].values }.first { !$0.isEmpty } ?? []
        let regular = direct.isEmpty && system.isEmpty ? response["data"].values : direct
        let combined = regular.enumerated().map { parse($0.element, index: $0.offset, system: false) }
            + system.enumerated().map { parse($0.element, index: regular.count + $0.offset, system: true) }
        var seen = Set<String>()
        return combined.filter { seen.insert($0.id).inserted }
    }
}

private enum InboxTab: String, CaseIterable, Identifiable {
    case replies, mentions, messages
    var id: String { rawValue }

    var title: String {
        switch self {
        case .replies: "回复"
        case .mentions: "提及"
        case .messages: "私信"
        }
    }

    var route: String {
        switch self {
        case .replies: "reply-to-me"
        case .mentions: "at-me"
        case .messages: "message"
        }
    }

    var readKey: String {
        switch self {
        case .replies: "replys"
        case .mentions: "atMe"
        case .messages: "messages"
        }
    }
}

struct InboxView: View {
    @Environment(Workspace.self) private var workspace
    @State private var tab = InboxTab.replies
    @State private var notices: [JSONValue] = []
    @State private var messages: [PrivateMessage] = []
    @State private var error: String?
    @State private var busy = true

    var body: some View {
        List {
            Picker("类别", selection: $tab) {
                ForEach(InboxTab.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            if let error { Label(error, systemImage: "exclamationmark.triangle") }
            if busy { ProgressView() }
            if tab == .messages {
                let viewer = workspace.account?.identity.memberID
                let sorted = messages.sorted { $0.date > $1.date }
                let peers = Dictionary(grouping: sorted) { $0.sender == viewer ? $0.recipient ?? 0 : $0.sender ?? 0 }
                ForEach(peers.keys.sorted { (peers[$0]?.first?.date ?? "") > (peers[$1]?.first?.date ?? "") }, id: \.self) { peer in
                    if let first = peers[peer]?.first {
                        if peer > 0 {
                            let name = first.sender == viewer ? first.recipientName : first.senderName
                            NavigationLink {
                                ConversationView(peer: peer, name: name)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(name.isEmpty ? "用户 \(peer)" : name).font(.headline)
                                    Text(first.body).lineLimit(1).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            NavigationLink("系统通知") {
                                List(peers[peer] ?? []) { message in MessageRow(message: message) }
                                    .navigationTitle("系统通知")
                            }
                        }
                    }
                }
            } else {
                ForEach(Array(notices.enumerated()), id: \.offset) { _, notice in
                    let title = notice["title"].string ?? "帖子"
                    let postID = notice["post_id"].integer ?? notice["postId"].integer ?? 0
                    if postID > 0 {
                        NavigationLink {
                            ThreadView(topic: Topic(id: postID, title: title),
                                       startFloor: notice["floor_id"].integer ?? notice["floorId"].integer)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(title)
                                Text(notice["commenter_name"].string ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            if let id = notice["id"].integer, notice["viewed"].flag != true {
                                Button("标为已读") { Task { await mark(id) } }.tint(.blue)
                            }
                        }
                    } else { Text(title) }
                }
            }
            if !busy && error == nil && (tab == .messages ? messages.isEmpty : notices.isEmpty) {
                ContentUnavailableView("暂无消息", systemImage: "tray")
            }
        }
        .navigationTitle("消息")
        .task(id: tab) { await load(tab) }
        .refreshable { await load(tab) }
    }

    private func load(_ selected: InboxTab) async {
        busy = true
        error = nil
        defer { if selected == tab && !Task.isCancelled { busy = false } }
        do {
            let response = try await workspace.community.json("/api/notification/\(selected.route)/list")
            guard selected == tab, !Task.isCancelled else { return }
            if response["success"].flag == false { throw ForumError.rejected }
            if selected == .messages { messages = PrivateMessage.list(response) }
            else { notices = response["data"].values }
        } catch is CancellationError {
        } catch {
            if selected == tab { self.error = error.localizedDescription }
        }
    }

    private func mark(_ id: Int64) async {
        let selected = tab
        do {
            try await workspace.community.write("/api/notification/\(selected.route)/markViewed",
                                                [selected.readKey: .array([.integer(id)])])
            if selected == tab { await load(selected) }
        } catch { self.error = error.localizedDescription }
    }
}

private struct MessageRow: View {
    let message: PrivateMessage
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(message.senderName).font(.headline)
                Spacer()
                Text(message.date).font(.caption).foregroundStyle(.secondary)
            }
            if message.markdown { MarkdownBody(markdown: message.body) }
            else { Text(message.body).textSelection(.enabled) }
        }
    }
}

struct ConversationView: View {
    @Environment(Workspace.self) private var workspace
    let peer: Int64
    let name: String
    @State private var messages: [PrivateMessage] = []
    @State private var bodyText = ""
    @State private var error: String?
    @State private var sending = false
    @State private var markdown = false

    var body: some View {
        List {
            if let error { Label(error, systemImage: "exclamationmark.triangle") }
            ForEach(messages) { MessageRow(message: $0) }
        }
        .navigationTitle(name.isEmpty ? "私信" : name)
        .task { await load() }
        .refreshable { await load() }
        .safeAreaInset(edge: .bottom) {
            VStack {
                HStack {
                    TextField("私信", text: $bodyText, axis: .vertical).textFieldStyle(.roundedBorder)
                    Button("发送", systemImage: "arrow.up.circle.fill") { Task { await send() } }
                        .labelStyle(.iconOnly)
                        .disabled(sending || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Toggle("Markdown", isOn: $markdown).font(.footnote)
            }
            .padding().background(.bar)
        }
    }

    private func load() async {
        error = nil
        do {
            let api = workspace.community
            let response = try await api.json("/api/notification/message/with/\(peer)")
            if response["success"].flag == false { throw ForumError.rejected }
            messages = PrivateMessage.list(response).sorted { $0.date < $1.date }
            let ids = messages.filter { !$0.read && $0.sender == peer }.compactMap(\.serverID)
            if !ids.isEmpty {
                try await api.write("/api/notification/message/markViewed", ["messages": .array(ids.map(JSONValue.integer))])
            }
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func send() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        do {
            try await workspace.community.write("/api/notification/message/send",
                                                ["receiverUid": .integer(peer), "content": .string(bodyText),
                                                 "markdown": .bool(markdown)])
            bodyText = ""
            await load()
        } catch { self.error = error.localizedDescription }
    }
}
