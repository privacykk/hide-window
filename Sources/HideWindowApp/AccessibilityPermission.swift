import AppKit
import ApplicationServices

/// 辅助功能权限的状态、请求与轮询。
///
/// 注意：TCC 按 bundle id + 代码签名记账，授权后需要重启应用才会生效。
@MainActor
final class AccessibilityPermission: PermissionGate {
    static let shared = AccessibilityPermission()

    private(set) var isGranted: Bool = AXIsProcessTrusted()

    /// 权限状态发生变化时回调（只在真正变化时触发一次）。
    var onChange: ((Bool) -> Void)?

    private var timer: Timer?

    /// 请求权限（会触发系统弹窗，仅首次有效）。
    func requestWithPrompt() {
        // 常量 kAXTrustedCheckOptionPrompt 的字符串值即 "AXTrustedCheckOptionPrompt"。
        // 该常量在 Swift 里导入为 Unmanaged<CFString>，需要取出非托管值。
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    /// 周期性检查，用于用户在系统设置里授权后回到应用时自动感知。
    func startMonitoring(interval: TimeInterval = 5) {
        stopMonitoring()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // 定时器挂 .common 模式：菜单弹出、窗口拖动期间也要继续检查权限（B14）。
            Task { @MainActor in
                self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let granted = AXIsProcessTrusted()
        guard granted != isGranted else { return }
        isGranted = granted
        onChange?(granted)
    }

    func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
