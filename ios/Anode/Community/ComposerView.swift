import SwiftUI

enum ComposeMode: Identifiable {
    case new(String), reply(Int64, String), editTopic(Topic, String, Int64), editReply(Int64, Int64, String)
    var id: String {
        switch self {
        case .new: "new"
        case .reply(let id, _): "reply-\(id)"
        case .editTopic(let topic, _, _): "edit-\(topic.id)"
        case .editReply(_, let id, _): "edit-reply-\(id)"
        }
    }

    var hasTitle: Bool {
        switch self {
        case .new, .editTopic: true
        default: false
        }
    }
}

struct ComposerView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let mode: ComposeMode
    var completion: () -> Void
    @State private var title = ""
    @State private var content = ""
    @State private var board = "daily"
    @State private var rank: Int64 = 0
    @State private var preview = false
    @State private var pending = false
    @State private var error: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                if mode.hasTitle {
                    TextField("标题", text: $title)
                    if case .new = mode {
                        Picker("频道", selection: $board) {
                            ForEach((workspace.library.boards ?? Array(Board.defaults.dropFirst()))) {
                                Text($0.name).tag($0.id)
                            }
                        }
                    }
                    Picker("最低阅读等级", selection: $rank) {
                        ForEach(0...6, id: \.self) { Text("Lv.\($0)").tag(Int64($0)) }
                    }
                }
                Toggle("预览", isOn: $preview)
                if preview {
                    MarkdownBody(markdown: content)
                } else {
                    TextEditor(text: $content).frame(minHeight: 180).accessibilityLabel("Markdown 正文")
                }
                ImageAttachmentPicker { content += "\n![图片](\($0.absoluteString))\n" }
                if let error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote) }
            }
            .navigationTitle(mode.hasTitle ? "帖子编辑器" : "回复编辑器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.disabled(pending) }
                ToolbarItem(placement: .confirmationAction) {
                    if pending { ProgressView() }
                    else {
                        Button("提交") { work = Task { await submit() } }
                            .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || mode.hasTitle && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .onAppear(perform: configure)
            .onDisappear { work?.cancel() }
            .onChange(of: content) { _, value in
                if case .new = mode { workspace.updateLibrary { $0.draft = value } }
            }
        }
        .interactiveDismissDisabled(pending)
    }

    private func configure() {
        switch mode {
        case .new(let suggested):
            content = workspace.library.draft ?? ""
            if !suggested.isEmpty { board = suggested }
        case .reply(_, let initial), .editReply(_, _, let initial): content = initial
        case .editTopic(let topic, let initial, let requiredRank):
            title = topic.title
            content = initial
            rank = requiredRank
        }
    }

    private func submit() async {
        guard !pending else { return }
        pending = true
        defer { pending = false }
        let generation = workspace.generation
        do {
            let api = workspace.community
            let body = ["content": JSONValue.string(content)]
            switch mode {
            case .new:
                try await api.write("/api/content/new-discussion", body.merging(
                    ["title": .string(title), "category": .string(board), "rank": .integer(rank)]) { _, new in new },
                                    referer: "/new-discussion")
                if generation == workspace.generation { workspace.updateLibrary { $0.draft = nil } }
            case .reply(let id, _):
                try await api.write("/api/content/new-comment", body.merging(["postId": .integer(id)]) { _, new in new },
                                    referer: "/post-\(id)-1")
            case .editTopic(let topic, _, _):
                try await api.write("/api/content/edit-discussion", body.merging(
                    ["postId": .integer(topic.id), "title": .string(title), "rank": .integer(rank)]) { _, new in new },
                                    referer: "/post-\(topic.id)-1")
            case .editReply(let id, let comment, _):
                try await api.write("/api/content/edit-comment",
                                    body.merging(["commentId": .integer(comment)]) { _, new in new },
                                    referer: "/post-\(id)-1")
            }
            guard generation == workspace.generation, !Task.isCancelled else { return }
            completion()
            dismiss()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
