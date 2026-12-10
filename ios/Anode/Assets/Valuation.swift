import Foundation
import SwiftUI

enum ValuationCurrency: String, CaseIterable, Identifiable {
    case CNY, USD, EUR, GBP, HKD, JPY, SGD, CAD, AUD, TWD, KRW, CHF, RUB, TRY, BRL
    var id: String { rawValue }

    var referenceRate: Decimal {
        let value: String
        switch self {
        case .CNY: value = "1"
        case .USD: value = "7.25"
        case .EUR: value = "7.85"
        case .GBP: value = "9.15"
        case .HKD: value = "0.93"
        case .JPY: value = "0.0475"
        case .SGD: value = "5.4"
        case .CAD: value = "5.18"
        case .AUD: value = "4.72"
        case .TWD: value = "0.223"
        case .KRW: value = "0.0052"
        case .CHF: value = "8.22"
        case .RUB: value = "0.074"
        case .TRY: value = "0.2"
        case .BRL: value = "1.25"
        }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))!
    }
}

enum BillingCycle: String, CaseIterable, Identifiable {
    case monthly = "月付", quarterly = "季付", halfYear = "半年", annual = "年付", biennial = "两年"
    case triennial = "三年", calendar = "自然周期", custom = "自定义天数"
    var id: String { rawValue }

    var days: Int? {
        switch self {
        case .monthly: 30
        case .quarterly: 90
        case .halfYear: 180
        case .annual: 365
        case .biennial: 730
        case .triennial: 1095
        case .calendar, .custom: nil
        }
    }
}

enum FeePayer: String, CaseIterable, Identifiable {
    case buyer = "买家", seller = "卖家", split = "平摊"
    var id: String { rawValue }

    func split(_ fee: Decimal) -> (buyer: Decimal, seller: Decimal) {
        let total = fee.rounded(2)
        switch self {
        case .buyer: return (total, 0)
        case .seller: return (0, total)
        case .split:
            let buyer = (total / 2).rounded(2)
            return (buyer, total - buyer)
        }
    }
}

extension Decimal {
    func rounded(_ digits: Int) -> Decimal {
        var input = self
        var output = Decimal()
        NSDecimalRound(&output, &input, digits, .plain)
        return output
    }
}

struct ValuationInput {
    var amount: Decimal
    var rate: Decimal
    var expiry: Date
    var asOf: Date
    var cycle: BillingCycle
    var customDays = 365
    var months = 12
    var previousRenewal: Date?
    var minutePrecision = false
}

struct ValuationResult {
    let days: Decimal
    let percent: Decimal
    let dailyCNY: Decimal
    let originalValue: Decimal
    let valueCNY: Decimal

    func transfer(price: Decimal, bySpread: Bool, push: Decimal, pushPayer: FeePayer,
                  fee: Decimal, feeIsPercent: Bool, feePayer: FeePayer) throws -> TransferResult {
        guard !price.isNaN, !push.isNaN, !fee.isNaN, (bySpread || price >= 0),
              push >= 0, fee >= 0, !feeIsPercent || fee <= 100 else { throw ForumError.invalidInput }
        let asking = (bySpread ? max(0, valueCNY + price.rounded(2)) : price).rounded(2)
        let pushShares = pushPayer.split(push)
        let feeShares = feePayer.split(feeIsPercent ? asking * fee / 100 : fee)
        let buyer = asking + pushShares.buyer + feeShares.buyer
        let seller = asking - pushShares.seller - feeShares.seller
        return TransferResult(asking: asking, buyer: buyer, seller: seller, buyerSpread: buyer - valueCNY,
                              sellerSpread: seller - valueCNY)
    }
}

struct TransferResult {
    let asking: Decimal
    let buyer: Decimal
    let seller: Decimal
    let buyerSpread: Decimal
    let sellerSpread: Decimal
}

