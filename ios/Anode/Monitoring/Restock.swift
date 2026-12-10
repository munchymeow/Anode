import Foundation
import SwiftSoup
import SwiftUI
import UserNotifications

enum InventoryState: String, Codable {
    case available = "有货", soldOut = "缺货", unknown = "待确认"
}

struct StockWatch: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var address = ""
    var positive = ""
    var negative = ""
    var alert = false
    var state: InventoryState?
    var checked: Date?

    var url: URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.user == nil, url.password == nil, url.fragment == nil,
              url.port == nil || url.port == 443,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              !(components.queryItems ?? []).contains(where: { item in
                  ["token", "secret", "auth", "password", "session", "cookie", "signature", "api_key"]
                      .contains { item.name.localizedCaseInsensitiveContains($0) }
              }),
              let domain = url.host.flatMap(NetworkTarget.domain),
              !["local", "localhost", "internal", "test", "invalid"].contains(String(domain.split(separator: ".").last ?? "")) else {
            return nil
        }
        return url
    }
}

enum RestockClient {
    static func check(_ item: StockWatch) async throws -> InventoryState {
        guard let url = item.url, let host = url.host else { throw ForumError.invalidInput }
        try await HostSafety.requirePublic(host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 15
        let auditor = AuditedSessionDelegate()
        let session = URLSession(configuration: configuration, delegate: auditor, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (bytes, result) = try await session.bytes(for: request)
        guard let response = result as? HTTPURLResponse else { throw ForumError.invalidResponse }
        if response.statusCode == 403 || response.value(forHTTPHeaderField: "cf-mitigated") == "challenge" {
            throw ForumError.accessDenied
        }
        guard response.statusCode == 200 else { throw ForumError.http(response.statusCode) }
        guard response.expectedContentLength < 1_500_000 else { throw ForumError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_500_000 else { throw ForumError.invalidResponse }
            data.append(byte)
        }
        guard !auditor.violated else { throw ForumError.privateAddress }
        return try analyze(String(decoding: data, as: UTF8.self), positive: item.positive, negative: item.negative)
    }

    static func analyze(_ html: String, positive: String, negative: String) throws -> InventoryState {
        let doc = try SwiftSoup.parse(html)
        if try doc.select("#challenge-form, #cf-challenge-running, #challenge-running").first() != nil {
            throw ForumError.accessDenied
        }
        let title = try doc.title()
        if title.localizedCaseInsensitiveContains("just a moment") { throw ForumError.accessDenied }
        try doc.select("script, style, noscript, nav, footer, [hidden], [aria-hidden=true]").remove()
        let root = try doc.select("main, [role=main], #order-standard_cart, #product-details").first() ?? doc.body()
        guard let text = try root?.text(), !text.isEmpty else { return .unknown }
        let yes = positive.trimmingCharacters(in: .whitespacesAndNewlines)
        let no = negative.trimmingCharacters(in: .whitespacesAndNewlines)
        let available = !yes.isEmpty && text.localizedCaseInsensitiveContains(yes)
        let soldOut = !no.isEmpty && text.localizedCaseInsensitiveContains(no)
        if soldOut { return .soldOut }
        return available ? .available : .unknown
    }
}

struct RestockView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft: StockWatch?
    @State private var monitoring = false
    @State private var activeID: UUID?
    @State private var errors: [UUID: String] = [:]
    @State private var remove: StockWatch?

    private var watches: [StockWatch] { workspace.library.watches ?? [] }

    var body: some View {
        List {
            Section {
                Toggle("前台定期检查", isOn: $monitoring).disabled(watches.isEmpty)
                ForEach(watches) { item in
                    VStack(alignment: .leading, spacing: 7) {
                        LabeledContent(item.name, value: item.state?.rawValue ?? "未检查")
                        if let date = item.checked { Text(date.formatted()).font(.caption).foregroundStyle(.secondary) }
                        if let error = errors[item.id] { Text(error).font(.footnote).foregroundStyle(.secondary) }
                        HStack {
                            Button("检查") { Task { await check(item) } }.disabled(activeID != nil)
                            Button("编辑") { draft = item }
                            Spacer()
                            if let url = item.url { Link("商家页面", destination: url) }
                        }.buttonStyle(.borderless)
                    }
                    .swipeActions { Button("移除", role: .destructive) { remove = item } }
                }
            } footer: {
                Text("按商品页中可见的关键词判断库存。有货与缺货词同时出现时按缺货处理。")
            }
        }
        .navigationTitle("VPS 补货监控")
        .toolbar { Button("添加商品", systemImage: "plus") { draft = StockWatch() } }
        .sheet(item: $draft) { item in StockEditor(item: item) }
        .task(id: monitoring && scenePhase == .active) {
            guard monitoring, scenePhase == .active else { return }
            while !Task.isCancelled {
                for item in watches.prefix(20) {
                    if Task.isCancelled { return }
                    await check(item)
                }
                do { try await Task.sleep(for: .seconds(60)) }
                catch { return }
            }
        }
        .confirmationDialog("移除该商品监控？", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
                            titleVisibility: .visible, presenting: remove) { item in
            Button("移除", role: .destructive) { workspace.updateLibrary { $0.watches?.removeAll { $0.id == item.id } } }
        }
    }

    private func check(_ item: StockWatch) async {
        guard activeID == nil else { return }
        let generation = workspace.generation
        activeID = item.id
        defer { activeID = nil }
        do {
            let state = try await RestockClient.check(item)
            guard !Task.isCancelled, generation == workspace.generation,
                  let current = watches.first(where: { $0.id == item.id }), current.address == item.address,
                  current.positive == item.positive, current.negative == item.negative else { return }
            errors[item.id] = nil
            workspace.updateLibrary {
                if let index = $0.watches?.firstIndex(where: { $0.id == item.id }) {
                    $0.watches?[index].checked = .now
                    $0.watches?[index].state = state
                }
            }
            if current.alert && current.state == .soldOut && state == .available {
                let content = UNMutableNotificationContent()
                content.title = "Anode 补货提醒"
                content.body = "一条关注的商品出现有货信号。"
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "restock-\(current.id)", content: content, trigger: nil)
                )
            }
        } catch is CancellationError {
        } catch {
            if generation == workspace.generation { errors[item.id] = error.localizedDescription }
        }
    }
}

private struct StockEditor: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State var item: StockWatch
    @State private var status: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("商品名称", text: $item.name)
                TextField("HTTPS 商品页", text: $item.address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("有货关键词", text: $item.positive)
                TextField("缺货关键词", text: $item.negative)
                Toggle("缺货转有货时通知", isOn: $item.alert)
                if let status { Text(status).font(.footnote) }
            }
            .navigationTitle("商品监控")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .disabled(item.name.isEmpty || item.url == nil || item.positive.isEmpty || item.negative.isEmpty)
                }
            }
        }
    }

    private func save() async {
        if item.alert {
            do {
                guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                    status = "系统通知权限未开启。"; return
                }
            } catch { status = error.localizedDescription; return }
        }
        workspace.updateLibrary {
            var watches = $0.watches ?? []
            watches.removeAll { $0.id == item.id }
            var next = item
            next.state = nil
            next.checked = nil
            watches.append(next)
            $0.watches = watches
        }
        if workspace.failure == nil { dismiss() }
    }
}
