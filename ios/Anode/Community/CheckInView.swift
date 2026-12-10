import SwiftUI

struct CheckInView: View {
    @Environment(Workspace.self) private var workspace
    @State private var response: JSONValue?
    @State private var page = 1
    @State private var busy = false
    @State private var gain: Int64?
    @State private var error: String?
    @State private var mode: Bool?

    private var rows: [JSONValue] { response?["list"].values ?? [] }

    private var confirmedGain: Int64? {
        if let gain { return gain }
        guard let raw = response?["record"] else { return nil }
        let record = raw.values.first ?? raw
        let date = record["created_at"].string ?? record["createdAt"].string
        let reference = rows.compactMap { $0["created_at"].string }.first
        if let date, let reference, date.prefix(10) != reference.prefix(10) { return nil }
        let day = record["day_id"].integer ?? record["dayId"].integer
        if let day, let boardDay = rows.compactMap({ $0["day_id"].integer }).first, day != boardDay { return nil }
        return record["gain"].integer ?? record["reward"].integer
    }

    var body: some View {
        List {
            Section("今日签到") {
                if let confirmedGain { Label("已签到，获得 \(confirmedGain) 鸡腿", systemImage: "checkmark.circle") }
                else if response != nil {
                    Button("固定签到") { mode = false }.disabled(busy)
                    Button("随机签到") { mode = true }.disabled(busy)
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle") }
                if busy { ProgressView() }
            }
            Section("手气榜") {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, member in
                    HStack {
                        Text(ForumParser.memberName(member))
                        Spacer()
                        if let gain = member["gain"].integer { Text("\(gain)").monospacedDigit() }
                    }
                }
                HStack {
                    Button("上一页") { Task { await load(page - 1) } }.disabled(page <= 1 || busy)
                    Spacer()
                    Text("第 \(page) 页").font(.caption)
                    Spacer()
                    Button("下一页") { Task { await load(page + 1) } }.disabled(rows.isEmpty || busy)
                }.buttonStyle(.borderless)
            }
        }
        .navigationTitle("每日签到")
        .task { await load(1) }
        .refreshable { await load(page) }
        .confirmationDialog("确认签到？", isPresented: Binding(get: { mode != nil }, set: { if !$0 { mode = nil } }),
                            titleVisibility: .visible, presenting: mode) { random in
            Button(random ? "随机签到" : "固定签到") { Task { await checkIn(random: random) } }
        }
    }

    private func load(_ target: Int) async {
        guard target > 0, !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let result = try await workspace.community.json("/api/attendance/board", query: [.init(name: "page", value: String(target))])
            if result["success"].flag == false { throw ForumError.rejected }
            response = result
            page = target
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func checkIn(random: Bool) async {
        guard !busy else { return }
        busy = true
        error = nil
        do {
            let result = try await workspace.community.write("/api/attendance", [:], referer: "/board",
                                                             query: [.init(name: "random", value: String(random))])
            gain = result["gain"].integer
            busy = false
            await load(1)
        } catch {
            busy = false
            self.error = error.localizedDescription
        }
    }
}
