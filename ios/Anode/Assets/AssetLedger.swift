import SwiftUI
import UserNotifications

struct AssetRecord: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var provider = ""
    var note = ""
    var amount: Decimal = 0
    var currency = "CNY"
    var renewalMonths = 12
    var expires = Date()
    var tags = ""
}

struct AssetLedger: View {
    @Environment(Workspace.self) private var workspace
    @State private var edit: AssetRecord?
    @State private var message: String?

    private var assets: [AssetRecord] { (workspace.library.assets ?? []).sorted { $0.expires < $1.expires } }

    var body: some View {
        List {
            ForEach(assets) { asset in
                NavigationLink {
                    AssetDetail(asset: asset)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(asset.name).font(.headline)
                        Text("\(asset.provider)  \(asset.amount.formatted()) \(asset.currency)").font(.subheadline)
                        Text(asset.expires.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption).foregroundStyle(asset.expires < .now ? Color.red : Color.secondary)
                    }
                }
            }
        }
        .overlay {
            if assets.isEmpty { ContentUnavailableView("暂无 VPS 资产", systemImage: "server.rack") }
        }
        .navigationTitle("VPS 账本")
        .toolbar {
            Button("添加资产", systemImage: "plus") { edit = AssetRecord() }
        }
        .sheet(item: $edit) { asset in AssetEditor(asset: asset) }
    }
}

private struct AssetDetail: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    var asset: AssetRecord
    @State private var editing: AssetRecord?
    @State private var deleting = false
    @State private var message: String?

    private var current: AssetRecord { workspace.library.assets?.first { $0.id == asset.id } ?? asset }
    private var reminderID: String { "anode-renewal-\(current.id.uuidString)" }

    var body: some View {
        List {
            Section("续费") {
                LabeledContent("商家", value: current.provider)
                LabeledContent("续费金额", value: "\(current.amount.formatted()) \(current.currency)")
                LabeledContent("周期", value: "\(current.renewalMonths) 个月")
                LabeledContent("到期", value: current.expires.formatted(date: .abbreviated, time: .omitted))
                if !current.tags.isEmpty { LabeledContent("标签", value: current.tags) }
                if !current.note.isEmpty { Text(current.note).textSelection(.enabled) }
            }
            Section {
                Button("已续费 · 顺延一个周期", systemImage: "calendar.badge.plus", action: renew)
                Button("设置到期前提醒", systemImage: "bell") { Task { await reminder() } }
                Button("取消提醒", systemImage: "bell.slash") {
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [reminderID])
                    message = "已取消本机提醒。"
                }
                if let message { Text(message).font(.footnote) }
                ShareLink(item: "\(current.name) · \(current.amount.formatted()) \(current.currency) · \(current.expires.formatted(date: .numeric, time: .omitted))")
            }
            Section { Button("删除资产", role: .destructive) { deleting = true } }
        }
        .navigationTitle(current.name)
        .toolbar { Button("编辑") { editing = current } }
        .sheet(item: $editing) { asset in AssetEditor(asset: asset) }
        .confirmationDialog("删除这条资产记录？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                workspace.updateLibrary { $0.assets?.removeAll { $0.id == asset.id } }
                if workspace.failure == nil {
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [reminderID])
                    dismiss()
                }
            }
        }
    }

    private func renew() {
        let asset = current
        guard let next = ValuationEngine.calendar.date(byAdding: .month, value: asset.renewalMonths, to: asset.expires) else { return }
        workspace.updateLibrary {
            if let index = $0.assets?.firstIndex(where: { $0.id == asset.id }) { $0.assets?[index].expires = next }
        }
        if workspace.failure == nil {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [reminderID])
            message = "到期日已更新。"
        }
    }

    private func reminder() async {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                message = "系统通知权限未开启。"
                return
            }
            let target = current.expires.addingTimeInterval(-86_400)
            guard target > .now else { message = "到期时间不足一天，无法设定提前一天的提醒。"; return }
            let content = UNMutableNotificationContent()
            content.title = "Anode 续费提醒"
            content.body = "有一条 VPS 资产即将到期。"
            let request = UNNotificationRequest(identifier: reminderID, content: content,
                                                trigger: UNTimeIntervalNotificationTrigger(timeInterval: target.timeIntervalSinceNow,
                                                                                           repeats: false))
            try await center.add(request)
            message = "将于到期前一天提醒。"
        } catch { message = error.localizedDescription }
    }
}

private struct AssetEditor: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State var asset: AssetRecord

    var body: some View {
        NavigationStack {
            Form {
                TextField("名称", text: $asset.name)
                TextField("商家", text: $asset.provider)
                TextField("标签", text: $asset.tags)
                TextField("备注", text: $asset.note, axis: .vertical)
                TextField("续费金额", value: $asset.amount, format: .number).keyboardType(.decimalPad)
                Picker("币种", selection: $asset.currency) {
                    ForEach(ValuationCurrency.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Picker("续费周期", selection: $asset.renewalMonths) {
                    ForEach([1, 3, 6, 12, 24, 36], id: \.self) { Text("\($0) 个月").tag($0) }
                }
                DatePicker("到期时间", selection: $asset.expires)
            }
            .navigationTitle("VPS 资产")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        workspace.updateLibrary {
                            var items = $0.assets ?? []
                            items.removeAll { $0.id == asset.id }
                            items.append(asset)
                            $0.assets = items
                        }
                        if workspace.failure == nil {
                            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["anode-renewal-\(asset.id.uuidString)"])
                            dismiss()
                        }
                    }.disabled(asset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || asset.amount < 0 || asset.amount.isNaN)
                }
            }
        }
    }
}
