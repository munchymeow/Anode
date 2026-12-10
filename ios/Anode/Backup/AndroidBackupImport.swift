import Foundation

/// Reads the payload of an Android encrypted full backup (schema v1 and v2) and converts the
/// categories that have an iOS counterpart. Everything else is reported, never silently dropped.
struct AndroidBackupImport {
    struct Summary: Equatable {
        var favorites = 0
        var drafts = 0
        var mutedTerms = 0
        var skipped: [String] = []
    }

    static let supportedSchemas = 1...2

    let schemaVersion: Int
    private(set) var favorites: [Topic] = []
    private(set) var drafts: [(accountID: Int64, draft: EditorDraft)] = []
    private(set) var mutedTerms: [String] = []
    private(set) var skipped: [String] = []

    static func isAndroidPayload(_ data: Data) -> Bool {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data) else { return false }
        return root["schemaVersion"].integer != nil && root["appVersion"].string != nil
    }

    init(payload: Data) throws {
        guard payload.count <= 25_000_000,
              let root = try? JSONDecoder().decode(JSONValue.self, from: payload),
              let version = root["schemaVersion"].integer,
              Self.supportedSchemas.contains(Int(version)) else { throw BackupError.format }
        schemaVersion = Int(version)

        favorites = Self.bookmarks(root["bookmarks"])
        drafts = Self.drafts(root["drafts"])
        mutedTerms = Self.filterTerms(root["blocklist"]["contentFilter"], skipped: &skipped)

        let unsupported: [(String, Bool)] = [
            ("屏蔽用户", !root["blocklist"]["blockedUsers"].values.isEmpty),
            ("关键词雷达与追踪帖子", !root["radar"]["keywordRules"].values.isEmpty
                || !root["radar"]["trackedTopics"].values.isEmpty),
            ("VPS 资产账本", !root["fleet"]["assets"].values.isEmpty),
            ("探针面板", !root["fleet"]["panels"].values.isEmpty),
            ("补货监控", !root["restock"]["watchItems"].values.isEmpty),
            ("SSH 主机与密钥", !root["sshVault"]["servers"].values.isEmpty),
            ("SeekMail 本地标签与归档", !root["seekMail"].isNull),
            ("告警转发（Telegram、Bark、Webhook）", root["alertForwarding"]["enabled"].flag == true),
            ("卖家备注与官方交易密钥", !root["trust"]["sellerNotes"].values.isEmpty),
            ("估值汇率覆盖", !(root["valuation"]["manualFxOverridesToCny"].objectKeys.isEmpty)),
            ("性能基线", !root["benchmarkBaselines"].values.isEmpty),
            ("应用设置与 API 密钥", !root["settings"].isNull)
        ]
        skipped += unsupported.filter { $0.1 }.map { "\($0.0)（iOS 版本暂不导入）" }
    }

    var summary: Summary {
        Summary(favorites: favorites.count, drafts: drafts.count, mutedTerms: mutedTerms.count, skipped: skipped)
    }

    /// Adds entries that are not already present. Existing local records always win.
    /// Drafts only come across when they were written by the member the library belongs to.
    func merge(into library: inout LocalLibrary, memberID: Int64?) {
        for item in drafts where item.accountID == memberID && library.draft(for: item.draft.key) == nil {
            library.store(item.draft)
        }

        let knownTopics = Set(library.favorites.map(\.id))
        library.favorites += favorites.filter { !knownTopics.contains($0.id) }

        var terms = library.mutedTerms ?? []
        for term in mutedTerms where !terms.contains(where: { $0.caseInsensitiveCompare(term) == .orderedSame }) {
            terms.append(term)
        }
        library.mutedTerms = terms
    }

    // MARK: - Category conversion

    private static func bookmarks(_ list: JSONValue) -> [Topic] {
        var seen = Set<Int64>()
        return list.values.compactMap { item in
            let summary = item["summary"]
            guard let id = item["topicId"].integer ?? summary["id"].integer, id > 0,
                  let title = summary["title"].string?.trimmed, !title.isEmpty,
                  seen.insert(id).inserted else { return nil }
            return Topic(id: id, title: title, author: summary["authorName"].string ?? "",
                         board: summary["categoryName"].string ?? "", date: summary["lastActivityIso"].string ?? "",
                         replies: summary["replyCount"].integer, pinned: summary["isPinned"].flag ?? false)
        }
    }

    private static func drafts(_ list: JSONValue) -> [(accountID: Int64, draft: EditorDraft)] {
        list.values.compactMap { item in
            guard let key = item["draftKey"].string?.trimmed, !key.isEmpty, let account = item["accountUid"].integer else { return nil }
            let epoch = Double(item["updatedAtMillis"].integer ?? 0) / 1000
            let draft = EditorDraft(key: key, title: item["title"].string ?? "", content: item["markdownContent"].string ?? "",
                                    board: item["categorySlug"].string ?? "daily",
                                    updated: Date(timeIntervalSince1970: epoch))
            return draft.isEmpty ? nil : (account, draft)
        }
    }

    private static func filterTerms(_ filter: JSONValue, skipped: inout [String]) -> [String] {
        guard filter["isEnabled"].flag ?? true else { return [] }
        var terms: [String] = []
        var regexRules = 0
        for rule in filter["rules"].values where rule["isEnabled"].flag ?? true {
            let pattern = rule["pattern"].string?.trimmed ?? ""
            guard !pattern.isEmpty else { continue }
            if (rule["matchMode"].string ?? "CONTAINS").uppercased() == "CONTAINS",
               (rule["categorySlug"].string ?? "").isEmpty {
                if !terms.contains(pattern) { terms.append(pattern) }
            } else {
                regexRules += 1
            }
        }
        if regexRules > 0 { skipped.append("\(regexRules) 条正则或分类内过滤规则（iOS 仅支持全局关键词）") }
        return terms
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

private extension JSONValue {
    var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    var objectKeys: [String] {
        if case .object(let fields) = self { return Array(fields.keys) }
        return []
    }
}
