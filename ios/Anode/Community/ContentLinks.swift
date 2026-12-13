import SafariServices
import SwiftUI

enum ContentRoute: Hashable {
    case post(Int64, Int, Int64?)
    case profile(Int64)
    case channel(String)
    case search(String, Bool)
    case web(URL)
}

enum ContentLinks {
    static func page(for floor: Int64) -> Int { floor <= 10 ? 1 : Int((floor - 1) / 10 + 1) }

    static func webURL(_ raw: String) -> URL? {
        guard !raw.isEmpty, !raw.contains("\\"), !raw.contains(where: { $0.isNewline }),
              let url = URL(string: raw, relativeTo: ForumURL.home)?.absoluteURL,
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil,
              let host = url.host, NetworkTarget.domain(host) != nil else { return nil }
        return url
    }

    static func destination(_ input: URL) -> URL? {
        guard let url = webURL(input.absoluteString) else { return nil }
        var target = url
        // Keep the same bounded redirect depth as the Android router. Never unwrap schemes.
        for _ in 0..<3 {
            guard site(target), target.path.lowercased() == "/jump", let raw = query(target, "to"),
                  let scheme = URL(string: raw)?.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let next = webURL(raw) else { return target }
            target = next
        }
        return target
    }
    static func site(_ url: URL) -> Bool {
        ["nodeseek.com","www.nodeseek.com"].contains(url.host?.lowercased() ?? "") &&
            (url.port == nil || url.port == (url.scheme == "https" ? 443 : 80))
    }
    private static func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == name }?.value
    }
    static func route(_ url: URL, current: Int64? = nil) -> ContentRoute? {
        guard let url = destination(url) else { return nil }
        guard site(url) else { return .web(url) }
        let path = url.path.split(separator: "/").map(String.init)
        let fragment = url.fragment ?? query(url, "floor") ?? ""
        let anchor = fragment.lowercased().replacingOccurrences(of: #"^(floor-|comment-)"#, with: "", options: .regularExpression)
        let floor = Int64(anchor).flatMap { $0 >= 0 && $0 <= 10_000_000 ? $0 : nil }
        if path.isEmpty, let current, let floor { return .post(current, page(for: floor), floor) }
        if path.count == 1, let match = path[0].lowercased().wholeMatch(of: /post-([0-9]+)(?:-([0-9]+))?(?:.html)?/),
           let id = Int64(match.1), id > 0 {
            let requested = match.2.flatMap { Int($0) } ?? query(url, "page").flatMap(Int.init)
            // A floor can belong to a different page from the copied page URL.
            let page = floor.map(Self.page(for:)) ?? requested ?? 1
            if (1...1_000_000).contains(page) { return .post(id, page, floor) }
        }
        if path.count >= 2, path[0] == "space", let id = Int64(path[1]), id > 0 { return .profile(id) }
        if (path.count == 2 || (path.count == 3 && path[2].wholeMatch(of: /page-[0-9]+/) != nil)),
           path[0] == "categories", Board.valid(path[1]) { return .channel(path[1] == "all" ? "" : path[1]) }
        if path == ["search"], let term = query(url, "q"), !term.isEmpty {
            return .search(term, query(url, "type") == "member")
        }
        return .web(url)
    }
    static func mention(_ name: String) -> URL? {
        try? ForumURL.make("/search", query: [.init(name: "q", value: name), .init(name: "type", value: "member")])
    }
}

@MainActor
enum ExternalLinkOpening {
    /// Safari fallback is only presented after the system declines a Universal Link.
    static func open(_ url: URL,
                     universal: (URL) async -> Bool = { await UIApplication.shared.open($0, options: [.universalLinksOnly: true]) },
                     browse: (URL) -> Void) async {
        guard !Task.isCancelled, let target = ContentLinks.destination(url) else { return }
        let handled = await universal(target)
        if !handled, !Task.isCancelled { browse(target) }
    }
}

private struct WebPresentation: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (URL) -> Void = { url in
        UIApplication.shared.open(url)
    }
}

private extension EnvironmentValues {
    var presentWebPage: @MainActor @Sendable (URL) -> Void {
        get { self[WebPresentation.self] }
        set { self[WebPresentation.self] = newValue }
    }
}

