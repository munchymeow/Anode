import SwiftUI
import SwiftSoup

/// Field aliases mirror Android's UserProfileDetailDto and UserContentRowDto.
private enum ProfileFields {
    static func text(_ value: JSONValue, _ keys: [String]) -> String? {
        keys.compactMap { value[$0].string?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    static func number(_ value: JSONValue, _ keys: [String]) -> Int64? {
        keys.compactMap { value[$0].integer }.first
    }

    static func check(_ value: JSONValue) throws {
        if value["success"].flag == false {
            throw PublicProfileFailure(message: text(value, ["message"]) ?? "公开资料请求失败，请重试。")
        }
    }
}

struct PublicProfileFailure: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// Adds the site's Shanghai wall-clock and epoch formats without changing shared date behavior.
enum ProfileDate {
    static func parse(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = ForumDate.parse(text) { return date }
        if let numeric = Int64(text) {
            return Date(timeIntervalSince1970: Double(numeric) / (numeric < 10_000_000_000 ? 1 : 1000))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.isLenient = false
        for format in ["yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text), formatter.string(from: date) == text { return date }
        }
        return nil
    }

    static func display(_ raw: String) -> String {
        if let date = parse(raw) {
            return date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN")))
        }
        if let days = raw.wholeMatch(of: /(\d+)\s*days? ago/) { return String(days.1) + " 天前" }
        return raw
    }
}

/// Public signatures can be HTML even in signature_markdown. Keep links and catalog stickers
/// on the existing MarkdownBody / ContentLinks / ForumSticker rendering paths.
enum ProfileMarkup {
    static func markdown(_ raw: String) -> String {
        guard raw.range(of: #"</?[A-Za-z][^>]*>"#, options: .regularExpression) != nil,
              let body = try? SwiftSoup.parseBodyFragment(raw).body() else { return raw }
        return body.getChildNodes().map { render($0, depth: 0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func render(_ node: Node, depth: Int) -> String {
        if let text = node as? TextNode { return text.getWholeText() }
        guard depth < 32, let element = node as? Element else { return "" }
        let tag = element.tagName().lowercased()
        if ["script", "style", "iframe", "object", "template"].contains(tag) { return "" }
        func attribute(_ key: String) -> String { (try? element.attr(key)) ?? "" }
        if tag == "img" || tag == "source" {
            guard let url = ContentLinks.webURL(attribute("src")) else { return "[图片]" }
            if let sticker = ForumSticker.asset(url) { return sticker.token }
            let alt = attribute("alt")
            let address = url.absoluteString
            return "![\(alt)](\(address))"
        }
        if tag == "video" {
            let sources = [attribute("src"), attribute("poster")] +
                ((try? element.select("source").array().map { try $0.attr("src") }) ?? [])
            for source in sources {
                if let url = ContentLinks.webURL(source), let sticker = ForumSticker.asset(url) { return sticker.token }
            }
            return "[视频]"
        }
        let text = element.getChildNodes().map { render($0, depth: depth + 1) }.joined()
        switch tag {
        case "a":
            guard let url = ContentLinks.webURL(attribute("href")) else { return text }
            return "[\(text)](\(url.absoluteString))"
        case "strong", "b": return "**\(text)**"
        case "em", "i": return "*\(text)*"
        case "del", "s": return "~~\(text)~~"
        case "br": return "\n"
        case "p", "div", "section": return "\n\n\(text)\n\n"
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let level = Int(tag.dropFirst()) ?? 2
            return "\n\n" + String(repeating: "#", count: level) + " " + text + "\n\n"
        case "li": return "\n- \(text)"
        case "blockquote": return "\n" + text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n") + "\n"
        case "pre": return "\n\n```\n\((try? element.text()) ?? text)\n```\n\n"
        case "code": return "`\(text)`"
        default: return text
        }
    }
}

struct PublicProfile: Sendable {
    let name: String
    let avatar: URL?
    let bio: String?
    let signature: String?
    let readme: String?
    let joined: String?
    let rank: Int64?
    let roles: [String]
    let followed: Bool?
    let counts: [(String, Int64)]
    let topicCount: Int64?
    let replyCount: Int64?

    @concurrent static func prepared(_ response: JSONValue, expected: Int64) async throws -> Self {
        try Task.checkCancellation()
        let profile = try Self(response, expected: expected)
        for text in [profile.signature, profile.readme].compactMap({ $0 }) {
            try MarkdownCache.shared.prepare(text)
        }
        return profile
    }

    init(_ response: JSONValue, expected: Int64) throws {
        guard expected > 0 else { throw ForumError.invalidInput }
        try ProfileFields.check(response)
        let candidates = ["detail", "data", "user", "account", "result"].map { response[$0] }
        guard let detail = candidates.first(where: {
            if case .object(let fields) = $0 { return !fields.isEmpty }
            return false
        }) else { throw ForumError.invalidResponse }
        try ProfileFields.check(detail)
        let publicKeys = ["member_id", "uid", "user_id", "id", "member_name", "username", "name",
                          "bio", "introduction", "signature_text", "readme", "readMe", "read_me",
                          "signature_markdown", "signatureMarkdown", "signature", "nPost", "post_count",
                          "postCount", "topicCount", "discussion_count", "nComment", "coin", "stardust"]
        guard publicKeys.contains(where: { key in
            if case .null = detail[key] { return false }
            return true
        }) else { throw ForumError.invalidResponse }
        if let returnedID = ProfileFields.number(detail, ["member_id", "uid", "user_id", "id"]),
           returnedID != expected { throw ForumError.invalidResponse }
        name = ProfileFields.text(detail, ["member_name", "username", "name"]) ?? ""
        avatar = ProfileFields.text(detail, ["avatar", "avatarUrl", "avatar_url"]).flatMap(ContentLinks.webURL)
        bio = ProfileFields.text(detail, ["bio", "introduction", "signature_text"])
        signature = ProfileFields.text(detail, ["signature_markdown", "signatureMarkdown", "signature"]).map(ProfileMarkup.markdown)
        readme = ProfileFields.text(detail, ["readme", "readMe", "read_me"]).map(ProfileMarkup.markdown)
        joined = ProfileFields.text(detail, ["created_at", "createdAt", "registered_at", "created_at_str"]).map(ProfileDate.display)
        rank = ProfileFields.number(detail, ["rank", "level"]).flatMap { $0 >= 0 ? $0 : nil }
        roles = ForumParser.roleNames(detail["roles"])
        followed = detail["followed"].flag
        topicCount = ProfileFields.number(detail, ["nPost", "post_count", "postCount", "topicCount", "discussion_count"])
        replyCount = ProfileFields.number(detail, ["nComment", "comment_count", "commentCount"])
        counts = [("帖子", topicCount), ("回复", replyCount),
                  ("鸡腿", ProfileFields.number(detail, ["coin", "chicken", "chickenCount", "chicken_count"])),
                  ("星尘", ProfileFields.number(detail, ["stardust", "star", "stars", "starCount", "star_count"])),
                  ("关注", detail["follows"].integer), ("粉丝", detail["fans"].integer)].compactMap { label, value in
            value.flatMap { $0 >= 0 ? (label, $0) : nil }
        }
    }
}

enum ProfileSection: String, CaseIterable, Identifiable {
    case about = "资料", posts = "帖子", comments = "回复"
    var id: Self { self }
}

struct ProfileActivity: Identifiable, Sendable {
    let topic: Topic
    let floor: Int64?
    let requiredRank: Int64?
    let categoryTitle: String?
    private let replyKey: String?
    var id: String {
        guard let replyKey else { return String(topic.id) }
        return "\(topic.id)-\(floor ?? -1)-\(replyKey)"
    }

    @concurrent static func prepared(_ response: JSONValue, replies: Bool, page: Int) async throws -> (items: [Self], more: Bool) {
        try Task.checkCancellation()
        let result = try parse(response, replies: replies, page: page)
        for item in result.items.prefix(6) where !item.topic.excerpt.isEmpty {
            try MarkdownCache.shared.prepare(item.topic.excerpt)
        }
        return result
    }

    static func parse(_ response: JSONValue, replies: Bool, page: Int) throws -> (items: [Self], more: Bool) {
        guard page >= 1 else { throw ForumError.invalidInput }
        try ProfileFields.check(response)
        try ProfileFields.check(response["data"])
        let keys = replies ? ["comments", "commentList", "list"] : ["discussions", "postList", "list"]
        let roots = [response, response["data"]]
        let arrays = roots.flatMap { root in keys.compactMap { key -> [JSONValue]? in
            if case .array(let items) = root[key] { return items }
            return nil
        } }
        guard let rows = arrays.first(where: { !$0.isEmpty }) ?? arrays.first else { throw ForumError.invalidResponse }
        let items = rows.compactMap { row -> Self? in
            guard let id = ProfileFields.number(row, ["post_id", "postId", "pid", "id"]), id > 0 else { return nil }
            let title = ProfileFields.text(row, ["title", "post_title", "subject"]) ?? "帖子 #\(id)"
            let floor = replies ? ProfileFields.number(row, ["floor_id", "floorId", "floor"]).flatMap { (1...10_000_000).contains($0) ? $0 : nil } : nil
            let raw = ProfileFields.text(row, ["text", "content", "comment", "body", "excerpt"]) ?? ""
            let excerpt = ProfileMarkup.markdown(raw)
            let date = ProfileFields.text(row, ["created_at", "createdAt", "created_at_str", "time", "date"]) ?? ""
            let topic = Topic(id: id, title: title,
                              author: ProfileFields.text(row, ["member_name", "author", "username", "user_name"]) ?? "",
                              board: ProfileFields.text(row, ["category", "category_slug", "categorySlug"]) ?? "",
                              excerpt: String(excerpt.prefix(600)), date: date,
                              replies: ProfileFields.number(row, ["comments", "comment_count", "nComment", "reply_count"]),
                              views: ProfileFields.number(row, ["views", "view_count", "click", "nView"]),
                              activity: ProfileDate.parse(date),
                              requiredRank: row["rank"].integer.flatMap { $0 > 0 ? $0 : nil })
            // Match Android's (post, floor, date-or-excerpt) identity, including missing floors.
            return Self(topic: topic, floor: floor,
                        requiredRank: row["rank"].integer.flatMap { $0 > 0 ? $0 : nil },
                        categoryTitle: ProfileFields.text(row, ["category_title", "categoryTitle", "category_name"]),
                        replyKey: replies ? (date.isEmpty ? excerpt : date) : nil)
        }
        guard rows.isEmpty || !items.isEmpty else { throw ForumError.invalidResponse }
        let hasNext = roots.compactMap { root in
            ["hasNext", "has_next", "hasMore", "has_more"].compactMap { root[$0].flag }.first
        }.first
        let pages = roots.compactMap { ProfileFields.number($0, ["totalPage", "total_page", "totalPages", "pages"]) }.first
        return (items, !items.isEmpty && (hasNext ?? pages.map { page < $0 } ?? (rows.count >= 15)))
    }
}

/// Commit the cursor only on success. Tickets also prevent superseded requests from mutating rows.
struct ProfileActivityState {
    struct Request: Equatable {
        let token = UUID()
        let page: Int
    }
    private(set) var items = [ProfileActivity]()
    private(set) var page = 0
    private(set) var more = false
    private(set) var request: Request?
    private(set) var failedPage: Int?
    private(set) var error: String?
    var loading: Bool { request != nil }

    mutating func begin(refresh: Bool = false) -> Request? {
        guard refresh || !loading else { return nil }
        let target = refresh ? 1 : (failedPage ?? page + 1)
        guard refresh || failedPage != nil || page == 0 || more else { return nil }
        let ticket = Request(page: target)
        request = ticket
        error = nil
        return ticket
    }

    mutating func accept(_ result: (items: [ProfileActivity], more: Bool), for ticket: Request, total: Int64?) {
        guard request == ticket else { return }
        var next = ticket.page == 1 ? [] : items
        let previousCount = next.count
        var seen = Set(next.map(\.id))
        next += result.items.filter { seen.insert($0.id).inserted }
        more = result.more && next.count > previousCount && (total.map { $0 < 0 || next.count < $0 } ?? true)
        items = next
        page = ticket.page
        request = nil
        failedPage = nil
        error = nil
    }

    mutating func fail(_ failure: any Error, for ticket: Request) {
        guard request == ticket else { return }
        request = nil
        failedPage = ticket.page
        error = failure.localizedDescription
    }

    mutating func cancel(_ ticket: Request) {
        guard request == ticket else { return }
        request = nil
    }
}

struct ProfileActivityList: View {
    @Environment(Workspace.self) private var workspace
    let id: Int64
    let replies: Bool
    let refresh: Int
    var total: Int64? = nil
    @State private var state = ProfileActivityState()
    @State private var loadedContext: Context?
    @State private var paginationTask: Task<Void, Never>?

    private struct Context: Equatable {
        let id: Int64
        let replies: Bool
        let refresh: Int
        let session: UUID
    }
    private var context: Context { Context(id: id, replies: replies, refresh: refresh, session: workspace.generation) }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: Space.s) {
            ForEach(state.items) { row in
                VStack(alignment: .leading, spacing: Space.xs) {
                    NavigationLink {
                        ThreadView(topic: row.topic, startPage: row.floor.map(ContentLinks.page(for:)) ?? 1, startFloor: row.floor)
                    } label: {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForumText(row.topic.title).font(AnodeFont.rowTitle).foregroundStyle(Palette.text)
                            if let floor = row.floor { Text("#\(floor)").font(AnodeFont.caption).foregroundStyle(Palette.accent) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("activity.\(row.id)")
                    // Keep authored links outside the row's thread-navigation control.
                    if !row.topic.excerpt.isEmpty {
                        MarkdownBody(markdown: row.topic.excerpt, font: AnodeFont.secondary)
                            .foregroundStyle(Palette.secondaryText)
                    }
                    HStack(spacing: Space.xs) {
                        TopicAccessBadge(topic: row.topic)
                        if let category = row.categoryTitle ?? (row.topic.board.isEmpty ? nil : row.topic.board) { Text(category) }
                        if !row.topic.date.isEmpty { Text(ProfileDate.display(row.topic.date)) }
                        if !replies, let count = row.topic.replies { Text("\(count) 回复") }
                        if !replies, let views = row.topic.views { Text("\(views) 浏览") }
                    }
                    .font(AnodeFont.metadata).foregroundStyle(Palette.secondaryText)
                }
                .multilineTextAlignment(.leading)
                Divider()
            }
            if state.loading { ProgressView().frame(maxWidth: .infinity) }
            else if let error = state.error { ErrorState(message: error) { startNext() } }
            else if state.items.isEmpty { Text(replies ? "暂无公开回复" : "暂无公开帖子").foregroundStyle(Palette.secondaryText) }
            else if state.more { Button("加载更多") { startNext() }.frame(maxWidth: .infinity, minHeight: 44) }
        }
        .task(id: context) {
            let current = context
            if loadedContext == current, state.page > 0 { return }
            paginationTask?.cancel()
            if loadedContext?.session != current.session || loadedContext?.id != current.id || loadedContext?.replies != current.replies {
                state = ProfileActivityState()
            }
            loadedContext = current
            if let ticket = state.begin(refresh: true) { await fetch(ticket, context: current) }
        }
        .onDisappear {
            paginationTask?.cancel()
            paginationTask = nil
            if let ticket = state.request { state.cancel(ticket) }
        }
    }

    private func startNext() {
        guard let ticket = state.begin() else { return }
        let current = context
        paginationTask = Task { await fetch(ticket, context: current) }
    }

    private func fetch(_ ticket: ProfileActivityState.Request, context current: Context) async {
        defer { state.cancel(ticket) }
        do {
            guard current.id > 0 else { throw ForumError.invalidInput }
            let response = try await workspace.community.json(current.replies ? "/api/content/list-comments" : "/api/content/list-discussions",
                query: [.init(name: "uid", value: String(current.id)), .init(name: "page", value: String(ticket.page))])
            try Task.checkCancellation()
            let result = try await ProfileActivity.prepared(response, replies: current.replies, page: ticket.page)
            try Task.checkCancellation()
            guard context == current else { return }
            state.accept(result, for: ticket, total: total)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, context == current else { return }
            state.fail(error, for: ticket)
        }
    }
}
