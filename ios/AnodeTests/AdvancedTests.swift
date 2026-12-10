import Foundation
import XCTest
@testable import Anode

final class AdvancedTests: XCTestCase {
    func testBackupRoundTripRejectsWrongPasswordAndTampering() throws {
        let payload = Data(#"{"saved":"技术","version":1}"#.utf8)
        let password = "备份测试 passphrase 2026"
        let envelope = try BackupEnvelope.seal(payload, password: password)
        XCTAssertEqual(try BackupEnvelope.open(envelope, password: password), payload)
        XCTAssertThrowsError(try BackupEnvelope.open(envelope, password: "wrong passphrase"))
        let original = try JSONDecoder().decode(BackupEnvelope.self, from: envelope)
        var ciphertext = try XCTUnwrap(Data(base64Encoded: original.ciphertextBase64))
        ciphertext[0] ^= 0x40
        let changed = BackupEnvelope(format: original.format, formatVersion: original.formatVersion,
                                     header: original.header, ciphertextBase64: ciphertext.base64EncodedString())
        XCTAssertThrowsError(try BackupEnvelope.open(JSONEncoder().encode(changed), password: password))
        XCTAssertThrowsError(try BackupEnvelope.seal(payload, password: "short"))
        XCTAssertNotEqual(try BackupEnvelope.seal(payload, password: password), envelope)
    }

    func testSeekMailPlainTextAndOTP() throws {
        let raw = Data(#"{"bodyHtml":"<p>Your verification code is <b>543012</b>.</p><script>hidden</script><img src='https://tracker.example/pixel'>"}"#.utf8)
        let message = try JSONDecoder().decode(JSONValue.self, from: raw)
        let text = SeekMailClient.plainText(message)
        XCTAssertEqual(SeekMailClient.verificationCode(subject: "", body: text, explicit: nil), "543012")
        XCTAssertFalse(text.contains("hidden"))
        XCTAssertFalse(text.contains("tracker"))
        XCTAssertEqual(SeekMailClient.verificationCode(subject: "验证码：123456", body: "", explicit: nil), "123456")
        XCTAssertNil(SeekMailClient.verificationCode(subject: "单号：123456", body: "", explicit: nil))
    }

    func testProbeParsersWithThreePanelShapes() throws {
        func parse(_ json: String) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        }
        let v0 = try ProbeClient.nodes(parse(#"{"result":[{"id":7,"name":"v0","host":{"MemTotal":8192},"status":{"MemUsed":1024,"CPU":3.5},"online":1}]}"#),
                                       flavor: .nezha0)
        XCTAssertEqual(v0.first?.memoryTotal, 8192)
        XCTAssertEqual(v0.first?.online, true)
        XCTAssertEqual(v0.first?.cpu, 3.5)
        let v1 = try ProbeClient.nodes(parse(#"{"data":[{"id":"19","name":"v1","state":{"cpu":"2.75","net_in_transfer":"2000"},"is_online":false}]}"#),
                                       flavor: .nezha1)
        XCTAssertEqual(v1.first?.downloadBytes, 2000)
        XCTAssertEqual(v1.first?.online, false)
        XCTAssertEqual(v1.first?.cpu, 2.75)
        let komari = try ProbeClient.nodes(parse(#"{"result":[{"uuid":"demo","name":"Komari","ram_total":8192}]}"#),
                                           flavor: .komari, live: parse(#"{"demo":{"ram":123,"cpu":8,"online":true}}"#))
        XCTAssertEqual(komari.first?.memory, 123)
        XCTAssertEqual(komari.first?.cpu, 8)
    }

    func testRouteOrdersHopsAndRejectsCycles() throws {
        var jump = SSHHost(name: "jump", address: "example.com")
        let middle = SSHHost(name: "second", address: "example.net", jump: jump.id)
        let target = SSHHost(name: "target", address: "example.org", jump: middle.id)
        XCTAssertEqual(try SSHConnections.route(to: target, hosts: [jump, middle]).map(\.id), [jump.id, middle.id, target.id])
        jump.jump = target.id
        XCTAssertThrowsError(try SSHConnections.route(to: target, hosts: [jump, middle]))
        XCTAssertThrowsError(try SSHConnections.route(to: target, hosts: [jump]))
    }

    func testDrandSelectionMatchesJavaScriptReference() throws {
        let spec = try XCTUnwrap(DrawSpec("https://lucky.nodeseek.com/draw/42?time=1700000000&start=2&count=2"))
        let entries = (0..<7).map { floor in
            DrawEntry(floor: Int64(floor), member: Int64(floor % 3 + 1), name: "test")
        }
        let winners = DrandDraw.winners(entries, spec: spec, seed: "abcdef0123456789")
        XCTAssertEqual(spec.time, 1_700_000_000_000)
        XCTAssertEqual(winners.map(\.floor), [3, 4])
        XCTAssertNil(DrawSpec("https://unrelated.example/draw/42?time=1700000000"))
    }

    func testRestockStockSignalsAndChallenge() throws {
        XCTAssertEqual(try RestockClient.analyze("<main>立即购买</main>", positive: "立即购买", negative: "缺货"), .available)
        XCTAssertEqual(try RestockClient.analyze("<main>缺货 · 立即购买</main>", positive: "立即购买", negative: "缺货"), .soldOut)
        XCTAssertEqual(try RestockClient.analyze("<main>商品信息</main>", positive: "立即购买", negative: "缺货"), .unknown)
        XCTAssertThrowsError(try RestockClient.analyze("<form id=challenge-form>立即购买</form>", positive: "立即购买", negative: "缺货"))
    }

    func testNetworkTargetRejectsURLPathsAndAmbiguousLiterals() {
        XCTAssertEqual(NetworkTarget.domain(" IANA.ORG  "), "iana.org")
        XCTAssertNil(NetworkTarget.domain("https://iana.org/"))
        XCTAssertNil(NetworkTarget.domain("127.0.0.1"))
        XCTAssertNil(NetworkTarget.domain("data..iana.org"))
        XCTAssertNotNil(NetworkTarget.host("::1"))
    }
}
