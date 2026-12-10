import Foundation
import SwiftUI

struct TelegramTarget: Codable, Hashable, Identifiable {
    let chat: Int64
    let thread: Int64?
    let name: String
    var id: String { "\(chat):\(thread ?? 0)" }
}

struct TelegramSettings: Codable {
    let token: String
    let bot: String
    var target: TelegramTarget?
}

struct TelegramClient {
    let token: String

    init(token: String) throws {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.range(of: #"^[0-9]{5,20}:[A-Za-z0-9_-]{20,128}$"#, options: .regularExpression) != nil else {
            throw ForumError.invalidInput
        }
        self.token = cleaned
    }

    func username() async throws -> String {
        let result = try await request("getMe")
        guard result["is_bot"].flag == true, let name = result["username"].string,
              name.range(of: #"^[A-Za-z0-9_]{5,32}$"#, options: .regularExpression) != nil else {
            throw ForumError.invalidResponse
        }
        return name
    }

    func destinations() async throws -> [TelegramTarget] {
        let updates = try await request("getUpdates", body: ["limit": .integer(100), "timeout": .integer(0)])
        var seen = Set<String>()
        return updates.values.reversed().compactMap { update in
            for key in ["message", "channel_post", "edited_message", "edited_channel_post"] {
                let message = update[key]
                let chat = message["chat"]
                guard let id = chat["id"].integer, id != 0 else { continue }
                let thread = message["is_topic_message"].flag == true ? message["message_thread_id"].integer : nil
                let name = chat["title"].string ?? chat["first_name"].string ?? chat["username"].string ?? String(id)
                let target = TelegramTarget(chat: id, thread: thread, name: name)
                return seen.insert(target.id).inserted ? target : nil
            }
            return nil
        }
    }

    func test(_ destination: TelegramTarget) async throws {
        var body: [String: JSONValue] = ["chat_id": .integer(destination.chat), "text": .string("Anode iOS · 测试通知")]
        if let thread = destination.thread { body["message_thread_id"] = .integer(thread) }
        _ = try await request("sendMessage", body: body)
    }

    private func request(_ action: String, body: [String: JSONValue]? = nil) async throws -> JSONValue {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: URL(string: "https://api.telegram.org/")!.appending(path: "bot\(token)/\(action)"))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let packet: (Data, URLResponse)
        do { packet = try await session.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch { throw ForumError.noConnection }
        guard let code = (packet.1 as? HTTPURLResponse)?.statusCode else { throw ForumError.invalidResponse }
        guard code == 200 else { throw ForumError.http(code) }
        let payload = try JSONDecoder().decode(JSONValue.self, from: packet.0)
        guard payload["ok"].flag == true else { throw ForumError.rejected }
        return payload["result"]
    }
}

struct TelegramSettingsView: View {
    private static let guest = UUID(uuidString: "4B46805E-DADC-4B06-8B62-3978E97E50E1")!
    private let vault = CredentialVault(service: "org.munchymeow.anode.ios.telegram")
    @Environment(Workspace.self) private var workspace
    @State private var token = ""
    @State private var settings: TelegramSettings?
    @State private var found: [TelegramTarget] = []
    @State private var chat = ""
    @State private var thread = ""
    @State private var message: String?
    @State private var busy = false
    @State private var confirm = false

    private var slot: UUID { workspace.account?.id ?? Self.guest }

    var body: some View {
        Form {
            Section("机器人") {
                SecureField("Bot Token", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("验证机器人") { Task { await register() } }.disabled(busy || token.isEmpty)
                if let settings {
                    Link("在 Telegram 打开 @\(settings.bot)", destination: URL(string: "https://t.me/\(settings.bot)?start=anode")!)
                    Button("移除本机配置", role: .destructive) {
                        do {
                            try vault.remove(slot)
                            self.settings = nil
                            found = []
                            message = nil
                        } catch { message = error.localizedDescription }
                    }.disabled(busy)
                }
            }
            if let settings {
                Section("接收位置") {
                    Button("发现最近会话") { Task { await discover(settings) } }.disabled(busy)
                    ForEach(found) { destination in
                        Button {
                            saveDestination(destination)
                        } label: {
                            LabeledContent(destination.name, value: destination.thread.map { "话题 \($0)" } ?? String(destination.chat))
                        }.disabled(busy)
                    }
                    TextField("Chat ID", text: $chat).keyboardType(.numbersAndPunctuation)
                    TextField("Thread ID（选填）", text: $thread).keyboardType(.numberPad)
                    Button("保存 ID") {
                        if let id = Int64(chat), id != 0, thread.isEmpty || Int64(thread).map({ $0 > 0 }) == true {
                            saveDestination(TelegramTarget(chat: id, thread: Int64(thread), name: chat))
                        } else { message = "请检查 Chat ID 或 Thread ID。" }
                    }.disabled(chat.isEmpty || busy)
                    if let target = settings.target {
                        LabeledContent("当前接收位置", value: target.name)
                        Button("发送一条测试通知") { confirm = true }.disabled(busy)
                    }
                }
            }
            if let message { Text(message).font(.footnote) }
            if busy { ProgressView() }
        }
        .navigationTitle("Telegram Bot")
        .task {
            do {
                if let data = try vault.read(slot) {
                    settings = try JSONDecoder().decode(TelegramSettings.self, from: data)
                }
            } catch { message = error.localizedDescription }
        }
        .confirmationDialog("向已选会话发送测试通知？", isPresented: $confirm, titleVisibility: .visible) {
            Button("发送测试通知") { Task { await test() } }
        }
    }

    private func register() async {
        busy = true
        defer { busy = false }
        do {
            let client = try TelegramClient(token: token)
            let name = try await client.username()
            guard !Task.isCancelled else { return }
            let candidate = TelegramSettings(token: client.token, bot: name, target: nil)
            try vault.write(JSONEncoder().encode(candidate), for: slot)
            settings = candidate
            token = ""
            found = []
            message = "机器人已验证。"
        } catch { message = error.localizedDescription }
    }

    private func discover(_ settings: TelegramSettings) async {
        busy = true
        defer { busy = false }
        do {
            found = try await TelegramClient(token: settings.token).destinations()
            message = found.isEmpty ? "暂无可发现的会话。先在 Telegram 与机器人交互，再刷新。" : nil
        } catch { message = error.localizedDescription }
    }

    private func saveDestination(_ target: TelegramTarget) {
        guard var settings else { return }
        settings.target = target
        do {
            try vault.write(JSONEncoder().encode(settings), for: slot)
            self.settings = settings
            message = "已保存接收位置。"
        } catch { message = error.localizedDescription }
    }

    private func test() async {
        guard let settings, let target = settings.target else { return }
        busy = true
        defer { busy = false }
        do {
            try await TelegramClient(token: settings.token).test(target)
            message = "Telegram 已接受测试通知。"
        } catch { message = error.localizedDescription }
    }
}
