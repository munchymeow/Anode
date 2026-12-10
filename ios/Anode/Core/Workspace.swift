import Foundation
import Observation
import UserNotifications
import WidgetKit

struct AccountIndex: Codable {
    var accounts: [Account] = []
    var current: UUID?
}

struct ReadingRecord: Codable, Identifiable {
    var id: Int64 { topic.id }
    let topic: Topic
    let page: Int
    let floor: Int64?
}

struct LocalLibrary: Codable {
    var favorites: [Topic] = []
    var history: [ReadingRecord] = []
    var feed: [Topic]?
    var draft: String?
    var drafts: [String: EditorDraft]?
    var assets: [AssetRecord]?
    var sshHosts: [SSHHost]?
    var panels: [ProbePanel]?
    var savedPages: [Int64: ThreadPage]?
    var mutedTerms: [String]?
    var watches: [StockWatch]?
    var boards: [Board]?
    var hiddenBoards: Set<String>?
}

struct DiskStore {
    let directory: URL

    func read<Value: Decodable>(_ name: String, as type: Value.Type) throws -> Value? {
        let url = directory.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    func write<Value: Encodable>(_ value: Value, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        try JSONEncoder().encode(value).write(to: directory.appending(path: name),
                                               options: [.atomic, .completeFileProtection])
    }
}

@MainActor @Observable
final class Workspace {
    private let disk: DiskStore
    private let vault: CredentialVault
    private let imageVault = CredentialVault(service: "org.munchymeow.anode.ios.nodeimage")
    private(set) var index: AccountIndex
    private(set) var library = LocalLibrary()
    private(set) var community = Community(transport: ForumTransport())
    private(set) var generation = UUID()
    var failure: String?

    var account: Account? { index.accounts.first { $0.id == index.current } }

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Anode"),
         vault: CredentialVault = CredentialVault()) {
        disk = DiskStore(directory: directory)
        self.vault = vault
        index = AccountIndex()
        do {
            index = try disk.read("accounts.json", as: AccountIndex.self) ?? AccountIndex()
            try open(index.current, persist: false)
        } catch {
            failure = error.localizedDescription
        }
    }

    func select(_ id: UUID?) {
        do { try open(id) }
        catch { failure = error.localizedDescription }
    }

    func accept(_ credentials: ForumCredentials) async throws {
        let candidate = ForumTransport(credentials: credentials)
        defer { Task { await candidate.invalidate() } }
        let identity = try ForumParser.identity(await candidate.get("/"))
        try Task.checkCancellation()
        guard let snapshot = await candidate.snapshot() else { throw ForumError.signedOut }
        let id = index.accounts.first { $0.identity.memberID == identity.memberID }?.id ?? UUID()
        let previousCredentials = try vault.get(id)
        let previousIndex = index
        try vault.set(snapshot, for: id)
        index.accounts.removeAll { $0.id == id }
        index.accounts.append(Account(id: id, identity: identity))
        do { try open(id) }
        catch {
            index = previousIndex
            if let previousCredentials { try vault.set(previousCredentials, for: id) }
            else { try vault.remove(id) }
            throw error
        }
    }

    func imageKey() throws -> String? {
        guard let id = account?.id else { throw ForumError.signedOut }
        return try imageVault.read(id).flatMap { String(data: $0, encoding: .utf8) }
    }

    func saveImageKey(_ key: String, for id: UUID) throws {
        guard id == account?.id else { throw CancellationError() }
        if key.isEmpty { try imageVault.remove(id) }
        else { try imageVault.write(Data(key.utf8), for: id) }
    }

