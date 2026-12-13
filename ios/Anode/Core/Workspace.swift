import Foundation
import Observation
import WidgetKit

struct AccountIndex: Codable {
    var accounts: [Account] = []
    var current: UUID?
}

struct ReadingRecord: Codable, Identifiable, Sendable {
    var id: Int64 { topic.id }
    let topic: Topic
    let page: Int
    let floor: Int64?
}

struct LocalLibrary: Codable, Sendable {
    var favorites: [Topic] = []
    var history: [ReadingRecord] = []
    var feed: [Topic]?
    var draft: String?
    var drafts: [String: EditorDraft]?
    var savedPages: [Int64: ThreadPage]?
    var mutedTerms: [String]?
    var boards: [Board]?
    var hiddenBoards: Set<String>?
}

struct DiskStore: Sendable {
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

/// FIFO across background cache writes and explicit user saves. Account changes and
/// destructive cleanup drain this queue before reading/replacing/removing a library.
final class LibraryPersistence: Sendable {
    private let disk: DiskStore
    private let queue = DispatchQueue(label: "org.munchymeow.anode.library", qos: .utility)

    init(disk: DiskStore) { self.disk = disk }

    func read<Value: Decodable>(_ name: String, as type: Value.Type) throws -> Value? {
        try queue.sync { try disk.read(name, as: type) }
    }

    func write<Value: Encodable>(_ value: Value, name: String) throws {
        try queue.sync { try disk.write(value, name: name) }
    }

    func enqueue(_ library: LocalLibrary, name: String,
                 completion: @escaping @Sendable (String?) -> Void) {
        queue.async { [disk] in
            do { try disk.write(library, name: name); completion(nil) }
            catch { completion(error.localizedDescription) }
        }
    }

    func flush() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    func drain() { queue.sync {} }
}

@MainActor @Observable
final class Workspace {
    private let disk: DiskStore
    private let persistence: LibraryPersistence
    private let vault: CredentialVault
    private let imageVault = CredentialVault(service: "org.munchymeow.anode.ios.nodeimage")
    private(set) var index: AccountIndex
    private(set) var library = LocalLibrary()
    // List rows subscribe only to the fields they display. Reading history and
    // refreshing the feed must not invalidate every avatar/title on another page.
    private(set) var favoriteIDs = Set<Int64>()
    private(set) var boardNames: [String: String] = Dictionary(uniqueKeysWithValues: Board.defaults.map { ($0.id, $0.name) })
    private(set) var availableBoards = Array(Board.defaults.dropFirst())
    private(set) var hiddenBoards = Set<String>()
    private(set) var mutedTerms: [String] = []
    private(set) var community = Community(transport: ForumTransport())
    private(set) var images = ImageLoader(transport: ForumTransport())
    private(set) var generation = UUID()
    let inbox = InboxState()
    var failure: String?

    var account: Account? { index.accounts.first { $0.id == index.current } }

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Anode"),
         vault: CredentialVault = CredentialVault(), imageLoader: ImageLoader? = nil,
         community: Community? = nil) {
        publishesWidget = directory.standardizedFileURL.path == URL.applicationSupportDirectory.appending(path: "Anode").standardizedFileURL.path
        disk = DiskStore(directory: directory)
        persistence = LibraryPersistence(disk: disk)
        self.vault = vault
        index = AccountIndex()
        do {
            index = try disk.read("accounts.json", as: AccountIndex.self) ?? AccountIndex()
            try open(index.current, persist: false)
        } catch {
            failure = error.localizedDescription
        }
        if let imageLoader { images = imageLoader }
        if let community { self.community = community }
    }

    func select(_ id: UUID?) {
        do { try open(id) }
        catch { failure = error.localizedDescription }
    }

    func accept(_ credentials: ForumCredentials) async throws {
        let candidate = ForumTransport(credentials: credentials)
        defer { Task { await candidate.invalidate() } }
        Diagnostics.record("accept: \(credentials.cookies.count) cookies [\(credentials.cookies.map(\.name).sorted().joined(separator: ","))] ua=\(credentials.userAgent.prefix(60))")
        let identity: ForumIdentity
        do { identity = try ForumParser.identity(await candidate.get("/")) }
        catch {
            Diagnostics.record("accept: identity check failed: \(error)")
            throw error
        }
        Diagnostics.record("accept: signed in as member \(identity.memberID)")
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
        let libraryFile = disk.directory.appending(path: filename(current.id))
        persistence.drain()
        if FileManager.default.fileExists(atPath: libraryFile.path) {
            cleanup { try FileManager.default.removeItem(at: libraryFile) }
        }
        if let firstFailure { throw firstFailure }
    }

