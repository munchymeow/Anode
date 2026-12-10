import SwiftUI
import UniformTypeIdentifiers

private struct BackupDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw BackupError.format }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct LocalBackup: Codable {
    let source: String
    let version: Int
    let memberID: Int64?
    let favorites: [Topic]
    let history: [ReadingRecord]
    let boards: [Board]?
    let hiddenBoards: Set<String>?
    let draft: String?
    let drafts: [String: EditorDraft]?
    let assets: [AssetRecord]?
    let mutedTerms: [String]?

    @MainActor init(workspace: Workspace) {
        source = "Anode iOS"
        version = 1
        memberID = workspace.account?.identity.memberID
        favorites = workspace.library.favorites
        history = workspace.library.history
        boards = workspace.library.boards
        hiddenBoards = workspace.library.hiddenBoards
        draft = workspace.library.draft
        drafts = workspace.library.drafts
        assets = workspace.library.assets
        mutedTerms = workspace.library.mutedTerms
    }

    func verify(destination: Int64?) throws {
        guard source == "Anode iOS", version == 1, memberID == destination,
              Set(favorites.map(\.id)).count == favorites.count,
              Set(history.map(\.id)).count == history.count,
              favorites.allSatisfy({ $0.id > 0 }),
              history.allSatisfy({ $0.id > 0 && $0.page > 0 }),
              boards?.allSatisfy({ !$0.id.isEmpty && Board.valid($0.id) }) ?? true else { throw BackupError.format }
        if let boards, Set(boards.map(\.id)).count != boards.count { throw BackupError.format }
    }
}

struct BackupView: View {
    @Environment(Workspace.self) private var workspace
    @State private var password = ""
    @State private var imported: Data?
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: LocalBackup?
    @State private var pendingAndroid: AndroidBackupImport?
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                SecureField("备份口令", text: $password)
                Button("导出加密备份") { Task { await export() } }.disabled(password.count < 8 || busy)
                Button("选择备份文件") { importing = true }.disabled(busy)
                if let imported {
                    let plainAndroid = AndroidBackupImport.isAndroidPayload(imported)
                    Button(plainAndroid ? "预览 Android 明文备份" : "校验并预览恢复") { Task { await inspect() } }
                        .disabled((password.isEmpty && !plainAndroid) || busy)
                }
                if busy { ProgressView() }
                if let status { Text(status).font(.footnote) }
            } header: {
                Text("加密备份")
            } footer: {
                Text("备份包含当前账户的本地收藏、足迹、频道、草稿及 VPS 账本。Android 版加密备份可选择文件后合并导入收藏、资产、补货监控、探针面板和过滤词，其余数据不会导入。")
            }
        }
        .navigationTitle("备份与恢复")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "Anode-iOS-Backup") { result in
            switch result {
            case .success: status = "加密备份已保存。"
            case .failure(let error): status = error.localizedDescription
            }
            document = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let permitted = url.startAccessingSecurityScopedResource()
                defer { if permitted { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 25_000_000 else { throw BackupError.format }
                imported = try Data(contentsOf: url, options: [.mappedIfSafe])
                status = "备份已选择。输入对应口令后校验。"
            } catch { status = error.localizedDescription }
        }
        .confirmationDialog("恢复到当前账号？",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { backup in
            Button("替换当前账号的本地记录", role: .destructive) {
                guard (try? backup.verify(destination: workspace.account?.identity.memberID)) != nil else { return }
                workspace.updateLibrary {
                    $0.favorites = backup.favorites
                    $0.history = backup.history
                    $0.boards = backup.boards
                    $0.hiddenBoards = backup.hiddenBoards
                    $0.draft = backup.draft
                    $0.drafts = backup.drafts
                    $0.assets = backup.assets
                    $0.mutedTerms = backup.mutedTerms
                    $0.savedPages = nil
                }
                if workspace.failure == nil { status = "恢复完成。" }
                imported = nil
                pending = nil
            }
        } message: { backup in
            Text("包含 \(backup.favorites.count) 条收藏和 \(backup.history.count) 条阅读足迹。")
        }
        .confirmationDialog("合并 Android 备份？",
                            isPresented: Binding(get: { pendingAndroid != nil }, set: { if !$0 { pendingAndroid = nil } }),
                            titleVisibility: .visible, presenting: pendingAndroid) { backup in
            Button("合并到当前账号") {
                do {
                    let summary = try workspace.importAndroidBackup(backup)
                    status = "已合并 \(summary.favorites) 条收藏、\(summary.assets) 条资产、\(summary.watches) 个补货监控、\(summary.panels) 个探针面板、\(summary.mutedTerms) 个过滤词。"
                } catch { status = error.localizedDescription }
                imported = nil
                pendingAndroid = nil
            }
        } message: { backup in
            let summary = backup.summary
            Text("""
                可导入 \(summary.favorites) 条收藏、\(summary.drafts) 份草稿（仅属于当前账号的）、\(summary.assets) 条资产、\(summary.watches) 个补货监控、\(summary.panels) 个探针面板、\(summary.mutedTerms) 个过滤词。已有记录保持不变。
                \(summary.skipped.joined(separator: "\n"))
                """)
        }
    }

    private func export() async {
        busy = true
        defer { busy = false }
        do {
            let payload = try JSONEncoder().encode(LocalBackup(workspace: workspace))
            let passphrase = password
            let data = try await Task.detached { try BackupEnvelope.seal(payload, password: passphrase) }.value
            document = BackupDocument(data)
            password = ""
            exporting = true
        } catch { status = error.localizedDescription }
    }

    private func inspect() async {
        guard let imported else { return }
        busy = true
        defer { busy = false }
        do {
            let passphrase = password
            let bytes: Data
            if AndroidBackupImport.isAndroidPayload(imported) {
                bytes = imported
            } else {
                bytes = try await Task.detached { try BackupEnvelope.open(imported, password: passphrase) }.value
            }
            if AndroidBackupImport.isAndroidPayload(bytes) {
                pendingAndroid = try AndroidBackupImport(payload: bytes)
                password = ""
                return
            }
            let backup = try JSONDecoder().decode(LocalBackup.self, from: bytes)
            try backup.verify(destination: workspace.account?.identity.memberID)
            password = ""
            pending = backup
        } catch { status = error.localizedDescription }
    }
}
