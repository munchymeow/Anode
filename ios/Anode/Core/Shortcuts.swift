import AppIntents
import Foundation

struct OpenCommunityIntent: AppIntent {
    static let title: LocalizedStringResource = "打开 Anode 首页"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(0, forKey: "anode.shortcut-route")
        return .result()
    }
}

struct OpenToolsIntent: AppIntent {
    static let title: LocalizedStringResource = "打开 Anode 功能栏"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(1, forKey: "anode.shortcut-route")
        return .result()
    }
}

struct AnodeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenCommunityIntent(), phrases: ["打开\(.applicationName) 首页"],
                    shortTitle: "首页", systemImageName: "rectangle.stack")
        AppShortcut(intent: OpenToolsIntent(), phrases: ["打开\(.applicationName) 功能栏"],
                    shortTitle: "功能栏", systemImageName: "square.grid.2x2")
    }
}
