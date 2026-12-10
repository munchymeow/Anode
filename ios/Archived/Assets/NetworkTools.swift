import Foundation
import Network
import SwiftUI

enum NetworkTarget {
    static func domain(_ input: String) -> String? {
        let host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.count > 1, !labels.last!.allSatisfy(\.isNumber),
              labels.allSatisfy({
                  (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-"
                      && $0.range(of: #"^[a-z0-9-]+$"#, options: .regularExpression) != nil
              }) else { return nil }
        return host
    }

    static func host(_ input: String) -> NWEndpoint.Host? {
        if let ip = IPv4Address(input) { return .ipv4(ip) }
        if let ip = IPv6Address(input) { return .ipv6(ip) }
        return domain(input).map { NWEndpoint.Host($0) }
    }
}

enum TCPProbe {
    static func latency(host: NWEndpoint.Host, port: NWEndpoint.Port) async throws -> Duration {
        let connection = NWConnection(host: host, port: port, using: .tcp)
        let clock = ContinuousClock()
        let start = clock.now
        let states = AsyncStream<Result<Duration, NWError>> { continuation in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.yield(.success(start.duration(to: clock.now))); continuation.finish()
                case .failed(let error): continuation.yield(.failure(error)); continuation.finish()
                case .cancelled: continuation.finish()
                default: break
                }
            }
        }
        connection.start(queue: DispatchQueue.global(qos: .utility))
        defer { connection.cancel() }
        return try await withThrowingTaskGroup(of: Duration.self) { group in
            group.addTask {
                for await state in states { return try state.get() }
                throw CancellationError()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(5))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let duration = try await group.next() else { throw CancellationError() }
            return duration
        }
    }
}

struct TCPProbeView: View {
    @State private var host = ""
    @State private var port = "443"
    @State private var samples: [Double?] = []
    @State private var task: Task<Void, Never>?

    var body: some View {
        Form {
            Section("目标") {
                TextField("域名或 IP", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("端口", text: $port).keyboardType(.numberPad)
                if let task {
                    Button("停止") { task.cancel() }
                } else {
                    Button("测试 5 次 TCP 连接") { task = Task { await run() } }
                        .disabled(NetworkTarget.host(host) == nil || UInt16(port).flatMap(NWEndpoint.Port.init(rawValue:)) == nil || port == "0")
                }
            }
            Section("连接耗时") {
                ForEach(Array(samples.enumerated()), id: \.offset) { index, sample in
                    LabeledContent("第 \(index + 1) 次", value: sample.map { "\($0.formatted(.number.precision(.fractionLength(1)))) ms" } ?? "连接失败")
                }
                if samples.count > 0 {
                    LabeledContent("成功率", value: "\(samples.compactMap { $0 }.count) / \(samples.count)")
                }
            }
        }
        .navigationTitle("TCPing")
        .onDisappear { task?.cancel() }
    }

    private func run() async {
        defer { task = nil }
        guard let host = NetworkTarget.host(host), let port = UInt16(port), port > 0,
              let endpoint = NWEndpoint.Port(rawValue: port) else { return }
        samples = []
        for index in 0..<5 {
            guard !Task.isCancelled else { return }
            do {
                let elapsed = try await TCPProbe.latency(host: host, port: endpoint)
                let components = elapsed.components
                samples.append(Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15)
            } catch is CancellationError {
                return
            } catch {
                samples.append(nil)
            }
            if index < 4 { try? await Task.sleep(for: .milliseconds(500)) }
        }
    }
}

struct RDAPRecord: Sendable {
    let name: String
    let events: [Event]
    let status: [String]

    struct Event: Decodable, Hashable, Sendable {
        let eventAction: String
        let eventDate: String
    }
}

enum RDAPClient {
    private struct Bootstrap: Decodable { let services: [[[String]]] }
    private struct DomainResponse: Decodable {
        let ldhName: String?
        let events: [RDAPRecord.Event]?
        let status: [String]?
    }

    static func domain(_ rawName: String) async throws -> RDAPRecord {
        guard let domain = NetworkTarget.domain(rawName), let suffix = domain.split(separator: ".").last else {
            throw ForumError.invalidInput
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        func fetch(_ url: URL) async throws -> Data {
            var request = URLRequest(url: url)
            request.setValue("application/rdap+json, application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let code = (response as? HTTPURLResponse)?.statusCode else { throw ForumError.invalidResponse }
            guard code == 200 else { throw ForumError.http(code) }
            return data
        }

        let decoder = JSONDecoder()
        let bootstrap = try decoder.decode(Bootstrap.self, from: await fetch(URL(string: "https://data.iana.org/rdap/dns.json")!))
        guard let entry = bootstrap.services.first(where: { $0.count == 2 && $0[0].contains(String(suffix)) }),
              let base = entry[1].compactMap(URL.init(string:)).first(where: {
                  $0.scheme == "https" && $0.user == nil && $0.password == nil && $0.query == nil && $0.fragment == nil
                      && ($0.port == nil || $0.port == 443) && $0.host.flatMap(NetworkTarget.domain) != nil
              }) else { throw ForumError.invalidResponse }
        let endpoint = base.appending(path: "domain").appending(path: domain)
        let response = try decoder.decode(DomainResponse.self, from: await fetch(endpoint))
        return RDAPRecord(name: response.ldhName ?? domain, events: response.events ?? [], status: response.status ?? [])
    }
}

struct RDAPView: View {
    @State private var domain = ""
    @State private var result: RDAPRecord?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section("域名") {
                TextField("example.com", text: $domain).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("查询注册信息") { Task { await load() } }.disabled(busy || NetworkTarget.domain(domain) == nil)
                if busy { ProgressView() }
                if let error { Label(error, systemImage: "exclamationmark.triangle") }
            }
            if let result {
                Section(result.name) {
                    ForEach(Array(result.events.enumerated()), id: \.offset) { _, event in
                        VStack(alignment: .leading) {
                            Text(event.eventAction == "expiration" ? "到期" : event.eventAction)
                            Text(event.eventDate).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    ForEach(Array(result.status.enumerated()), id: \.offset) { _, status in Text(status) }
                }
            }
        }
        .navigationTitle("域名 RDAP")
    }

    private func load() async {
        busy = true
        result = nil
        error = nil
        defer { busy = false }
        do { result = try await RDAPClient.domain(domain) }
        catch { self.error = error.localizedDescription }
    }
}
