@preconcurrency import Citadel
import NIO
import NIOSSH
import SwiftUI

struct SSHTerminal: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    let hostID: UUID
    @State private var clients: [SSHClient] = []
    @State private var terminal = TerminalSession()
    @State private var session: Task<Void, Never>?
    @State private var focusRequest = 0
    @State private var error: String?
    @State private var approval: Approval?
    @State private var editor: SSHHost?
    @State private var showFiles = false

    private struct Approval {
        let id: UUID
        let name: String
        let fingerprint: String
    }

    private var host: SSHHost? { workspace.library.sshHosts?.first { $0.id == hostID } }

    var body: some View {
        VStack(spacing: 0) {
            if let error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote).padding() }
            GeometryReader { proxy in
                surface
                    .onAppear { fit(proxy.size) }
                    .onChange(of: proxy.size) { _, size in fit(size) }
            }
            if terminal.connected {
                keyBar
            } else if session == nil {
                Button("连接", systemImage: "terminal") { session = Task { await run() } }
                    .buttonStyle(.borderedProminent).padding().disabled(host == nil)
            } else { ProgressView().padding() }
        }
        .navigationTitle(host?.name ?? "SSH")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let host { Button("编辑") { editor = host }.disabled(session != nil) }
            if session != nil {
                Button("断开", systemImage: "xmark.circle", action: disconnect)
            }
            if !clients.isEmpty {
                Button("SFTP 文件", systemImage: "folder") { showFiles = true }
            }
            Button("复制终端文本", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = terminal.emulator.plainText()
            }
        }
        .sheet(item: $editor) { SSHEditor(host: $0) }
        .sheet(isPresented: $showFiles) {
            if let current = clients.last { SFTPBrowser(client: current) }
        }
        .confirmationDialog("验证并信任主机指纹？",
                            isPresented: Binding(get: { approval != nil }, set: { if !$0 { approval = nil } }),
                            titleVisibility: .visible, presenting: approval) { key in
            Button("保存已核对的指纹") {
                workspace.updateLibrary {
                    if let index = $0.sshHosts?.firstIndex(where: { $0.id == key.id }) {
                        $0.sshHosts?[index].fingerprint = key.fingerprint
                    }
                }
                approval = nil
            }
            Button("取消", role: .cancel) {}
        } message: { key in
            Text("\(key.name)\n\(key.fingerprint)\n请与服务端管理者提供的指纹核对。保存后手动重新连接。")
        }
        .onChange(of: terminal.connected) { _, connected in if connected { focusRequest += 1 } }
        .onDisappear(perform: disconnect)
        .onChange(of: scenePhase) { _, value in if value == .background { disconnect() } }
    }

    private func run() async {
        defer { session = nil }
        guard let host else { return }
        error = nil
        terminal.start(columns: terminal.columns, rows: terminal.rows)
        do {
            let connected = try await SSHConnections.connect(to: host, hosts: workspace.library.sshHosts ?? [])
            clients = connected
            guard let client = connected.last else { throw TerminalError.disconnected }
            defer { clients = []; terminal.detach() }
            do {
                let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                    wantReply: true, term: "xterm-256color", terminalCharacterWidth: terminal.columns,
                    terminalRowHeight: terminal.rows, terminalPixelWidth: 0, terminalPixelHeight: 0,
                    terminalModes: .init([.ECHO: 1])
                )
                let terminal = self.terminal
                try await client.withPTY(request) { @Sendable inbound, outbound in
                    let input = TerminalInput(writer: outbound)
                    let (messages, queue) = AsyncStream<PTYMessage>.makeStream()
                    let pump = Task {
                        for await message in messages {
                            switch message {
                            case .text(let text): try? await input.send(text)
                            case .resize(let columns, let rows): try? await input.resize(columns: columns, rows: rows)
                            }
                        }
                    }
                    defer { pump.cancel(); queue.finish() }
                    await MainActor.run {
                        terminal.attach(
                            output: { text in queue.yield(.text(text)) },
                            resized: { columns, rows in queue.yield(.resize(columns, rows)) }
                        )
                    }
                    for try await data in inbound {
                        try Task.checkCancellation()
                        switch data {
                        case .stdout(let buffer), .stderr(let buffer):
                            let bytes = Array(buffer.readableBytesView)
                            await MainActor.run { terminal.receive(bytes) }
                        }
                    }
                }
            } catch {
                await SSHConnections.close(connected)
                throw error
            }
            await SSHConnections.close(connected)
        } catch TerminalError.untrusted(let id, let name, let fingerprint) {
            approval = Approval(id: id, name: name, fingerprint: fingerprint)
        } catch let failure as TerminalError {
            if !Task.isCancelled { error = failure.localizedDescription }
        } catch {
            if !Task.isCancelled { self.error = "SSH 连接或终端会话失败，请检查主机和凭据。" }
        }
    }

    private var surface: some View {
        TerminalScreenView(terminal: terminal)
            .contentShape(Rectangle())
            .onTapGesture { focusRequest += 1 }
            .background(TerminalKeyboard(session: terminal, focusRequest: focusRequest).frame(width: 1, height: 1))
    }

    private var keyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                keyButton("Esc") { terminal.press(.escape) }
                keyButton("Tab") { terminal.press(.tab) }
                Button("Ctrl") { terminal.controlLatched.toggle() }
                    .buttonStyle(.borderedProminent).tint(terminal.controlLatched ? .orange : .gray)
                keyButton("^C") { terminal.output?("\u{03}") }
                keyButton("^D") { terminal.output?("\u{04}") }
                keyButton("↑") { terminal.press(.up) }
                keyButton("↓") { terminal.press(.down) }
                keyButton("←") { terminal.press(.left) }
                keyButton("→") { terminal.press(.right) }
                keyButton("Home") { terminal.press(.home) }
                keyButton("End") { terminal.press(.end) }
                keyButton("PgUp") { terminal.press(.pageUp) }
                keyButton("PgDn") { terminal.press(.pageDown) }
                ForEach(["|", "~", "/", "-", "_", "\\"], id: \.self) { symbol in
                    keyButton(symbol) { terminal.type(symbol) }
                }
                keyButton("粘贴") { if let text = UIPasteboard.general.string { terminal.paste(text) } }
                Button("键盘", systemImage: "keyboard") { focusRequest += 1 }.buttonStyle(.bordered)
            }
            .padding(.horizontal).padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func keyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.bordered).font(.system(.callout, design: .monospaced))
    }

    private func fit(_ size: CGSize) {
        let columns = Int((size.width - TerminalScreenView.inset * 2) / TerminalScreenView.metrics.width)
        let rows = Int(size.height / TerminalScreenView.metrics.height)
        guard columns >= 10, rows >= 3 else { return }
        terminal.resize(columns: columns, rows: rows)
    }

    private func disconnect() {
        session?.cancel()
        showFiles = false
        let live = clients
        clients = []
        terminal.detach()
        Task { await SSHConnections.close(live) }
    }
}


private enum PTYMessage: Sendable {
    case text(String)
    case resize(Int, Int)
}

// Citadel's writer contains only a thread-safe NIO Channel.
private struct TerminalInput: @unchecked Sendable {
    let writer: TTYStdinWriter
    func send(_ text: String) async throws { try await writer.write(ByteBuffer(string: text)) }
    func resize(columns: Int, rows: Int) async throws {
        try await writer.changeSize(cols: columns, rows: rows, pixelWidth: 0, pixelHeight: 0)
    }
}
