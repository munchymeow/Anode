import Foundation

struct WidgetSnapshot: Codable, Sendable {
    let count: Int
    let updated: Date

    static let forumKind = "AnodeDailyPulse"
    private static let group = "group.org.munchymeow.anode.ios"

    static let canShare = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil

    static func read(_ kind: String) -> WidgetSnapshot? {
        guard let data = UserDefaults(suiteName: group)?.data(forKey: kind) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func save(_ value: WidgetSnapshot?, kind: String) {
        let suite = UserDefaults(suiteName: group)
        if let value, let data = try? JSONEncoder().encode(value) { suite?.set(data, forKey: kind) }
        else { suite?.removeObject(forKey: kind) }
    }
}
