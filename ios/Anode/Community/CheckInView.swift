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
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                checkInPanel
                    .padding(.horizontal, Space.page)
                VStack(alignment: .leading, spacing: Space.xs) {
                    SectionHeader(title: "手气榜", trailing: "第 \(page) 页")
                    if rows.isEmpty && busy {
                        LoadingState(title: "正在加载排行榜")
                    } else if rows.isEmpty {
                        EmptyState(title: "暂无排行", systemImage: "trophy")
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { offset, member in
                                leaderboardRow(offset + 1, member: member)
                                if offset < rows.count - 1 { Divider().padding(.leading, 48) }
                            }
                        }
                    }
                    HStack {
                        Button("上一页", systemImage: "chevron.left") { Task { await load(page - 1) } }
                            .disabled(page <= 1 || busy)
                        Spacer()
                        if busy { ProgressView().controlSize(.small) }
                        Spacer()
                        Button { Task { await load(page + 1) } } label: {
                            Label("下一页", systemImage: "chevron.right").labelStyle(TrailingLabelStyle())
                        }
                        .disabled(rows.isEmpty || busy)
                    }
                    .font(AnodeFont.secondary)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.top, Space.xs)
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.xl)
            }
        }
        .background(Palette.background)
        .navigationTitle("每日签到")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task { await load(1) }
        .refreshable { await load(page) }
        .confirmationDialog("确认签到？", isPresented: Binding(get: { mode != nil }, set: { if !$0 { mode = nil } }),
                            titleVisibility: .visible, presenting: mode) { random in
            Button(random ? "随机签到" : "固定签到") { Task { await checkIn(random: random) } }
        }
    }

    private var checkInPanel: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let confirmedGain {
                HStack(spacing: Space.s) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title)
                        .foregroundStyle(Palette.success)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("今日已签到").font(AnodeFont.pageTitle)
                        Text("获得 \(confirmedGain) 鸡腿").font(AnodeFont.secondary).foregroundStyle(Palette.secondaryText)
                    }
                }
            } else if response != nil {
                Text("选择今日签到方式").font(AnodeFont.pageTitle)
                Text("固定签到结果为稳定值，随机签到可能获得更高或更低的鸡腿。签到结果以站点返回为准。")
                    .font(AnodeFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.s) {
                    Button {
                        mode = false
                    } label: {
                        Label("固定签到", systemImage: "equal.circle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                    Button {
                        mode = true
                    } label: {
                        Label("随机签到", systemImage: "dice").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy)
                }
            }
            if busy { LoadingState(title: "正在签到") }
            if let error { ErrorState(message: error) { Task { await load(page) } } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Space.s)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func leaderboardRow(_ rank: Int, member: JSONValue) -> some View {
        let id = ForumParser.memberID(member)
        let name = ForumParser.memberName(member)
        return HStack(spacing: Space.s) {
            Text("\(rank)")
                .font(AnodeFont.metadata.monospacedDigit())
                .foregroundStyle(rank <= 3 ? Palette.warning : Palette.tertiaryText)
                .frame(width: 20, alignment: .trailing)
            UserAvatar(name: name, path: id.map { "/avatar/\($0).png" }, size: 30)
            Text(name.isEmpty ? "用户 \(id ?? 0)" : name).font(AnodeFont.secondary).lineLimit(1)
            Spacer(minLength: Space.xs)
            if let gain = member["gain"].integer {
                Text("+\(gain)").font(AnodeFont.secondary.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Palette.success)
            }
        }
        .padding(.vertical, Space.xs)
        .accessibilityElement(children: .combine)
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

private struct TrailingLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}
