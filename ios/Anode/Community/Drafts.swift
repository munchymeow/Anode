import SwiftUI

/// A saved editor state. Keys match Android so imported drafts land in the same slots.
struct EditorDraft: Codable, Identifiable, Equatable, Sendable {
    var key: String
    var title = ""
    var content = ""
    var board = "daily"
    var updated = Date()

    var id: String { key }

    static let newTopicKey = "new_topic"
    static func replyKey(_ topic: Int64) -> String { "reply_\(topic)" }
    static func editTopicKey(_ topic: Int64) -> String { "edit_topic_\(topic)" }
    static func editReplyKey(_ comment: Int64) -> String { "edit_reply_\(comment)" }

    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var kind: String {
        if key == Self.newTopicKey { return "新帖子" }
        if key.hasPrefix("reply_") { return "回复 #\(key.dropFirst(6))" }
        if key.hasPrefix("edit_topic_") { return "编辑帖子 #\(key.dropFirst(11))" }
        if key.hasPrefix("edit_reply_") { return "编辑回复 #\(key.dropFirst(11))" }
        return key
    }
}

extension ComposeMode {
    var draftKey: String {
        switch self {
        case .new: EditorDraft.newTopicKey
        case .reply(let topic, _): EditorDraft.replyKey(topic)
        case .editTopic(let topic, _, _): EditorDraft.editTopicKey(topic.id)
        case .editReply(_, let comment, _): EditorDraft.editReplyKey(comment)
        }
    }
}

extension LocalLibrary {
    /// Drafts including the single draft older builds stored before keyed drafts existed.
    var allDrafts: [EditorDraft] {
        var result = (drafts ?? [:]).values.filter { !$0.isEmpty }
        if let legacy = draft, !legacy.isEmpty, !result.contains(where: { $0.key == EditorDraft.newTopicKey }) {
            result.append(EditorDraft(key: EditorDraft.newTopicKey, content: legacy))
        }
        return result.sorted { $0.updated > $1.updated }
    }

    func draft(for key: String) -> EditorDraft? {
        if let value = drafts?[key], !value.isEmpty { return value }
        guard key == EditorDraft.newTopicKey, let draft, !draft.isEmpty else { return nil }
        return EditorDraft(key: key, content: draft)
    }

    mutating func store(_ value: EditorDraft) {
        if value.key == EditorDraft.newTopicKey { draft = nil }
        var all = drafts ?? [:]
        if value.isEmpty { all[value.key] = nil } else { all[value.key] = value }
        drafts = all
    }

    mutating func discardDraft(_ key: String) {
        if key == EditorDraft.newTopicKey { draft = nil }
        drafts?[key] = nil
    }
}

struct DraftsView: View {
    @Environment(Workspace.self) private var workspace
    @State private var composing = false

    var body: some View {
        Group {
            if workspace.library.allDrafts.isEmpty {
                EmptyState(title: "暂无草稿", systemImage: "square.and.pencil",
                           message: "编辑器会自动保存未提交的内容。")
            } else {
                List {
                    ForEach(workspace.library.allDrafts) { item in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.xs) {
                                Label(item.kind, systemImage: draftIcon(item))
                                    .font(AnodeFont.metadata.weight(.medium))
                                    .foregroundStyle(Palette.accent)
                                Spacer()
                                Text(item.updated.formatted(date: .abbreviated, time: .shortened))
                                    .font(AnodeFont.metadata)
                                    .foregroundStyle(Palette.tertiaryText)
                            }
                            if !item.title.isEmpty {
                                Text(item.title)
                                    .font(AnodeFont.rowTitle)
                                    .foregroundStyle(Palette.text)
                                    .lineLimit(2)
                            }
                            Text(item.content.isEmpty ? "（无正文）" : item.content)
                                .font(AnodeFont.secondary)
                                .foregroundStyle(Palette.secondaryText)
                                .lineLimit(3)
                            if item.key == EditorDraft.newTopicKey {
                                Button("继续编辑", systemImage: "square.and.pencil") { composing = true }
                                    .font(AnodeFont.metadata.weight(.semibold))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Palette.accent)
                            } else {
                                Text("打开对应帖子即可继续编辑。")
                                    .font(AnodeFont.metadata)
                                    .foregroundStyle(Palette.tertiaryText)
                            }
                        }
                        .padding(.vertical, Space.xs)
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                workspace.updateLibrary { $0.discardDraft(item.key) }
                            }
                        }
                        .contextMenu {
                            Button("删除草稿", systemImage: "trash", role: .destructive) {
                                workspace.updateLibrary { $0.discardDraft(item.key) }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .contentMargins(.bottom, Space.xl, for: .scrollContent)
            }
        }
        .navigationTitle("草稿")
        .toolbar(.hidden, for: .tabBar)
        .sheet(isPresented: $composing) { ComposerView(mode: .new("")) {} }
    }

    private func draftIcon(_ item: EditorDraft) -> String {
        if item.key == EditorDraft.newTopicKey { return "doc.badge.plus" }
        if item.key.hasPrefix("edit_") { return "pencil.line" }
        return "text.bubble"
    }
}
