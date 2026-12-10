import ImageIO
import SwiftUI

struct ForumImageView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var image: UIImage?
    @State private var error: String?
    @State private var scale: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        NavigationStack {
            Group {
                if let image {
                    GeometryReader { proxy in
                        ScrollView([.vertical, .horizontal]) {
                            Image(uiImage: image)
                                .resizable().scaledToFit()
                                .frame(width: proxy.size.width * min(6, max(1, scale * magnification)),
                                       height: proxy.size.height * min(6, max(1, scale * magnification)))
                                .accessibilityLabel("帖子图片")
                        }
                        .gesture(MagnifyGesture()
                            .updating($magnification) { value, state, _ in state = value.magnification }
                            .onEnded { value in scale = min(6, max(1, scale * value.magnification)) })
                        .onTapGesture(count: 2) { withAnimation { scale = scale > 1 ? 1 : 2 } }
                    }
                } else if let error {
                    ContentUnavailableView {
                        Label("无法加载图片", systemImage: "photo")
                    } description: {
                        Text(error)
                    } actions: {
                        Link("在浏览器打开", destination: url)
                    }
                } else { ProgressView() }
            }
            .navigationTitle("图片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .task {
            do {
                let cgImage = try await Self.load(url)
                image = UIImage(cgImage: cgImage)
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }

    private static func load(_ url: URL) async throws -> CGImage {
        guard url.scheme == "https", let host = url.host, NetworkTarget.domain(host) != nil,
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else {
            throw ForumError.invalidInput
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue(ForumURL.home.absoluteString, forHTTPHeaderField: "Referer")
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let type = response.mimeType, type.hasPrefix("image/"), type != "image/svg+xml",
              response.expectedContentLength <= 12_000_000 else { throw ForumError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 12_000_000 else { throw ForumError.invalidResponse }
            data.append(byte)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096
              ] as CFDictionary) else { throw ForumError.invalidResponse }
        return image
    }
}