enum ValuationEngine {
    static var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return result
    }

    static func calculate(_ input: ValuationInput) throws -> ValuationResult {
        guard !input.amount.isNaN, !input.rate.isNaN, input.amount > 0, input.rate > 0 else { throw ForumError.invalidInput }
        let calendar = calendar
        func normalized(_ date: Date) -> Date {
            if input.minutePrecision { calendar.dateInterval(of: .minute, for: date)?.start ?? date }
            else { calendar.startOfDay(for: date) }
        }
        let expiry = normalized(input.expiry)
        let asOf = normalized(input.asOf)
        let cycleSeconds: Int64
        if input.cycle == .calendar {
            guard (1...120).contains(input.months),
                  let start = input.previousRenewal.map(normalized)
                    ?? calendar.date(byAdding: .month, value: -input.months, to: expiry) else { throw ForumError.invalidInput }
            cycleSeconds = Int64(expiry.timeIntervalSince(start))
        } else {
            let days = input.cycle.days ?? input.customDays
            guard (1...3660).contains(days) else { throw ForumError.invalidInput }
            cycleSeconds = Int64(days) * 86_400
        }
        guard (1...316_224_000).contains(cycleSeconds) else { throw ForumError.invalidInput }
        let seconds = Decimal(Int64(max(0, expiry.timeIntervalSince(asOf))))
        let cycle = Decimal(cycleSeconds)
        let converted = input.amount * input.rate
        return ValuationResult(days: seconds / 86_400, percent: (seconds * 100 / cycle).rounded(1),
                               dailyCNY: (converted * 86_400 / cycle).rounded(4),
                               originalValue: (input.amount * seconds / cycle).rounded(2),
                               valueCNY: (converted * seconds / cycle).rounded(2))
    }
}

private struct ExchangeSnapshot: Codable {
    let date: String
    let rates: [String: Decimal]
}

struct ValuationView: View {
    @State private var currency = ValuationCurrency.CNY
    @State private var amount: Decimal = 0
    @State private var rate: Decimal = 1
    @State private var cycle = BillingCycle.annual
    @State private var customDays = 365
    @State private var months = 12
    @State private var expiry = Date()
    @State private var asOf = Date()
    @State private var minutePrecision = false
    @State private var transfer = false
    @State private var bySpread = false
    @State private var price: Decimal = 0
    @State private var push: Decimal = 0
    @State private var pushPayer = FeePayer.buyer
    @State private var fee: Decimal = 0
    @State private var feePayer = FeePayer.split
    @State private var feeIsPercent = false
    @State private var exchange: ExchangeSnapshot?
    @State private var refreshing = false
    @State private var error: String?

    private var result: ValuationResult? {
        try? ValuationEngine.calculate(ValuationInput(amount: amount, rate: currency == .CNY ? 1 : rate,
                                                       expiry: expiry, asOf: asOf, cycle: cycle,
                                                       customDays: customDays, months: months,
                                                       minutePrecision: minutePrecision))
    }

