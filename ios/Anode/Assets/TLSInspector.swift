import Foundation
import Network
import Security
import SwiftASN1
import SwiftUI

struct TLSInspection: Sendable {
    let subject: String
    let validFrom: Date
    let validUntil: Date
    let trusted: Bool
}

enum CertificateInspector {
    static func validity(_ certificate: Data) throws -> (Date, Date) {
        let der = try DER.parse(Array(certificate))
        guard der.identifier == .sequence, case .constructed(let outer) = der.content,
              let tbs = outer.first(where: { _ in true }), tbs.identifier == .sequence,
              case .constructed(let fields) = tbs.content else { throw ForumError.invalidResponse }
        let nodes = Array(fields)
        guard nodes.count >= 5 else { throw ForumError.invalidResponse }
        let start = nodes[0].identifier == .integer ? 0 : 1
        let period = nodes[start + 3]
        guard period.identifier == .sequence, case .constructed(let inner) = period.content else {
            throw ForumError.invalidResponse
        }
        let times = Array(inner)
        guard times.count == 2 else { throw ForumError.invalidResponse }
        return try (date(times[0]), date(times[1]))
    }

    private static func date(_ node: ASN1Node) throws -> Date {
        let parts: DateComponents
        if let utc = try? UTCTime(derEncoded: node) {
            parts = DateComponents(year: utc.year, month: utc.month, day: utc.day, hour: utc.hours,
                                   minute: utc.minutes, second: utc.seconds)
        } else {
            let time = try GeneralizedTime(derEncoded: node)
            parts = DateComponents(year: time.year, month: time.month, day: time.day, hour: time.hours,
                                   minute: time.minutes, second: time.seconds)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: parts) else { throw ForumError.invalidResponse }
        return date
    }

    static func inspect(_ domain: String, port: NWEndpoint.Port = .https) async throws -> TLSInspection {
        guard let safe = NetworkTarget.domain(domain) else { throw ForumError.invalidInput }
        let queue = DispatchQueue.global(qos: .utility)
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, safe)
        let (values, sender) = AsyncStream<Result<TLSInspection, any Error>>.makeStream()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, reference, complete in
            let trust = sec_trust_copy_ref(reference).takeRetainedValue()
            let policy = SecPolicyCreateSSL(true, safe as CFString)
            let configured = SecTrustSetPolicies(trust, policy) == errSecSuccess
            let trusted = configured && SecTrustEvaluateWithError(trust, nil)
            defer { complete(trusted) }
            guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let cert = chain.first else {
                sender.yield(.failure(ForumError.invalidResponse))
                sender.finish()
                return
            }
            do {
                let (from, until) = try validity(SecCertificateCopyData(cert) as Data)
                let subject = SecCertificateCopySubjectSummary(cert) as String? ?? safe
                sender.yield(.success(TLSInspection(subject: subject, validFrom: from, validUntil: until, trusted: trusted)))
            } catch { sender.yield(.failure(error)) }
            sender.finish()
        }, queue)
        let connection = NWConnection(host: NWEndpoint.Host(safe), port: port, using: NWParameters(tls: tls))
        connection.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                sender.yield(.failure(error))
                sender.finish()
            }
        }
        connection.start(queue: queue)
        defer { connection.cancel(); sender.finish() }

        return try await withThrowingTaskGroup(of: TLSInspection.self) { group in
            group.addTask {
                for await value in values { return try value.get() }
                throw CancellationError()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let next = try await group.next() else { throw CancellationError() }
            return next
        }
    }
}

struct TLSInspectorView: View {
    @State private var hostname = ""
    @State private var result: TLSInspection?
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        Form {
            Section("HTTPS 主机") {
                TextField("example.com", text: $hostname).textInputAutocapitalization(.never).autocorrectionDisabled()
                if let task { Button("取消") { task.cancel() } }
                else { Button("巡检证书") { task = Task { await run() } }.disabled(NetworkTarget.domain(hostname) == nil) }
                if let error { Label(error, systemImage: "exclamationmark.triangle") }
            }
            if let result {
                Section("叶证书") {
                    Text(result.subject).textSelection(.enabled)
                    LabeledContent("系统信任", value: result.trusted ? "通过" : "未通过")
                    LabeledContent("生效", value: result.validFrom.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("到期", value: result.validUntil.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
        .navigationTitle("TLS 证书")
        .onDisappear { task?.cancel() }
    }

    private func run() async {
        defer { task = nil }
        error = nil
        result = nil
        do { result = try await CertificateInspector.inspect(hostname) }
        catch is CancellationError {
        } catch { self.error = "TLS 握手或证书解析失败。" }
    }
}
