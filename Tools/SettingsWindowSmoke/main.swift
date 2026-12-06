// SettingsWindowSmoke — 验证「设置窗口能真的显示出来」与「轻提示浮层能正常构建」
//
// 为什么需要它：设置窗口打不开是真实发生过的 bug（LSUIElement 应用里 SwiftUI 的
// Settings 场景不会实例化，showSettingsWindow: 静默失败）。这类问题编译期发现不了，
// 而真机验证又要手动点菜单，所以用这个不弹授权框、不移动窗口的小工具做回归。
//
// 运行：./Scripts/smoke-ui.sh

import AppKit
import Foundation

var failures: [String] = []

func expect(_ condition: Bool, _ message: String) {
    if condition {
        print("  ✅ \(message)")
    } else {
        failures.append(message)
        print("  ❌ \(message)")
    }
}

/// 找到浮层里的文本控件（第一层 NSVisualEffectView 下的 NSTextField）。
@MainActor
func findLabel(in view: NSView?) -> NSTextField? {
    guard let view else { return nil }
    if let field = view as? NSTextField, !field.stringValue.isEmpty { return field }
    for sub in view.subviews {
        if let found = findLabel(in: sub) { return found }
    }
    return nil
}

/// 把动态颜色按指定外观解析后取感知亮度。
@MainActor
func resolvedBrightness(of color: NSColor, appearance: NSAppearance) -> CGFloat {
    var brightness: CGFloat = 0
    // 动态颜色（.labelColor 等）按"当前绘图外观"解析，所以借外观上下文取一次值。
    appearance.performAsCurrentDrawingAppearance {
        guard let rgb = color.usingColorSpace(NSColorSpace.sRGB) else { return }
        brightness = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
    }
    return brightness
}

@MainActor
func run() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    print("[1] 设置窗口")
    let controller = SettingsWindowController()
    controller.show()
    // 让 SwiftUI 完成一次布局，并让窗口完成 orderFront。
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))

    let settingsWindow = NSApp.windows.first { $0.title == "hide-window 设置" }
    expect(controller.isVisible, "设置窗口 isVisible")
    expect(NSApp.activationPolicy() == .regular, "打开设置时切到 regular（菜单栏可用：⌘W/⌘Q）")
    expect(NSApp.mainMenu != nil, "已安装最小主菜单")
    expect(settingsWindow != nil, "能在 NSApp.windows 里找到设置窗口")
    if let window = settingsWindow {
        expect(window.canBecomeKey, "设置窗口可以成为 key window")
        expect(window.contentView?.subviews.isEmpty == false, "设置窗口里挂了 SwiftUI 视图")
        expect(window.frame.width >= 400 && window.frame.height >= 300,
               "窗口尺寸合理（实测 \(Int(window.frame.width))×\(Int(window.frame.height))）")
        print("     标题：\(window.title)，尺寸：\(Int(window.frame.width))×\(Int(window.frame.height))")
    }

    // 再点一次「设置…」应当复用同一个窗口，而不是叠出第二个。
    controller.show()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    let settingsWindows = NSApp.windows.filter { $0.title == "hide-window 设置" }
    expect(settingsWindows.count == 1, "重复打开只保留一个设置窗口（实测 \(settingsWindows.count) 个）")

    // 关闭后应当回到 accessory（不占 Dock）
    controller.close()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    expect(!controller.isVisible, "关闭后窗口不可见")
    expect(NSApp.activationPolicy() == .accessory, "关闭设置后回到 accessory")

    print("[2] 轻提示浮层")
    let hud = FeedbackHUD()
    hud.show("已停靠到左边", style: .success)
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))

    let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible && $0.frame.height == 46 }
    expect(panel != nil, "浮层面板已显示（高度 46）")
    if let panel {
        expect(panel.alphaValue > 0.5, "浮层完成淡入（alpha = \(String(format: "%.2f", panel.alphaValue))）")
        expect(panel.ignoresMouseEvents, "浮层不接收鼠标事件")
        expect(panel.level == .statusBar, "浮层在状态栏层级，能压在其他窗口上")
        let hasBlur = panel.contentView?.subviews.contains { $0 is NSVisualEffectView } ?? false
        expect(hasBlur, "浮层使用毛玻璃背景")
        expect(panel.frame.width >= 180 && panel.frame.width <= 460,
               "浮层宽度按文本自适应且不超上限（实测 \(Int(panel.frame.width))）")

        // 深色毛玻璃上必须是浅色文字：否则浅色模式下会出现"黑字压深底"看不清。
        if let label = findLabel(in: panel.contentView) {
            let brightness = resolvedBrightness(
                of: label.textColor ?? .labelColor,
                appearance: label.effectiveAppearance
            )
            expect(brightness > 0.7, "文字在深色浮层上是浅色（亮度 \(String(format: "%.2f", brightness))）")
        } else {
            expect(false, "能在浮层里找到文本控件")
        }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            expect(screen.visibleFrame.contains(panel.frame), "浮层完整落在可见区内（不会被菜单栏裁掉）")
        }
        print("     浮层位置：\(Int(panel.frame.origin.x)), \(Int(panel.frame.origin.y))，宽 \(Int(panel.frame.width))")
    }
    hud.show("该窗口不支持停靠（部分应用会拒绝被移动）", style: .error)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    expect(NSApp.windows.contains { $0 is NSPanel && $0.isVisible }, "错误风格复用同一个浮层")

    print("")
    if failures.isEmpty {
        print("全部通过 ✅")
        exit(0)
    } else {
        print("失败 \(failures.count) 项 ❌")
        failures.forEach { print(" - \($0)") }
        exit(1)
    }
}

@main
struct SettingsWindowSmoke {
    static func main() {
        MainActor.assumeIsolated {
            run()
        }
    }
}
