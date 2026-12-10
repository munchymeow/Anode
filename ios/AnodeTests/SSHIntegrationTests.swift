@preconcurrency import Citadel
import Foundation
import NIO
import XCTest
@testable import Anode

final class SSHIntegrationTests: XCTestCase {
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
