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
    private enum EditorTab: String, CaseIterable, Identifiable {
        case write = "编写"
        case preview = "预览"
        var id: String { rawValue }
    }

    private enum Field: Hashable {
        case title
    }

    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let mode: ComposeMode
    var completion: () -> Void
    @State private var title = ""
    @State private var content = ""
    @State private var board = "daily"
    @State private var rank: Int64 = 0
    @State private var tab = EditorTab.write
    @State private var pending = false
    @State private var stickers = false
    @State private var insertion = ""
    @State private var error: String?
    @State private var work: Task<Void, Never>?
    @State private var saveTask: Task<Void, Never>?
    @State private var restored = false
    @State private var submitted = false
    @State private var draftSaved = false
    @State private var editorSession: UUID?
    @State private var saveRevision = UUID()
    @State private var initial = EditorDraft(key: "")
    @State private var bodyFocusRevision = 0
    @State private var wantsBodyFocus = false
    @FocusState private var focused: Field?

    private var boards: [Board] {
        workspace.availableBoards
    }

    private var selectedBoardName: String {
        boards.first(where: { $0.id == board })?.name ?? board
    }

    private var titleText: String {
        mode.hasTitle ? (tab == .preview ? "预览帖子" : "帖子编辑器") : "回复"
    }

    private var modeDetail: String {
        switch mode {
        case .new: "发布到 \(selectedBoardName)"
        case .reply(let id, _): "回复主题 #\(id)"
        case .editTopic(let topic, _, _): "编辑主题 #\(topic.id)"
        case .editReply(let id, let comment, _): "编辑主题 #\(id) 的回复 #\(comment)"
        }
    }

    private var canSubmit: Bool {
        !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!mode.hasTitle || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if mode.hasTitle { titleField }
                    contextBar
                    if restored { restoredBanner }
                    Picker("编辑模式", selection: $tab) {
                        ForEach(EditorTab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: tab) { _, value in
                        if value == .preview { dismissEditorFocus() }
                    }
                    editorSurface
                    if let error { ErrorState(message: error) }
                }
                .padding(.horizontal, Space.page)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.groupedBackground)
            .contentLinks()
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(pending)
                        .accessibilityIdentifier("composer.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if pending {
                        ProgressView().controlSize(.small).accessibilityLabel("正在提交")
                    } else {
                        Button("提交") { work = Task { await submit() } }
                            .fontWeight(.semibold)
                            .disabled(!canSubmit)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if tab == .write { markdownToolbar }
            }
            .sheet(isPresented: $stickers) {
                StickerPicker { token in
                    if #available(iOS 18, *) { insertion = token }
                    else { content += token }
                    stickers = false
                }
            }
            .onAppear(perform: configure)
            .onDisappear {
                work?.cancel()
                saveTask?.cancel()
                saveNow()
            }
            .onChange(of: content) { scheduleSave() }
            .onChange(of: title) { scheduleSave() }
            .onChange(of: board) { scheduleSave() }
        }
        .interactiveDismissDisabled(pending)
    }

    private var titleField: some View {
        TextField("帖子标题", text: $title, axis: .vertical)
            .font(AnodeFont.pageTitle)
            .lineLimit(1...4)
            .textInputAutocapitalization(.sentences)
            .submitLabel(.next)
            .focused($focused, equals: .title)
            .onSubmit { requestBodyFocus() }
            .accessibilityLabel("帖子标题")
            .accessibilityIdentifier("composer.title")
            .padding(.vertical, Space.xs)
            .overlay(alignment: .bottom) { Divider() }
    }

    private var contextBar: some View {
        HStack(spacing: Space.xs) {
            if case .new = mode {
                Menu {
                    Picker("频道", selection: $board) {
                        ForEach(boards) { Text($0.name).tag($0.id) }
                    }
                } label: {
                    Label(selectedBoardName, systemImage: "square.grid.2x2")
                }
            } else {
                Label(modeDetail, systemImage: mode.hasTitle ? "pencil.line" : "text.bubble")
            }
            if mode.hasTitle {
                Menu {
                    Picker("最低阅读等级", selection: $rank) {
                        ForEach(0...6, id: \.self) { Text("Lv.\($0)").tag(Int64($0)) }
                    }
                } label: {
                    Label("Lv.\(rank)", systemImage: "person.badge.key")
                }
            }
            Spacer(minLength: Space.xs)
            Label(draftSaved ? "草稿已保存" : "自动保存", systemImage: draftSaved ? "checkmark.circle" : "internaldrive")
                .foregroundStyle(draftSaved ? Palette.success : Palette.tertiaryText)
        }
        .font(AnodeFont.metadata)
        .labelStyle(.titleAndIcon)
        .foregroundStyle(Palette.secondaryText)
    }

    private var restoredBanner: some View {
        HStack(alignment: .top, spacing: Space.xs) {
            Image(systemName: "arrow.uturn.backward.circle")
                .foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("已恢复上次未提交的草稿").font(AnodeFont.secondary.weight(.semibold))
                Text("内容会自动保存在此设备，提交或放弃后清除。").font(AnodeFont.metadata).foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: Space.xs)
            Button("放弃", role: .destructive, action: discard)
                .font(AnodeFont.metadata.weight(.semibold))
        }
        .padding(Space.s)
        .background(Palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.input))
    }

    @ViewBuilder private var editorSurface: some View {
        if tab == .write {
            ZStack(alignment: .topLeading) {
                MarkdownTextEditor(
                    text: $content,
                    insertion: $insertion,
                    focusRevision: bodyFocusRevision,
                    wantsFocus: wantsBodyFocus
                )
                    .frame(minHeight: 320)
                    .padding(Space.xs)
                if content.isEmpty {
                    Text(mode.hasTitle ? "写下正文，支持 Markdown、代码块和图片…" : "写下你的回复…")
                        .font(AnodeFont.body)
                        .foregroundStyle(Palette.tertiaryText)
                        .padding(.horizontal, Space.s + 5)
                        .padding(.vertical, Space.s)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 320)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.input))
            .overlay(RoundedRectangle(cornerRadius: Radius.input).stroke(Palette.separator.opacity(0.55), lineWidth: 0.5))
        } else {
            Group {
                if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    EmptyState(title: "没有可预览的内容", systemImage: "doc.text.magnifyingglass",
                               message: "返回编写模式开始输入。")
                        .frame(minHeight: 220)
                } else {
                    MarkdownBody(markdown: content)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(Space.m)
            .frame(minHeight: 320, alignment: .top)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.input))
            .overlay(RoundedRectangle(cornerRadius: Radius.input).stroke(Palette.separator.opacity(0.55), lineWidth: 0.5))
        }
    }

    private var markdownToolbar: some View {
        HStack(spacing: Space.xs) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.xxs) {
                    markdownButton("表情", image: "face.smiling") { stickers = true }
                    markdownButton("粗体", image: "bold") { append("**粗体**") }
                    markdownButton("引用", image: "text.quote") { append("> 引用") }
                    markdownButton("行内代码", image: "chevron.left.forwardslash.chevron.right") { append("`代码`") }
                    markdownButton("代码块", image: "curlybraces") { append("```swift\n// 代码\n```") }
                    markdownButton("链接", image: "link") { append("[链接](https://)") }
                    ImageAttachmentPicker(compact: true) { url in
                        append("![图片](\(url.absoluteString))")
                    }
                }
            }
            Button {
                dismissEditorFocus()
            } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("收起键盘")
            .accessibilityIdentifier("composer.dismiss-keyboard")
        }
        .padding(.horizontal, Space.s)
        .frame(minHeight: 44)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func markdownButton(_ label: String, image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.secondaryText)
        .accessibilityLabel(label)
        .help(label)
    }

    private func append(_ markdown: String) {
        guard tab == .write else { return }
        if content.isEmpty {
            content = markdown
        } else {
            let separator = content.hasSuffix("\n") ? "\n" : "\n\n"
            content += separator + markdown
        }
        requestBodyFocus()
        Haptics.selection()
    }

    private func requestBodyFocus() {
        focused = nil
        wantsBodyFocus = true
        bodyFocusRevision &+= 1
    }

    private func dismissEditorFocus() {
        focused = nil
        wantsBodyFocus = false
        bodyFocusRevision &+= 1
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }

    private func configure() {
        guard editorSession == nil else { return }
        editorSession = workspace.generation
        switch mode {
        case .new(let suggested):
            content = ""
            if !suggested.isEmpty { board = suggested }
        case .reply(_, let text), .editReply(_, _, let text): content = text
        case .editTopic(let topic, let text, let requiredRank):
            title = topic.title
            content = text
            rank = requiredRank
        }
        initial = EditorDraft(key: mode.draftKey, title: title, content: content, board: board)
        if let saved = workspace.library.draft(for: mode.draftKey), saved.title != initial.title || saved.content != initial.content {
            title = saved.title.isEmpty ? title : saved.title
            content = saved.content
            if case .new = mode, !saved.board.isEmpty { board = saved.board }
            restored = true
            draftSaved = true
        }
        if mode.hasTitle, title.isEmpty { focused = .title }
        else { requestBodyFocus() }
    }

    private func current() -> EditorDraft {
        EditorDraft(key: mode.draftKey, title: title, content: content, board: board)
    }

    private func scheduleSave() {
        saveRevision = UUID()
        draftSaved = false
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    /// Stores the editor state, or clears the slot when nothing differs from the text the editor opened with.
    private func saveNow() {
        guard !submitted, let editorSession, editorSession == workspace.generation else { return }
        let revision = UUID()
        saveRevision = revision
        let value = current()
        let unchanged = value.title == initial.title && value.content == initial.content
        workspace.autosaveDraft(value, remove: unchanged, session: editorSession) { success in
            guard saveRevision == revision, !submitted else { return }
            draftSaved = success && !unchanged && !value.isEmpty
        }
    }

    private func discard() {
        guard editorSession == workspace.generation else { return }
        saveRevision = UUID()
        saveTask?.cancel()
        title = initial.title
        content = initial.content
        restored = false
        draftSaved = false
        workspace.updateLibrary { $0.discardDraft(mode.draftKey) }
    }

    private func submit() async {
        guard editorSession == workspace.generation, !pending, canSubmit else { return }
        pending = true
        error = nil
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
            submitted = true
            saveTask?.cancel()
            workspace.updateLibrary { $0.discardDraft(mode.draftKey) }
            Haptics.success()
            completion()
            dismiss()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
            Haptics.failure()
        }
    }
}

