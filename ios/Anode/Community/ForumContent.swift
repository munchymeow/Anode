import Foundation
import SwiftSoup

struct Board: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String

    static let all = Board(id: "", name: "全部")
    static let defaults = [all] + [
        ("daily", "日常"), ("tech", "技术"), ("info", "情报"), ("review", "测评"), ("trade", "交易"),
        ("carpool", "拼车"), ("promotion", "推广"), ("life", "生活"), ("dev", "Dev"),
        ("photo-share", "贴图"), ("expose", "曝光"), ("inside", "内版"), ("meaningless", "无意义"), ("sandbox", "沙盒")
    ].map { Board(id: $0.0, name: $0.1) }

    static func valid(_ slug: String) -> Bool {
        slug.isEmpty || slug.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil
    }
}

struct Topic: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let title: String
    var author = ""
    var board = ""
    var excerpt = ""
    var date = ""
    var replies: Int64?
    var pinned = false

    var webURL: URL { URL(string: "post-\(id)-1", relativeTo: ForumURL.home)!.absoluteURL }
}

struct FeedPage: Sendable {
    var topics: [Topic]
    var boards: [Board] = []
    var more = false
    var rss = false
}

struct Floor: Codable, Identifiable, Sendable {
    let id: Int64
    let index: Int64
    let author: String
    let authorID: Int64?
    let date: String
    let markdown: String
}

struct ThreadPage: Codable, Sendable {
    let topic: Topic
    let page: Int
    let pages: Int
    let authorID: Int64?
    let rank: Int64
    let locked: Bool
    let collected: Bool?
    let floors: [Floor]

    static func rssPreview(_ topic: Topic) -> ThreadPage {
        ThreadPage(topic: topic, page: 1, pages: 1, authorID: nil, rank: 0, locked: false, collected: nil, floors: [])
    }
}

