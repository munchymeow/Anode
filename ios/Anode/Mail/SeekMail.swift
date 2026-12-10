import Foundation
import SwiftSoup
import SwiftUI
import UniformTypeIdentifiers

struct SeekMailClient {
    let token: String
    private static let base = URL(string: "https://seek.li/openapi/v1/")!

    init(_ token: String) throws {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.utf8.count <= 4096,
              cleaned.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ForumError.invalidInput }
        self.token = cleaned
    }

    func get(_ path: String, query: [URLQueryItem] = []) async throws -> JSONValue {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var components = URLComponents(url: Self.base.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw ForumError.invalidInput }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw ForumError.invalidResponse }
        guard status == 200 else { throw ForumError.http(status) }
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func plainText(_ mail: JSONValue) -> String {
        if let text = mail["bodyText"].string, !text.isEmpty { return text }
        guard let raw = mail["bodyHtml"].string, let document = try? SwiftSoup.parseBodyFragment(raw) else { return "" }
        _ = try? document.select("script, style, img, iframe, object, noscript").remove()
        return (try? document.body()?.text()) ?? ""
    }

    static func verificationCode(subject: String, body: String, explicit: String?) -> String? {
        let pattern = #"(?i)(?:验证码|校验码|动态码|verification\s+code|security\s+code|one[- ]time\s+(?:password|code)|\bOTP\b)[^0-9\r\n]{0,28}([0-9]{4,8})(?![0-9])"#
        if let explicit, explicit.range(of: #"^[A-Za-z0-9]{4,12}$"#, options: .regularExpression) != nil { return explicit }
        let text = String((subject + "\n" + body).prefix(25_000))
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

struct SeekMailView: View {
    private static let guest = UUID(uuidString: "4B46805E-DADC-4B06-8B62-3978E97E50E1")!
    private let vault = CredentialVault(service: "org.munchymeow.anode.ios.seekmail")
    @Environment(Workspace.self) private var workspace
    @State private var key = ""
    @State private var client: SeekMailClient?
    @State private var boxes: [JSONValue] = []
    @State private var messages: [JSONValue] = []
    @State private var box: Int64 = 0
    @State private var offset = 0
    @State private var more = false
    @State private var search = ""
    @State private var appliedSearch = ""
    @State private var loading = false
    @State private var error: String?
    @State private var request = UUID()

    private var slot: UUID { workspace.account?.id ?? Self.guest }

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            if let client {
                Picker("收件地址", selection: $box) {
                    Text("全部邮箱").tag(Int64(0))
                    ForEach(Array(boxes.enumerated()), id: \.offset) { _, mailbox in
                        if let id = mailbox["id"].integer { Text(mailbox["address"].string ?? "").tag(id) }
                    }
                }
                ForEach(Array(messages.enumerated()), id: \.offset) { _, mail in
                    if let id = mail["id"].integer, id > 0 {
                        NavigationLink {
                            SeekMailDetail(client: client, id: id)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(mail["subject"].string ?? "无标题").font(.headline)
                                Text(mail["fromAddress"].string ?? "").font(.subheadline).foregroundStyle(.secondary)
                                Text(mail["receivedAt"].string ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if more { Button("加载更多") { Task { await load(reset: false) } }.disabled(loading) }
                if !loading && messages.isEmpty && error == nil { ContentUnavailableView("暂无邮件", systemImage: "tray") }
            } else {
                Section("API Key") {
                    SecureField("Seek 邮箱 API Key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("验证并保存") { Task { await setup(key, persist: true) } }.disabled(key.isEmpty || loading)
                }
            }
            if loading { ProgressView() }
        }
        .searchable(text: $search, prompt: "搜索邮件")
        .onSubmit(of: .search) { appliedSearch = search.trimmingCharacters(in: .whitespacesAndNewlines) }
        .onChange(of: search) { _, value in if value.isEmpty { appliedSearch = "" } }
        .onChange(of: appliedSearch) { Task { await load(reset: true) } }
        .onChange(of: box) { Task { await load(reset: true) } }
        .navigationTitle("Seek 邮箱")
        .task {
            do {
                if let data = try vault.read(slot), let saved = String(data: data, encoding: .utf8) {
                    try await open(saved, persist: false)
                }
            } catch { self.error = error.localizedDescription }
        }
        .refreshable { await load(reset: true) }
        .toolbar {
            if client != nil {
                Button("移除本地邮箱凭据", systemImage: "rectangle.portrait.and.arrow.right") {
                    do {
                        try vault.remove(slot)
                        request = UUID()
                        client = nil
                        boxes = []
                        messages = []
                        loading = false
                        box = 0
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }

    private func setup(_ key: String, persist: Bool) async {
        loading = true
        defer { loading = false }
        do { try await open(key, persist: persist) }
        catch { self.error = error.localizedDescription }
    }

    private func open(_ secret: String, persist: Bool) async throws {
        let id = slot
        let candidate = try SeekMailClient(secret)
        let result = try await candidate.get("mailboxes")
        guard !Task.isCancelled, id == slot else { return }
        guard case .array(let mailboxes) = result["data"] else { throw ForumError.invalidResponse }
        if persist { try vault.write(Data(candidate.token.utf8), for: id) }
        boxes = mailboxes
        client = candidate
        key = ""
        await load(reset: true)
    }

    private func load(reset: Bool) async {
        guard let client, reset || !loading else { return }
        let id = UUID()
        request = id
        loading = true
        error = nil
        defer { if request == id { loading = false } }
        if reset { messages = []; more = false }
        let start = reset ? 0 : offset
        var query: [URLQueryItem] = [.init(name: "limit", value: "20"), .init(name: "offset", value: String(start))]
        if box > 0 { query.append(.init(name: "mailbox_id", value: String(box))) }
        if !appliedSearch.isEmpty { query.append(.init(name: "search", value: appliedSearch)) }
        do {
            let response = try await client.get("mails", query: query)
            guard request == id, !Task.isCancelled else { return }
            guard case .array(let page) = response["data"] else { throw ForumError.invalidResponse }
            messages += page
            offset = start + page.count
            more = !page.isEmpty && Int64(offset) < (response["pagination"]["total"].integer ?? Int64(offset))
        } catch is CancellationError {
        } catch {
            if request == id { self.error = error.localizedDescription }
        }
    }
}

private struct SeekMailDetail: View {
    let client: SeekMailClient
    let id: Int64
    @State private var mail: JSONValue?
    @State private var error: String?

    var body: some View {
        List {
            if let mail {
                let subject = mail["subject"].string ?? ""
                let text = SeekMailClient.plainText(mail)
                Section {
                    Text(subject).font(.title2.bold())
                    LabeledContent("发件人", value: mail["fromAddress"].string ?? "")
                    LabeledContent("收件人", value: mail["toAddress"].string ?? "")
                }
                if let code = SeekMailClient.verificationCode(subject: subject, body: text,
                                                            explicit: mail["verificationCode"].string) {
                    Section {
                        HStack {
                            Text(code).font(.system(.title3, design: .monospaced))
                            Spacer()
                            Button("复制验证码", systemImage: "doc.on.doc") {
                                UIPasteboard.general.setItems([[UTType.plainText.identifier: code]],
                                                              options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)])
                            }.labelStyle(.iconOnly)
                        }
                    }
                }
                Section { Text(text).textSelection(.enabled) }
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            } else { ProgressView() }
        }
        .navigationTitle("邮件")
        .task {
            do {
                let result = try await client.get("mails/\(id)")
                guard result["data"]["id"].integer == id else { throw ForumError.invalidResponse }
                mail = result["data"]
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}
