import SwiftUI
import WebKit

@MainActor
final class LoginBrowser: NSObject, WKNavigationDelegate {
    let view: WKWebView

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        view.load(URLRequest(url: ForumURL.home.appending(path: "signIn.html")))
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
        .onDisappear { verification?.cancel() }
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
