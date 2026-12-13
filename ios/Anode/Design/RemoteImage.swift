import CryptoKit
import ImageIO
import os
import SwiftUI
import WebKit

/// Image redirects never change the account transport's redirect policy.
enum ImagePolicy {
    static let byteLimit = 12 * 1024 * 1024
    static func allows(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.user == nil && url.password == nil
            && (url.port == nil || url.port == 443)
            && url.host.flatMap(NetworkTarget.domain) != nil
    }
    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(ForumURL.home.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("image/avif,image/webp,image/png,image/svg+xml,image/*;q=0.8", forHTTPHeaderField: "Accept")
        return request
    }
    /// Some object stores label real image bytes as a generic binary. ImageIO/WebKit still validate
    /// the bytes before anything is rendered, so these two labels are safe to admit.
    static func acceptsImageType(_ mimeType: String?) -> Bool {
        guard let mimeType = mimeType?.lowercased(), !mimeType.isEmpty else { return true }
        return mimeType.hasPrefix("image/") || mimeType == "application/octet-stream"
    }
    static func accepts(_ response: URLResponse) -> Bool {
        guard response.expectedContentLength <= byteLimit,
              let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 304 || acceptsImageType(http.mimeType)
    }
    static func thumbnailEdge(width: Double, height: Double, target: Int) -> Int {
        guard width > 0, height > 0 else { return max(1, target) }
        let edge = max(width, height)
        let desired = height > width * 2 ? Double(target) * height / width : Double(target)
        let budget = edge * sqrt(8_000_000 / (width * height))
        return max(1, Int(min(edge, desired, budget, 16_384)))
    }
}

/// URLSession serializes delegate callbacks. The lock also protects registration
/// and cancellation by worker tasks. No continuation is resumed under the lock.
final class BoundedTransfers: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Policy: Sendable {
        case forumImage, previewHTML, previewImage

        var limit: Int {
            switch self {
            case .forumImage: ImagePolicy.byteLimit
            case .previewHTML: 393_216
            case .previewImage: 1_048_576
            }
        }

