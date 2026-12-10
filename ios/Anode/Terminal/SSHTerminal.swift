@preconcurrency import Citadel
import NIO
import NIOSSH
import SwiftUI

struct SSHTerminal: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    let hostID: UUID
    @State private var clients: [SSHClient] = []
    @State private var writer: TerminalInput?
    @State private var session: Task<Void, Never>?
    @State private var output = ""
    @State private var line = ""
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
            ScrollViewReader { reader in
                ScrollView {
                    Text(output)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .id("end")
                }
                .onChange(of: output) { reader.scrollTo("end", anchor: .bottom) }
            }
            if writer != nil {
                HStack {
                    TextField("终端输入", text: $line).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced)).onSubmit(submit)
                    Button("中断", systemImage: "stop.circle") { send("\u{03}") }.labelStyle(.iconOnly)
                    Button("发送", systemImage: "return", action: submit).labelStyle(.iconOnly)
                }
                .padding().background(.bar)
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
        .onDisappear(perform: disconnect)
        .onChange(of: scenePhase) { _, value in if value == .background { disconnect() } }
    }

    private func run() async {
        defer { session = nil }
        guard let host else { return }
        output = ""
        error = nil
        do {
            let connected = try await SSHConnections.connect(to: host, hosts: workspace.library.sshHosts ?? [])
            clients = connected
            guard let client = connected.last else { throw TerminalError.disconnected }
            defer { clients = []; writer = nil }
            do {
                let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                    wantReply: true, term: "dumb", terminalCharacterWidth: 80, terminalRowHeight: 24,
                    terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: .init([.ECHO: 1])
                )
                try await client.withPTY(request) { @Sendable inbound, outbound in
                    let input = TerminalInput(writer: outbound)
                    await MainActor.run { self.writer = input }
                    for try await data in inbound {
                        try Task.checkCancellation()
                        switch data {
                        case .stdout(let buffer), .stderr(let buffer):
                            let text = String(decoding: buffer.readableBytesView, as: UTF8.self)
                            await self.append(text)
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

    private func append(_ text: String) {
        let clean = text.replacingOccurrences(of: #"\x1B\[[0-?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
        output.append(clean.filter { $0 == "\n" || $0 == "\t" || !$0.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0)
        }) })
        if output.count > 80_000 { output = String(output.suffix(48_000)) }
    }

    private func submit() {
        let value = line
        line = ""
        send(value + "\n")
    }

    private func send(_ line: String) {
        guard let writer else { return }
        Task {
            do { try await writer.send(line) }
            catch { self.error = "终端输入发送失败。" }
        }
    }

    private func disconnect() {
        session?.cancel()
        showFiles = false
        let live = clients
        clients = []
        writer = nil
        Task { await SSHConnections.close(live) }
    }
}


// Citadel's writer contains only a thread-safe NIO Channel.
private struct TerminalInput: @unchecked Sendable {
    let writer: TTYStdinWriter
    func send(_ line: String) async throws { try await writer.write(ByteBuffer(string: line)) }
}
