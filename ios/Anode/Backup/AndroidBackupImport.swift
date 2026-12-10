import CryptoKit
import Foundation

/// Reads the payload of an Android encrypted full backup (schema v1 and v2) and converts the
/// categories that have an iOS counterpart. Everything else is reported, never silently dropped.
struct AndroidBackupImport {
    struct Panel {
        var panel: ProbePanel
        var token: String?
    }

    struct Summary: Equatable {
        var favorites = 0
        var drafts = 0
        var mutedTerms = 0
        var assets = 0
        var watches = 0
        var panels = 0
        var skipped: [String] = []
    }

    static let supportedSchemas = 1...2

    let schemaVersion: Int
    private(set) var favorites: [Topic] = []
    private(set) var drafts: [(accountID: Int64, draft: EditorDraft)] = []
    private(set) var mutedTerms: [String] = []
    private(set) var assets: [AssetRecord] = []
    private(set) var watches: [StockWatch] = []
    private(set) var panels: [Panel] = []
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
        assets = Self.assets(root["fleet"]["assets"], skipped: &skipped)
        watches = Self.watches(root["restock"]["watchItems"], skipped: &skipped)
        panels = Self.panels(root["fleet"]["panels"], skipped: &skipped)

        let unsupported: [(String, Bool)] = [
            ("屏蔽用户", !root["blocklist"]["blockedUsers"].values.isEmpty),
            ("关键词雷达与追踪帖子", !root["radar"]["keywordRules"].values.isEmpty
                || !root["radar"]["trackedTopics"].values.isEmpty),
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
        Summary(favorites: favorites.count, drafts: drafts.count, mutedTerms: mutedTerms.count, assets: assets.count,
                watches: watches.count, panels: panels.count, skipped: skipped)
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

        var storedAssets = library.assets ?? []
        let knownAssets = Set(storedAssets.map(\.id))
        storedAssets += assets.filter { !knownAssets.contains($0.id) }
        library.assets = storedAssets

        var storedWatches = library.watches ?? []
        let knownWatches = Set(storedWatches.map(\.id))
        storedWatches += watches.filter { !knownWatches.contains($0.id) }
        library.watches = storedWatches

        var storedPanels = library.panels ?? []
        let knownPanels = Set(storedPanels.map(\.id))
        storedPanels += panels.map(\.panel).filter { !knownPanels.contains($0.id) }
        library.panels = storedPanels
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

    private static func assets(_ list: JSONValue, skipped: inout [String]) -> [AssetRecord] {
        var rejected = 0
        let records: [AssetRecord] = list.values.compactMap { item in
            let domain = item["domainName"].string?.trimmed ?? ""
            let tlsHost = item["tlsHost"].string?.trimmed ?? ""
            let nickname = item["nickname"].string?.trimmed ?? ""
            let name = [nickname, domain, tlsHost].first { !$0.isEmpty } ?? ""
            guard !name.isEmpty, let expires = date(item["expiryDateIso"].string),
                  let amount = Decimal(string: item["renewalAmount"].string?.trimmed ?? "0",
                                       locale: Locale(identifier: "en_US_POSIX")), amount >= 0 else {
                rejected += 1
                return nil
            }
            let code = (item["currency"].string ?? "USD").trimmed.uppercased()
            let tags = item["tags"].values.compactMap(\.string).filter { !$0.isEmpty }
            return AssetRecord(id: stableID(item["id"].string, namespace: "asset"), name: name,
                               provider: item["providerName"].string?.trimmed ?? "", note: item["notes"].string ?? "",
                               amount: amount, currency: ValuationCurrency(rawValue: code) == nil ? "USD" : code,
                               renewalMonths: months(item), expires: expires, tags: tags.joined(separator: ", "))
        }
        if rejected > 0 { skipped.append("\(rejected) 条资产缺少名称、到期日或有效金额，未导入") }
        return records
    }

    private static func months(_ item: JSONValue) -> Int {
        switch (item["cyclePreset"].string ?? "ANNUAL").uppercased() {
        case "MONTHLY": 1
        case "QUARTERLY": 3
        case "SEMI_ANNUAL": 6
        case "BIENNIAL": 24
        case "TRIENNIAL": 36
        case "CUSTOM":
            max(1, Int((Double(item["customCycleDays"].integer ?? 365) / 30).rounded()))
        default: 12
        }
    }

    private static func date(_ iso: String?) -> Date? {
        let parts = (iso ?? "").trimmed.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let components = DateComponents(calendar: ValuationEngine.calendar, year: parts[0], month: parts[1], day: parts[2])
        guard components.isValidDate else { return nil }
        return ValuationEngine.calendar.date(from: components)
    }

    private static func watches(_ list: JSONValue, skipped: inout [String]) -> [StockWatch] {
        var rejected = 0
        let items: [StockWatch] = list.values.compactMap { item in
            let resolved = item["resolvedOrderUrl"].string?.trimmed ?? ""
            let address = resolved.isEmpty ? (item["rawUrl"].string?.trimmed ?? "") : resolved
            var watch = StockWatch(id: stableID(item["id"].string, namespace: "watch"),
                                   name: item["title"].string?.trimmed ?? "", address: address,
                                   positive: item["customInStockKeyword"].string?.trimmed ?? "",
                                   negative: item["customOutOfStockKeyword"].string?.trimmed ?? "")
            guard !watch.name.isEmpty, watch.url != nil, !watch.positive.isEmpty, !watch.negative.isEmpty else {
                rejected += 1
                return nil
            }
            watch.alert = false
            return watch
        }
        if rejected > 0 {
            skipped.append("\(rejected) 个补货监控缺少有货或缺货关键词，或地址不是安全的 HTTPS 商品页，未导入")
        }
        return items
    }

    private static func panels(_ list: JSONValue, skipped: inout [String]) -> [Panel] {
        var rejected = 0
        let items: [Panel] = list.values.compactMap { item in
            let type = (item["resolvedPanelType"].string ?? item["panelType"].string ?? "").uppercased()
            let flavor: ProbeFlavor = switch type {
            case "NEZHA_V0": .nezha0
            case "NEZHA_V1": .nezha1
            default: .komari
            }
            let panel = ProbePanel(id: stableID(item["id"].string, namespace: "panel"),
                                   name: item["name"].string?.trimmed ?? "",
                                   endpoint: item["baseUrl"].string?.trimmed ?? "", flavor: flavor)
            guard !panel.name.isEmpty, panel.origin != nil else {
                rejected += 1
                return nil
            }
            let token = item["apiToken"].string?.trimmed
            return Panel(panel: panel, token: token?.isEmpty == false ? token : nil)
        }
        if rejected > 0 { skipped.append("\(rejected) 个探针面板地址不是有效的 HTTPS 地址，未导入") }
        let automatic = list.values.filter { ($0["panelType"].string ?? "").uppercased() == "AUTO"
            && ($0["resolvedPanelType"].string ?? "").isEmpty }.count
        if automatic > 0 { skipped.append("\(automatic) 个自动识别的探针面板已按 Komari 导入，请在 iOS 中核对类型") }
        return items
    }

    /// Android identifiers are usually UUID strings. Anything else maps to a stable UUID so a
    /// second import recognises the same record.
    private static func stableID(_ raw: String?, namespace: String) -> UUID {
        let text = (raw ?? "").trimmed
        if let id = UUID(uuidString: text) { return id }
        let digest = SHA256.hash(data: Data("\(namespace):\(text)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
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
