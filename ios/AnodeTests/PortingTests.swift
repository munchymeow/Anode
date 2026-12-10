import Foundation
import XCTest
@testable import Anode

final class PortingTests: XCTestCase {
    private let androidPassphrase = "回收站-correct horse"

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    // MARK: Android backup interoperability

    func testAndroidEnvelopeProducedByKotlinDecryptsOnIOS() throws {
        let envelope = try fixture("android-backup-v2.envelope")
        let expected = try fixture("android-backup-v2.payload")
        XCTAssertEqual(try BackupEnvelope.open(envelope, password: androidPassphrase), expected)
        XCTAssertThrowsError(try BackupEnvelope.open(envelope, password: "回收站-correct horse "))
        XCTAssertThrowsError(try BackupEnvelope.open(envelope, password: ""))
    }

    func testAndroidPayloadImportsSupportedCategoriesAndReportsTheRest() throws {
        let payload = try BackupEnvelope.open(try fixture("android-backup-v2.envelope"), password: androidPassphrase)
        XCTAssertTrue(AndroidBackupImport.isAndroidPayload(payload))
        XCTAssertFalse(AndroidBackupImport.isAndroidPayload(Data(#"{"source":"Anode iOS","version":1}"#.utf8)))
        let backup = try AndroidBackupImport(payload: payload)

        XCTAssertEqual(backup.favorites.map(\.id), [101])
        XCTAssertEqual(backup.favorites.first?.title, "收藏的帖子")
        XCTAssertEqual(backup.favorites.first?.board, "交易")
        XCTAssertEqual(backup.favorites.first?.replies, 12)
        XCTAssertEqual(backup.mutedTerms, ["代充"])
        XCTAssertEqual(backup.assets.count, 1)
        let asset = try XCTUnwrap(backup.assets.first)
        XCTAssertEqual(asset.name, "Tokyo")
        XCTAssertEqual(asset.amount, Decimal(string: "36.5"))
        XCTAssertEqual(asset.currency, "USD")
        XCTAssertEqual(asset.renewalMonths, 12)
        XCTAssertEqual(asset.tags, "cn2, gia")
        let parts = ValuationEngine.calendar.dateComponents([.year, .month, .day], from: asset.expires)
        XCTAssertEqual([parts.year, parts.month, parts.day], [2027, 3, 1])
        XCTAssertEqual(backup.watches.first?.positive, "立即购买")
        XCTAssertEqual(backup.watches.first?.negative, "缺货")
        XCTAssertEqual(backup.panels.first?.panel.flavor, .komari)
        XCTAssertEqual(backup.panels.first?.token, "token-abc")
        XCTAssertTrue(backup.skipped.contains { $0.contains("屏蔽用户") })
        XCTAssertTrue(backup.skipped.contains { $0.contains("应用设置与 API 密钥") })
    }

    func testAndroidImportKeepsExistingRecordsAndIsIdempotent() throws {
        let payload = try fixture("android-backup-v2.payload")
        let backup = try AndroidBackupImport(payload: payload)
        var library = LocalLibrary()
        library.favorites = [Topic(id: 101, title: "本地已有")]
        library.mutedTerms = ["代充"]
        backup.merge(into: &library)
        backup.merge(into: &library)
        XCTAssertEqual(library.favorites.count, 1)
        XCTAssertEqual(library.favorites.first?.title, "本地已有")
        XCTAssertEqual(library.mutedTerms, ["代充"])
        XCTAssertEqual(library.assets?.count, 1)
        XCTAssertEqual(library.watches?.count, 1)
        XCTAssertEqual(library.panels?.count, 1)
        let again = try AndroidBackupImport(payload: payload)
        XCTAssertEqual(again.assets.first?.id, backup.assets.first?.id, "non-UUID Android ids must map to stable ids")
    }

    func testAndroidPayloadRejectsUnknownSchemaAndUnsafeItems() throws {
        XCTAssertThrowsError(try AndroidBackupImport(payload: Data(#"{"schemaVersion":9,"appVersion":"x"}"#.utf8)))
        let risky = Data("""
        {"schemaVersion":2,"appVersion":"x",
         "fleet":{"panels":[{"id":"p","name":"plain","baseUrl":"http://probe.example.com"}],
                  "assets":[{"id":"a","nickname":"","expiryDateIso":"2027-01-01"}]},
         "restock":{"watchItems":[{"id":"w","title":"no keywords","rawUrl":"https://shop.example.com/a","resolvedOrderUrl":""},
                                  {"id":"x","title":"unsafe","rawUrl":"https://shop.example.com/a?token=1",
                                   "resolvedOrderUrl":"","customInStockKeyword":"a","customOutOfStockKeyword":"b"}]}}
        """.utf8)
        let backup = try AndroidBackupImport(payload: risky)
        XCTAssertTrue(backup.panels.isEmpty)
        XCTAssertTrue(backup.assets.isEmpty)
        XCTAssertTrue(backup.watches.isEmpty)
        XCTAssertEqual(backup.skipped.filter { $0.contains("未导入") }.count, 3)
    }

    // MARK: Address safety

    func testHostSafetyClassifiesAddressRanges() {
        func v4(_ text: String) -> Bool { HostSafety.isPublic(HostSafety.bytes(ofLiteral: text)!) }
        for blocked in ["0.0.0.0", "10.1.2.3", "100.64.0.1", "127.0.0.1", "169.254.169.254", "172.16.0.1",
                        "172.31.255.255", "192.168.1.1", "192.0.2.5", "224.0.0.1", "255.255.255.255"] {
            XCTAssertFalse(v4(blocked), blocked)
        }
        for allowed in ["1.1.1.1", "8.8.8.8", "172.32.0.1", "100.63.255.255", "198.18.0.7", "203.0.114.1"] {
            XCTAssertTrue(v4(allowed), allowed)
        }
        for blocked in ["::", "::1", "fe80::1%en0", "fc00::1", "fd12:3456::1", "ff02::1", "2001:db8::1",
                        "::ffff:127.0.0.1", "::ffff:10.0.0.1", "64:ff9b::7f00:1", "2002:c0a8:0101::1", "::7f00:1"] {
            XCTAssertFalse(v4(blocked), blocked)
        }
        for allowed in ["2606:4700:4700::1111", "2001:4860:4860::8888", "64:ff9b::808:808", "::ffff:8.8.8.8"] {
            XCTAssertTrue(v4(allowed), allowed)
        }
        XCTAssertNil(HostSafety.bytes(ofLiteral: "example.com"))
        XCTAssertFalse(HostSafety.isPublic([1, 2, 3]))
    }

    func testRequirePublicRejectsLoopbackName() async {
        do {
            try await HostSafety.requirePublic("localhost")
            XCTFail("localhost must not be accepted")
        } catch {
            XCTAssertTrue(error is ForumError, "\(error)")
        }
    }

    // MARK: Transport

    func testConcurrentResponsesKeepEveryRotatedCookie() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CookieIssuer.self]
        let seed = try XCTUnwrap(SessionCookie(try XCTUnwrap(HTTPCookie(properties: [
            .name: "session", .value: "seed", .domain: ".nodeseek.com", .path: "/", .secure: "TRUE"
        ]))))
        let vaultService = "org.munchymeow.anode.test.\(UUID())"
        let vault = CredentialVault(service: vaultService)
        let account = UUID()
        defer { try? vault.remove(account) }
        let transport = ForumTransport(credentials: ForumCredentials(userAgent: "test", cookies: [seed]),
                                       accountID: account, vault: vault, configuration: config)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<24 {
                group.addTask { _ = try await transport.get("/rotate-\(index)") }
            }
            try await group.waitForAll()
        }
        let finalCredentials = await transport.snapshot()
        let names = Set(try XCTUnwrap(finalCredentials).cookies.map(\.name))
        XCTAssertEqual(names, Set(["session"] + (0..<24).map { "rotated\($0)" }))
        let stored = Set(try XCTUnwrap(try vault.get(account)).cookies.map(\.name))
        XCTAssertEqual(stored, names)
    }

    // MARK: Account removal

    @MainActor
    func testRemovingAccountClearsCredentialsLibraryAndPanelTokens() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = CredentialVault(service: "org.munchymeow.anode.test.\(UUID())")
        let id = UUID()
        let cookie = try XCTUnwrap(SessionCookie(try XCTUnwrap(HTTPCookie(properties: [
            .name: "session", .value: "x", .domain: ".nodeseek.com", .path: "/", .secure: "TRUE"
        ]))))
        try vault.set(ForumCredentials(userAgent: "test", cookies: [cookie]), for: id)
        let store = DiskStore(directory: folder)
        try store.write(AccountIndex(accounts: [Account(id: id, identity: ForumIdentity(memberID: 5, name: "tester"))],
                                     current: id), name: "accounts.json")
        let panel = ProbePanel(name: "p", endpoint: "https://probe.example.com", flavor: .komari)
        var library = LocalLibrary()
        library.panels = [panel]
        try store.write(library, name: "library-\(id.uuidString).json")
        try ProbeClient.vault.write(Data("secret".utf8), for: panel.id)
        defer { try? ProbeClient.vault.remove(panel.id) }

        let workspace = Workspace(directory: folder, vault: vault)
        XCTAssertEqual(workspace.account?.id, id)
        try await workspace.removeCurrent()

        XCTAssertNil(workspace.account)
        XCTAssertNil(try vault.get(id))
        XCTAssertNil(try ProbeClient.vault.read(panel.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "library-\(id.uuidString).json").path))
        XCTAssertEqual(try store.read("accounts.json", as: AccountIndex.self)?.accounts.count, 0)
    }
}

private final class CookieIssuer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let name = request.url!.lastPathComponent.replacingOccurrences(of: "rotate-", with: "rotated")
        let headers = ["Set-Cookie": "\(name)=value; Domain=.nodeseek.com; Path=/; Secure"]
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!
        let client = self.client
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int.random(in: 5...40))) { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