    func importAndroidBackup(_ backup: AndroidBackupImport) throws -> AndroidBackupImport.Summary {
        var next = library
        backup.merge(into: &next, memberID: account?.identity.memberID)
        try persistence.write(next, name: filename(index.current))
        library = next
        updatePresentation()
        return backup.summary
    }

    func updateLibrary(_ edit: (inout LocalLibrary) -> Void) {
        do {
            var next = library
            edit(&next)
            try persistence.write(next, name: filename(index.current))
            library = next
            updatePresentation()
        } catch {
            failure = error.localizedDescription
        }
    }

    // Isolated stores must not publish test feeds to a real home-screen widget.
    private let publishesWidget: Bool
    @ObservationIgnored private var publishedCount: WidgetSnapshot?

    func publishFeedCount(_ count: Int, now: Date = .now) {
        guard publishesWidget, WidgetSnapshot.canShare else { return }
        if let publishedCount, publishedCount.count == count,
           (0..<60).contains(now.timeIntervalSince(publishedCount.updated)) { return }
        let value = WidgetSnapshot(count: count, updated: now)
        publishedCount = value
        WidgetSnapshot.save(value, kind: WidgetSnapshot.forumKind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.forumKind)
    }

    /// Only publish a feed snapshot when the cache or known boards actually change.
    func cacheFeed(_ topics: [Topic]?, boards: [Board]) {
        var next = library
        var changed = false
        if let topics, next.feed != topics { next.feed = topics; changed = true }
        if !boards.isEmpty {
            let existing = next.boards ?? Array(Board.defaults.dropFirst())
            var known = Set(existing.map(\.id))
            let merged = existing + boards.filter { known.insert($0.id).inserted }
            if merged != existing { next.boards = merged; changed = true }
        }
        if changed { persistInBackground(next) }
    }

    /// Capture the current library on the main actor; encode it on the same FIFO
    /// as explicit saves. The editor only shows a checkmark after the atomic write.
    func autosaveDraft(_ value: EditorDraft, remove: Bool, session: UUID,
                       completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard generation == session else { completion(false); return }
        var next = library
        if remove {
            guard next.draft(for: value.key) != nil else { completion(true); return }
            next.discardDraft(value.key)
        } else {
            next.store(value)
        }
        persistInBackground(next, completion: completion)
    }

    private func persistInBackground(_ next: LocalLibrary,
                                     completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        let boardsChanged = next.boards != library.boards
        library = next
        if boardsChanged { updatePresentation() }
        let stamp = generation
        persistence.enqueue(next, name: filename(index.current)) { [weak self] message in
            guard message != nil || completion != nil else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == stamp else { completion?(false); return }
                if let message { self.failure = message }
                completion?(message == nil)
            }
        }
    }

    func flushLibrary() async { await persistence.flush() }

    private func updatePresentation() {
        let ids = Set(library.favorites.map(\.id))
        if favoriteIDs != ids { favoriteIDs = ids }
        let boards = library.boards ?? Array(Board.defaults.dropFirst())
        if availableBoards != boards { availableBoards = boards }
        let names = Dictionary(boards.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        if boardNames != names { boardNames = names }
        let hidden = library.hiddenBoards ?? []
        if hiddenBoards != hidden { hiddenBoards = hidden }
        let terms = library.mutedTerms ?? []
        if mutedTerms != terms { mutedTerms = terms }
    }

    func remember(_ page: ThreadPage, floor: Int64? = nil) {
        var next = library
        next.history.removeAll { $0.id == page.topic.id }
        next.history.insert(ReadingRecord(topic: page.topic, page: page.page, floor: floor), at: 0)
        next.history = Array(next.history.prefix(250))
        persistInBackground(next)
    }

    func isMuted(_ text: String) -> Bool {
        mutedTerms.contains { text.localizedCaseInsensitiveContains($0) }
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
        let contents = try persistence.read(filename(id), as: LocalLibrary.self) ?? LocalLibrary()
        next.current = id
        if persist { try disk.write(next, name: "accounts.json") }
        let old = community.transport
        let transport = ForumTransport(credentials: credentials, accountID: id, vault: vault)
        community = Community(transport: transport)
        images = ImageLoader(transport: transport)
        if next.current != index.current, publishesWidget, WidgetSnapshot.canShare {
            publishedCount = nil
            WidgetSnapshot.save(nil, kind: WidgetSnapshot.forumKind)
            WidgetCenter.shared.reloadAllTimelines()
        }
        index = next
        library = contents
        updatePresentation()
        inbox.reset()
        generation = UUID()
        Task { await old.invalidate() }
    }
}