        func accepts(_ response: HTTPURLResponse) -> Bool {
            guard let url = response.url, response.expectedContentLength <= limit else { return false }
            if self == .forumImage {
                return [200, 304].contains(response.statusCode) && ImagePolicy.allows(url) && ImagePolicy.accepts(response)
            }
            guard response.statusCode == 200, PreviewNetwork.allowed(url),
                  response.value(forHTTPHeaderField: "cf-mitigated") == nil,
                  let mime = response.mimeType else { return false }
            return self == .previewHTML ? mime == "text/html" : mime.hasPrefix("image/")
        }
    }

    private let policy: Policy
    init(policy: Policy) { self.policy = policy }

    typealias Response = (Data, HTTPURLResponse)
    private struct Transfer {
        var data = Data()
        var response: HTTPURLResponse?
        let continuation: CheckedContinuation<Response, any Error>
    }
    private let lock = NSLock()
    private var transfers = [Int: Transfer]()

    func download(_ request: URLRequest, in session: URLSession) async throws -> Response {
        try Task.checkCancellation()
        let task = session.dataTask(with: request)
        let id = task.taskIdentifier
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { transfers[id] = Transfer(continuation: continuation) }
                if Task.isCancelled { cancel(task, error: CancellationError()) }
                else { task.resume() }
            }
        } onCancel: {
            self.cancel(task, error: CancellationError())
        }
    }

    private func cancel(_ task: URLSessionTask, error: any Error) {
        let transfer = lock.withLock { transfers.removeValue(forKey: task.taskIdentifier) }
        task.cancel()
        transfer?.continuation.resume(throwing: error)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, policy.accepts(http) else {
            cancel(dataTask, error: ForumError.invalidResponse)
            completionHandler(.cancel)
            return
        }
        lock.withLock { transfers[dataTask.taskIdentifier]?.response = http }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        let oversized = lock.withLock {
            guard let size = transfers[id]?.data.count else { return false }
            guard data.count <= policy.limit - size else { return true }
            transfers[id]?.data.append(data)
            return false
        }
        if oversized { cancel(dataTask, error: ForumError.invalidResponse) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let transfer = lock.withLock({ transfers.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let error { transfer.continuation.resume(throwing: error) }
        else if let response = transfer.response { transfer.continuation.resume(returning: (transfer.data, response)) }
        else { transfer.continuation.resume(throwing: ForumError.invalidResponse) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard policy == .forumImage, let url = request.url, ImagePolicy.allows(url), task.currentRequest?.httpMethod == "GET" else {
            completionHandler(nil); return
        }
        let redirects = (Int(task.taskDescription ?? "0") ?? 0) + 1
        guard redirects <= 5 else { completionHandler(nil); return }
        task.taskDescription = String(redirects)
        // A fresh request strips cookies and authorization, including across origins.
        completionHandler(ImagePolicy.request(url))
    }
}

/// Small, bounded layout metadata cache. Ratios are independent of the requested decode size and
/// survive loader/account replacement, so cached posts reserve their final height immediately.
final class ImageAspectRatioStore: @unchecked Sendable {
    static let shared = ImageAspectRatioStore()
    private let lock = NSLock()
    private let writers = NSLock()
    private let defaults: UserDefaults
    private let storageKey: String
    private var values: [String: Double]

    init(defaults: UserDefaults = .standard,
         storageKey: String = "anode.image-aspect-ratios") {
        self.defaults = defaults
        self.storageKey = storageKey
        self.values = defaults.dictionary(forKey: storageKey)?.compactMapValues { value in
            if let number = value as? NSNumber { return number.doubleValue }
            return value as? Double
        } ?? [:]
    }

    func ratio(for url: URL) -> CGFloat? {
        lock.lock()
        defer { lock.unlock() }
        guard let value = values[url.absoluteString], value.isFinite, value > 0 else { return nil }
        return CGFloat(value)
    }

    func set(_ ratio: CGFloat, for url: URL) {
        let value = Double(ratio)
        guard value.isFinite, value > 0 else { return }
        update(url, value: value)
    }

    func remove(_ url: URL) { update(url, value: nil) }

    // Keep UserDefaults encoding out of the lock used by SwiftUI layout reads.
    private func update(_ url: URL, value: Double?) {
        writers.withLock {
            let snapshot = lock.withLock { () -> [String: Double]? in
                let key = url.absoluteString
                guard values[key] != value else { return nil }
                if values.count >= 512, values[key] == nil, let old = values.keys.first {
                    values.removeValue(forKey: old)
                }
                values[key] = value
                return values
            }
            if let snapshot { defaults.set(snapshot, forKey: storageKey) }
        }
    }
}

/// Raw, unauthenticated images only. Serialized atomic writes and LRU eviction keep disk use bounded.
actor ImageDiskStore {
    static let shared = ImageDiskStore()
    struct Record: Codable, Sendable {
        var expires: Date
        var etag: String?
        var modified: String?
        var mustValidate: Bool
        var control: String?
    }
    struct Entry: Sendable { let data: Data; let record: Record }
    private let directory: URL
    private let limit: Int
    private var usedBytes: Int?

    init(directory: URL = URL.cachesDirectory.appending(path: "AnodePublicImages-v2", directoryHint: .isDirectory),
         limit: Int = 128 * 1024 * 1024) {
        self.directory = directory
        self.limit = limit
    }

    private func size(of file: URL) -> Int {
        (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }
    private func name(_ url: URL) -> String { SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined() }
    func read(_ url: URL) -> Entry? {
        let key = name(url)
        let file = directory.appending(path: key + ".image")
        let metadataFile = directory.appending(path: key + ".json")
        guard size(of: file) <= ImagePolicy.byteLimit, size(of: metadataFile) <= 64 * 1024,
              let metadata = try? Data(contentsOf: metadataFile),
              let record = try? JSONDecoder().decode(Record.self, from: metadata),
              let data = try? Data(contentsOf: file),
              data.count <= ImagePolicy.byteLimit else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: directory.appending(path: key + ".image").path)
        return Entry(data: data, record: record)
    }
    func write(_ data: Data, response: HTTPURLResponse, url: URL, previous: Record? = nil) -> Record? {
        let control = response.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? previous?.control ?? ""
        let key = name(url)
        let file = directory.appending(path: key + ".image")
        let metadata = directory.appending(path: key + ".json")
        let replaced = size(of: file)
        if control.contains("no-store") || data.count > min(limit, ImagePolicy.byteLimit) {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: metadata)
            if replaced > 0 { usedBytes = nil }
            return nil
        }
        var lifetime: TimeInterval = 300
        if let range = control.range(of: #"max-age\s*=\s*\d+"#, options: .regularExpression),
           let seconds = TimeInterval(control[range].split(separator: "=").last!.trimmingCharacters(in: .whitespaces)) {
            lifetime = min(14_400, seconds)
        } else if let expires = response.value(forHTTPHeaderField: "Expires") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = formatter.date(from: expires) { lifetime = min(14_400, max(0, date.timeIntervalSinceNow)) }
        }
        lifetime = max(0, lifetime - (TimeInterval(response.value(forHTTPHeaderField: "Age") ?? "0") ?? 0))
        let validate = control.contains("no-cache") || response.value(forHTTPHeaderField: "Pragma") == "no-cache"
        let record = Record(expires: .now.addingTimeInterval(validate ? 0 : lifetime),
                            etag: response.value(forHTTPHeaderField: "ETag") ?? previous?.etag,
                            modified: response.value(forHTTPHeaderField: "Last-Modified") ?? previous?.modified,
                            mustValidate: validate, control: control)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            try JSONEncoder().encode(record).write(to: metadata, options: .atomic)
            if let usedBytes { self.usedBytes = max(0, usedBytes - replaced) + data.count }
            if usedBytes == nil || (usedBytes ?? 0) > limit { evict() }
            return record
        } catch {
            // An interrupted pair of writes must never serve new bytes with old validators.
            try? FileManager.default.removeItem(at: metadata)
            try? FileManager.default.removeItem(at: file)
            usedBytes = nil
            return nil
        }
    }
    private func evict() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        let images = files.filter { $0.pathExtension == "image" }.compactMap { url -> (URL, Int, Date)? in
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var total = images.reduce(0) { $0 + $1.1 }
        defer { usedBytes = total }
        guard total > limit else { return }
        // Leave headroom so a full cache does not trigger another scan per image.
        let target = limit - limit / 10
        for (url, bytes, _) in images.sorted(by: { $0.2 < $1.2 }) {
            guard total > target else { break }
            do { try FileManager.default.removeItem(at: url) } catch { continue }
            try? FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("json"))
            total -= bytes
        }
    }
}

