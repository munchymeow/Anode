import CryptoKit
import Foundation

enum ForumError: LocalizedError {
    case invalidResponse, accessDenied, signedOut, invalidInput, rejected, noConnection, privateAddress
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "服务返回了无法识别的内容。"
        case .accessDenied: "站点拒绝了请求。可在登录窗口手动完成站点验证后重试。"
        case .signedOut: "请登录 NodeSeek 后继续。"
        case .invalidInput: "请检查输入后重试。"
        case .rejected: "站点拒绝了该操作。"
        case .noConnection: "无法连接服务。请检查网络后重试。"
        case .privateAddress: "目标域名解析到本机或内网地址，已拒绝连接。"
        case .http(let code): "服务返回 HTTP \(code)。"
        }
    }
}

enum ForumURL {
    static let home = URL(string: "https://www.nodeseek.com/")!
    static let rss = URL(string: "https://rss.nodeseek.com/")!

    static func make(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\") else { throw ForumError.invalidInput }
        var result = URLComponents(url: home, resolvingAgainstBaseURL: false)!
        result.path = path
        if !query.isEmpty {
            result.queryItems = query
            result.percentEncodedQuery = result.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = result.url else { throw ForumError.invalidInput }
        return url
    }

    static func allowedOrigin(_ url: URL, host: String) -> Bool {
        url.scheme == "https" && url.host?.lowercased() == host
            && (url.port == nil || url.port == 443) && url.user == nil && url.password == nil
    }
}

final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Surface redirects to the caller. A redirect must never replay a write or carry a cookie.
        completionHandler(nil)
    }
}

