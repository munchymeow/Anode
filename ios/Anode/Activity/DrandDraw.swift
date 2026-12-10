import CryptoKit
import SwiftUI

struct DrawSpec: Sendable {
    let post: Int64
    let time: Int64
    let count: Int
    let firstFloor: Int64
    let deduplicate: Bool

    init?(_ raw: String, depth: Int = 0) {
        let trusted = ["www.nodeseek.com", "nodeseek.com", "m.nodeseek.com", "lucky.nodeseek.com"]
        guard depth <= 2,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&amp;", with: "&"),
                            relativeTo: ForumURL.home)?.absoluteURL,
              let host = url.host?.lowercased(), trusted.contains(host),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil, url.port == nil,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            values[item.name.lowercased()] = item.value
        }
        let path = url.path.lowercased()
        if path == "/jump", let to = values["to"] { self.init(to, depth: depth + 1); return }
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let drawPath = clean.range(of: #"^(?:lucky/)?draw/[0-9]+$"#, options: .regularExpression) != nil
        guard clean == "lucky" || drawPath || host == "lucky.nodeseek.com" && clean.isEmpty else { return nil }
        let paths = drawPath ? clean.split(separator: "/").last.flatMap { Int64($0) } : nil
        let post = ["post", "postid", "post_id", "topic", "topicid", "topic_id"].compactMap { values[$0].flatMap(Int64.init) }.first ?? paths
        guard let post, post > 0 else { return nil }
        let found = ["time", "draw_time", "drawtime", "draw_at", "drawat", "end_time", "endtime", "end", "deadline"]
            .compactMap { values[$0] }.first
        guard let found else { return nil }
        let date: Int64
        if let number = Int64(found) {
            date = (1_000_000_000...9_999_999_999).contains(number) ? number * 1_000 : number
        } else if let parsed = ISO8601DateFormatter().date(from: found) {
            date = Int64(parsed.timeIntervalSince1970 * 1_000)
        } else { return nil }
        guard date >= DrandDraw.genesis, date < 32_503_680_000_000 else { return nil }
        let count = min(1_000, max(1, (values["count"] ?? values["winners"]).flatMap(Int.init) ?? 1))
        let first = max(0, (values["start"] ?? values["firstfloor"] ?? values["first_floor"]).flatMap(Int64.init) ?? 1)
        let deduplicate = !["true", "1", "yes"].contains(values["duplicate"]?.lowercased() ?? "")
        self.init(post: post, time: date, count: count, firstFloor: first, deduplicate: deduplicate)
    }

    private init(post: Int64, time: Int64, count: Int, firstFloor: Int64, deduplicate: Bool) {
        self.post = post
        self.time = time
        self.count = count
        self.firstFloor = firstFloor
        self.deduplicate = deduplicate
    }
}

struct DrawEntry: Identifiable, Sendable {
    let floor: Int64
    let member: Int64
    let name: String
    var id: Int64 { floor }
}

enum DrandDraw {
    static let genesis: Int64 = 1_595_431_050_000
    static let chain = "8990e7a9aaed2ffed73dbd7092123d6f289930540d7651336225dc172e51b2ce"

