import SwiftUI

struct CarpoolView: View {
    @State private var seats = 4
    @State private var occupied = 1
    @State private var driverFree = false
    @State private var total: Decimal = 0
    @State private var days = 365
    @State private var used = 0
    @State private var penalty: Decimal = 0

    private var perPerson: Decimal { total / Decimal(driverFree ? seats - 1 : seats) }
    private var duration: Int { max(1, days) }
    private var gross: Decimal { perPerson * Decimal(max(0, duration - used)) / Decimal(duration) }
    private var net: Decimal { gross * (1 - penalty / 100) }
    private var valid: Bool {
        !total.isNaN && !penalty.isNaN && total > 0 && (1...3660).contains(days) && used >= 0
            && used <= days && penalty >= 0 && penalty <= 100
    }

    var body: some View {
        Form {
            Section("分摊") {
                Stepper("总车位 \(seats)", value: $seats, in: 2...32)
                Stepper("已上车 \(occupied)", value: $occupied, in: 1...seats)
                Toggle("车主免付", isOn: $driverFree)
                TextField("总周期费用（CNY）", value: $total, format: .number).keyboardType(.decimalPad)
                TextField("周期天数", value: $days, format: .number).keyboardType(.numberPad)
            }
            Section("退出结算") {
                TextField("已用天数", value: $used, format: .number).keyboardType(.numberPad)
                TextField("跳车折损比例（%）", value: $penalty, format: .number).keyboardType(.decimalPad)
            }
            if valid {
                Section("结果") {
                    LabeledContent("车位", value: seats == occupied ? "已满车" : "剩余 \(seats - occupied) 位")
                    LabeledContent("每人每期", value: money(perPerson))
                    LabeledContent("每人每月（30 天）", value: money(perPerson * 30 / Decimal(duration)))
                    LabeledContent("每人每季（90 天）", value: money(perPerson * 90 / Decimal(duration)))
                    LabeledContent("每人每年（365 天）", value: money(perPerson * 365 / Decimal(duration)))
                    LabeledContent("按天退款", value: money(gross))
                    LabeledContent("扣除折损后退款", value: money(net))
                    ShareLink(item: "拼车 \(occupied)/\(seats) · 每人每期 \(money(perPerson)) · \(days) 天")
                }.monospacedDigit()
            }
        }
        .navigationTitle("拼车分摊")
        .onChange(of: seats) { _, value in occupied = min(value, occupied) }
    }

    private func money(_ amount: Decimal) -> String { amount.rounded(2).formatted(.currency(code: "CNY")) }
}
