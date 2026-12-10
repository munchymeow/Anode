import Foundation
import SwiftUI
import WidgetKit

enum ProbeFlavor: String, CaseIterable, Identifiable, Codable, Sendable {
    case nezha0 = "哪吒 v0", nezha1 = "哪吒 v1", komari = "Komari"
    var id: String { rawValue }
}

struct ProbePanel: Codable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var endpoint = ""
    var flavor = ProbeFlavor.komari

    var origin: URL? {
        guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.query == nil,
              url.fragment == nil, let host = url.host, NetworkTarget.host(host) != nil else { return nil }
        return url
    }
}

struct ProbeNode: Identifiable, Sendable {
    let id: String
    let name: String
    let online: Bool?
    let cpu: Double?
    let memory: Int64?
    let memoryTotal: Int64?
    let disk: Int64?
    let diskTotal: Int64?
    let uploadBytes: Int64?
    let downloadBytes: Int64?
}

enum ProbeClient {
    static let vault = CredentialVault(service: "org.munchymeow.anode.ios.probes")

    static func fetch(_ panel: ProbePanel) async throws -> [ProbeNode] {
        guard let origin = panel.origin else { throw ForumError.invalidInput }
        let token = try vault.read(panel.id).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        func request(_ path: String, methodName: String? = nil) async throws -> JSONValue {
            var request = URLRequest(url: origin.appending(path: path))
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if !token.isEmpty {
                guard token.utf8.count <= 4096, token.utf8.allSatisfy({ (32...126).contains($0) }) else {
                    throw ForumError.invalidInput
                }
                if panel.flavor == .nezha0 { request.setValue(token, forHTTPHeaderField: "Authorization") }
                else if token.hasPrefix("nz-jwt=") || token.hasPrefix("session_token=") || token.hasPrefix("temp_key=") {
                    request.setValue(token, forHTTPHeaderField: "Cookie")
                } else {
                    let prefixed = token.hasPrefix("Bearer ") || token.hasPrefix("Basic ")
                    request.setValue(prefixed ? token : "Bearer " + token, forHTTPHeaderField: "Authorization")
                    if panel.flavor == .komari, !token.hasPrefix("Basic ") {
                        request.setValue(token.hasPrefix("Bearer ") ? String(token.dropFirst(7)) : token,
                                         forHTTPHeaderField: "X-API-Key")
                    }
                }
            }
            if let methodName {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["jsonrpc": JSONValue.string("2.0"), "id": .integer(1),
                                                            "method": .string(methodName), "params": .object([:])])
            }
            let (data, response) = try await session.data(for: request)
            guard let code = (response as? HTTPURLResponse)?.statusCode else { throw ForumError.invalidResponse }
            guard code == 200 else { throw ForumError.http(code) }
            let result = try JSONDecoder().decode(JSONValue.self, from: data)
            guard case .null = result["error"] else { throw ForumError.rejected }
            return result
        }