    var body: some View {
        Form {
            Section("计费") {
                Picker("币种", selection: $currency) { ForEach(ValuationCurrency.allCases) { Text($0.rawValue).tag($0) } }
                decimalField("续费金额", value: $amount)
                Picker("周期", selection: $cycle) { ForEach(BillingCycle.allCases) { Text($0.rawValue).tag($0) } }
                if cycle == .custom { TextField("周期天数", value: $customDays, format: .number).keyboardType(.numberPad) }
                if cycle == .calendar {
                    Picker("自然周期月数", selection: $months) {
                        ForEach([1, 3, 6, 12, 24, 36], id: \.self) { Text("\($0) 个月").tag($0) }
                    }
                }
                if currency != .CNY {
                    decimalField("折算人民币汇率", value: $rate)
                    Button(refreshing ? "正在获取汇率" : "同步在线汇率") { Task { await rates() } }.disabled(refreshing)
                    if let exchange { Text("在线汇率日期 \(exchange.date)").font(.caption) }
                    if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            Section("时间（北京时间）") {
                Toggle("精确到分钟", isOn: $minutePrecision)
                DatePicker("估值日期", selection: $asOf, displayedComponents: minutePrecision ? [.date, .hourAndMinute] : [.date])
                DatePicker("到期日期", selection: $expiry, displayedComponents: minutePrecision ? [.date, .hourAndMinute] : [.date])
            }
            Section("交易") {
                Toggle("交易溢价核算", isOn: $transfer)
                if transfer {
                    Toggle("按溢价算总价", isOn: $bySpread)
                    decimalField(bySpread ? "目标溢价" : "出让价", value: $price, signed: bySpread)
                    decimalField("过户费（CNY）", value: $push)
                    Picker("过户费承担方", selection: $pushPayer) {
                        ForEach(FeePayer.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("中介费按比例", isOn: $feeIsPercent)
                    decimalField(feeIsPercent ? "中介费（%）" : "中介费（CNY）", value: $fee)
                    Picker("中介费承担方", selection: $feePayer) {
                        ForEach(FeePayer.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            if let result {
                Section("估值") {
                    LabeledContent("剩余周期", value: "\(result.days.formatted(.number.precision(.fractionLength(0...2)))) 天")
                    LabeledContent("剩余比例", value: "\(result.percent.formatted())%")
                    LabeledContent("原币残值", value: "\(result.originalValue.formatted()) \(currency.rawValue)")
                    LabeledContent("折算残值", value: money(result.valueCNY))
                    LabeledContent("日均成本", value: result.dailyCNY.formatted(.currency(code: "CNY").precision(.fractionLength(4))))
                    if transfer {
                        if let deal = try? result.transfer(price: price, bySpread: bySpread, push: push, pushPayer: pushPayer,
                                                          fee: fee, feeIsPercent: feeIsPercent, feePayer: feePayer) {
                            LabeledContent("出让价", value: money(deal.asking))
                            LabeledContent("买家实付", value: money(deal.buyer))
                            LabeledContent("卖家实收", value: money(deal.seller))
                            LabeledContent("买家溢价", value: money(deal.buyerSpread))
                            LabeledContent("卖家溢价", value: money(deal.sellerSpread))
                        } else { Text("请检查价格和手续费。") }
                    }
                    ShareLink(item: "VPS 估值 · 剩余 \(result.days.rounded(2).formatted()) 天 · 折算残值 \(money(result.valueCNY))")
                }.monospacedDigit()
            }
        }
        .navigationTitle("VPS 剩余价值")
        .environment(\.timeZone, ValuationEngine.calendar.timeZone)
        .onChange(of: currency) { _, value in rate = rateFor(value) }
    }

    private func decimalField(_ label: String, value: Binding<Decimal>, signed: Bool = false) -> some View {
        TextField(label, value: value, format: .number)
            .keyboardType(signed ? .numbersAndPunctuation : .decimalPad)
            .accessibilityLabel(label)
    }

    private func money(_ amount: Decimal) -> String { amount.formatted(.currency(code: "CNY")) }

    private func rateFor(_ currency: ValuationCurrency) -> Decimal {
        if let value = exchange?.rates[currency.rawValue], value > 0 { return (1 / value).rounded(8) }
        return currency.referenceRate
    }

    private func rates() async {
        refreshing = true
        error = nil
        defer { refreshing = false }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let url = URL(string: "https://api.frankfurter.dev/v1/latest?base=CNY")!
            let (bytes, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ForumError.invalidResponse }
            exchange = try JSONDecoder().decode(ExchangeSnapshot.self, from: bytes)
            rate = rateFor(currency)
        } catch { self.error = "未能获取在线汇率。当前汇率可手动校准。" }
    }
}

struct ToolboxView: View {
    var body: some View {
        List {
            Section("社区服务") {
                NavigationLink { DrandDrawView() } label: { Label("drand 验奖", systemImage: "number.square") }
                NavigationLink { SeekMailView() } label: { Label("Seek 邮箱", systemImage: "envelope") }
            }
            Section("资产") {
                NavigationLink {
                    ValuationView()
                } label: { Label("VPS 剩余价值", systemImage: "calculator") }
                    .accessibilityIdentifier("tools.valuation")
                NavigationLink { ProbePanelList() } label: { Label("探针监控", systemImage: "point.3.connected.trianglepath.dotted") }
                NavigationLink { CarpoolView() } label: { Label("拼车分摊", systemImage: "person.3") }
                NavigationLink { AssetLedger() } label: { Label("VPS 账本", systemImage: "server.rack") }
                NavigationLink { RDAPView() } label: { Label("域名 RDAP", systemImage: "globe") }
                NavigationLink { TLSInspectorView() } label: { Label("TLS 证书", systemImage: "checkmark.shield") }
            }
            Section("通知") {
                NavigationLink { RestockView() } label: { Label("VPS 补货监控", systemImage: "bell.badge") }
                NavigationLink { TelegramSettingsView() } label: { Label("Telegram Bot", systemImage: "paperplane") }
            }
            Section("网络") {
                NavigationLink { TCPProbeView() } label: { Label("TCPing", systemImage: "waveform.path") }
                NavigationLink { SSHHostList() } label: { Label("SSH 主机", systemImage: "terminal") }
            }
        }
        .navigationTitle("功能栏")
    }
}
