import LocalAuthentication
import SwiftUI

@MainActor
enum DeviceAuthentication {
    static func verify(_ reason: String) async throws {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw error ?? ForumError.rejected
        }
        let allowed = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        if !allowed { throw ForumError.rejected }
    }
}

struct LockGate<Content: View>: View {
    @AppStorage("anode.app-lock.enabled") private var enabled = false
    @Environment(\.scenePhase) private var phase
    @State private var unlocked = false
    @State private var busy = false
    @State private var error: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if !enabled || unlocked {
                content()
                    .overlay {
                        if enabled && phase != .active {
                            Rectangle().fill(.background).ignoresSafeArea().accessibilityHidden(true)
                        }
                    }
            } else {
                VStack(spacing: 18) {
                    Image(systemName: "lock.shield").font(.largeTitle).accessibilityHidden(true)
                    Text("Anode 已锁定").font(.title2.bold())
                    Button("解锁") { Task { await unlock() } }.buttonStyle(.borderedProminent).disabled(busy)
                    if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                }
                .padding()
            }
        }
        .onChange(of: phase) { _, value in
            if value == .background { unlocked = false }
        }
    }

    private func unlock() async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await DeviceAuthentication.verify("解锁 Anode")
            unlocked = true
        } catch { self.error = "未能完成设备验证。" }
    }
}

struct AppLockSettings: View {
    @AppStorage("anode.app-lock.enabled") private var enabled = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Button(enabled ? "关闭应用锁" : "开启应用锁", systemImage: enabled ? "lock.open" : "lock.shield") {
                    Task { await change() }
                }.disabled(busy)
                if let error { Text(error).font(.footnote) }
            } footer: {
                Text("开启后，应用重新进入前台时使用 Face ID、Touch ID 或设备口令解锁。")
            }
        }
        .navigationTitle("应用锁")
        .toolbar(.hidden, for: .tabBar)
    }

    private func change() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await DeviceAuthentication.verify("更改 Anode 应用锁设置")
            enabled.toggle()
        } catch { self.error = "设备验证未完成，应用锁设置未更改。" }
    }
}
