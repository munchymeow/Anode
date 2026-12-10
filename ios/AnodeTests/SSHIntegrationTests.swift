@preconcurrency import Citadel
import Foundation
import NIO
import NIOSSH
import XCTest
@testable import Anode

private final class EmulatorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var emulator = TerminalEmulator(columns: 80, rows: 24)

    func feed(_ bytes: [UInt8]) {
        lock.lock()
        emulator.feed(bytes)
        lock.unlock()
    }

    var snapshot: TerminalEmulator {
        lock.lock()
        defer { lock.unlock() }
        return emulator
    }
}

final class SSHIntegrationTests: XCTestCase {
    @MainActor
    func testPTYSessionRendersThroughTerminalEmulator() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let user = environment["ANODE_TEST_SSH_USER"],
              let key = environment["ANODE_TEST_SSH_KEY"],
              let port = UInt16(environment["ANODE_TEST_SSH_PORT"] ?? "") else {
            throw XCTSkip("Set ANODE_TEST_SSH_* for the local OpenSSH integration test.")
        }
        var host = SSHHost(name: "local OpenSSH", address: "127.0.0.1", port: port, username: user, keyFile: true)
        defer { try? SSHConnections.vault.remove(host.id) }
        try SSHConnections.vault.write(JSONEncoder().encode(SSHSecret(password: "", privateKey: key)), for: host.id)
        do { _ = try await SSHConnections.connect(to: host, hosts: []) }
        catch TerminalError.untrusted(_, _, let fingerprint) { host.fingerprint = fingerprint }
        let clients = try await SSHConnections.connect(to: host, hosts: [])
        let client = try XCTUnwrap(clients.last)
        let box = EmulatorBox()
        let request = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true, term: "xterm-256color", terminalCharacterWidth: 80, terminalRowHeight: 24,
            terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: .init([.ECHO: 1])
        )
        let reader = Task {
            try await client.withPTY(request) { @Sendable inbound, outbound in
                let script = "printf '\\033[31m%s\\033[0m ok\\n' RED; printf 'Anode%sDone\\n' 42; exit\r"
                try await outbound.write(ByteBuffer(string: script))
                for try await event in inbound {
                    switch event {
                    case .stdout(let buffer), .stderr(let buffer): box.feed(Array(buffer.readableBytesView))
                    }
                }
            }
        }
        let watchdog = Task {
            try await Task.sleep(for: .seconds(25))
            reader.cancel()
        }
        _ = try? await reader.value
        watchdog.cancel()
        await SSHConnections.close(clients)
        let emulator = box.snapshot
        let lines = emulator.plainText().split(separator: "\n").map(String.init)
        XCTAssertTrue(lines.contains("RED ok"), "\(lines)")
        XCTAssertTrue(lines.contains("Anode42Done"), "\(lines)")
        let colored = emulator.transcript.first { $0.map(\.text).joined().hasPrefix("RED ok") }
        XCTAssertEqual(colored?.first?.style.foreground, .indexed(1))
        XCTAssertEqual(colored?.dropFirst(4).first?.style, TerminalStyle())
    }

    @MainActor
    func testOpenSSHTrustAndSFTP() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let user = environment["ANODE_TEST_SSH_USER"],
              let key = environment["ANODE_TEST_SSH_KEY"],
              let port = UInt16(environment["ANODE_TEST_SSH_PORT"] ?? ""),
              let directory = environment["ANODE_TEST_SSH_DIRECTORY"] else {
            throw XCTSkip("Set ANODE_TEST_SSH_* for the local OpenSSH integration test.")
        }
        var host = SSHHost(name: "local OpenSSH", address: "127.0.0.1", port: port, username: user, keyFile: true)
        defer { try? SSHConnections.vault.remove(host.id) }
        try SSHConnections.vault.write(JSONEncoder().encode(SSHSecret(password: "", privateKey: key)), for: host.id)
        do {
            let clients = try await SSHConnections.connect(to: host, hosts: [])
            await SSHConnections.close(clients)
            XCTFail("First-time connection unexpectedly accepted the key")
            return
        } catch TerminalError.untrusted(let id, _, let fingerprint) {
            XCTAssertEqual(id, host.id)
            XCTAssertTrue(fingerprint.hasPrefix("SHA256:"))
            host.fingerprint = fingerprint
        }
        let clients = try await SSHConnections.connect(to: host, hosts: [])
        let client = try XCTUnwrap(clients.last)
        do {
            let response = try await client.executeCommand("printf AnodeSSH")
            XCTAssertEqual(String(decoding: response.readableBytesView, as: UTF8.self), "AnodeSSH")
            let channel = try await client.openSFTP()
            let remote = directory + "/anode-test-" + UUID().uuidString
            try await channel.withFile(filePath: remote, flags: [.write, .create, .forceCreate]) {
                try await $0.write(ByteBuffer(string: "AnodeSFTP"))
            }
            let bytes = try await channel.withFile(filePath: remote, flags: .read) {
                try await $0.read(length: 1024)
            }
            XCTAssertEqual(String(decoding: bytes.readableBytesView, as: UTF8.self), "AnodeSFTP")
            try await channel.remove(at: remote)
            try await channel.close()
        } catch {
            await SSHConnections.close(clients)
            throw error
        }
        await SSHConnections.close(clients)
        host.fingerprint = "SHA256:InvalidFixture"
        do {
            let clients = try await SSHConnections.connect(to: host, hosts: [])
            await SSHConnections.close(clients)
            XCTFail("A changed host key was accepted")
        } catch TerminalError.changed {
            return
        }
    }
}
