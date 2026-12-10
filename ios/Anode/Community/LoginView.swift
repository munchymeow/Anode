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
        // Identify as the system browser engine the way Safari does. The check page treats a bare WKWebView user agent as an
        // automation environment and never finishes verifying.
        let major = UIDevice.current.systemVersion.split(separator: ".").first.map(String.init) ?? "18"
        configuration.applicationNameForUserAgent = "Version/\(major).0 Safari/604.1"
        #if DEBUG
        configuration.userContentController.addUserScript(WKUserScript(source: Self.errorReporter, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.add(DiagnosticsMessages(), name: "diag")
        #endif
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        reload()
    }

    #if DEBUG
    private static let errorReporter = """
    (function () {
      function send(kind, text) {
        try { window.webkit.messageHandlers.diag.postMessage(kind + ' [' + location.host + '] ' + String(text).slice(0, 240)); } catch (e) {}
      }
      window.addEventListener('error', function (e) { send('js-error', e.message + ' @' + (e.filename || '').split('?')[0].split('/').slice(-2).join('/') + ':' + e.lineno); });
      window.addEventListener('unhandledrejection', function (e) { send('js-rejection', e.reason && e.reason.message ? e.reason.message : e.reason); });
    })();
    """

    private final class DiagnosticsMessages: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let text = message.body as? String { Diagnostics.record("login: \(text)") }
        }
    }
    #endif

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
        Diagnostics.record("login: start \(webView.url?.host() ?? "?")\(webView.url?.path() ?? "")")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        recoveries = 0
        loading = false
        failed = false
        status = "页面已加载：\(webView.url?.path() ?? "")"
        Diagnostics.record("login: loaded \(webView.url?.host() ?? "?")\(webView.url?.path() ?? "")")
        #if DEBUG
        Task { [weak webView] in
            try? await Task.sleep(for: .seconds(4))
            let script = "JSON.stringify({inner: innerWidth, scrollWidth: document.documentElement.scrollWidth, " +
                "viewport: (document.querySelector('meta[name=viewport]') || {}).content, ua: navigator.userAgent, " +
                "turnstile: !!document.querySelector('iframe[src*=\"challenges.cloudflare.com\"]')})"
            if let report = try? await webView?.evaluateJavaScript(script) as? String { Diagnostics.record("login: page \(report)") }
        }
        #endif
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        report(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Diagnostics.record("login: web content process terminated (recovery \(recoveries + 1))")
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
        Diagnostics.record("login: navigation error \(code) \(error.localizedDescription)")
        if code == NSURLErrorCancelled { return }
        loading = false
        failed = true
        status = "无法加载登录页（\(code)）。请检查网络后重新加载。"
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        let scheme = url.scheme?.lowercased() ?? ""
        if action.targetFrame?.isMainFrame == false {
            // The site's verification widget runs inside sub-frames that start from about:blank and blob: documents.
            let allowed = scheme == "https" || scheme == "about" || scheme == "blob"
            if !allowed { Diagnostics.record("login: blocked sub-frame \(scheme):\(url.host() ?? "")\(url.path())") }
            return allowed ? .allow : .cancel
        }
        let allowed = ForumURL.allowedOrigin(url, host: "www.nodeseek.com")
        if !allowed { Diagnostics.record("login: blocked navigation \(scheme)://\(url.host() ?? "")\(url.path())") }
        return allowed ? .allow : .cancel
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
