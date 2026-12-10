import CommonCrypto
import CryptoKit
import Foundation
import Security

enum BackupError: LocalizedError {
    case weakPassword, format, authentication, keyDerivation

    var errorDescription: String? {
        switch self {
        case .weakPassword: "请使用至少 8 个字符的备份口令。"
        case .format: "无法识别备份格式或版本。"
        case .authentication: "备份口令错误，或文件完整性校验未通过。"
        case .keyDerivation: "无法派生备份密钥。"
        }
    }
}

struct BackupEnvelope: Codable {
    static let magic = "ANODE_ENCRYPTED_BACKUP"
    let format: String
    let formatVersion: Int
    let header: Header
    let ciphertextBase64: String

    struct Header: Codable {
        let kdf: String
        let iterations: UInt32
        let keyLengthBits: Int
        let saltBase64: String
        let cipher: String
        let nonceBase64: String
        let tagLengthBits: Int

        func aad(format: String, version: Int) -> Data {
            let fields = [format, String(version), kdf, String(iterations), String(keyLengthBits),
                          saltBase64.trimmingCharacters(in: .whitespacesAndNewlines), cipher,
                          nonceBase64.trimmingCharacters(in: .whitespacesAndNewlines), String(tagLengthBits)]
            return Data(fields.joined(separator: "|").utf8)
        }
    }

    static func seal(_ payload: Data, password: String) throws -> Data {
        guard password.count >= 8, !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackupError.weakPassword
        }
        var salt = Data(count: 32)
        let random = salt.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, bytes.count, bytes.baseAddress!)
        }
        guard random == errSecSuccess else { throw BackupError.keyDerivation }
        let nonce = AES.GCM.Nonce()
        let header = Header(kdf: "PBKDF2-HMAC-SHA256", iterations: 310_000, keyLengthBits: 256,
                            saltBase64: salt.base64EncodedString(), cipher: "AES-256-GCM",
                            nonceBase64: Data(nonce).base64EncodedString(), tagLengthBits: 128)
        let key = try derive(password, salt: salt, iterations: header.iterations)
        let box = try AES.GCM.seal(payload, using: key, nonce: nonce, authenticating: header.aad(format: magic, version: 2))
        return try JSONEncoder().encode(BackupEnvelope(format: magic, formatVersion: 2, header: header,
                                                        ciphertextBase64: (box.ciphertext + box.tag).base64EncodedString()))
    }

    static func open(_ file: Data, password: String) throws -> Data {
        guard file.count <= 25_000_000, let envelope = try? JSONDecoder().decode(Self.self, from: file),
              envelope.format == magic, envelope.formatVersion == 2, envelope.header.kdf == "PBKDF2-HMAC-SHA256",
              envelope.header.cipher == "AES-256-GCM", envelope.header.keyLengthBits == 256,
              envelope.header.tagLengthBits == 128, (310_000...2_000_000).contains(envelope.header.iterations),
              let salt = Data(base64Encoded: envelope.header.saltBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              (16...128).contains(salt.count),
              let nonce = Data(base64Encoded: envelope.header.nonceBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              nonce.count == 12,
              let ciphertext = Data(base64Encoded: envelope.ciphertextBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              ciphertext.count >= 16 else { throw BackupError.format }
        guard !password.isEmpty else { throw BackupError.authentication }
        let key = try derive(password, salt: salt, iterations: envelope.header.iterations)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce),
                                        ciphertext: ciphertext.dropLast(16), tag: ciphertext.suffix(16))
        do {
            return try AES.GCM.open(box, using: key,
                                    authenticating: envelope.header.aad(format: envelope.format, version: envelope.formatVersion))
        } catch { throw BackupError.authentication }
    }

    private static func derive(_ password: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        var bytes = Data(count: 32)
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        let status = bytes.withUnsafeMutableBytes { buffer in
            salt.withUnsafeBytes { saltBuffer in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count,
                                     saltBuffer.bindMemory(to: UInt8.self).baseAddress, saltBuffer.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                                     buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
            }
        }
        guard status == kCCSuccess else { throw BackupError.keyDerivation }
        return SymmetricKey(data: bytes)
    }
}
