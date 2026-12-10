import SwiftUI
import UniformTypeIdentifiers

struct SSHHostList: View {
    @Environment(Workspace.self) private var workspace
    @State private var add: SSHHost?

    var body: some View {
        List {
            ForEach(workspace.library.sshHosts ?? []) { host in
                NavigationLink {
                    SSHTerminal(hostID: host.id)
                } label: {
                    VStack(alignment: .leading) {
                        Text(host.name).font(.headline)
                        Text("\(host.username)@\(host.address):\(host.port)")
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay {
            if workspace.library.sshHosts?.isEmpty != false {
                ContentUnavailableView("暂无 SSH 主机", systemImage: "terminal")
            }
        }
        .navigationTitle("SSH 主机")
        .toolbar { Button("添加主机", systemImage: "plus") { add = SSHHost() } }
        .sheet(item: $add) { SSHEditor(host: $0) }
    }
}

struct SSHEditor: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State var host: SSHHost
    @State private var password = ""
    @State private var privateKey = ""
    @State private var error: String?
    @State private var importing = false
    @State private var removing = false

    private var original: SSHHost? { workspace.library.sshHosts?.first { $0.id == host.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section("主机") {
                    TextField("名称", text: $host.name)
                    TextField("域名或 IP", text: $host.address).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("端口", value: $host.port, format: .number.grouping(.never)).keyboardType(.numberPad)
                    TextField("用户名", text: $host.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("跳板", selection: $host.jump) {
                        Text("直连").tag(UUID?.none)
                        ForEach((workspace.library.sshHosts ?? []).filter { $0.id != host.id }) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                    if let fingerprint = original?.fingerprint {
                        Text(fingerprint).font(.caption.monospaced()).textSelection(.enabled)
                        Button("重置信任的指纹", role: .destructive) {
                            host.fingerprint = nil
                            workspace.updateLibrary {
                                if let index = $0.sshHosts?.firstIndex(where: { $0.id == host.id }) {
                                    $0.sshHosts?[index].fingerprint = nil
                                }
                            }
                        }
                    }
                }
                Section("凭据") {
                    Toggle("使用 OpenSSH 私钥", isOn: $host.keyFile)
                    if host.keyFile {
                        Button(privateKey.isEmpty ? "选择私钥文件" : "私钥文件已选择", systemImage: "key") {
                            importing = true
                        }
                    }
                    SecureField(host.keyFile ? "私钥口令" : "密码", text: $password)
                    if original != nil { Text("凭据留空且登录方式相同时保留已保存的凭据。").font(.footnote) }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                if original != nil {
                    Button("删除主机", role: .destructive) { removing = true }
                }
            }
            .navigationTitle("SSH 主机")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(host.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || NetworkTarget.host(host.address) == nil || host.port == 0 || host.username.isEmpty)
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText]) { result in
            do {
                let url = try result.get()
                let permitted = url.startAccessingSecurityScopedResource()
                defer { if permitted { url.stopAccessingSecurityScopedResource() } }
                guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 128_000 else {
                    throw TerminalError.unsupportedKey
                }
                privateKey = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            } catch { self.error = error.localizedDescription }
        }
        .confirmationDialog("删除这台主机？", isPresented: $removing, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteHost() }
        }
    }

    private func save() {
        do {
            let previous = original
            if previous?.address != host.address || previous?.port != host.port { host.fingerprint = nil }
            let hosts = workspace.library.sshHosts ?? []
            _ = try SSHConnections.route(to: host, hosts: hosts)
            let saved = try SSHConnections.vault.read(host.id)
            let updateSecret = !password.isEmpty || !privateKey.isEmpty || saved == nil || host.keyFile != previous?.keyFile
            if updateSecret {
                var selectedKey = privateKey
                if selectedKey.isEmpty && host.keyFile, previous?.keyFile == true, let saved {
                    selectedKey = try JSONDecoder().decode(SSHSecret.self, from: saved).privateKey
                }
                guard host.keyFile ? !selectedKey.isEmpty : !password.isEmpty else { throw TerminalError.missingCredentials }
                let secret = SSHSecret(password: password, privateKey: selectedKey)
                try SSHConnections.vault.write(JSONEncoder().encode(secret), for: host.id)
            }
            workspace.updateLibrary {
                var updated = hosts
                if let retained = updated.firstIndex(where: { $0.id == host.id }) { updated[retained] = host }
                else { updated.append(host) }
                $0.sshHosts = updated
            }
            if workspace.failure == nil { dismiss() }
            else if updateSecret {
                if let saved { try SSHConnections.vault.write(saved, for: host.id) }
                else { try SSHConnections.vault.remove(host.id) }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func deleteHost() {
        do {
            try SSHConnections.vault.remove(host.id)
            workspace.updateLibrary {
                $0.sshHosts?.removeAll { $0.id == host.id }
                for index in ($0.sshHosts?.indices ?? 0..<0) where $0.sshHosts?[index].jump == host.id {
                    $0.sshHosts?[index].jump = nil
                }
            }
            if workspace.failure == nil { dismiss() }
        } catch { self.error = error.localizedDescription }
    }
}
