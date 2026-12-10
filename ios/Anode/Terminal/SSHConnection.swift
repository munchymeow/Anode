@preconcurrency import Citadel
import CryptoKit
import Foundation
import NIO
import NIOSSH

struct SSHHost: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var address = ""
    var port: UInt16 = 22
    var username = "root"
    var jump: UUID?
    var fingerprint: String?
    var keyFile = false
}

struct SSHSecret: Codable, Sendable {
    let password: String
    let privateKey: String
}

enum TerminalError: LocalizedError {
    case missingCredentials, invalidRoute, disconnected, fileTooLarge, unsupportedKey, changed
    case untrusted(UUID, String, String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials: "请先为主机保存凭据。"
        case .invalidRoute: "主机或跳板配置无效。"
        case .disconnected: "SSH 会话未连接。"
        case .fileTooLarge: "文件超过 32 MiB 上传或下载限制。"
        case .unsupportedKey: "私钥格式无法读取。支持 OpenSSH Ed25519 和 RSA。"
        case .changed: "主机指纹已改变，连接已中止。"
        case .untrusted: "等待验证主机指纹。"
        }
    }
}

struct HostKeyCheck: NIOSSHClientServerAuthenticationDelegate, Sendable {
    let id: UUID
    let name: String
    let expected: String?

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let openSSH = String(openSSHPublicKey: hostKey).split(separator: " ")
        guard openSSH.count >= 2, let key = Data(base64Encoded: String(openSSH[1])) else {
            validationCompletePromise.fail(TerminalError.changed)
            return
        }
        let hash = Data(SHA256.hash(data: key)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let fingerprint = "SHA256:" + hash
        if let expected {
            if fingerprint == expected { validationCompletePromise.succeed(()) }
            else { validationCompletePromise.fail(TerminalError.changed) }
        } else {
            validationCompletePromise.fail(TerminalError.untrusted(id, name, fingerprint))
        }
    }
}

enum SSHConnections {
    static let vault = CredentialVault(service: "org.munchymeow.anode.ios.ssh")

    static func route(to target: SSHHost, hosts: [SSHHost]) throws -> [SSHHost] {
        var route = [target]
        var seen = Set([target.id])
        while let id = route.last?.jump {
            guard route.count < 8, seen.insert(id).inserted, let next = hosts.first(where: { $0.id == id }) else {
                throw TerminalError.invalidRoute
            }
            route.append(next)
        }
        return route.reversed()
    }

    @MainActor static func connect(to target: SSHHost, hosts: [SSHHost]) async throws -> [SSHClient] {
        var clients: [SSHClient] = []
        do {
            for host in try route(to: target, hosts: hosts) {
                try Task.checkCancellation()
                guard NetworkTarget.host(host.address) != nil, host.port != 0, !host.username.isEmpty else {
                    throw TerminalError.invalidRoute
                }
                guard let secretData = try vault.read(host.id) else { throw TerminalError.missingCredentials }
                let secret = try JSONDecoder().decode(SSHSecret.self, from: secretData)
                let username = host.username
                let validator = HostKeyCheck(id: host.id, name: host.name, expected: host.fingerprint)
                let auth: @Sendable () -> SSHAuthenticationMethod
                if host.keyFile {
                    let password = secret.password.isEmpty ? nil : Data(secret.password.utf8)
                    if let key = try? Curve25519.Signing.PrivateKey(sshEd25519: secret.privateKey, decryptionKey: password) {
                        auth = { .ed25519(username: username, privateKey: key) }
                    } else if let key = try? Insecure.RSA.PrivateKey(sshRsa: secret.privateKey, decryptionKey: password) {
                        auth = { .rsa(username: username, privateKey: key) }
                    } else { throw TerminalError.unsupportedKey }
                } else {
                    auth = { .passwordBased(username: username, password: secret.password) }
                }
                var settings = SSHClientSettings(host: host.address, port: Int(host.port),
                                                 authenticationMethod: auth, hostKeyValidator: .custom(validator))
                settings.connectTimeout = .seconds(12)
                if let previous = clients.last { clients.append(try await previous.jump(to: settings)) }
                else { clients.append(try await SSHClient.connect(to: settings)) }
            }
            try Task.checkCancellation()
            return clients
        } catch {
            await close(clients)
            throw error
        }
    }

    @MainActor static func close(_ clients: [SSHClient]) async {
        for client in clients.reversed() { try? await client.close() }
    }
}
