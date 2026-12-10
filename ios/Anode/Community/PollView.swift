import SwiftUI

struct PollPlayback: Identifiable {
    let id: Int64

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "nsapp", url.host?.lowercased() == "vote",
              url.user == nil, url.password == nil, url.port == nil,
              let fragments = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let candidate = fragments.first(where: { ["id", "voteid"].contains($0.name.lowercased()) })?.value,
              let id = Int64(candidate), id > 0 else { return nil }
        self.id = id
    }
}

struct PollView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let poll: PollPlayback
    @State private var response: JSONValue?
    @State private var selected = Set<Int64>()
    @State private var busy = true
    @State private var confirm = false
    @State private var closing = false
    @State private var error: String?

    private var options: [JSONValue] { response?["items"].values ?? [] }
    private var locked: Bool { response?["locked"].flag == true }
    private var multiple: Bool { response?["multiple"].flag == true }
    private var voted: Bool { options.contains { $0["voted"].flag == true } }
    private var canVote: Bool { workspace.account != nil && !locked && !voted && !busy }

    var body: some View {
        NavigationStack {
            List {
                if let response { Text(response["title"].string ?? "社区投票").font(.headline) }
                if let error { Label(error, systemImage: "exclamationmark.triangle") }
                if busy { ProgressView() }
                ForEach(Array(options.enumerated()), id: \.offset) { _, item in
                    if let id = item["vote_item_id"].integer {
                        Button {
                            if !multiple { selected = [id] }
                            else if selected.contains(id) { selected.remove(id) }
                            else { selected.insert(id) }
                        } label: {
                            HStack {
                                Image(systemName: selected.contains(id) || item["voted"].flag == true ? "checkmark.circle.fill" : "circle")
                                Text(item["text"].string ?? "")
                                Spacer()
                                if let count = item["count"].integer { Text("\(count) 票").foregroundStyle(.secondary) }
                            }
                        }.disabled(!canVote)
                    }
                }
                if canVote {
                    Button("提交投票") { confirm = true }.disabled(selected.isEmpty)
                }
                if let owner = response?["uid"].integer, owner == workspace.account?.identity.memberID, !locked {
                    Button("结束投票", role: .destructive) { closing = true }.disabled(busy)
                }
                if locked { Text("投票已结束。").foregroundStyle(.secondary) }
            }
            .navigationTitle("投票")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task { await load() }
            .confirmationDialog("提交所选选项？", isPresented: $confirm, titleVisibility: .visible) {
                Button("提交") { Task { await submit() } }
            }
            .confirmationDialog("结束这项投票？", isPresented: $closing, titleVisibility: .visible) {
                Button("结束投票", role: .destructive) { Task { await lock() } }
            }
        }
    }

    private func load() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let result = try await workspace.community.json("/api/vote/info/\(poll.id)")
            guard result["success"].flag != false, result["vote"]["id"].integer == poll.id else {
                throw ForumError.invalidResponse
            }
            response = result["vote"]
        } catch { self.error = error.localizedDescription }
    }

    private func submit() async {
        guard canVote, !selected.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await workspace.community.write("/api/vote/voteforitem", ["ids": .array(selected.sorted().map(JSONValue.integer))])
            selected = []
            await load()
        } catch { self.error = error.localizedDescription }
    }

    private func lock() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await workspace.community.write("/api/vote/lock/\(poll.id)", ["locked": .bool(true)])
            await load()
        } catch { self.error = error.localizedDescription }
    }
}
