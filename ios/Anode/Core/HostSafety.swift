import Darwin
import Foundation

/// Address checks for requests whose target is chosen by the user or by imported data.
/// Public internet addresses pass. Loopback, private, link-local, multicast and reserved ranges do not.
/// 198.18.0.0/15 stays allowed because fake-IP DNS in common VPN apps answers with that range.
enum HostSafety {
    static func isPublic(_ address: [UInt8]) -> Bool {
        switch address.count {
        case 4: isPublicIPv4(address)
        case 16: isPublicIPv6(address)
        default: false
        }
    }

    static func isPublicIPv4(_ a: [UInt8]) -> Bool {
        guard a.count == 4 else { return false }
        switch (a[0], a[1], a[2]) {
        case (0, _, _), (10, _, _), (127, _, _), (224..., _, _): return false
        case (100, 64...127, _): return false
        case (169, 254, _): return false
        case (172, 16...31, _): return false
        case (192, 0, 0), (192, 0, 2), (192, 88, 99), (192, 168, _): return false
        case (198, 51, 100), (203, 0, 113): return false
        default: return true
        }
    }

    static func isPublicIPv6(_ a: [UInt8]) -> Bool {
        guard a.count == 16 else { return false }
        if a.dropLast().allSatisfy({ $0 == 0 }) { return false }
        // IPv4-compatible (::a.b.c.d) and IPv4-mapped (::ffff:a.b.c.d) addresses carry an IPv4 target.
        if a[0..<10].allSatisfy({ $0 == 0 }) && (a[10] == 0xFF && a[11] == 0xFF || a[10] == 0 && a[11] == 0) {
            return isPublicIPv4(Array(a[12..<16]))
        }
        // NAT64 (64:ff9b::/96) is how IPv6-only networks reach IPv4 hosts. Judge the embedded address.
        if a[0] == 0x00, a[1] == 0x64, a[2] == 0xFF, a[3] == 0x9B, a[4..<12].allSatisfy({ $0 == 0 }) {
            return isPublicIPv4(Array(a[12..<16]))
        }
        // 6to4 (2002::/16) embeds the IPv4 address in bytes 2...5.
        if a[0] == 0x20, a[1] == 0x02 { return isPublicIPv4(Array(a[2..<6])) }
        if a[0] & 0xFE == 0xFC { return false }                      // fc00::/7 unique local
        if a[0] == 0xFE, a[1] & 0xC0 == 0x80 || a[1] & 0xC0 == 0xC0 { return false } // fe80::/10, fec0::/10
        if a[0] == 0xFF { return false }                               // multicast
        if a[0] == 0x20, a[1] == 0x01, a[2] == 0x0D, a[3] == 0xB8 { return false } // documentation
        if a[0] == 0x01, a[1] == 0x00, a[2..<8].allSatisfy({ $0 == 0 }) { return false } // discard prefix
        return true
    }

    /// Parses a numeric IPv4 or IPv6 literal as returned by URLSession metrics.
    static func bytes(ofLiteral literal: String) -> [UInt8]? {
        let text = String(literal.split(separator: "%", maxSplits: 1).first ?? "")
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 { return withUnsafeBytes(of: v4) { Array($0) } }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 { return withUnsafeBytes(of: v6) { Array($0) } }
        return nil
    }

    /// Resolves a host name using the system resolver and returns every address in network byte order.
    static func resolve(_ host: String) async throws -> [[UInt8]] {
        try await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM
            var head: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, "443", &hints, &head) == 0, let first = head else {
                throw URLError(.cannotFindHost)
            }
            defer { freeaddrinfo(first) }
            var found: [[UInt8]] = []
            var cursor: UnsafeMutablePointer<addrinfo>? = first
            while let entry = cursor {
                if let address = entry.pointee.ai_addr {
                    if entry.pointee.ai_family == AF_INET {
                        address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                            found.append(withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) })
                        }
                    } else if entry.pointee.ai_family == AF_INET6 {
                        address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                            found.append(withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) })
                        }
                    }
                }
                cursor = entry.pointee.ai_next
            }
            return found
        }.value
    }

    /// Throws unless the host resolves, and every answer is a public address.
    static func requirePublic(_ host: String) async throws {
        let answers = try await resolve(host)
        guard !answers.isEmpty, answers.allSatisfy(isPublic) else { throw ForumError.privateAddress }
    }
}

/// Rejects redirects and records whether the connection that actually carried the request
/// reached a non-public address. The check runs on the task metrics, so it also catches a name
/// that changed its answer after `HostSafety.requirePublic`. The response is discarded in that case.
final class AuditedSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var reachedPrivateAddress = false

    var violated: Bool {
        lock.lock()
        defer { lock.unlock() }
        return reachedPrivateAddress
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        // Through a proxy the remote address belongs to the proxy, whose own network rules apply.
        let direct = metrics.transactionMetrics.filter { !$0.isProxyConnection }
        let violation = direct.contains { transaction in
            guard let literal = transaction.remoteAddress, let bytes = HostSafety.bytes(ofLiteral: literal) else { return false }
            return !HostSafety.isPublic(bytes)
        }
        if violation {
            lock.lock()
            reachedPrivateAddress = true
            lock.unlock()
        }
    }
}