actor ImageLoader {
    private final class Storage: @unchecked Sendable {
        final class Entry: NSObject {
            let image: UIImage
            let expires: Date
            init(_ image: UIImage, expires: Date) { self.image = image; self.expires = expires }
        }
        let cache = NSCache<NSString, Entry>()
        init() { cache.countLimit = 400; cache.totalCostLimit = 96 * 1024 * 1024 }
    }
    private struct Flight {
        let id = UUID()
        let url: URL
        let pixels: Int
        var task: Task<Void, Never>?
        var waiters = [UUID: CheckedContinuation<UIImage, any Error>]()
    }
    private let transfers = BoundedTransfers(policy: .forumImage)
    private let concurrencyLimit: Int
    private var running = 0
    private var pending = [String]()
    private nonisolated let storage = Storage()
    private nonisolated let aspectRatios: ImageAspectRatioStore
    private let transport: ForumTransport
    private let session: URLSession
    private var flights: [String: Flight] = [:]
    // Rows that reappear during the retry window can render initials directly.
    // A failed avatar otherwise spawns a task and changes layout again on each scroll.
    private nonisolated let failures = OSAllocatedUnfairLock(initialState: [String: Date]())

    nonisolated func isBackingOff(_ url: URL, maxPixel: Int) -> Bool {
        let key = Self.key(url, maxPixel)
        guard let date = failures.withLock({ $0[key] }) else { return false }
        return (0..<20).contains(Date.now.timeIntervalSince(date))
    }

    init(transport: ForumTransport, configuration: URLSessionConfiguration? = nil,
         aspectRatios: ImageAspectRatioStore = .shared, concurrencyLimit: Int = 4) {
        self.concurrencyLimit = max(1, concurrencyLimit)
        self.transport = transport
        self.aspectRatios = aspectRatios
        let config = configuration ?? .default
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config, delegate: transfers, delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    nonisolated func cached(_ url: URL, maxPixel: Int) -> UIImage? {
        let key = Self.key(url, maxPixel)
        guard let entry = storage.cache.object(forKey: key as NSString), entry.expires > .now else { return nil }
        return entry.image
    }
    nonisolated func aspectRatio(for url: URL) -> CGFloat? { aspectRatios.ratio(for: url) }
    nonisolated private static func key(_ url: URL, _ size: Int) -> String { "\(url.absoluteString)#\(size)" }
    func releaseCachedImages() {
        storage.cache.removeAllObjects()
        failures.withLock { $0.removeAll() }
    }
    func forgetFailure(_ url: URL, maxPixel: Int) {
        let key = Self.key(url, maxPixel)
        failures.withLock { $0[key] = nil }
    }

    func image(_ url: URL, maxPixel: Int) async throws -> UIImage {
        try Task.checkCancellation()
        guard ImagePolicy.allows(url) else { throw ForumError.invalidInput }
        if let hit = cached(url, maxPixel: maxPixel) { return hit }
        let key = Self.key(url, maxPixel)
        if isBackingOff(url, maxPixel: maxPixel) { throw ForumError.invalidResponse }
        let waiter = UUID()
        return try await withTaskCancellationHandler {
            let image: UIImage = try await withCheckedThrowingContinuation { continuation in
                if flights[key] == nil {
                    flights[key] = Flight(url: url, pixels: maxPixel)
                    pending.append(key)
                }
                flights[key]?.waiters[waiter] = continuation
                startAvailable()
            }
            try Task.checkCancellation()
            return image
        } onCancel: { Task { await self.cancel(key, waiter: waiter) } }
    }

    private func cancel(_ key: String, waiter: UUID) {
        guard let continuation = flights[key]?.waiters.removeValue(forKey: waiter) else { return }
        if flights[key]?.waiters.isEmpty == true {
            let flight = flights.removeValue(forKey: key)
            if let task = flight?.task { task.cancel() }
            else { pending.removeAll { $0 == key } }
        }
        continuation.resume(throwing: CancellationError())
    }

    private func startAvailable() {
        while running < concurrencyLimit, !pending.isEmpty {
            let key = pending.removeFirst()
            guard let flight = flights[key] else { continue }
            running += 1
            let id = flight.id, url = flight.url, pixels = flight.pixels
            flights[key]?.task = Task.detached(priority: .utility) {
                let result: Result<UIImage, any Error>
                do { result = .success(try await self.load(url, maxPixel: pixels, key: key)) }
                catch { result = .failure(error) }
                await self.complete(key, id: id, result: result)
            }
        }
    }

    private func complete(_ key: String, id: UUID, result: Result<UIImage, any Error>) {
        running -= 1
        defer { startAvailable() }
        // A retry can reuse the key before a cancelled URLSession task winds down.
        guard flights[key]?.id == id, let flight = flights.removeValue(forKey: key) else { return }
        if case .failure(let error) = result, !(error is CancellationError), (error as? URLError)?.code != .cancelled {
            failures.withLock { recent in
                if recent.count >= 400 { recent.removeAll() }
                recent[key] = .now
            }
        }
        for continuation in flight.waiters.values { continuation.resume(with: result) }
    }

    private nonisolated func load(_ url: URL, maxPixel: Int, key: String) async throws -> UIImage {
        try Task.checkCancellation()
        let data: Data
        var lifetime: TimeInterval = 300
        var pendingResponse: HTTPURLResponse?
        var previousRecord: ImageDiskStore.Record?
        if ForumURL.allowedOrigin(url, host: "www.nodeseek.com") {
            guard url.query == nil else { throw ForumError.invalidInput }
            data = try await transport.asset(url.path)
        } else {
            let cached = await ImageDiskStore.shared.read(url)
            if let cached, !cached.record.mustValidate, cached.record.expires > .now {
                data = cached.data
                lifetime = cached.record.expires.timeIntervalSinceNow
            } else {
                var request = ImagePolicy.request(url)
                if let etag = cached?.record.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
                if let modified = cached?.record.modified { request.setValue(modified, forHTTPHeaderField: "If-Modified-Since") }
                let (buffer, http) = try await transfers.download(request, in: session)
                if http.statusCode == 304 {
                    guard let cached else { throw ForumError.invalidResponse }
                    data = cached.data
                } else {
                    guard !buffer.isEmpty else { throw ForumError.invalidResponse }
                    data = buffer
                }
                pendingResponse = http
                previousRecord = cached?.record
            }
        }
        try Task.checkCancellation()
        let decoded: UIImage
        if url.pathExtension == "mov", ForumSticker.asset(url)?.motion == url {
            decoded = try await ForumSticker.decodeMovie(data)
        } else if SVGImage.isSVG(data) { decoded = try await SVGImage.render(data, target: maxPixel) }
        else { decoded = try ImageDecode.raster(data, target: maxPixel) }
        try Task.checkCancellation()
        if decoded.size.width > 0, decoded.size.height > 0,
           !url.path.hasPrefix("/avatar/"), ForumSticker.asset(url) == nil {
            aspectRatios.set(decoded.size.width / decoded.size.height, for: url)
        }
        if let pendingResponse {
            let record = await ImageDiskStore.shared.write(data, response: pendingResponse, url: url, previous: previousRecord)
            lifetime = record?.expires.timeIntervalSinceNow ?? 0
        }
        try Task.checkCancellation()
        let cost = Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)
            * max(1, decoded.images?.count ?? 1)
        if lifetime > 0 {
            storage.cache.setObject(Storage.Entry(decoded, expires: .now.addingTimeInterval(lifetime)),
                                    forKey: key as NSString, cost: cost)
        }
        return decoded
    }
}

