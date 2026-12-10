import Foundation
import Security

struct ForumIdentity: Codable, Equatable, Sendable {
    let memberID: Int64
    let name: String
}

struct Account: Codable, Identifiable, Sendable {
    let id: UUID
    let identity: ForumIdentity
}

struct SessionCookie: Codable, Equatable, Sendable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let expires: Date?
    let secure: Bool

    init?(_ cookie: HTTPCookie) {
        let domain = cookie.domain.lowercased()
        guard ["www.nodeseek.com", ".www.nodeseek.com", "nodeseek.com", ".nodeseek.com"].contains(domain),
              !cookie.name.isEmpty, !cookie.name.contains(where: { $0.isWhitespace || "=;".contains($0) }),
              !cookie.value.contains(where: { $0.isNewline || $0 == ";" }) else { return nil }
        name = cookie.name
        value = cookie.value
        self.domain = domain
        path = cookie.path
        expires = cookie.expiresDate
        secure = cookie.isSecure
    }

    func applies(to url: URL, now: Date = .now) -> Bool {
        guard url.scheme == "https", url.host == "www.nodeseek.com",
              url.port == nil || url.port == 443,
              expires.map({ $0 > now }) ?? true else { return false }
        let requestPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        let normalizedPath = requestPath.isEmpty ? "/" : requestPath
        return normalizedPath == path || normalizedPath.hasPrefix(path.hasSuffix("/") ? path : path + "/")
    }

    var key: [String] { [name, domain, path] }
}

struct ForumCredentials: Codable, Sendable {
    let userAgent: String
    var cookies: [SessionCookie]
}

struct CredentialVault: Sendable {
    var service = "org.munchymeow.anode.ios.nodeseek"

    func get(_ id: UUID) throws -> ForumCredentials? {
        guard let bytes = try read(id) else { return nil }
        return try JSONDecoder().decode(ForumCredentials.self, from: bytes)
    }

    func read(_ id: UUID) throws -> Data? {
        var query = key(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data else { throw VaultError.access(status) }
        return bytes
    }

    func set(_ credentials: ForumCredentials, for id: UUID) throws {
        try write(JSONEncoder().encode(credentials), for: id)
    }

    func write(_ data: Data, for id: UUID) throws {
        let query = key(id)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VaultError.access(status) }
    }

    func remove(_ id: UUID) throws {
        let status = SecItemDelete(key(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.access(status) }
    }

    private func key(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString, kSecAttrSynchronizable as String: false]
    }
}

enum VaultError: LocalizedError {
    case access(OSStatus)
    var errorDescription: String? { "无法访问设备上的会话凭据。" }
}
