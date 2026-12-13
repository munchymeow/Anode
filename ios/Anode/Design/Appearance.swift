import SwiftUI
import UIKit

/// The user's choice between following the system and forcing a mode.
enum AppearanceSetting: Int, CaseIterable, Identifiable {
    case system, light, dark

    static let storageKey = "anode.appearance"

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct AppearanceSettings: View {
    @AppStorage(AppearanceSetting.storageKey) private var appearance = AppearanceSetting.system.rawValue

    var body: some View {
        Form {
            Section {
                Picker("主题", selection: $appearance) {
                    ForEach(AppearanceSetting.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("外观")
            } footer: {
                Text("「跟随系统」会使用设备的外观设置。切换后立即应用到所有页面。")
            }
        }
        .navigationTitle("外观")
        .toolbar(.hidden, for: .tabBar)
    }
}

/// Feedback for completed actions. Uses the system generators so the user's haptic settings apply.
@MainActor
enum Haptics {
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func failure() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}
