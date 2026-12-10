import SwiftUI
import WebKit

@MainActor @Observable
final class LoginBrowser: NSObject, WKNavigationDelegate {
    @ObservationIgnored let view: WKWebView
    @ObservationIgnored private let storeID: UUID
    private(set) var status = "正在打开登录页…"
    private(set) var failed = false
    private(set) var loading = true
    @ObservationIgnored private var recoveries = 0
    private static let maximumRecoveries = 3

    override init() {
        let identifier = UUID()
        storeID = identifier
        let configuration = WKWebViewConfiguration()
        // An ephemeral store crashes the WebContent process on the runtimes tested (iOS 26.2 simulator), so the
        // login page uses a store that belongs to this window only and is deleted when the window closes.
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: identifier)
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        reload()
    }

    /// Removes the cookies and site data of this login window from the device.
    func discardSession() async {
        view.stopLoading()
        let store = view.configuration.websiteDataStore
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        try? await WKWebsiteDataStore.remove(forIdentifier: storeID)
    }

    func reload() {
        recoveries = 0
        failed = false
        loading = true
        status = "正在打开登录页…"
        view.load(URLRequest(url: ForumURL.home.appending(path: "signIn.html")))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        status = "正在加载 \(webView.url?.host() ?? "页面")…"
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        recoveries = 0
        loading = false
        failed = false
        status = "页面已加载：\(webView.url?.path() ?? "")"
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        report(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Safari reloads a page whose web process died. Do the same a few times before asking the user.
        guard recoveries < Self.maximumRecoveries else {
            loading = false
            failed = true
            status = "网页进程多次退出，请点右上角重新加载。"
            return
        }
        recoveries += 1
        loading = true
        status = "网页进程退出，正在自动重新加载（\(recoveries)/\(Self.maximumRecoveries)）…"
        webView.reload()
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = response.response as? HTTPURLResponse, response.isForMainFrame, http.statusCode >= 400,
           http.statusCode != 403 {
            status = "站点返回 HTTP \(http.statusCode)。"
        }
        return .allow
    }

    private func report(_ error: any Error) {
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return }
        loading = false
        failed = true
        status = "无法加载登录页（\(code)）。请检查网络后重新加载。"
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.targetFrame?.isMainFrame == false { return url.scheme == "https" ? .allow : .cancel }
        return ForumURL.allowedOrigin(url, host: "www.nodeseek.com") ? .allow : .cancel
    }

    func credentials() async throws -> ForumCredentials {
        guard let current = view.url, ForumURL.allowedOrigin(current, host: "www.nodeseek.com"),
              let agent = try await view.evaluateJavaScript("navigator.userAgent") as? String,
              !agent.isEmpty else { throw ForumError.signedOut }
        let cookies = await view.configuration.websiteDataStore.httpCookieStore.allCookies().compactMap(SessionCookie.init)
        guard !cookies.isEmpty else { throw ForumError.signedOut }
        return ForumCredentials(userAgent: agent, cookies: cookies)
    }
}

private struct LoginWebView: UIViewRepresentable {
    let browser: LoginBrowser
    func makeUIView(context: Context) -> WKWebView { browser.view }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct LoginView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var browser = LoginBrowser()
    @State private var checking = false
    @State private var error: String?
    @State private var verification: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote).padding()
                }
                HStack {
                    if browser.loading { ProgressView().controlSize(.small) }
                    Text(browser.status).font(.footnote).foregroundStyle(browser.failed ? .red : .secondary)
                        .accessibilityIdentifier("login.status")
                    Spacer()
                    Button("重新加载", systemImage: "arrow.clockwise", action: browser.reload).labelStyle(.iconOnly)
                }
                .padding(.horizontal).padding(.vertical, 6)
                LoginWebView(browser: browser)
            }
            .navigationTitle("登录 NodeSeek")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if checking { ProgressView() }
                    else { Button("已完成登录", action: verify) }
                }
            }
        }
        .onDisappear {
            verification?.cancel()
            let finished = browser
            Task { await finished.discardSession() }
        }
    }

    private func verify() {
        checking = true
        error = nil
        verification = Task {
            defer { checking = false }
            do {
                try await workspace.accept(browser.credentials())
                dismiss()
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