        switch panel.flavor {
        case .nezha0:
            let response = try await request("api/v1/server/details")
            return try nodes(response, flavor: panel.flavor)
        case .nezha1:
            let response = try await request("api/v1/server")
            return try nodes(response, flavor: panel.flavor)
        case .komari:
            let inventory: JSONValue
            do {
                let latest = try await request("api/nodes")
                _ = try nodes(latest, flavor: .komari)
                inventory = latest
            } catch ForumError.http(let code) where code == 401 || code == 403 {
                throw ForumError.http(code)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                inventory = try await request("api/rpc2", methodName: "common:getNodes")
            }
            let status = try? await request("api/rpc2", methodName: "common:getNodesLatestStatus")
            return try nodes(inventory, flavor: .komari, live: status?["result"] ?? .null)
        }
    }

    static func nodes(_ root: JSONValue, flavor: ProbeFlavor, live: JSONValue = .null) throws -> [ProbeNode] {
        let containers = [root, root["result"], root["data"], root["nodes"]]
        let rows: [(String?, JSONValue)]
        if let values = containers.compactMap({ item -> [JSONValue]? in
            if case .array(let array) = item { return array }
            return nil
        }).first {
            rows = values.map { (nil, $0) }
        } else if flavor == .komari, let map = containers.dropFirst().compactMap({ item -> [String: JSONValue]? in
            if case .object(let map) = item { return map }
            return nil
        }).first {
            rows = map.map { ($0.key, $0.value) }
        } else { throw ForumError.invalidResponse }

        func label(_ value: JSONValue) -> String? { value.string ?? value.integer.map(String.init) }
        func count(_ value: JSONValue, _ keys: String...) -> Int64? {
            keys.compactMap { value[$0].integer }.first.map { max(0, $0) }
        }
        let statusItems = live.values + live["data"].values
        var liveByID: [String: JSONValue] = [:]
        for item in statusItems {
            if let id = label(item["uuid"]) ?? label(item["client_id"]) ?? label(item["id"]) { liveByID[id] = item }
        }
        var seen = Set<String>()
        return rows.compactMap { hint, item -> ProbeNode? in
            guard let id = label(item["uuid"]) ?? label(item["id"]) ?? label(item["client_id"]) ?? hint,
                  seen.insert(id).inserted else { return nil }
            let state: JSONValue
            let host: JSONValue
            if flavor == .komari {
                host = item
                let direct = live[id]
                if let status = liveByID[id] { state = status }
                else if case .object = direct { state = direct }
                else if case .object = item["status"] { state = item["status"] }
                else { state = item }
            } else {
                host = item["host"]
                if case .object = item["state"] { state = item["state"] }
                else { state = item["status"] }
            }
            let cpuValue = state["cpu"].double ?? state["CPU"].double
            let cpu = cpuValue.flatMap { $0.isFinite ? min(100, max(0, $0)) : nil }
            return ProbeNode(id: id, name: item["name"].string ?? item["hostname"].string ?? id,
                             online: state["online"].flag ?? item["online"].flag ?? item["is_online"].flag,
                             cpu: cpu, memory: count(state, "mem_used", "MemUsed", "ram", "ram_used"),
                             memoryTotal: count(host, "mem_total", "MemTotal", "ram_total"),
                             disk: count(state, "disk_used", "DiskUsed", "disk"),
                             diskTotal: count(host, "DiskTotal", "disk_total"),
                             uploadBytes: count(state, "net_out_transfer", "NetOutTransfer", "totalUp", "total_up"),
                             downloadBytes: count(state, "net_in_transfer", "NetInTransfer", "totalDown", "total_down"))
        }
    }
}

struct ProbePanelList: View {
    @Environment(Workspace.self) private var workspace
    @State private var draft: ProbePanel?

    var body: some View {
        List {
            ForEach(workspace.library.panels ?? []) { panel in
                NavigationLink {
                    ProbeMonitor(id: panel.id)
                } label: { LabeledContent(panel.name, value: panel.flavor.rawValue) }
            }
        }
        .overlay {
            if workspace.library.panels?.isEmpty != false {
                ContentUnavailableView("暂无探针面板", systemImage: "point.3.connected.trianglepath.dotted")
            }
        }
        .navigationTitle("探针监控")
        .toolbar { Button("添加面板", systemImage: "plus") { draft = ProbePanel() } }
        .sheet(item: $draft) { ProbeEditor(panel: $0) }
    }
}