enum ForumParser {
    static func topicID(_ text: String) -> Int64? {
        guard let match = text.range(of: #"^/post-[0-9]+(?=-|$)"#, options: .regularExpression) else { return nil }
        return Int64(text[match].dropFirst(6)).flatMap { $0 > 0 ? $0 : nil }
    }

    static func config(_ document: Document) throws -> JSONValue? {
        guard let script = try document.select("script#temp-script").first() else { return nil }
        let raw = script.data().filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: raw) else { throw ForumError.invalidResponse }
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func identity(_ data: Data) throws -> ForumIdentity {
        let user = try config(document(data))?["user"] ?? .null
        guard let id = user["member_id"].integer, id > 0,
              let name = user["member_name"].string, !name.isEmpty else { throw ForumError.signedOut }
        return ForumIdentity(memberID: id, name: name)
    }

    static func feed(_ data: Data, currentPage: Int, search: Bool = false) throws -> FeedPage {
        let doc = try document(data)
        let config = try config(doc)
        let hasForumMarkup = try doc.select("#nsk-body, #nsk-body-left, .post-list-item").first() != nil
        guard config != nil || hasForumMarkup else {
            throw ForumError.invalidResponse
        }
        let boards = config?["allCategory"].values.compactMap { item -> Board? in
            guard let slug = item["key"].string ?? item["slug"].string ?? item["category"].string, !slug.isEmpty,
                  Board.valid(slug), let name = (item["cn_text"].string ?? item["cnText"].string), !name.isEmpty else { return nil }
            return Board(id: slug, name: name)
        } ?? []
        let rotating = currentPage == 1 && !search ? config?["rotateTopics"].values.compactMap { item -> Topic? in
            guard let id = item["postId"].integer, id > 0, let title = item["titleText"].string, !title.isEmpty,
                  item["blocked"].flag != true else { return nil }
            return Topic(id: id, title: title, author: item["op"]["name"].string ?? "",
                         board: item["categoryWord"].string ?? "", date: item["lastCommentDate"].string ?? "",
                         replies: item["comments"].integer, pinned: true)
        } ?? [] : []
        let rows = try doc.select(".post-list-item:not(.topic-carousel-item):not(.blocked-post)").array().compactMap { row -> Topic? in
            guard let link = try row.select(".post-title a[href^=/post-]").first(),
                  let id = topicID(try link.attr("href")) else { return nil }
            let title = try link.text()
            guard !title.isEmpty else { return nil }
            let replies = try row.select(".info-comments-count span").first()?.text().replacingOccurrences(of: ",", with: "")
            return try Topic(id: id, title: title, author: row.select(".info-author a").first()?.text() ?? "",
                             board: row.select(".post-category, a[href^=/categories/]").first()?.text() ?? "",
                             date: row.select("time").first()?.text() ?? "", replies: replies.flatMap(Int64.init),
                             pinned: !row.select("[title=置顶]").isEmpty())
        }
        #if DEBUG
        let rowElements = try doc.select(".post-list-item:not(.topic-carousel-item):not(.blocked-post)").array()
        let byContainer = Dictionary(grouping: rowElements) { element -> String in
            let parent = element.parent()
            return "\(parent?.tagName() ?? "?").\((try? parent?.className()) ?? "")"
        }.mapValues(\.count)
        Diagnostics.record("feed structure: rows=\(rowElements.count) parsed=\(rows.count) unique=\(Set(rows.map(\.id)).count) containers=\(byContainer) pinned=\(rows.filter(\.pinned).count)")
        #endif
        let ordered = rotating + rows.filter(\.pinned) + rows.filter { !$0.pinned }
        var seen = Set<Int64>()
        let links = try doc.select("[aria-label=pagination] a[href], .nsk-pager a[href], a.pager-next[href], a[rel=next]").array()
        let more = try links.contains { link in
            if try link.hasClass("pager-next") || link.attr("rel") == "next" { return true }
            let url = URL(string: try link.attr("href"), relativeTo: ForumURL.home)
            let page = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: true) }?
                .queryItems?.first(where: { $0.name == "page" })?.value
            return page.flatMap(Int.init).map { $0 > currentPage }
                ?? url?.lastPathComponent.split(separator: "-").last.flatMap { Int($0) }.map { $0 > currentPage }
                ?? false
        }
        return FeedPage(topics: ordered.filter { seen.insert($0.id).inserted }, boards: boards, more: more)
    }

    static func thread(_ data: Data, id: Int64) throws -> ThreadPage {
        let doc = try document(data)
        guard let config = try config(doc) else {
            if try doc.select("#nsk-body, #nsk-body-left").first() != nil { throw ForumError.accessDenied }
            throw ForumError.invalidResponse
        }
        let post = config["postData"]
        guard post["postId"].integer == id, let title = post["title"].string, !title.isEmpty else {
            throw ForumError.accessDenied
        }
        let authorID = memberID(post["op"])
        let floors = post["comments"].values.compactMap { comment -> Floor? in
            guard comment["blocked"].flag != true, let index = comment["floorIndex"].integer, index >= 0 else { return nil }
            return Floor(id: comment["commentId"].integer ?? ~index, index: index,
                         author: memberName(comment["poster"]), authorID: memberID(comment["poster"]),
                         date: comment["time"]["createdDateFormated"].string ?? comment["time"]["createdDate"].string ?? "",
                         markdown: comment["markdown"].string ?? "")
        }
        return ThreadPage(topic: Topic(id: id, title: title, author: memberName(post["op"]),
                                      board: post["categoryWord"].string ?? ""),
                          page: Int(max(1, post["postPage"].integer ?? 1)),
                          pages: Int(max(1, post["postPageCount"].integer ?? 1)), authorID: authorID,
                          rank: post["rank"].integer ?? 0, locked: post["locked"].flag ?? false,
                          collected: post["collected"].flag, floors: floors)
    }

    static func rss(_ data: Data) throws -> FeedPage {
        let reader = RSSReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), reader.sawChannel else { throw ForumError.invalidResponse }
        var seen = Set<Int64>()
        let topics = try reader.items.compactMap { item -> Topic? in
            let link = item["link"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let candidate = URL(string: link, relativeTo: ForumURL.home)?.absoluteURL
            let linkID = candidate.flatMap { url in
                ForumURL.allowedOrigin(url, host: "www.nodeseek.com") ? topicID(url.path) : nil
            }
            let guid = item["guid"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let guidID = Int64(guid) ?? URL(string: guid).flatMap { topicID($0.path) }
            let title = item["title"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let id = linkID ?? guidID, id > 0, !title.isEmpty, seen.insert(id).inserted else { return nil }
            let excerpt = try SwiftSoup.parseBodyFragment(item["description"] ?? item["content:encoded"] ?? "").text()
            return Topic(id: id, title: title, author: item["dc:creator"] ?? item["author"] ?? "",
                         board: item["category"] ?? "", excerpt: String(excerpt.prefix(600)), date: item["pubDate"] ?? "")
        }
        return FeedPage(topics: topics, rss: true)
    }

    static func memberID(_ item: JSONValue) -> Int64? {
        for key in ["uid", "member_id", "user_id", "id"] {
            if let id = item[key].integer, id > 0 { return id }
        }
        return nil
    }

    static func memberName(_ item: JSONValue) -> String {
        item["name"].string ?? item["member_name"].string ?? item["username"].string ?? ""
    }

    private static func document(_ data: Data) throws -> Document {
        let html = String(decoding: data, as: UTF8.self)
        let doc = try SwiftSoup.parse(html, ForumURL.home.absoluteString)
        let markers = "#challenge-form, #cf-challenge-running, #challenge-running, #cf-browser-verification, "
            + "script[src*=/cdn-cgi/challenge-platform/], script[src*=challenges.cloudflare.com]"
        let title = try doc.title().lowercased()
        let interstitial = ["just a moment", "attention required", "请稍候", "稍候…"].contains { title.contains($0) }
        if try doc.select(markers).first() != nil || interstitial { throw ForumError.accessDenied }
        return doc
    }
}

private final class RSSReader: NSObject, XMLParserDelegate {
    var sawChannel = false
    var items: [[String: String]] = []
    private var item: [String: String]?
    private var field = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        if elementName == "channel" { sawChannel = true }
        if elementName == "item" { item = [:] }
        field = elementName
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        item?[field, default: ""] += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        item?[field, default: ""] += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "item", let item {
            items.append(item)
            self.item = nil
        }
        field = ""
    }
}