actor ForumTransport {
    private let session: URLSession
    private var credentials: ForumCredentials?
    private let vault: CredentialVault?
    private let accountID: UUID?
    private var invalidated = false

    init(credentials: ForumCredentials? = nil, accountID: UUID? = nil,
         vault: CredentialVault? = nil, configuration: URLSessionConfiguration = .ephemeral) {
        self.credentials = credentials
        self.vault = vault
        self.accountID = accountID
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 35
        session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }

    func invalidate() {
        invalidated = true
        credentials = nil
        session.invalidateAndCancel()
    }

    func snapshot() -> ForumCredentials? { credentials }

    func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        try await fetch(ForumURL.make(path, query: query))
    }

    func findMembers(_ term: String) async throws -> Data {
        guard !term.isEmpty, term != ".", term != ".." else { throw ForumError.invalidInput }
        let safeCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = term.addingPercentEncoding(withAllowedCharacters: safeCharacters),
              let url = URL(string: "/api/account/find/" + encoded, relativeTo: ForumURL.home)?.absoluteURL else {
            throw ForumError.invalidInput
        }
        return try await fetch(url)
    }

    func publicFeed() async throws -> Data { try await fetch(ForumURL.rss) }

    /// Fetches a site-hosted image such as an avatar with the account session.
    func asset(_ path: String) async throws -> Data {
        guard path.hasPrefix("/avatar/") || path.hasPrefix("/static/") || path.hasPrefix("/image/") else { throw ForumError.invalidInput }
        let data = try await fetch(ForumURL.make(path), accept: "image/avif,image/webp,image/png,image/*;q=0.8")
        guard data.count <= 3_000_000 else { throw ForumError.invalidResponse }
        return data
    }

    func post(_ path: String, body: [String: JSONValue], referer: String? = nil, query: [URLQueryItem] = []) async throws -> Data {
        guard credentials != nil else { throw ForumError.signedOut }
        return try await fetch(ForumURL.make(path, query: query), body: JSONEncoder().encode(body), referer: referer)
    }

    private func fetch(_ url: URL, body: Data? = nil, referer: String? = nil, accept: String? = nil) async throws -> Data {
        guard !invalidated else { throw CancellationError() }
        let forum = ForumURL.allowedOrigin(url, host: "www.nodeseek.com")
        guard forum || (body == nil && url == ForumURL.rss) else { throw ForumError.invalidInput }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let method = body == nil ? "GET" : "POST"
        request.httpMethod = method
        request.httpBody = body
        request.setValue(accept ?? (url.path.hasPrefix("/api/") ? "application/json" : "text/html, application/xml;q=0.9"),
                         forHTTPHeaderField: "Accept")
        if forum {
            let agent = credentials?.userAgent ?? "Anode-iOS/0.1"
            request.setValue(agent, forHTTPHeaderField: "User-Agent")
            let cookies = credentials?.cookies.filter { $0.applies(to: url) }.sorted { $0.path.count > $1.path.count } ?? []
            if !cookies.isEmpty {
                request.setValue(cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
            }
            if url.path.hasPrefix("/api/vote/") || url.path.hasPrefix("/api/stardust/") {
                let payload = [method, url.absoluteString, agent, body.map { String(decoding: $0, as: UTF8.self) } ?? ""]
                    .joined(separator: "\n\n")
                let signature = Insecure.SHA1.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
                request.setValue(signature, forHTTPHeaderField: "x-dynamic-sign")
            }
            if body != nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("https://www.nodeseek.com", forHTTPHeaderField: "Origin")
                request.setValue(try ForumURL.make(referer ?? "/").absoluteString, forHTTPHeaderField: "Referer")
                if url.path.hasPrefix("/api/content/") {
                    let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16)
                    request.setValue(String(token), forHTTPHeaderField: "csrf-token")
                }
                if url.path == "/api/account/signOut" {
                    request.setValue("simple-token", forHTTPHeaderField: "x-csrf-challenge")
                }
            }
        }
        let label = "\(method) \(url.host() ?? "?")\(url.path) cookies=\(request.value(forHTTPHeaderField: "Cookie") == nil ? "no" : "yes")"
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            Diagnostics.record("\(label) -> network error \((error as? URLError)?.code.rawValue ?? 0) \(error.localizedDescription)")
            throw ForumError.noConnection
        }
        guard !invalidated else { throw CancellationError() }
        guard let response = result.1 as? HTTPURLResponse else { throw ForumError.invalidResponse }
        Diagnostics.record("\(label) -> HTTP \(response.statusCode) \(result.0.count) B cf-mitigated=\(response.headerValue("cf-mitigated") ?? "-")")
        // Thread permission notices can carry HTTP 404/403. APIs and Cloudflare
        // challenges retain their original errors; a bare 404 is never a rank verdict.
        if forum, body == nil, [403, 404].contains(response.statusCode),
           response.headerValue("cf-mitigated") != "challenge",
           url.path.range(of: #"^/post-[0-9]+-[0-9]+$"#, options: .regularExpression) != nil,
           let failure = ForumParser.postAccessFailure(result.0) { throw failure }
        if response.statusCode == 401 { throw ForumError.signedOut }
        if response.statusCode == 403 || response.headerValue("cf-mitigated") == "challenge" { throw ForumError.accessDenied }
        guard (200..<300).contains(response.statusCode) else { throw ForumError.http(response.statusCode) }
        if forum, var current = credentials, let headers = response.allHeaderFields as? [String: String] {
            let updates = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url).compactMap(SessionCookie.init)
            if !updates.isEmpty {
                for update in updates {
                    current.cookies.removeAll { $0.key == update.key }
                    if update.expires.map({ $0 > Date() }) ?? true { current.cookies.append(update) }
                }
                if let accountID { try vault?.set(current, for: accountID) }
                credentials = current
            }
        }
        return result.0
    }
}

private extension HTTPURLResponse {
    func headerValue(_ name: String) -> String? { value(forHTTPHeaderField: name)?.lowercased() }
}

enum JSONValue: Codable, Sendable {
    case string(String), integer(Int64), bool(Bool), array([JSONValue]), object([String: JSONValue]), number(Double), null

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int64.self) { self = .integer(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    subscript(_ key: String) -> JSONValue {
        if case .object(let fields) = self { return fields[key] ?? .null }
        return .null
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var integer: Int64? {
        switch self {
        case .integer(let value): value
        case .string(let value): Int64(value.replacingOccurrences(of: ",", with: ""))
        default: nil
        }
    }

    var double: Double? {
        switch self {
        case .number(let value): value
        case .integer(let value): Double(value)
        case .string(let value): Double(value)
        default: nil
        }
    }

    var flag: Bool? {
        if case .bool(let value) = self { return value }
        if integer == 1 || string?.lowercased() == "true" { return true }
        if integer == 0 || string?.lowercased() == "false" { return false }
        return nil
    }

    var values: [JSONValue] {
        if case .array(let value) = self { return value }
        return []
    }
}
