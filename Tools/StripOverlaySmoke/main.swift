// StripOverlaySmoke — 真机验证「条带浮层」：真的建面板、真的看窗口服务器里的层级
//
// 为什么需要它：停靠窗口露出的那条边会被前台应用盖住，公开 API 无法把别人的窗口提到前台之上，
// 只能由本应用自己画一条浮层（层级 `.statusBar`）。这条路径有三个编译期发现不了的问题：
//   1. 面板层级不够高 → 还是被盖住；
//   2. 面板吃了鼠标事件 → 悬停/点击全乱；
//   3. 面板不跟着条带矩形走 → 画在错误的位置。
// 所以这里在独立进程里真的创建面板，并用 `CGWindowList` 复核层级、位置、
// 是否在当前 Space 可见、是否可成为 key 窗口。
//
// 运行：./Scripts/smoke-strip.sh
//
// 说明：**别的应用的全屏 Space** 是否被盖住无法自动化验证（那需要切换应用与 Space），
// 这一条请在真机上手动看一眼（本工具跑起来后屏幕上会有一条带图标的细条，切到全屏应用即可观察）。

import AppKit
import HideWindowCore

var failures: [String] = []

func expect(_ condition: Bool, _ message: String) {
    if condition {
        print("  ✅ \(message)")
    } else {
        failures.append(message)
        print("  ❌ \(message)")
    }
}

/// 从窗口服务器读本进程窗口的（层级, 矩形, 是否在当前 Space 可见）。
@MainActor
func ownWindowsInWindowServer(primaryMaxY: CGFloat) -> [(layer: Int, frame: CGRect, onScreen: Bool)] {
    guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]
    else { return [] }
    let ownPID = Int32(ProcessInfo.processInfo.processIdentifier)
    var result: [(Int, CGRect, Bool)] = []
    for item in list {
        guard let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid == ownPID,
              let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue,
              let bounds = item[kCGWindowBounds as String] as? [String: Any],
              let x = (bounds["X"] as? NSNumber)?.doubleValue,
              let y = (bounds["Y"] as? NSNumber)?.doubleValue,
              let width = (bounds["Width"] as? NSNumber)?.doubleValue,
              let height = (bounds["Height"] as? NSNumber)?.doubleValue
        else { continue }
        let cocoa = CoordinateConverter.cocoaRect(
            fromAX: CGRect(x: x, y: y, width: width, height: height),
            primaryMaxY: primaryMaxY
        )
        let onScreen = (item[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
        result.append((layer, cocoa, onScreen))
    }
    return result
}

@MainActor
func run() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    guard let screen = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first else {
        print("没有可用屏幕"); exit(1)
    }
    let space = ScreenSpace(
        id: 1,
        frame: screen.frame,
        visibleFrame: screen.visibleFrame,
        scale: screen.backingScaleFactor,
        isPrimary: true
    )
    let primaryMaxY = screen.frame.maxY

    print("[1] 计算条带矩形（真实的可见区）")
    // 左边：窗口宽 800、露 15pt 的收起态；上边：露 8pt 的收起态。
    let leftCollapsed = CGRect(x: space.visibleFrame.minX - 800 + 15, y: 300, width: 800, height: 420)
    let leftStrip = StripOverlay.stripRect(collapsed: leftCollapsed, edge: .left, screen: space)
    let topCollapsed = CGRect(x: 500, y: space.visibleFrame.maxY - 8, width: 600, height: 500)
    let topStrip = StripOverlay.stripRect(collapsed: topCollapsed, edge: .top, screen: space)
    expect(leftStrip.width == 15, "左边条带宽度 = 暴露宽度 15pt（实测 \(leftStrip.width)）")
    expect(topStrip.height == 8, "上边条带高度 = 暴露宽度 8pt（实测 \(topStrip.height)）")

    print("[2] 创建浮层面板")
    let controller = StripOverlayController()
    let plans = [
        StripOverlayPlan(id: UUID(), ownerPID: Int32(ProcessInfo.processInfo.processIdentifier), rect: leftStrip, edge: .left, title: "左"),
        StripOverlayPlan(id: UUID(), ownerPID: Int32(ProcessInfo.processInfo.processIdentifier), rect: topStrip, edge: .top, title: "上"),
    ]
    controller.present(plans)
    RunLoop.main.run(until: Date().addingTimeInterval(0.45))   // 等淡入动画

    let visiblePanels = NSApp.windows.filter { $0 is NSPanel && $0.isVisible && $0.frame.width > 0 }
    expect(visiblePanels.count == 2, "创建了 2 个可见浮层（实测 \(visiblePanels.count)）")

    let panelRects = visiblePanels.map(\.frame)
    expect(panelRects.contains { abs($0.width - 15) < 1 && abs($0.height - leftStrip.height) < 2 }, "左边浮层矩形正确")
    expect(panelRects.contains { abs($0.height - 8) < 1 && abs($0.width - topStrip.width) < 2 }, "上边浮层矩形正确")

    print("[3] 面板配置（不抢焦点、不吃事件、跨 Space）")
    for panel in visiblePanels {
        expect(panel.level == .statusBar, "层级 = .statusBar（压住普通窗口）")
        expect(panel.ignoresMouseEvents, "不吃鼠标事件（悬停判定仍走几何轮询）")
        expect(panel.collectionBehavior.contains(.canJoinAllSpaces), "跨所有 Space 显示")
        expect(panel.collectionBehavior.contains(.stationary), "切 Space 时不跟着漂移")
        expect(panel.collectionBehavior.contains(.fullScreenAuxiliary), "可浮在全屏应用之上")
        expect(!panel.canBecomeKey && !panel.canBecomeMain, "永远不会成为 key/main 窗口")
        expect(panel.alphaValue > 0.9, "淡入完成（alpha = \(String(format: "%.2f", panel.alphaValue))）")
    }

    print("[4] 窗口服务器里的层级与可见性")
    let own = ownWindowsInWindowServer(primaryMaxY: primaryMaxY)
    let statusBarLayer = Int(NSWindow.Level.statusBar.rawValue)
    let overlayEntries = own.filter { $0.layer == statusBarLayer }
    expect(overlayEntries.count == 2, "窗口服务器里有 2 个状态栏层级窗口（实测 \(overlayEntries.count)）")
    expect(overlayEntries.allSatisfy(\.onScreen), "两个浮层都在当前 Space 里可见（onscreen = true）")
    expect(overlayEntries.allSatisfy { $0.layer > 0 }, "层级大于 0 → 在普通窗口之上")

    print("[5] 隐藏 / 清空")
    controller.present([])
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let stillVisible = NSApp.windows.filter { $0 is NSPanel && $0.isVisible && $0.frame.width > 0 }
    expect(stillVisible.isEmpty, "present([]) 之后浮层全部消失（实测 \(stillVisible.count) 个可见）")

    print("\n提示：切到任意全屏应用看一眼屏幕边缘是否还有这条浮层（本工具无法自动化验证全屏 Space）。")

    if failures.isEmpty {
        print("\n全部通过 ✅")
        exit(0)
    } else {
        print("\n失败 \(failures.count) 项 ❌")
        failures.forEach { print(" - \($0)") }
        exit(1)
    }
}

@main
struct Smoke {
    static func main() {
        MainActor.assumeIsolated {
            run()
        }
    }
}