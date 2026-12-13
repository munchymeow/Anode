import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct NodeImageClient {
    let key: String
    static let origin = URL(string: "https://api.nodeimage.com/")!

    init(key: String) throws {
        let cleaned = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.range(of: #"^[a-fA-F0-9]{32,128}$"#, options: .regularExpression) != nil else {
            throw ForumError.invalidInput
        }
        self.key = cleaned
    }

    func verify() async throws {
        _ = try await request(path: "api/v1/images")
    }

    func upload(_ bytes: Data) async throws -> URL {
        let boundary = UUID().uuidString
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"anode.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        body += bytes
        body += Data("\r\n--\(boundary)--\r\n".utf8)
        let result = try await request(path: "api/upload", body: body, boundary: boundary)
        let rawURL = result["links"]["direct"].string ?? result["url"].string ?? result["links"]["raw"].string
        guard let rawURL, let url = URL(string: rawURL, relativeTo: Self.origin)?.absoluteURL,
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              !url.absoluteString.contains(")") else { throw ForumError.invalidResponse }
        return url
    }

    private func request(path: String, body: Data? = nil, boundary: String? = nil) async throws -> JSONValue {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 35
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: Self.origin.appending(path: path))
        request.setValue(key, forHTTPHeaderField: "X-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body, let boundary {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw ForumError.invalidResponse }
        guard (200..<300).contains(code) else { throw ForumError.http(code) }
        let result = try JSONDecoder().decode(JSONValue.self, from: data)
        if result["success"].flag == false { throw ForumError.rejected }
        return result
    }

    static func jpegWithoutMetadata(_ data: Data) throws -> Data {
        guard data.count <= 30_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048
              ] as CFDictionary) else { throw ForumError.invalidInput }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ForumError.invalidResponse
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ForumError.invalidResponse }
        return output as Data
    }
}

struct ImageKeyView: View {
    @Environment(Workspace.self) private var workspace
    @State private var key = ""
    @State private var stored = false
    @State private var checking = false
    @State private var status: String?

    var body: some View {
        Form {
            Section("NodeImage") {
                if stored { Label("已保存 API Key", systemImage: "key") }
                SecureField("API Key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("验证并保存") { Task { await save() } }.disabled(checking || key.isEmpty)
                if stored {
                    Button("移除 API Key", role: .destructive) {
                        guard let id = workspace.account?.id else { return }
                        do {
                            try workspace.saveImageKey("", for: id)
                            stored = false
                            status = nil
                        } catch { status = error.localizedDescription }
                    }.disabled(checking)
                }
                if checking { ProgressView() }
                if let status { Text(status).font(.footnote) }
            }
        }
        .navigationTitle("图片上传")
        .toolbar(.hidden, for: .tabBar)
        .task {
            do { stored = try workspace.imageKey() != nil }
            catch { status = error.localizedDescription }
        }
    }

    private func save() async {
        guard let id = workspace.account?.id else { return }
        status = nil
        checking = true
        defer { checking = false }
        do {
            let client = try NodeImageClient(key: key)
            try await client.verify()
            try workspace.saveImageKey(client.key, for: id)
            key = ""
            stored = true
            status = "API Key 验证通过。"
        } catch { status = error.localizedDescription }
    }
}

struct ImageAttachmentPicker: View {
    @Environment(Workspace.self) private var workspace
    var compact = false
    var insert: (URL) -> Void
    @State private var selected: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?
    @State private var pendingImage: Data?
    @State private var confirm = false
    @State private var showError = false

    var body: some View {
        Group {
            if compact { compactControl } else { regularControl }
        }
        .task(id: selected) {
            guard let selected else { return }
            error = nil
            busy = true
            defer { busy = false }
            do {
                guard try workspace.imageKey() != nil else {
                    error = "请先在「我的」配置 NodeImage API Key。"
                    self.selected = nil
                    return
                }
                guard let input = try await selected.loadTransferable(type: Data.self) else { throw ForumError.invalidInput }
                pendingImage = try await Task.detached { try NodeImageClient.jpegWithoutMetadata(input) }.value
                guard !Task.isCancelled else { return }
                confirm = true
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
                self.selected = nil
            }
        }
        .confirmationDialog("上传至 NodeImage？", isPresented: $confirm, titleVisibility: .visible) {
            Button("上传图片") { Task { await upload() } }
            Button("取消", role: .cancel) { selected = nil; pendingImage = nil }
        } message: { Text("图片会重新编码并移除原始元数据。上传后该图片可通过直链访问。") }
        .alert("图片处理失败", isPresented: $showError) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "请稍后重试。") }
    }

    private var regularControl: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            PhotosPicker(selection: $selected, matching: .images) {
                Label("选择上传图片", systemImage: "photo.badge.plus")
            }
            .disabled(busy)
            if busy { LoadingState(title: "正在处理图片") }
            if let error { ErrorState(message: error) }
        }
    }

    private var compactControl: some View {
        HStack(spacing: Space.xs) {
            PhotosPicker(selection: $selected, matching: .images) {
                Image(systemName: "photo.badge.plus")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .disabled(busy)
            .accessibilityLabel("插入图片")
            if busy { ProgressView().controlSize(.small) }
            if error != nil {
                Button { showError = true } label: {
                    Image(systemName: "exclamationmark.triangle")
                        .frame(minWidth: 32, minHeight: 44)
                }
                    .foregroundStyle(Palette.warning)
                    .accessibilityLabel("查看图片处理错误")
            }
        }
    }

    private func upload() async {
        guard let pendingImage else { return }
        busy = true
        error = nil
        let generation = workspace.generation
        defer { busy = false; self.pendingImage = nil; selected = nil }
        do {
            guard let key = try workspace.imageKey() else { throw ForumError.signedOut }
            let url = try await NodeImageClient(key: key).upload(pendingImage)
            if generation == workspace.generation { insert(url) }
        } catch { self.error = error.localizedDescription }
    }
}
