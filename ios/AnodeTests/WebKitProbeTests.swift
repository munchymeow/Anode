import WebKit
import XCTest

@MainActor
final class WebKitProbeTests: XCTestCase {
    private final class Delegate: NSObject, WKNavigationDelegate {
        var events: [String] = []
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { events.append("finish \(webView.url?.absoluteString ?? "")") }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { events.append("fail \(error)") }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { events.append("CRASH") }
    }

    private func run(_ url: String, javaScript: Bool, store: WKWebsiteDataStore, seconds: Int = 18) async -> [String] {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.defaultWebpagePreferences.allowsContentJavaScript = javaScript
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), configuration: configuration)
        let delegate = Delegate()
        view.navigationDelegate = delegate
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.frame = view.frame
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        window.makeKeyAndVisible()
        view.load(URLRequest(url: URL(string: url)!))
        try? await Task.sleep(for: .seconds(seconds))
        return delegate.events
    }

    /// Loads the real sign-in page inside a plain WKWebView and reports whether the web process survives.
    /// Opt in with `ANODE_LIVE_PROBE=1`. The iOS 26.2 simulator runtime crashes JavaScriptCore on this page.
    func testSignInPageKeepsWebProcessAlive() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_LIVE_PROBE"] == "1",
                          "Set ANODE_LIVE_PROBE=1 to run the live site probes.")
        let events = await run("https://www.nodeseek.com/signIn.html", javaScript: true, store: .nonPersistent(), seconds: 20)
        print("WEBKIT-SIGNIN \(events)")
        let attachment = XCTAttachment(string: "\(events)")
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertFalse(events.contains("CRASH"), "\(events)")
    }
}
