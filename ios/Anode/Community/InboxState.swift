import Foundation
import Observation

enum InboxTab: String, CaseIterable, Identifiable, Sendable {
    case replies, mentions, messages
    var id: String { rawValue }
    var title: String {
        switch self { case .replies: "回复"; case .mentions: "提及"; case .messages: "私信" }
    }
    var route: String {
        switch self { case .replies: "reply-to-me"; case .mentions: "at-me"; case .messages: "message" }
    }
    var readKey: String {
        switch self { case .replies: "replys"; case .mentions: "atMe"; case .messages: "messages" }
    }
}

struct InboxNotice: Identifiable, Sendable {
    let id: String
    let serverID: Int64?
    let postID: Int64?
    let floor: Int64?
    let title: String
    let author: String
    let date: String
    var read: Bool

    static func parse(_ response: JSONValue) throws -> [Self] {
        try InboxResponse.validate(response)
        guard case .array(let rows) = response["data"] else { throw ForumError.invalidResponse }
        var seen = Set<String>()
        return rows.enumerated().compactMap { index, row in
            guard case .object = row else { return nil }
            let serverID = row["id"].integer
            let postID = row["post_id"].integer ?? row["postId"].integer
            let floor = (row["floor_id"].integer ?? row["floorId"].integer ?? row["floor"].integer)
                .flatMap { (0...10_000_000).contains($0) ? $0 : nil }
            let date = row["created_at"].string ?? row["createdAt"].string ?? ""
            let id = serverID.map { "notice-\($0)" } ?? "row-\(postID ?? 0)-\(floor ?? 0)-\(date)-\(index)"
            guard seen.insert(id).inserted else { return nil }
            return Self(id: id, serverID: serverID, postID: postID.flatMap { $0 > 0 ? $0 : nil }, floor: floor,
                        title: row["title"].string ?? "帖子",
                        author: row["commenter_name"].string ?? row["commenterName"].string ?? "",
                        date: date, read: ["viewed", "isViewed", "is_viewed", "read", "is_read"].contains { row[$0].flag == true })
        }
    }
}

enum InboxResponse {
    static func validate(_ response: JSONValue) throws {
        guard case .object = response else { throw ForumError.invalidResponse }
        if response["success"].flag == false {
            throw InboxFailure(message: response["message"].string ?? ForumError.rejected.localizedDescription)
        }
    }

    static func unread(_ response: JSONValue) throws -> Int {
        try validate(response)
        let aliases = [["all", "total", "count"], ["reply", "replys", "replies", "replyCount", "reply_count"],
                       ["at", "atMe", "at_me", "mention", "mentions", "atCount", "at_count"],
                       ["message", "messages", "pm", "dm", "messageCount", "message_count", "msg", "msgCount"],
                       ["system", "sys", "systemCount", "system_count"]]
        let nested = ["unreadCount", "unViewedCount", "data"].map { response[$0] }.first {
            switch $0 { case .object: true; default: $0.integer != nil }
        } ?? .null
        func count(_ value: JSONValue, _ keys: [String]) -> Int64? {
            keys.compactMap { value[$0].integer }.first.map { min(max(0, $0), 1_000_000) }
        }
        let counts = aliases.map { keys in [count(response, keys), count(nested, keys)].compactMap { $0 }.max() }
        let scalar = nested.integer.map { min(max(0, $0), 1_000_000) }
        guard scalar != nil || counts.contains(where: { $0 != nil }) else { throw ForumError.invalidResponse }
        return Int(max(counts[0] ?? 0, scalar ?? 0, counts.dropFirst().reduce(0) { $0 + ($1 ?? 0) }))
    }
}

struct InboxFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Immutable conversation summaries keep sorting and grouping out of List.body.
struct MessageThread: Identifiable, Sendable {
    let id: Int64
    let first: PrivateMessage
    let name: String
    let unread: Bool
    let systemMessages: [PrivateMessage]

    static func group(_ messages: [PrivateMessage], viewer: Int64?) -> [Self] {
        let grouped = Dictionary(grouping: messages) { item -> Int64 in
            guard let sender = item.sender else { return 0 }
            return max(0, sender == viewer ? (item.recipient ?? 0) : sender)
        }
        return grouped.compactMap { peer, rows -> Self? in
            guard let first = rows.max(by: { $0.date < $1.date }) else { return nil }
            let name = first.sender == viewer ? first.recipientName : first.senderName
            return Self(id: peer, first: first,
                        name: peer == 0 ? "系统通知" : (name.isEmpty ? "用户 \(peer)" : name),
                        unread: rows.contains { !$0.read && (peer == 0 || $0.sender == peer) },
                        systemMessages: peer == 0 ? rows.sorted { $0.date > $1.date } : [])
        }.sorted { a, b in
            a.first.date == b.first.date ? a.id < b.id : a.first.date > b.first.date
        }
    }
}

/// Account-scoped, memory-only state. A category never borrows another category's rows.
@MainActor @Observable
final class InboxState {
    struct Page: Sendable {
        var viewer: Int64?
        var threads: [MessageThread] = []
        var notices: [InboxNotice] = []
        var messages: [PrivateMessage] = []
        var loadedAt: Date?
        var error: String?
        var busy = false
        var isEmpty: Bool { notices.isEmpty && messages.isEmpty }
    }
    private var pages: [InboxTab: Page] = [:]
    private var requests: [InboxTab: UUID] = [:]
    private var epoch = UUID()
    private var unreadRequest: UUID?
    private var unreadDate: Date?
    private var acknowledged: [InboxTab: Set<Int64>] = [:]
    private var marking: [InboxTab: Set<Int64>] = [:]
    private var readRevision = UUID()
    private(set) var unreadTotal: Int?