enum FeedSort: String, CaseIterable, Identifiable, Sendable {
    case replyTime, postTime, hot, award
    var id: String { rawValue }
    var name: String {
        switch self {
        case .replyTime: "新评论"
        case .postTime: "新帖子"
        case .hot: "热门"
        case .award: "推荐阅读"
        }
    }
}

struct Community: Sendable {
    let transport: ForumTransport

    func feed(board: Board, sort: FeedSort, page: Int, guest: Bool) async throws -> FeedPage {
        guard Board.valid(board.id), page > 0 else { throw ForumError.invalidInput }
        let base = sort == .award ? "/award" : (board.id.isEmpty ? "" : "/categories/\(board.id)")
        let path = page == 1 ? (base.isEmpty ? "/" : base) : base + "/page-\(page)"
        do {
            let query = sort == .award ? [] : [URLQueryItem(name: "sortBy", value: sort.rawValue)]
            let result = try ForumParser.feed(await transport.get(path, query: query), currentPage: page)
            Diagnostics.record("feed \(path) -> \(result.topics.count) topics, \(result.boards.count) boards, more=\(result.more)")
            return result
        } catch {
            Diagnostics.record("feed \(path) failed: \(error)")
            guard guest, board.id.isEmpty, page == 1, sort == .replyTime, !Task.isCancelled,
                  !(error is CancellationError) else { throw error }
            let result = try ForumParser.rss(await transport.publicFeed())
            Diagnostics.record("feed rss fallback -> \(result.topics.count) topics")
            return result
        }
    }

    func search(_ query: String, page: Int) async throws -> FeedPage {
        let items = [URLQueryItem(name: "q", value: query),
                     URLQueryItem(name: "page", value: String(page)),
                     URLQueryItem(name: "sortBy", value: "postTime")]
        return try ForumParser.feed(await transport.get("/search", query: items), currentPage: page, search: true)
    }

    func thread(_ id: Int64, page: Int) async throws -> ThreadPage {
        do {
            let result = try ForumParser.thread(await transport.get("/post-\(id)-\(page)"), id: id)
            Diagnostics.record("thread \(id) page \(page) -> \(result.floors.count) floors, pages=\(result.pages), locked=\(result.locked)")
            return result
        } catch {
            Diagnostics.record("thread \(id) page \(page) failed: \(error)")
            throw error
        }
    }

    func json(_ path: String, query: [URLQueryItem] = []) async throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: await transport.get(path, query: query))
    }

    @discardableResult
    func write(_ path: String, _ body: [String: JSONValue], referer: String? = nil, query: [URLQueryItem] = []) async throws -> JSONValue {
        let response = try JSONDecoder().decode(JSONValue.self, from: await transport.post(path, body: body, referer: referer, query: query))
        Diagnostics.record("write \(path) -> success=\(response["success"].flag.map(String.init) ?? "nil") message=\(response["message"].string ?? "-")")
        guard response["success"].flag == true else { throw ForumError.rejected }
        return response
    }
}
