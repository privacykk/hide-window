import AppKit
import HideWindowCore

/// 菜单栏图标与菜单。
///
/// 只做「把用户操作转成 `DockCoordinator` 指令」和「把状态画出来」，
/// 不含任何停靠逻辑。
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let permission: AccessibilityPermission
    private let coordinator: DockCoordinator
    /// 由 AppDelegate 注入：自己管理设置窗口，不走 SwiftUI 的 Settings 场景。
    private let onOpenSettings: () -> Void

    private let hud = FeedbackHUD()
    private var statusItem: NSStatusItem?
    private var dockMenuItems: [NSMenuItem] = []
    private var undockMenuItems: [NSMenuItem] = []
    private var permissionItem: NSMenuItem?
    private var dockedSection: NSMenuItem?
    private var enabledItem: NSMenuItem?
    private var retryRestoreItem: NSMenuItem?
    /// 最近一次给用户的提示时间：刷新图标时不要立刻把提示文案覆盖掉。
    private var lastFeedbackAt: Date?

    init(
        permission: AccessibilityPermission,
        coordinator: DockCoordinator,
        onOpenSettings: @escaping () -> Void
    ) {
        self.permission = permission
        self.coordinator = coordinator
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.icon(granted: permission.isGranted)
        item.button?.toolTip = "hide-window"
        let menu = buildMenu()
        // 关掉自动启用：否则 AppKit 会在每次打开菜单时按“target 是否响应 action”
        // 覆盖我们设置的 isEnabled，导致权限撤销后菜单项仍然可点（B14）。
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        refresh()
    }

    /// 状态变化（权限 / 停靠项 / 设置）后刷新菜单可用性与图标。
    func refresh() {
        let granted = permission.isGranted
        let enabled = coordinator.isEnabled

        dockMenuItems.forEach { $0.isEnabled = granted && enabled }
        undockMenuItems.forEach { $0.isEnabled = granted }
        permissionItem?.title = granted ? "辅助功能权限：已授权" : "授予辅助功能权限…"
        permissionItem?.isEnabled = !granted
        enabledItem?.state = enabled ? .on : .off

        updateDockedSection()

        statusItem?.button?.image = Self.icon(granted: granted)
        if let lastFeedbackAt, Date().timeIntervalSince(lastFeedbackAt) < 3 {
            // 刚给过提示，先别覆盖（否则失败原因在菜单栏上根本看不见）。
        } else {
            statusItem?.button?.toolTip = tooltip(granted: granted)
        }
    }

    /// 轻提示：错误蜂鸣一声，并按设置弹不同风格的浮层（`hw.showNotifications`）。
    func showFeedback(_ message: String, isError: Bool) {
        lastFeedbackAt = Date()
        statusItem?.button?.toolTip = "hide-window — \(message)"
        if isError {
            NSSound.beep()
        }
        if coordinator.showsNotifications {
            hud.show(message, style: isError ? .error : .success)
        }
        Log.dock.info("反馈：\(message, privacy: .public)")
    }

    func menuWillOpen(_ menu: NSMenu) {
        // 菜单打开期间鼠标可能正好停在条带上，不应触发窗口展开/收起（B12）。
        coordinator.isHoverSuspended = true
        refresh()
    }

    func menuDidClose(_ menu: NSMenu) {
        coordinator.isHoverSuspended = false
    }

    // MARK: - 菜单

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let enabled = makeItem(title: "启用停靠", action: #selector(toggleEnabled), key: "", modifiers: [])
        enabled.state = coordinator.isEnabled ? .on : .off
        menu.addItem(enabled)
        enabledItem = enabled
        menu.addItem(.separator())

        dockMenuItems = [
            makeItem(title: "停靠到左边", action: #selector(dockLeft), key: "\u{F702}", modifiers: [.command, .shift]),
            makeItem(title: "停靠到右边", action: #selector(dockRight), key: "\u{F703}", modifiers: [.command, .shift]),
            makeItem(title: "停靠到上边", action: #selector(dockTop), key: "\u{F700}", modifiers: [.command, .shift]),
            makeItem(title: "停靠到下边", action: #selector(dockBottom), key: "\u{F701}", modifiers: [.command, .shift]),
        ]
        dockMenuItems.forEach(menu.addItem)
        menu.addItem(.separator())

        undockMenuItems = [
            makeItem(title: "取消当前窗口停靠", action: #selector(undockCurrent), key: "h", modifiers: [.command, .shift]),
        ]
        undockMenuItems.forEach(menu.addItem)
        menu.addItem(.separator())

        let section = NSMenuItem(title: "没有停靠的窗口", action: nil, keyEquivalent: "")
        section.isEnabled = false
        menu.addItem(section)
        dockedSection = section

        let retry = NSMenuItem(title: "重试恢复未能归位的窗口", action: #selector(retryRestores), keyEquivalent: "")
        retry.target = self
        retry.isHidden = true
        menu.addItem(retry)
        retryRestoreItem = retry

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let permissionEntry = NSMenuItem(title: "", action: #selector(requestPermission), keyEquivalent: "")
        permissionEntry.target = self
        menu.addItem(permissionEntry)
        permissionItem = permissionEntry

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 hide-window", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    private func makeItem(
        title: String,
        action: Selector,
        key: String,
        modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    /// 「已停靠 N 个窗口」子菜单：逐项显示所在边与展开状态。
    private func updateDockedSection() {
        let failed = coordinator.failedRestoreCount
        retryRestoreItem?.isHidden = failed == 0
        retryRestoreItem?.title = failed > 0 ? "重试恢复未能归位的窗口（\(failed)）" : "重试恢复未能归位的窗口"

        guard let section = dockedSection else { return }
        let items = coordinator.dockedItems
        guard !items.isEmpty else {
            section.title = "没有停靠的窗口"
            section.submenu = nil
            section.isEnabled = false
            return
        }

        section.title = "已停靠 \(items.count) 个窗口"
        section.isEnabled = true

        let submenu = NSMenu()
        for docked in items {
            let state = docked.isExpanded ? "\(edgeLabel(docked.edge))·展开中" : edgeLabel(docked.edge)
            let entry = NSMenuItem(
                title: "取消停靠：\(docked.title)（\(state)）",
                action: #selector(undockSpecific(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = docked.id
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        let undock = NSMenuItem(title: "取消全部停靠", action: #selector(undockAll), keyEquivalent: "")
        undock.target = self
        submenu.addItem(undock)
        section.submenu = submenu
    }

    // MARK: - 动作

    @objc private func dockLeft() { coordinator.dockFocusedWindow(to: .left) }
    @objc private func dockRight() { coordinator.dockFocusedWindow(to: .right) }
    @objc private func dockTop() { coordinator.dockFocusedWindow(to: .top) }
    @objc private func dockBottom() { coordinator.dockFocusedWindow(to: .bottom) }

    @objc private func undockCurrent() { coordinator.undockFocusedWindow() }

    @objc private func undockSpecific(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        coordinator.undock(id: id)
    }

    @objc private func undockAll() { coordinator.undockAll() }

    @objc private func retryRestores() { coordinator.retryFailedRestores() }

    @objc private func toggleEnabled() {
        coordinator.setEnabled(!coordinator.isEnabled)
        refresh()
    }

    @objc private func requestPermission() {
        permission.requestWithPrompt()
        permission.openSystemSettings()
    }

    @objc private func openSettings() {
        // 直接让 AppDelegate 展示自己管理的窗口；不再依赖 SwiftUI 的 Settings 场景
        // 与 showSettingsWindow: 选择器（accessory 应用里那是不可靠的）。
        onOpenSettings()
    }

    /// 真正的「先把窗口放回原位」在 `AppDelegate.applicationShouldTerminate` 里做。
    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - 展示

    private func edgeLabel(_ edge: Edge) -> String {
        switch edge {
        case .left: return "左边"
        case .right: return "右边"
        case .top: return "上边"
        case .bottom: return "下边"
        }
    }

    private func tooltip(granted: Bool) -> String {
        guard granted else { return "hide-window — 需要辅助功能权限" }
        let count = coordinator.dockedCount
        if count == 0 { return "hide-window — 没有停靠的窗口" }
        return "hide-window — 已停靠 \(count) 个窗口"
    }

    private static func icon(granted: Bool) -> NSImage? {
        let name = granted ? "rectangle.split.2x1" : "exclamationmark.triangle"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "hide-window")
        image?.isTemplate = true
        return image
    }
}