private struct ProbeMonitor: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var phase
    let id: UUID
    @State private var nodes: [ProbeNode] = []
    @State private var error: String?
    @State private var editing: ProbePanel?
    @State private var updated: Date?

    private var panel: ProbePanel? { workspace.library.panels?.first(where: { $0.id == id }) }

    var body: some View {
        List {
            if let error { Label(error, systemImage: "exclamationmark.triangle") }
            if let updated { Text("更新于 \(updated.formatted(date: .omitted, time: .standard))").font(.caption) }
            if nodes.isEmpty && error == nil && panel != nil {
                if updated == nil { ProgressView() }
                else { ContentUnavailableView("面板暂无节点", systemImage: "server.rack") }
            }
            ForEach(nodes) { node in
                Section(node.name) {
                    if let online = node.online {
                        Label(online ? "在线" : "离线", systemImage: online ? "checkmark.circle" : "exclamationmark.circle")
                            .foregroundStyle(online ? .green : .secondary)
                    }
                    if let cpu = node.cpu {
                        LabeledContent("CPU", value: "\(cpu.formatted(.number.precision(.fractionLength(1))))%")
                    }
                    if let total = node.memoryTotal, let used = node.memory {
                        LabeledContent("内存", value: "\(bytes(used)) / \(bytes(total))")
                    }
                    if let total = node.diskTotal, let used = node.disk {
                        LabeledContent("磁盘", value: "\(bytes(used)) / \(bytes(total))")
                    }
                    if let down = node.downloadBytes, let up = node.uploadBytes {
                        LabeledContent("流量", value: "↓ \(bytes(down)) · ↑ \(bytes(up))")
                    }
                }
            }
        }
        .navigationTitle(panel?.name ?? "探针监控")
        .toolbar { if let panel { Button("编辑") { editing = panel } } }
        .sheet(item: $editing) { ProbeEditor(panel: $0) }
        .task(id: "\(phase)-\(panel?.endpoint ?? "")-\(panel?.flavor.rawValue ?? "")-\(editing != nil)") {
            guard phase == .active, editing == nil, let panel else { return }
            while !Task.isCancelled {
                do {
                    let result = try await ProbeClient.fetch(panel)
                    try Task.checkCancellation()
                    if updated == nil || result.count != nodes.count
                        || result.filter({ $0.online == true }).count != nodes.filter({ $0.online == true }).count {
                        let online = result.allSatisfy { $0.online != nil } ? result.filter { $0.online == true }.count : nil
                        WidgetSnapshot.save(WidgetSnapshot(count: result.count, online: online, updated: .now),
                                            kind: WidgetSnapshot.serversKind)
                        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.serversKind)
                    }
                    nodes = result
                    error = nil
                    updated = .now
                } catch is CancellationError {
                    return
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
                do { try await Task.sleep(for: .seconds(error == nil ? 2 : 10)) }
                catch { return }
            }
        }
    }

    private func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .binary) }
}

private struct ProbeEditor: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State var panel: ProbePanel
    @State private var token = ""
    @State private var clear = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("面板名称", text: $panel.name)
                TextField("HTTPS 面板地址", text: $panel.endpoint)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("类型", selection: $panel.flavor) {
                    ForEach(ProbeFlavor.allCases) { Text($0.rawValue).tag($0) }
                }
                SecureField("API Token 或面板 Cookie", text: $token)
                Toggle("清除已存凭据", isOn: $clear)
                if let error { Text(error) }
            }
            .navigationTitle("探针面板")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(panel.origin == nil || panel.name.isEmpty)
                }
            }
        }
    }

    private func save() {
        do {
            let previous = workspace.library.panels?.first { $0.id == panel.id }
            let saved = try ProbeClient.vault.read(panel.id)
            let cleared = clear || previous?.origin != panel.origin
            if !token.isEmpty, !clear { try ProbeClient.vault.write(Data(token.utf8), for: panel.id) }
            else if cleared { try ProbeClient.vault.remove(panel.id) }
            workspace.updateLibrary {
                var panels = $0.panels ?? []
                if let index = panels.firstIndex(where: { $0.id == panel.id }) { panels[index] = panel }
                else { panels.append(panel) }
                $0.panels = panels
            }
            if workspace.failure == nil { dismiss() }
            else if let saved { try ProbeClient.vault.write(saved, for: panel.id) }
            else { try ProbeClient.vault.remove(panel.id) }
        } catch { self.error = error.localizedDescription }
    }
}