    func page(_ tab: InboxTab) -> Page { pages[tab] ?? Page() }

    func reset() {
        epoch = UUID()
        pages = [:]
        requests = [:]
        unreadRequest = nil
        unreadDate = nil
        unreadTotal = nil
        acknowledged = [:]
        marking = [:]
        readRevision = UUID()
    }

    @concurrent private static func parse(_ response: JSONValue, tab: InboxTab, viewer: Int64?, date: Date) async throws -> Page {
        try Task.checkCancellation()
        var updated = Page(loadedAt: date)
        if tab == .messages {
            try InboxResponse.validate(response)
            let keys = ["msgArray", "sysArray", "systemArray", "system_array", "sys_array", "systemMessages", "system_messages", "data"]
            guard keys.contains(where: { if case .array = response[$0] { return true }; return false }) else {
                throw ForumError.invalidResponse
            }
            updated.viewer = viewer
            updated.messages = PrivateMessage.list(response)
            updated.threads = MessageThread.group(updated.messages, viewer: viewer)
        } else { updated.notices = try InboxNotice.parse(response) }
        return updated
    }

    func load(_ tab: InboxTab, force: Bool = false, now: Date = .now, viewer: Int64? = nil,
              fetch: (String) async throws -> JSONValue) async {
        let prior = page(tab)
        if !force, let date = prior.loadedAt, now.timeIntervalSince(date) < 60 { return }
        let stamp = UUID(), context = epoch
        requests[tab] = stamp
        pages[tab, default: Page()].busy = true
        pages[tab, default: Page()].error = nil
        defer {
            if epoch == context, requests[tab] == stamp {
                requests[tab] = nil
                pages[tab, default: Page()].busy = false
            }
        }
        do {
            let response = try await fetch("/api/notification/\(tab.route)/list")
            try Task.checkCancellation()
            guard epoch == context, requests[tab] == stamp else { return }
            var updated = try await Self.parse(response, tab: tab, viewer: viewer, date: now)
            try Task.checkCancellation()
            guard epoch == context, requests[tab] == stamp else { return }
            applyReadState(to: &updated, tab: tab)
            pages[tab] = updated
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), epoch == context, requests[tab] == stamp else { return }
            pages[tab, default: Page()].error = error.localizedDescription
        }
    }

    func refreshUnread(force: Bool = false, now: Date = .now, fetch: (String) async throws -> JSONValue) async {
        guard force || unreadRequest == nil else { return }
        if !force, let unreadDate, now.timeIntervalSince(unreadDate) < 60 { return }
        let stamp = UUID(), context = epoch, revision = readRevision
        unreadRequest = stamp
        defer { if epoch == context, unreadRequest == stamp { unreadRequest = nil } }
        do {
            let response = try await fetch("/api/notification/unread-count")
            try Task.checkCancellation()
            let total = try InboxResponse.unread(response)
            guard epoch == context, unreadRequest == stamp, readRevision == revision else { return }
            unreadTotal = total
            unreadDate = now
        } catch { /* Keep the last server count; do not manufacture a zero on failure. */ }
    }

    /// Called only when a user opens an item or explicitly marks it read.
    /// Commit the local state after the server accepts the write, even if navigation cancelled its task.
    func markRead(_ tab: InboxTab, ids: [Int64],
                  write: @escaping @MainActor (String, [String: JSONValue]) async throws -> Void,
                  fetch: (String) async throws -> JSONValue) async {
        let accepted = acknowledged[tab] ?? []
        let pending = Set(ids.filter { $0 > 0 }).subtracting(accepted).subtracting(marking[tab] ?? [])
        guard !pending.isEmpty else { return }
        let context = epoch
        marking[tab, default: []].formUnion(pending)
        defer { if context == epoch { marking[tab, default: []].subtract(pending) } }
        do {
            // A quick Back cancels the destination's SwiftUI task. Finish this explicitly
            // requested write independently, then still honour the account epoch below.
            let operation = Task { @MainActor in
                try await write("/api/notification/\(tab.route)/markViewed",
                                [tab.readKey: .array(pending.sorted().map(JSONValue.integer))])
            }
            try await operation.value
            guard context == epoch else { return }
            acknowledged[tab, default: []].formUnion(pending)
            var updated = page(tab)
            let knownRead = Set(updated.notices.filter(\.read).compactMap(\.serverID) +
                                updated.messages.filter(\.read).compactMap(\.serverID))
            let newlyRead = pending.subtracting(knownRead).count
            applyReadState(to: &updated, tab: tab)
            updated.error = nil
            pages[tab] = updated
            if let count = unreadTotal { unreadTotal = max(0, count - newlyRead) }
            readRevision = UUID()
            unreadDate = nil
            await refreshUnread(force: true, fetch: fetch)
        } catch {
            guard context == epoch, !Task.isCancelled, !(error is CancellationError) else { return }
            pages[tab, default: Page()].error = "未能标记已读：" + error.localizedDescription
        }
    }

    private func applyReadState(to page: inout Page, tab: InboxTab) {
        guard let ids = acknowledged[tab], !ids.isEmpty else { return }
        for index in page.notices.indices {
            if let id = page.notices[index].serverID, ids.contains(id) { page.notices[index].read = true }
        }
        var changed = false
        for index in page.messages.indices where !page.messages[index].read {
            if let id = page.messages[index].serverID, ids.contains(id) {
                page.messages[index].read = true
                changed = true
            }
        }
        if changed { page.threads = MessageThread.group(page.messages, viewer: page.viewer) }
    }
}