    func removeCurrent() async throws {
        guard let current = account else { return }
        let active = community.transport
        let accountLibrary = library
        var next = index
        next.accounts.removeAll { $0.id == current.id }
        next.current = nil
        try open(nil, candidate: next)
        await active.invalidate()
        // The account is already gone from the index. Every remaining cleanup runs even if one
        // step fails, so no credential is left behind because an earlier item could not be removed.
        var firstFailure: Error?
        func cleanup(_ step: () throws -> Void) {
            do { try step() } catch { firstFailure = firstFailure ?? error }
        }
        cleanup { try vault.remove(current.id) }
        cleanup { try imageVault.remove(current.id) }
        cleanup { try CredentialVault(service: "org.munchymeow.anode.ios.seekmail").remove(current.id) }
        cleanup { try CredentialVault(service: "org.munchymeow.anode.ios.telegram").remove(current.id) }
        for host in accountLibrary.sshHosts ?? [] { cleanup { try SSHConnections.vault.remove(host.id) } }
        for panel in accountLibrary.panels ?? [] { cleanup { try ProbeClient.vault.remove(panel.id) } }
        let reminders = (accountLibrary.watches ?? []).map { "restock-\($0.id)" }
            + (accountLibrary.assets ?? []).map { "anode-renewal-\($0.id.uuidString)" }
        let notifications = UNUserNotificationCenter.current()
        notifications.removePendingNotificationRequests(withIdentifiers: reminders)
        notifications.removeDeliveredNotifications(withIdentifiers: reminders)
        let libraryFile = disk.directory.appending(path: filename(current.id))
        if FileManager.default.fileExists(atPath: libraryFile.path) {
            cleanup { try FileManager.default.removeItem(at: libraryFile) }
        }
        if let firstFailure { throw firstFailure }
    }

    func importAndroidBackup(_ backup: AndroidBackupImport) throws -> AndroidBackupImport.Summary {
        var next = library
        let existingPanels = Set((next.panels ?? []).map(\.id))
        let newTokens = backup.panels.filter { !existingPanels.contains($0.panel.id) && $0.token != nil }
        backup.merge(into: &next, memberID: account?.identity.memberID)
        var storedTokens: [UUID] = []
        do {
            for item in newTokens {
                try ProbeClient.vault.write(Data((item.token ?? "").utf8), for: item.panel.id)
                storedTokens.append(item.panel.id)
            }
            try disk.write(next, name: filename(index.current))
        } catch {
            for id in storedTokens { try? ProbeClient.vault.remove(id) }
            throw error
        }
        library = next
        return backup.summary
    }

    func updateLibrary(_ edit: (inout LocalLibrary) -> Void) {
        do {
            var next = library
            edit(&next)
            try disk.write(next, name: filename(index.current))
            library = next
        } catch {
            failure = error.localizedDescription
        }
    }

    func remember(_ page: ThreadPage, floor: Int64? = nil) {
        updateLibrary {
            $0.history.removeAll { $0.id == page.topic.id }
            $0.history.insert(ReadingRecord(topic: page.topic, page: page.page, floor: floor), at: 0)
            $0.history = Array($0.history.prefix(250))
        }
    }

    func isMuted(_ text: String) -> Bool {
        (library.mutedTerms ?? []).contains { text.localizedCaseInsensitiveContains($0) }
    }

    func favorite(_ topic: Topic, page: ThreadPage? = nil) {
        updateLibrary {
            if $0.favorites.contains(where: { $0.id == topic.id }) {
                $0.favorites.removeAll { $0.id == topic.id }
                $0.savedPages?[topic.id] = nil
            } else {
                $0.favorites.insert(topic, at: 0)
                if let page, page.floors.reduce(0, { $0 + $1.markdown.utf8.count }) <= 300_000 {
                    var pages = $0.savedPages ?? [:]
                    if pages.count >= 30 && pages[topic.id] == nil,
                       let oldest = $0.favorites.reversed().first(where: { pages[$0.id] != nil }) {
                        pages[oldest.id] = nil
                    }
                    pages[topic.id] = page
                    $0.savedPages = pages
                }
            }
        }
    }

    private func filename(_ id: UUID?) -> String { "library-\(id?.uuidString ?? "guest").json" }

    private func open(_ id: UUID?, persist: Bool = true, candidate: AccountIndex? = nil) throws {
        var next = candidate ?? index
        let credentials: ForumCredentials?
        if let id {
            guard next.accounts.contains(where: { $0.id == id }) else { throw ForumError.invalidInput }
            credentials = try vault.get(id)
            guard credentials != nil else { throw ForumError.signedOut }
        } else {
            credentials = nil
        }
        let contents = try disk.read(filename(id), as: LocalLibrary.self) ?? LocalLibrary()
        next.current = id
        if persist { try disk.write(next, name: "accounts.json") }
        let old = community.transport
        community = Community(transport: ForumTransport(credentials: credentials, accountID: id, vault: vault))
        if next.current != index.current {
            WidgetSnapshot.save(nil, kind: WidgetSnapshot.forumKind)
            WidgetSnapshot.save(nil, kind: WidgetSnapshot.serversKind)
            WidgetCenter.shared.reloadAllTimelines()
        }
        index = next
        library = contents
        generation = UUID()
        Task { await old.invalidate() }
    }
}