enum ImageDecode {
    static func raster(_ data: Data, target: Int) throws -> UIImage {
        guard data.count <= ImagePolicy.byteLimit,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Double,
              let height = info[kCGImagePropertyPixelHeight] as? Double else { throw ForumError.invalidResponse }
        let edge = ImagePolicy.thumbnailEdge(width: width, height: height, target: target)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                      kCGImageSourceThumbnailMaxPixelSize: edge,
                                      kCGImageSourceCreateThumbnailWithTransform: true,
                                      kCGImageSourceShouldCacheImmediately: true]
        guard let first = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw ForumError.invalidResponse }
        let count = CGImageSourceGetCount(source)
        if count > 1, count <= 40, first.width * first.height * count * 4 <= 16 * 1024 * 1024 {
            var frames: [UIImage] = []
            var duration: TimeInterval = 0
            for index in 0..<count {
                try Task.checkCancellation()
                guard let frame = index == 0 ? first : CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { continue }
                frames.append(UIImage(cgImage: frame))
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                duration += max(0.02, (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                                ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1)
            }
            if let animated = UIImage.animatedImage(with: frames, duration: duration) { return animated }
        }
        return UIImage(cgImage: first)
    }
}

/// SVG is an image document: scripts, navigation, cookies and remote subresources are disabled.
@MainActor
final class SVGImage: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, any Error>?
    nonisolated static func isSVG(_ data: Data) -> Bool {
        String(decoding: data.prefix(2048), as: UTF8.self).range(of: "<svg", options: .caseInsensitive) != nil
    }
    nonisolated static func dimensions(_ data: Data) throws -> CGSize {
        guard data.count <= 2 * 1024 * 1024 else { throw ForumError.invalidResponse }
        let text = String(decoding: data, as: UTF8.self)
        guard !text.localizedCaseInsensitiveContains("<!ENTITY"),
              !text.localizedCaseInsensitiveContains("<!DOCTYPE"),
              let rootRange = text.range(of: #"<svg\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) else { throw ForumError.invalidResponse }
        let root = String(text[rootRange])
        func attribute(_ name: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: "\\b" + name + #"\s*=\s*["']([^"']+)["']"#),
                  let match = regex.firstMatch(in: root, range: NSRange(root.startIndex..., in: root)),
                  let range = Range(match.range(at: 1), in: root) else { return nil }
            return String(root[range])
        }
        func length(_ value: String?) -> Double? {
            guard let value, let number = Double(value.prefix { $0.isNumber || $0 == "." }) else { return nil }
            let suffix = value.drop { $0.isNumber || $0 == "." }
            switch suffix { case "", "px": return number; case "ch": return number * 8.43; case "em": return number * 14; default: return nil }
        }
        let box = attribute("viewBox")?.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
        let width = length(attribute("width")) ?? (box?.count == 4 ? box?[2] : nil) ?? 300
        let height = length(attribute("height")) ?? (box?.count == 4 ? box?[3] : nil) ?? 150
        guard width.isFinite, height.isFinite, width > 0, height > 0, width <= 100_000, height <= 100_000 else { throw ForumError.invalidResponse }
        return CGSize(width: width, height: height)
    }
    static func render(_ data: Data, target: Int) async throws -> UIImage {
        let size = try dimensions(data)
        let edge = ImagePolicy.thumbnailEdge(width: size.width, height: size.height, target: target)
        let ratio = Double(edge) / max(size.width, size.height)
        let renderer = SVGImage()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: CGRect(origin: .zero, size: CGSize(width: size.width * ratio, height: size.height * ratio)), configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = renderer
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src 'none'; script-src 'none'; connect-src 'none'">
        <style>html,body{margin:0;width:100%;height:100%;overflow:hidden}img{width:100%;height:100%;object-fit:contain}</style>
        <img src="data:image/svg+xml;base64,\(data.base64EncodedString())">
        """
        let timeout = Task { @MainActor in
            try await Task.sleep(for: .seconds(8))
            renderer.finish(.failure(URLError(.timedOut)))
        }
        defer { timeout.cancel(); web.stopLoading(); web.navigationDelegate = nil }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { renderer.continuation = $0; web.loadHTMLString(html, baseURL: nil) }
            try Task.checkCancellation()
            let snapshot = WKSnapshotConfiguration()
            snapshot.rect = web.bounds
            snapshot.snapshotWidth = NSNumber(value: web.bounds.width / UIScreen.main.scale)
            return try await web.takeSnapshot(configuration: snapshot)
        } onCancel: { Task { @MainActor in renderer.finish(.failure(CancellationError())) } }
    }
    private func finish(_ result: Result<Void, any Error>) {
        continuation?.resume(with: result); continuation = nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(.failure(error)) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(ForumError.invalidResponse)) }
}

struct RemoteImage<Placeholder: View, Failure: View>: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let url: URL?
    let maxPixel: Int
    var offersRetry = true
    @ViewBuilder var placeholder: () -> Placeholder
    @ViewBuilder var failure: () -> Failure
    @State private var loaded: UIImage?
    @State private var loadedURL: URL?
    @State private var failed = false
    @State private var retry = 0
    private var image: UIImage? { loadedURL == url ? loaded : url.flatMap { workspace.images.cached($0, maxPixel: maxPixel) } }

    var body: some View {
        Group {
            if let image {
                if image.images != nil && !reduceMotion {
                    AnimatedRemoteImage(image: image).aspectRatio(image.size, contentMode: .fit)
                } else { Image(uiImage: image.images?.first ?? image).resizable() }
            } else if failed {
                VStack(spacing: Space.xs) {
                    failure()
                    if offersRetry { Button("重试图片") { retry += 1 }.font(AnodeFont.footnote).buttonStyle(.borderless) }
                }
            } else { placeholder() }
        }
        .task(id: "\(url?.absoluteString ?? "")#\(maxPixel)#\(retry)") {
            let input = url
            loaded = nil; loadedURL = nil; failed = false
            guard let input else { failed = true; return }
            let loader = workspace.images
            if retry > 0 { await loader.forgetFailure(input, maxPixel: maxPixel) }
            do {
                let result = try await loader.image(input, maxPixel: maxPixel)
                guard !Task.isCancelled, input == url else { return }
                loadedURL = input
                // Intrinsic image height must settle without animating the surrounding reading layout.
                loaded = result
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct AnimatedRemoteImage: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }
    func updateUIView(_ view: UIImageView, context: Context) {
        if view.image !== image { view.image = image }
    }

    static func dismantleUIView(_ view: UIImageView, coordinator: ()) {
        view.stopAnimating()
        view.image = nil
    }
}

struct UserAvatar: View {
    @Environment(Workspace.self) private var workspace
    let name: String
    let path: String?
    var size: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var factor: CGFloat = 1
    private var dimension: CGFloat { size * min(1.4, factor) }
    private var url: URL? { path.flatMap { $0.hasPrefix("/") ? try? ForumURL.make($0) : nil } }
    private var fallback: some View {
        Text(String(name.prefix(1)).uppercased()).font(.system(size: dimension * 0.42, weight: .semibold))
            .foregroundStyle(Palette.accent)
            .frame(width: dimension, height: dimension)
            .background(Palette.accent.opacity(0.12))
    }
    var body: some View {
        Group {
            if let url {
                let pixels = Int(dimension * 3)
                if let hit = workspace.images.cached(url, maxPixel: pixels), hit.images == nil {
                    Image(uiImage: hit).resizable().scaledToFill()
                } else if workspace.images.isBackingOff(url, maxPixel: pixels) {
                    fallback
                } else {
                    RemoteImage(url: url, maxPixel: pixels, offersRetry: false) { fallback } failure: { fallback }.scaledToFill()
                }
            } else { fallback }
        }
        .frame(width: dimension, height: dimension).clipShape(Circle()).accessibilityHidden(true)
    }
}
