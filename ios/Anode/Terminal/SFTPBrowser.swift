@preconcurrency import Citadel
import Logging
import NIO
import SwiftUI
import UniformTypeIdentifiers

struct SFTPBrowser: View {
    nonisolated private static let maximum = 32 * 1_024 * 1_024
    @Environment(\.dismiss) private var dismiss
    let client: SSHClient
    @State private var sftp: SFTPClient?
    @State private var path = "."
    @State private var entries: [SFTPPathComponent] = []
    @State private var busy = true
    @State private var error: String?
    @State private var importing = false
    @State private var makeFolder = false
    @State private var folder = ""
    @State private var file: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(path).font(.footnote.monospaced()).textSelection(.enabled)
                    if let error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote) }
                    if busy { ProgressView() }
                    if let file { ShareLink(item: file) { Label("导出 \(file.lastPathComponent)", systemImage: "square.and.arrow.up") } }
                }
                if path != "/" && path != "." {
                    Button("上一级目录", systemImage: "arrow.up") {
                        let parent = (path as NSString).deletingLastPathComponent
                        Task { await list(parent.isEmpty ? "/" : parent) }
                    }.disabled(busy)
                }
                ForEach(entries, id: \.filename) { entry in
                    let directory = entry.attributes.permissions.map { $0 & 0xF000 == 0x4000 }
                        ?? entry.longname.hasPrefix("d")
                    Button {
                        if directory { Task { await list(join(entry.filename)) } }
                        else { Task { await download(entry.filename) } }
                    } label: {
                        Label(entry.filename, systemImage: directory ? "folder" : "doc")
                    }.disabled(busy)
                }
            }
            .navigationTitle("SFTP")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("上传文件", systemImage: "square.and.arrow.up") { importing = true }
                        Button("新建文件夹", systemImage: "folder.badge.plus") { makeFolder = true }
                    } label: { Label("文件操作", systemImage: "ellipsis.circle") }
                    .disabled(busy || sftp == nil)
                }
            }
        }
        .task {
            do {
                var logger = Logger(label: "org.munchymeow.anode.sftp")
                logger.logLevel = .critical
                sftp = try await client.openSFTP(logger: logger)
                await list(".")
            } catch {
                busy = false
                self.error = "无法打开 SFTP 通道。"
            }
        }
        .onDisappear {
            if let sftp { Task { try? await sftp.close() } }
            if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                Task { await upload(url) }
            } catch { self.error = error.localizedDescription }
        }
        .alert("新建文件夹", isPresented: $makeFolder) {
            TextField("文件夹名", text: $folder)
            Button("创建") {
                let name = folder
                folder = ""
                Task { await createFolder(name) }
            }
            Button("取消", role: .cancel) { folder = "" }
        }
    }

    private func list(_ destination: String) async {
        guard let sftp else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let resolved = try await sftp.getRealPath(atPath: destination)
            let rows = try await sftp.listDirectory(atPath: resolved).flatMap(\.components)
            guard !Task.isCancelled else { return }
            var seen = Set<String>()
            entries = rows.filter { validName($0.filename) && seen.insert($0.filename).inserted }
                .sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
            path = resolved
        } catch { self.error = "无法读取远端目录。" }
    }

    private func createFolder(_ name: String) async {
        guard validName(name), let sftp, !busy else { error = "文件夹名无效。"; return }
        busy = true
        defer { busy = false }
        do {
            try await sftp.createDirectory(atPath: join(name))
            await list(path)
        } catch { self.error = "无法创建远端文件夹。" }
    }

    private func upload(_ url: URL) async {
        guard let sftp, !busy, validName(url.lastPathComponent) else { return }
        busy = true
        error = nil
        defer { busy = false }
        let permitted = url.startAccessingSecurityScopedResource()
        defer { if permitted { url.stopAccessingSecurityScopedResource() } }
        do {
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maximum else {
                throw TerminalError.fileTooLarge
            }
            let bytes = try Data(contentsOf: url)
            guard bytes.count <= Self.maximum else { throw TerminalError.fileTooLarge }
            try await sftp.withFile(filePath: join(url.lastPathComponent), flags: [.write, .create, .forceCreate]) { file in
                for start in stride(from: 0, to: bytes.count, by: 32_768) {
                    let end = min(start + 32_768, bytes.count)
                    try Task.checkCancellation()
                    try await file.write(ByteBuffer(bytes: bytes[start..<end]), at: UInt64(start))
                }
            }
            await list(path)
        } catch let error as TerminalError {
            self.error = error.localizedDescription
        } catch { self.error = "上传失败。远端同名文件会阻止上传。" }
    }

    private func download(_ name: String) async {
        guard let sftp, !busy, validName(name) else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let data = try await sftp.withFile(filePath: join(name), flags: .read) { file in
                var bytes = Data()
                while true {
                    try Task.checkCancellation()
                    let buffer = try await file.read(from: UInt64(bytes.count), length: 32_768)
                    if buffer.readableBytes == 0 { return bytes }
                    guard bytes.count + buffer.readableBytes <= Self.maximum else { throw TerminalError.fileTooLarge }
                    bytes.append(contentsOf: buffer.readableBytesView)
                }
            }
            guard !Task.isCancelled else { return }
            let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let target = directory.appending(path: name)
            do { try data.write(to: target, options: [.atomic, .completeFileProtection]) }
            catch { try? FileManager.default.removeItem(at: directory); throw error }
            if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            file = target
        } catch let error as TerminalError {
            self.error = error.localizedDescription
        } catch { self.error = "无法下载远端文件。" }
    }

    private func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    private func join(_ name: String) -> String { path.hasSuffix("/") ? path + name : path + "/" + name }
}