    static func winners(_ entries: [DrawEntry], spec: DrawSpec, seed: String) -> [DrawEntry] {
        var a: UInt32 = 1_779_033_703
        var b: UInt32 = 3_144_134_277
        var c: UInt32 = 1_013_904_242
        var d: UInt32 = 2_773_480_762
        for code in seed.utf16 {
            let k = UInt32(code)
            a = b ^ ((a ^ k) &* 597_399_067)
            b = c ^ ((b ^ k) &* 2_869_860_233)
            c = d ^ ((c ^ k) &* 951_274_213)
            d = a ^ ((d ^ k) &* 2_716_044_179)
        }
        a = (c ^ (a >> 18)) &* 597_399_067
        b = (d ^ (b >> 22)) &* 2_869_860_233
        c = (a ^ (c >> 17)) &* 951_274_213
        d = (b ^ (d >> 19)) &* 2_716_044_179
        a ^= b ^ c ^ d
        b ^= a
        c ^= a
        d ^= a
        let scored = entries.enumerated().map { index, entry in
            let score = a &+ b &+ d
            d &+= 1
            a = b ^ (b >> 9)
            b = c &+ (c << 3)
            c = ((c << 21) | (c >> 11)) &+ score
            return (index, score, entry)
        }.sorted { ($0.1, $0.0) < ($1.1, $1.0) }
        var members = Set<Int64>()
        var winners: [DrawEntry] = []
        for (_, _, entry) in scored where entry.floor >= spec.firstFloor {
            if spec.deduplicate && !members.insert(entry.member).inserted { continue }
            winners.append(entry)
            if winners.count == spec.count { break }
        }
        return winners.sorted { $0.floor < $1.floor }
    }

    static func beacon(_ round: Int64) async throws -> String {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let url = URL(string: "https://api.drand.sh/\(chain)/public/\(round)")!
        let (data, response) = try await session.data(from: url)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw ForumError.invalidResponse }
        guard status == 200 else { throw ForumError.http(status) }
        let beacon = try JSONDecoder().decode(JSONValue.self, from: data)
        guard beacon["round"].integer == round, let seed = beacon["randomness"].string?.lowercased(),
              let signature = beacon["signature"].string, signature.count == 192 else { throw ForumError.invalidResponse }
        var bytes = Data()
        var index = signature.startIndex
        while index < signature.endIndex {
            let end = signature.index(index, offsetBy: 2)
            guard let byte = UInt8(signature[index..<end], radix: 16) else { throw ForumError.invalidResponse }
            bytes.append(byte)
            index = end
        }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard digest == seed else { throw ForumError.invalidResponse }
        return seed
    }
}

struct DrandDrawView: View {
    @Environment(Workspace.self) private var workspace
    @State private var address = ""
    @State private var round: Int64?
    @State private var winners: [DrawEntry] = []
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section("NodeSeek 抽奖") {
                TextField("抽奖链接", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("复算获奖楼层") { Task { await run() } }.disabled(busy || DrawSpec(address) == nil)
                if busy { ProgressView() }
                if let error { Label(error, systemImage: "exclamationmark.triangle") }
            }
            if let round {
                Section("drand 第 \(round) 轮") {
                    ForEach(winners) { entry in
                        LabeledContent(entry.name, value: "#\(entry.floor)")
                    }
                    if winners.isEmpty { Text("没有符合本次规则的楼层。") }
                }
            }
        }
        .navigationTitle("drand 验奖")
    }

    private func run() async {
        guard let spec = DrawSpec(address), !busy else { return }
        busy = true
        round = nil
        error = nil
        defer { busy = false }
        do {
            guard spec.time <= Int64(Date().timeIntervalSince1970 * 1_000) else {
                error = "抽奖时间尚未到达。"
                return
            }
            let number = max(1, (spec.time - DrandDraw.genesis) / 30_000)
            let client = workspace.community
            async let randomness = DrandDraw.beacon(number)
            async let floors = client.json("/api/content/floor-data", query: [.init(name: "postId", value: String(spec.post)),
                                                                           .init(name: "time", value: String(spec.time))])
            let (response, seed) = try await (floors, randomness)
            guard response["success"].flag != false, case .array(let rows) = response["data"] else {
                throw ForumError.invalidResponse
            }
            let entries = rows.compactMap { row -> DrawEntry? in
                guard let floor = row["floor_id"].integer ?? row["floorId"].integer,
                      let member = row["member_id"].integer ?? row["memberId"].integer, member > 0 else { return nil }
                return DrawEntry(floor: floor, member: member,
                                 name: row["member_name"].string ?? row["memberName"].string ?? String(member))
            }
            winners = DrandDraw.winners(entries, spec: spec, seed: seed)
            round = number
        } catch { self.error = error.localizedDescription }
    }
}
