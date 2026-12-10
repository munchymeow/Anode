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
}
