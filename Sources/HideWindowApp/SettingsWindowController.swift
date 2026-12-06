import AppKit
import SwiftUI

/// 设置窗口。
///
/// 为什么不用 SwiftUI 的 `Settings { }` 场景：
/// 本项目是 `LSUIElement`（仅菜单栏）应用，没有应用菜单，SwiftUI 的 Settings 场景
/// 不会被实例化，`NSApp.sendAction(Selector("showSettingsWindow:"))` 在响应链里找不到
/// 目标 → 返回 false → 点了「设置…」什么都不发生。这是"设置页面打不开"的根因。
///
/// 因此这里自己持有一个 `NSWindow` + `NSHostingController`：显示时机、激活策略、
/// 复用同一个窗口都由我们控制，不依赖 SwiftUI 的场景生命周期。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?

    /// 窗口是否已经创建过（测试与调试用）。
    var isCreated: Bool { window != nil }

    /// 窗口当前是否可见。
    var isVisible: Bool { window?.isVisible ?? false }

    /// 打开（或前置）设置窗口。
    func show() {
        let window = self.window ?? makeWindow()
        self.window = window

        // 从状态栏菜单里点「设置…」时，动作是在菜单会话中执行的；
        // 此时立刻 activate 会被菜单吞掉（窗口出现在后台甚至不出现）。
        // 推到下一轮 runloop（菜单已收起）再激活，才稳定。
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // 打开设置时临时切到 regular：正常应用菜单栏（⌘W 关闭、⌘Q 退出）才可用；
            // 关窗后回到 accessory（不占 Dock），这是菜单栏工具的常见做法。
            NSApp.setActivationPolicy(.regular)
            self.installMainMenuIfNeeded()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    /// 最小可用主菜单：没有它，⌘W / ⌘Q 在设置窗口里都不会响应。
    private func installMainMenuIfNeeded() {
        guard NSApp.mainMenu == nil else { return }

        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "关于 hide-window",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        let reopen = NSMenuItem(title: "设置…", action: #selector(reopenSettings), keyEquivalent: ",")
        reopen.target = self
        appMenu.addItem(reopen)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "隐藏 hide-window",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        appMenu.addItem(
            withTitle: "退出 hide-window",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        for item in appMenu.items where item.target == nil {
            item.target = NSApp
        }
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(
            withTitle: "关闭",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func reopenSettings() {
        show()
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: SettingsView())
        let window = NSWindow(contentViewController: host)
        window.title = "hide-window 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        // 设置页是「页头 + 可滚动卡片 + 页脚」的固定布局：显式给内容尺寸，
        // 不依赖 SwiftUI 的拟合尺寸，避免不同系统版本上窗口大小飘移。
        window.setContentSize(NSSize(width: 600, height: 700))
        window.isReleasedWhenClosed = false
        // 应用切到别的 App 时别把设置窗口藏起来（accessory 应用很容易被判定为失去活跃）。
        window.hidesOnDeactivate = false
        window.delegate = self
        window.titlebarAppearsTransparent = false
        // 记住用户拖动过的位置；第一次打开才居中，避免每次打开都跳回屏幕中间。
        window.setFrameAutosaveName("hide-window.settings")
        if !window.setFrameUsingName("hide-window.settings") {
            window.center()
        }
        return window
    }
}