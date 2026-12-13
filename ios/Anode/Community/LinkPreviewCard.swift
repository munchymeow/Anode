import SwiftUI
import SwiftSoup

struct PageMetadata: Sendable {
    var title: String?
    var site: String?
    var summary: String?
    var type: String?
    var cover: URL?
    var icon: URL?
    var thumbnail: UIImage?

    static func parse(_ html: String, base: URL) throws -> Self {
        let doc = try SwiftSoup.parse(html)
        func clean(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return String(value.prefix(512))
        }
        func meta(_ name: String) -> String? {
            clean(try? doc.select("meta[property='\(name)'], meta[name='\(name)']").first()?.attr("content"))
        }
        func resource(_ raw: String?) -> URL? {
            guard let raw, let url = URL(string: raw, relativeTo: base)?.absoluteURL,
                  PreviewNetwork.allowed(url) else { return nil }
            // Don't contact arbitrary tracking hosts embedded in a page.
            guard url.host == base.host || ["i.ytimg.com","opengraph.githubassets.com","github.githubassets.com",
                 "pbs.twimg.com","abs.twimg.com","avatars.githubusercontent.com"].contains(url.host) else { return nil }
            return url
        }
        let title = meta("og:title") ?? meta("twitter:title") ?? clean(try? doc.title())
        return Self(title: title, site: meta("og:site_name"),
                    summary: meta("og:description") ?? meta("description"), type: meta("og:type"),
                    cover: resource(meta("og:image") ?? meta("twitter:image")),
                    icon: resource(try? doc.select("link[rel~=icon]").first()?.attr("href")))
    }
}

enum PreviewNetwork {
    static func allowed(_ url: URL) -> Bool {
        guard ImagePolicy.allows(url), !ContentLinks.site(url), let host = url.host?.lowercased(),
              !["local", "lan", "internal", "localhost", "home", "arpa", "test", "invalid", "onion"].contains(host.split(separator: ".").last.map(String.init)),
              !host.hasSuffix(".nodeseek.com") else { return false }
        return true
    }

    static func isPublicIP(_ address: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 {
            let value = UInt32(bigEndian: v4.s_addr)
            let a = value >> 24, b = (value >> 16) & 255
            switch (a,b) {
            case (0,_),(10,_),(127,_),(100,64...127),(169,254),(172,16...31),(192,0),(192,168),
                 (192,88),(198,18...19),(198,51),(203,0),(224...255,_): return false
            default: return true
            }
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, address, &v6) == 1 else { return false }
        return withUnsafeBytes(of: v6) { bytes in
            bytes[0] & 0xe0 == 0x20 && !(bytes[0] == 0x20 &&
                (bytes[1] == 2 || (bytes[1] == 1 && (bytes[2] == 0 || (bytes[2] == 13 && bytes[3] == 184)))))
        }
    }

    static func checkHost(_ url: URL) throws {
        guard allowed(url), let host = url.host else { throw ForumError.privateAddress }
        var first: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, nil, &first) == 0, let first else { throw ForumError.noConnection }
        defer { freeaddrinfo(first) }
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let address = current?.pointee {
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address.ai_addr, address.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0,
                  isPublicIP(String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            else { throw ForumError.privateAddress }
            current = address.ai_next
        }
    }

    /// Only run after a user gesture. No shared cookie jar, credential storage, Referer or WebKit.
    static func fetch(_ url: URL) async throws -> PageMetadata {
        try await fetch(url, configuration: .ephemeral, resolve: checkHost)
    }

    /// Dependencies are injectable for transport tests; privacy controls always apply.
    static func fetch(_ url: URL, configuration config: URLSessionConfiguration,
                      resolve: @Sendable (URL) throws -> Void) async throws -> PageMetadata {
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        func read(_ target: URL, image: Bool) async throws -> Data {
            try Task.checkCancellation()
            guard allowed(target) else { throw ForumError.privateAddress }
            try resolve(target)
            try Task.checkCancellation()
            // Reject all preview redirects and bound decoded bytes even without Content-Length.
            let delegate = BoundedTransfers(policy: image ? .previewImage : .previewHTML)
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            var request = URLRequest(url: target)
            request.setValue(image ? "image/*" : "text/html", forHTTPHeaderField: "Accept")
            let (data, _) = try await delegate.download(request, in: session)
            try Task.checkCancellation()
            return data
        }
        let html = String(decoding: try await read(url, image: false), as: UTF8.self)
        var result = try PageMetadata.parse(html, base: url)
        for asset in [result.cover, result.icon].compactMap({ $0 }) {
            if let data = try? await read(asset, image: true), let image = try? ImageDecode.raster(data, target: 240) {
                result.thumbnail = image.images?.first ?? image
                break
            }
        }
        try Task.checkCancellation()
        return result
    }
}