/// A UIKit-backed editor keeps IME-owned text, selections, and marked pinyin text intact while
/// SwiftUI state updates after every character. SwiftUI TextEditor with an external selection
/// binding can replace the marked range during Chinese composition on iOS 18 and later.
struct MarkdownTextEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var insertion: String
    let focusRevision: Int
    let wantsFocus: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let editor = UITextView()
        editor.delegate = context.coordinator
        editor.backgroundColor = .clear
        editor.font = .preferredFont(forTextStyle: .body)
        editor.adjustsFontForContentSizeCategory = true
        editor.textContainerInset = .zero
        editor.textContainer.lineFragmentPadding = 0
        editor.isScrollEnabled = false
        editor.showsVerticalScrollIndicator = false
        editor.keyboardDismissMode = .interactive
        editor.autocapitalizationType = .sentences
        editor.autocorrectionType = .default
        editor.spellCheckingType = .default
        editor.accessibilityLabel = "Markdown 正文"
        editor.accessibilityIdentifier = "composer.body"
        editor.text = text
        style(editor)
        return editor
    }

    func updateUIView(_ editor: UITextView, context: Context) {
        context.coordinator.parent = self
        style(editor)

        Self.synchronizeBoundText(text, to: editor)

        if !insertion.isEmpty, editor.markedTextRange == nil {
            let current = editor.text ?? ""
            let selected = clamp(editor.selectedRange, to: current.utf16.count)
            let updated = (current as NSString).replacingCharacters(in: selected, with: insertion)
            editor.text = updated
            let cursor = NSRange(location: selected.location + (insertion as NSString).length, length: 0)
            editor.selectedRange = cursor
            if text != updated { text = updated }
            Task { @MainActor in insertion = "" }
        }

        context.coordinator.updateFocus(editor, revision: focusRevision, wantsFocus: wantsFocus)

    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(320, ceil(measured.height)))
    }

    private func style(_ editor: UITextView) {
        let font = UIFont.preferredFont(forTextStyle: .body)
        if editor.font != font { editor.font = font }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = Leading.reading
        editor.typingAttributes[.font] = font
        editor.typingAttributes[.paragraphStyle] = paragraph
    }

    private func clamp(_ range: NSRange, to utf16Length: Int) -> NSRange {
        let location = min(range.location, utf16Length)
        return NSRange(location: location, length: min(range.length, utf16Length - location))
    }

    /// Synchronizes external edits only outside an active IME composition. During composition,
    /// UITextView temporarily owns the text in its marked range.
    @discardableResult
    static func synchronizeBoundText(_ value: String, to editor: UITextView) -> Bool {
        guard editor.markedTextRange == nil, editor.text != value else { return false }
        let selection = editor.selectedRange
        editor.text = value
        let length = (value as NSString).length
        let location = min(selection.location, length)
        editor.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
        return true
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownTextEditor
        private var handledFocusRevision = -1

        init(_ parent: MarkdownTextEditor) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            if parent.text != textView.text { parent.text = textView.text }
        }

        func updateFocus(_ editor: UITextView, revision: Int, wantsFocus: Bool) {
            guard revision != handledFocusRevision else { return }
            handledFocusRevision = revision
            Task { @MainActor in
                if wantsFocus, editor.markedTextRange == nil, !editor.isFirstResponder {
                    editor.becomeFirstResponder()
                    editor.selectedRange = NSRange(location: editor.text.utf16.count, length: 0)
                } else if !wantsFocus, editor.markedTextRange == nil, editor.isFirstResponder {
                    editor.resignFirstResponder()
                }
            }
        }

    }
}
