import Foundation

/// Parsing and display of the time values the site sends.
enum ForumDate {
    private static let chinese = Locale(identifier: "zh_CN")

    /// Accepts ISO 8601 with or without fractional seconds, and the RFC 822 dates used by RSS.
    static func parse(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        if let date = try? Date(text, strategy: .iso8601) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.date(from: text)
    }

    /// "刚刚", "5分钟前", "3小时前", "2天前", and a calendar date beyond 30 days.
    static func display(_ date: Date, now: Date = .now) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 45 && seconds > -60 { return "刚刚" }
        if seconds > 30 * 86_400 || seconds < 0 {
            return date.formatted(.dateTime.year().month().day().locale(chinese))
        }
        return date.formatted(Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .abbreviated, locale: chinese, calendar: .current))
    }
}

enum CountFormat {
    /// 1_200 stays "1200", 12_345 becomes "1.2万".
    static func short(_ value: Int64) -> String {
        if value >= 100_000_000 { return String(format: "%.1f亿", Double(value) / 100_000_000) }
        if value >= 10_000 { return String(format: "%.1f万", Double(value) / 10_000).replacingOccurrences(of: ".0万", with: "万") }
        return String(value)
    }
}