/// One operation per URL. A cancelled observer leaves immediately even if another card is waiting.
actor PreviewService {
    static let shared = PreviewService()
    typealias Fetch = @Sendable (URL) async throws -> PageMetadata
    private struct Job {
        let id = UUID()
        var waiters: [UUID: CheckedContinuation<PageMetadata, any Error>] = [:]
        var task: Task<Void, Never>?
    }
    private let fetch: Fetch
    private var jobs = [URL: Job]()
    private var queue = [URL]()
    private var running = 0
    private var cache = [URL: (Date, PageMetadata)]()
    init(fetch: @escaping Fetch = PreviewNetwork.fetch) { self.fetch = fetch }

    func releaseCachedMetadata() { cache.removeAll() }

    func cached(_ url: URL) -> PageMetadata? {
        guard let (expiry, data) = cache[url], expiry > Date() else { return nil }
        return data
    }
    func metadata(for url: URL) async throws -> PageMetadata {
        try Task.checkCancellation()
        guard PreviewNetwork.allowed(url) else { throw ForumError.privateAddress }
        if let data = cached(url) { return data }
        let waiter = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if jobs[url] == nil { jobs[url] = Job(); queue.append(url) }
                jobs[url]?.waiters[waiter] = continuation
                pump()
            }
        } onCancel: { Task { await self.cancel(url, waiter) } }
    }
    private func cancel(_ url: URL, _ waiter: UUID) {
        jobs[url]?.waiters.removeValue(forKey: waiter)?.resume(throwing: CancellationError())
        if jobs[url]?.waiters.isEmpty == true {
            jobs.removeValue(forKey: url)?.task?.cancel()
            queue.removeAll { $0 == url }
        }
    }
    private func pump() {
        while running < 3, !queue.isEmpty {
            let url = queue.removeFirst()
            guard let id = jobs[url]?.id else { continue }
            running += 1
            jobs[url]?.task = Task.detached(priority: .utility) { [fetch] in
                let result: Result<PageMetadata, any Error>
                do { result = .success(try await fetch(url)) } catch { result = .failure(error) }
                await self.finish(url, id, result)
            }
        }
    }
    private func finish(_ url: URL, _ id: UUID, _ result: Result<PageMetadata, any Error>) {
        running -= 1
        defer { pump() }
        guard let job = jobs[url], job.id == id else { return }
        jobs[url] = nil
        if case .success(let metadata) = result {
            if cache.count >= 48, let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) { cache[oldest.key] = nil }
            cache[url] = (.now.addingTimeInterval(900), metadata)
        }
        for waiter in job.waiters.values { waiter.resume(with: result) }
    }
}

struct LinkPreviewCard: View {
    let url: URL
    let compact: Bool
    @Environment(Workspace.self) private var workspace
    @Environment(\.openURL) private var open
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var result: PageMetadata?
    @State private var failure: String?
    @State private var loading = false

    static func failureMessage(_ error: Error) -> String {
        if case ForumError.privateAddress = error { return "地址检查未通过，已停止预览" }
        return "无法加载网页预览"
    }

    static func standalone(_ text: String) -> URL? {
        guard text.hasPrefix("https://") || text.hasPrefix("http://"),
              !text.contains(where: \.isWhitespace), !text.contains("]("),
              let url = ContentLinks.webURL(text) else { return nil }
        return url
    }
    private var metadata: PageMetadata? {
        if case .post(let id, _, _) = ContentLinks.route(url), let topic = workspace.knownTopic(id) {
            return PageMetadata(title: topic.title, site: "NodeSeek", summary: topic.excerpt)
        }
        return result
    }
    var body: some View {
        let info = metadata
        HStack(spacing: Space.xs) {
            Button { open(url) } label: {
                HStack(spacing: Space.s) {
                    if let image = info?.thumbnail {
                        Image(uiImage: image).resizable().scaledToFit().frame(width: compact ? 44 : 66, height: compact ? 44 : 66)
                    }
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text([info?.site, url.host, info?.type].compactMap { $0 }.joined(separator: " · "))
                            .font(AnodeFont.metadata).foregroundStyle(Palette.secondaryText).lineLimit(2)
                        if let title = info?.title { ForumText(title).font(AnodeFont.rowTitle).lineLimit(compact ? 2 : 3) }
                        if !compact, let summary = info?.summary, !summary.isEmpty {
                            Text(summary).font(AnodeFont.footnote).lineLimit(2)
                        }
                        if let failure {
                            Text(failure).font(AnodeFont.caption).foregroundStyle(Palette.secondaryText)
                        }
                        Text(url.absoluteString).font(AnodeFont.footnote).foregroundStyle(Palette.accent)
                            .lineLimit(2).truncationMode(.middle)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if PreviewNetwork.allowed(url), info == nil {
                if loading { ProgressView() }
                else {
                    Button { failure = nil; loading = true } label: {
                        Image(systemName: failure != nil ? "arrow.clockwise" : "rectangle.and.text.magnifyingglass")
                            .frame(width: 44, height: 44)
                    }.buttonStyle(.borderless)
                    .accessibilityLabel(failure != nil ? "重试网页预览" : "加载网页预览")
                    .accessibilityHint("将连接到外部网站")
                }
            }
        }
        .padding(compact ? Space.xs : Space.s)
        .background(Palette.secondaryBackground, in: RoundedRectangle(cornerRadius: Radius.block))
        .contextMenu { LinkActions(url: url) }
        .task(id: loading) {
            guard loading else {
                if result == nil { result = await PreviewService.shared.cached(url) }
                return
            }
            do {
                let value = try await PreviewService.shared.metadata(for: url)
                try Task.checkCancellation()
                withAnimation(Motion.feedback(reduced)) { result = value }
            } catch {
                if !Task.isCancelled { failure = Self.failureMessage(error) }
            }
            loading = false
        }
    }
}