private struct BrowserPage: Identifiable {
    let id: URL
}
private struct BrowserView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

private struct LinkNavigation: ViewModifier {
    var topic: Int64?
    var profile: Int64?
    let participants: [Floor]
    var jump: ((Int, Int64?) -> Void)?
    @State private var path: ContentRoute?
    @State private var browser: BrowserPage?
    @State private var opening = false
    @State private var openingTask: Task<Void, Never>?
    @State private var poll: PollPlayback?
    @Environment(Workspace.self) private var workspace

    func body(content: Content) -> some View {
        content
            .environment(\.presentWebPage, { url in browser = BrowserPage(id: url) })
            .environment(\.openURL, OpenURLAction { url in
                if let vote = PollPlayback(url) { poll = vote; return .handled }
                guard let route = ContentLinks.route(url, current: topic) else { return .discarded }
                guard path == nil, !opening, browser == nil else { return .handled }
                switch route {
                case .post(let id, let page, let floor) where id == topic: jump?(page, floor)
                case .profile(let id) where id == profile: break
                case .search(let name, true):
                    let ids = Set(participants.filter { $0.author == name }.compactMap(\.authorID))
                    if ids.count == 1, let id = ids.first { path = .profile(id) }
                    else { path = route }
                case .web(let target):
                    opening = true
                    openingTask = Task {
                        defer { opening = false }
                        await ExternalLinkOpening.open(target) { browser = BrowserPage(id: $0) }
                    }
                default: path = route
                }
                return .handled
            })
            .navigationDestination(item: $path) { route in
                switch route {
                case .post(let id, let page, let floor):
                    ThreadView(topic: workspace.knownTopic(id) ?? Topic(id: id, title: "帖子 #\(id)"), startPage: page, startFloor: floor)
                case .profile(let id): ProfileView(id: id)
                case .channel(let slug): LinkedChannel(slug: slug)
                case .search(let query, let people): SearchView(initial: query, membersOnly: people)
                case .web: EmptyView()
                }
            }
            .sheet(item: $browser) { BrowserView(url: $0.id).ignoresSafeArea() }
            .sheet(item: $poll) { PollView(poll: $0) }
            .onDisappear { openingTask?.cancel(); openingTask = nil; opening = false }
    }
}

extension Workspace {
    func knownTopic(_ id: Int64) -> Topic? {
        library.feed?.first { $0.id == id } ?? library.savedPages?[id]?.topic ??
            library.history.first { $0.id == id }?.topic ?? library.favorites.first { $0.id == id }
    }
}
extension View {
    func contentLinks(topic: Int64? = nil, profile: Int64? = nil, participants: [Floor] = [], jump: ((Int, Int64?) -> Void)? = nil) -> some View {
        modifier(LinkNavigation(topic: topic, profile: profile, participants: participants, jump: jump))
    }
}

private struct LinkedChannel: View {
    @State private var board: Board
    @State private var scrollPosition = FeedScrollPosition()
    init(slug: String) {
        _board = State(initialValue: Board.defaults.first { $0.id == slug } ?? Board(id: slug, name: slug))
    }
    var body: some View { FeedView(board: $board, scrollPosition: scrollPosition, linked: true) }
}

struct LinkActions: View {
    let url: URL
    @Environment(\.openURL) private var open
    @Environment(\.presentWebPage) private var browse
    var body: some View {
        Button("打开链接", systemImage: "link") { open(url) }
        Button("在应用内浏览", systemImage: "safari") { browse(url) }
        Button("用系统打开", systemImage: "arrow.up.forward.app") { UIApplication.shared.open(url) }
        Button("复制链接", systemImage: "doc.on.doc") { UIPasteboard.general.url = url }
        ShareLink(item: url)
    }
}

struct InlineActions: ViewModifier {
    let value: AttributedString
    func body(content: Content) -> some View {
        let links = value.runs.compactMap { $0.link.flatMap(ContentLinks.destination) }
        if let first = links.first {
            content.contextMenu {
                if links.count == 1 { LinkActions(url: first) }
                else {
                    ForEach(Array(links.prefix(10).enumerated()), id: \.offset) { _, url in
                        Menu(url.absoluteString) { LinkActions(url: url) }
                    }
                }
            }
        } else { content }
    }
}
