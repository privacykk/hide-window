// CoordinatorSmoke — 协调者集成冒烟测试（不启动 GUI、不需要辅助功能权限）
//
// 目的：状态机（HideWindowCore）有单测，但"轮询 → 悬停展开 → 动画分帧写入 → 取消恢复"
// 这条链路只有真机能验证。这里用假的 WindowProbe / WindowMover / ScreenCatalog / PointerSource
// 把整条链路跑一遍：不需要 GUI、不需要授权、几秒钟出结果。
//
// 运行：./Scripts/smoke-coordinator.sh
// 覆盖场景：
//   1. 停靠到左边 → 收起位置 + 开始轮询
//   2. 指针进入贴边条带 → 分帧展开
//   3. 指针离开窗口 → 收起
//   4. 指针停在条带里 → 不抖动（不重复写窗口）
//   5. 窗口被关闭 → 静默移除记录并停止轮询
//   6. 取消停靠 → 恢复原始矩形
//   7. 没有辅助功能权限 → 拒绝操作且不写窗口
//   8. 位置被外部搬走 → 自动回写（不丢记录）/ 跟着鼠标动才算用户拖动
//   9. 展开时被别的应用压住 → 激活目标应用（「窗口在下一层」Bug 回归）
//  10. 展开时没被压住 → 只 AXRaise，不抢焦点
//  11. 句柄失效（应用还在）→ 重新绑定，记录不丢（「停靠失活」Bug 回归）
//  12. 唤醒后窗口被搬走 → 自动回写
//  13. 别的 Space 的窗口不触发展开
//  14. 条带被别的应用盖住 → 画浮层；展开 → 浮层让位；取消停靠 → 清空
//  15. 展开时激活了目标应用 → 收起时归还键盘焦点；没激活过则不还

import AppKit
import Foundation
import HideWindowCore

// MARK: - 假实现（对应 docs/02 的 Ports）

final class FakeScreenCatalog: ScreenCatalog {
    var spaces: [ScreenSpace]
    var primaryMaxY: CGFloat
    init(spaces: [ScreenSpace], primaryMaxY: CGFloat) {
        self.spaces = spaces
        self.primaryMaxY = primaryMaxY
    }
    func snapshot() -> ScreenSnapshot {
        ScreenSnapshot(spaces: spaces, primaryMaxY: primaryMaxY)
    }
}

final class FakeProbe: WindowProbe {
    let window: AXWindow
    var frame: CGRect
    var title = "测试窗口"
    var isMinimized = false
    var isFullScreen = false
    var isAlive = true

    init(window: AXWindow, frame: CGRect) {
        self.window = window
        self.frame = frame
    }

    /// 模拟"目标应用忙、这次没读到"（不是窗口没了）。
    var isUnresponsive = false
    /// 句柄失效后能重新认回来的窗口；nil 表示认不回来。
    var reboundHandle: AXWindow?
    /// 显式指定的重绑结果（覆盖 `reboundHandle`）：用来模拟"锁屏读不到窗口列表"与"应用已退出"。
    var rebindResult: WindowRebindResult?
    private(set) var rebindCount = 0

    func rebind(
        pid: pid_t,
        title: String,
        expectedFrame: CGRect,
        primaryMaxY: CGFloat,
        _ completion: @escaping (WindowRebindResult) -> Void
    ) {
        rebindCount += 1
        if let rebindResult {
            completion(rebindResult)
        } else if let reboundHandle {
            completion(.rebound(reboundHandle))
        } else {
            completion(.notFound(windowCount: 1))
        }
    }

    func focusedWindow(_ completion: @escaping (AXWindow?) -> Void) {
        completion(window)
    }

    func snapshot(of window: AXWindow, primaryMaxY: CGFloat, _ completion: @escaping (WindowProbeResult) -> Void) {
        completion(result())
    }

    func state(of window: AXWindow, primaryMaxY: CGFloat, _ completion: @escaping (WindowProbeResult) -> Void) {
        completion(result())
    }

    private func result() -> WindowProbeResult {
        if !isAlive { return .gone }
        if isUnresponsive { return .unresponsive }
        return .alive(WindowSnapshot(frame: frame, title: title, isMinimized: isMinimized, isFullScreen: isFullScreen))
    }
}

final class FakeMover: WindowMover {
    final class Recorder {
        var frames: [CGRect] = []
        var resizeCount = 0
        /// 每次置顶请求：是否要求激活应用、是否要求聚焦窗口。
        var bringRequests: [(activate: Bool, focus: Bool)] = []
    }
    let recorder = Recorder()
    var rejects = false

    func bringToFront(
        _ window: AXWindow,
        activateApp: Bool,
        focusWindow: Bool,
        _ completion: @escaping (AXError) -> Void
    ) {
        recorder.bringRequests.append((activateApp, focusWindow))
        completion(rejects ? .cannotComplete : .success)
    }

    func setFrame(
        _ frame: CGRect,
        of window: AXWindow,
        primaryMaxY: CGFloat,
        resize: Bool,
        _ completion: @escaping (AXError) -> Void
    ) {
        recorder.frames.append(frame)
        if resize { recorder.resizeCount += 1 }
        completion(rejects ? .cannotComplete : .success)
    }
}

@MainActor
final class FakePresenter: StripPresenter {
    private(set) var plans: [StripOverlayPlan] = []
    private(set) var presentCount = 0

    func present(_ plans: [StripOverlayPlan]) {
        self.plans = plans
        presentCount += 1
    }
}

final class FakeActivator: AppActivator {
    /// 当前前台进程（测试里手动摆布）。
    var frontmost: pid_t?
    private(set) var activated: [pid_t] = []

    func frontmostPID() -> pid_t? { frontmost }
    func activate(pid: pid_t) { activated.append(pid) }
}

final class FakeLayerProbe: WindowLayerProbe {
    /// 「前 → 后」的当前 Space 可见窗口。默认空：匹配不到时按"可见"处理（保守老行为）。
    var onScreenWindows: [WindowLayerEntry] = []
    /// 「前 → 后」的全部窗口（含其他 Space / 被隐藏的）。
    var allWindows: [WindowLayerEntry] = []

    func windows(onScreenOnly: Bool, primaryMaxY: CGFloat) -> [WindowLayerEntry] {
        onScreenOnly ? onScreenWindows : allWindows
    }
}

final class FakePointer: PointerSource {
    var location: CGPoint = CGPoint(x: 900, y: 500)
    var modifiers: ModifierMask = []
    func pointerLocation() -> CGPoint { location }
    func pressedModifiers() -> ModifierMask { modifiers }
}


// MARK: - 断言

var failures: [String] = []
func expect(_ condition: Bool, _ message: String) {
    if condition {
        print("  ✅ \(message)")
    } else {
        failures.append(message)
        print("  ❌ \(message)")
    }
}

// MARK: - 场景

@MainActor
final class FakeGate: PermissionGate {
    var isGranted = true
}

@MainActor
func run() {
    let visible = CGRect(x: 0, y: 0, width: 1920, height: 1055)
    let screen = ScreenSpace(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1117),
        visibleFrame: visible,
        scale: 2,
        isPrimary: true
    )
    let catalog = FakeScreenCatalog(spaces: [screen], primaryMaxY: 1117)
    let handle = AXWindow(element: AXUIElementCreateApplication(getpid()), pid: getpid())
    let probe = FakeProbe(window: handle, frame: CGRect(x: 300, y: 200, width: 800, height: 600))
    let mover = FakeMover()
    let pointer = FakePointer()
    let gate = FakeGate()
    let layer = FakeLayerProbe()
    let presenter = FakePresenter()
    let activator = FakeActivator()

    let coordinator = DockCoordinator(
        probe: probe,
        mover: mover,
        layerProbe: layer,
        stripPresenter: presenter,
        activator: activator,
        screens: catalog,
        pointer: pointer,
        permission: gate,
        preferences: DockPreferences(animationDuration: 60)
    )
    var messages: [String] = []
    coordinator.onFeedback = { message, _ in messages.append(message) }
    coordinator.systemDidStart()

    func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// 假窗口不会真的移动：把 FakeProbe 的位置同步成最近一次写入的目标，
    /// 避免自愈逻辑把"假数据没跟上"当成"窗口被外部搬走"。
    func syncProbe() {
        if let last = mover.recorder.frames.last { probe.frame = last }
    }

    print("[1] 停靠到左边")
    coordinator.dockFocusedWindow(to: .left)
    spin(0.15)
    expect(coordinator.dockedCount == 1, "出现 1 条停靠记录")
    expect(mover.recorder.frames.last?.origin.x == -785, "收起位置 x = -785（实测 \(String(describing: mover.recorder.frames.last))）")
    expect(coordinator.isHoverPolling, "开始指针轮询")

    print("[2] 悬停到贴边条带 → 展开")
    pointer.location = CGPoint(x: 5, y: 500)
    spin(0.4)
    expect(mover.recorder.frames.last?.origin.x == 0, "展开位置 x = 0（实测 \(String(describing: mover.recorder.frames.last))）")
    expect(mover.recorder.frames.count >= 3, "动画分帧写入（\(mover.recorder.frames.count) 次）")
    syncProbe()   // 假窗口没有真的移动，手动跟上，避免被当成"位置被外部搬走" 

    print("[3] 鼠标离开窗口 → 收起")
    pointer.location = CGPoint(x: 950, y: 500)
    spin(0.4)
    expect(mover.recorder.frames.last?.origin.x == -785, "回到收起位置")
    syncProbe()

    print("[4] 鼠标停在条带里不会抖动（连续 20 帧位置不变）")
    pointer.location = CGPoint(x: 5, y: 500)
    spin(0.4)
    syncProbe()
    let before = mover.recorder.frames.count
    spin(0.35)
    expect(mover.recorder.frames.count == before, "稳定时不再写窗口（新增 \(mover.recorder.frames.count - before) 次）")

    print("[5] 目标应用退出 → 移除记录、停止轮询")
    probe.isAlive = false
    probe.rebindResult = .appGone
    spin(0.8)
    expect(coordinator.dockedCount == 0, "记录已移除")
    expect(!coordinator.isHoverPolling, "轮询已停止")
    probe.isAlive = true
    probe.rebindResult = nil

    print("[6] 重新停靠后取消，窗口回到原始位置")
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    coordinator.dockFocusedWindow(to: .right)
    spin(0.2)
    expect(mover.recorder.frames.last?.origin.x == 1905, "右边收起 x = 1905")
    coordinator.undockAll()
    spin(0.3)
    expect(coordinator.dockedCount == 0, "取消后记录为空")
    expect(mover.recorder.frames.last == CGRect(x: 300, y: 200, width: 800, height: 600), "恢复到原始矩形")
    expect(!coordinator.isHoverPolling, "轮询停止")

    print("[7] 位置被外部搬走：先自愈回写，只有跟着鼠标动才是用户拖动")
    pointer.location = CGPoint(x: 900, y: 900)   // 指针离开，保持收起态
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    coordinator.dockFocusedWindow(to: .left)
    spin(0.3)
    let collapsed = CGRect(x: -785, y: 200, width: 800, height: 600)
    probe.frame = collapsed
    spin(0.6)
    probe.frame = collapsed.offsetBy(dx: 4, dy: 0)   // AX 取整级别的偏差
    spin(1.0)
    expect(coordinator.dockedCount == 1, "4pt 偏差不判定为外部移动（防误删）")

    probe.frame = CGRect(x: 500, y: 300, width: 800, height: 600)  // 明显被搬走，但鼠标没跟着
    let beforeReassert = mover.recorder.frames.count
    spin(1.2)
    expect(coordinator.dockedCount == 1, "位置被外部搬走时保留停靠记录（P0：不再静默失活）")
    expect(mover.recorder.frames.count > beforeReassert, "自动回写停靠位置")
    expect(mover.recorder.frames.last == collapsed, "回写到收起位置")

    // 模拟"用户拖动"：窗口与鼠标同步、连续地一起动（连续两拍才确认，单拍不结论）。
    probe.frame = collapsed
    pointer.location = CGPoint(x: 5, y: 500)   // 进入条带 → 展开
    spin(0.3)
    syncProbe()                                 // 展开动画结束，同步假窗口
    spin(0.6)                                   // 让对账把"展开后的位置"记为上一次观测
    var dragPointer = CGPoint(x: 400, y: 500)
    var dragFrame = CGRect(x: 0, y: 200, width: 800, height: 600)
    pointer.location = dragPointer
    probe.frame = dragFrame
    spin(0.6)
    for _ in 0..<3 {
        dragPointer.x += 40                     // 鼠标每拍走 40pt
        dragFrame.origin.x += 40                // 窗口跟着走 40pt
        pointer.location = dragPointer
        probe.frame = dragFrame
        spin(0.55)
    }
    expect(coordinator.dockedCount == 0, "窗口跟着鼠标走 → 判定为用户拖动，取消停靠")
    let writeCountAfterForget = mover.recorder.frames.count
    spin(0.4)
    expect(mover.recorder.frames.count == writeCountAfterForget, "取消记录时不去搬动用户已经放好的窗口")

    print("[8] 目标窗口忙（AX 读不到）不得当成'窗口已关闭'")
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    coordinator.dockFocusedWindow(to: .left)
    spin(0.2)
    probe.isUnresponsive = true
    spin(1.6)
    expect(coordinator.dockedCount == 1, "连续读不到窗口时记录仍在（P0 回归）")
    probe.isUnresponsive = false
    spin(0.6)

    print("[9] 窗口最小化 → 恢复原位置并移除记录")
    probe.isMinimized = true
    spin(1.2)
    expect(coordinator.dockedCount == 0, "最小化后移除停靠记录（B3）")
    expect(mover.recorder.frames.last == CGRect(x: 300, y: 200, width: 800, height: 600), "恢复到原始矩形")
    probe.isMinimized = false

    print("[10] 恢复失败 → 进入待恢复队列，可重试")
    mover.rejects = true
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    coordinator.dockFocusedWindow(to: .left)
    spin(0.2)
    coordinator.undockAll()
    spin(0.3)
    expect(coordinator.dockedCount == 0, "记录已清空")
    expect(coordinator.failedRestoreCount == 1, "恢复失败进入待恢复队列（实测 \(coordinator.failedRestoreCount)）")
    mover.rejects = false
    coordinator.retryFailedRestores()
    spin(0.3)
    expect(coordinator.failedRestoreCount == 0, "重试成功后队列清空")
    expect(mover.recorder.frames.last == CGRect(x: 300, y: 200, width: 800, height: 600), "重试把窗口放回原位")

    print("[11] 缺少辅助功能权限时拒绝停靠")
    gate.isGranted = false
    let beforeCount = mover.recorder.frames.count
    coordinator.dockFocusedWindow(to: .left)
    spin(0.1)
    expect(coordinator.dockedCount == 0, "未产生停靠记录")
    expect(mover.recorder.frames.count == beforeCount, "未写窗口")

    print("[12] 展开时窗口被别的应用压住 → 激活目标应用（「窗口在下一层」回归）")
    gate.isGranted = true
    probe.isAlive = true
    probe.isUnresponsive = false
    probe.isMinimized = false
    probe.isFullScreen = false
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    pointer.location = CGPoint(x: 900, y: 900)
    coordinator.dockFocusedWindow(to: .left)
    spin(0.4)
    let myPid = Int32(getpid())
    let collapsedLeft = CGRect(x: -785, y: 200, width: 800, height: 600)

    /// 让"窗口服务器"里的目标窗口跟着假窗口一起动（真实环境里它就是窗口的实际位置），
    /// 其他进程的窗口保持不动。用来验证"窗口被遮挡 → 浮层跟着出没"的完整链路。
    func syncLayer() {
        var windows = layer.onScreenWindows.filter { $0.owner != myPid }
        windows.append(WindowLayerEntry(owner: myPid, frame: probe.frame, isOnScreen: true))
        layer.onScreenWindows = windows
        layer.allWindows = windows
    }
    // 另一条进程的窗口压在上面，且盖住展开后的矩形
    layer.onScreenWindows = [
        WindowLayerEntry(owner: myPid + 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1055), isOnScreen: true),
        WindowLayerEntry(owner: myPid, frame: collapsedLeft, isOnScreen: true),
    ]
    layer.allWindows = layer.onScreenWindows
    let bringsBefore = mover.recorder.bringRequests.count
    pointer.location = CGPoint(x: 5, y: 500)
    spin(0.6)
    expect(mover.recorder.bringRequests.count > bringsBefore, "展开时请求置顶")
    expect(mover.recorder.bringRequests.last?.activate == true, "被遮挡 → 激活目标应用，保证窗口在最上层")
    probe.frame = collapsedLeft

    print("[13] 没被遮挡时只 AXRaise，不抢焦点")
    pointer.location = CGPoint(x: 900, y: 900)
    spin(0.7)
    probe.frame = collapsedLeft
    layer.onScreenWindows = [WindowLayerEntry(owner: myPid, frame: collapsedLeft, isOnScreen: true)]
    layer.allWindows = layer.onScreenWindows
    pointer.location = CGPoint(x: 5, y: 500)
    spin(0.6)
    expect(mover.recorder.bringRequests.last?.activate == false, "没被遮挡 → 只置顶、不切前台（不抢键盘焦点）")
    probe.frame = collapsedLeft

    print("[14] 句柄失效（应用还在）→ 重新绑定，记录不丢（「停靠失活」回归）")
    pointer.location = CGPoint(x: 900, y: 900)
    spin(0.7)
    probe.frame = collapsedLeft
    probe.isAlive = false
    probe.reboundHandle = handle
    spin(1.4)
    expect(coordinator.dockedCount == 1, "句柄失效后停靠记录保留")
    expect(probe.rebindCount > 0, "尝试过重新绑定（\(probe.rebindCount) 次）")
    probe.isAlive = true
    probe.reboundHandle = nil
    spin(0.6)

    print("[15] 唤醒后窗口被系统搬走 → 自动回写")
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    let beforeWake = mover.recorder.frames.count
    coordinator.systemDidSuspendOrWake()
    spin(0.4)
    expect(mover.recorder.frames.count > beforeWake, "唤醒后重新回写停靠位置")
    expect(mover.recorder.frames.last == collapsedLeft, "回写到收起位置")
    expect(coordinator.dockedCount == 1, "唤醒后记录仍在")
    probe.frame = collapsedLeft

    print("[16] 其他 Space 的停靠窗口不触发展开（B6 近似实现）")
    pointer.location = CGPoint(x: 900, y: 900)
    spin(0.7)
    layer.onScreenWindows = []
    layer.allWindows = [WindowLayerEntry(owner: myPid, frame: collapsedLeft, isOnScreen: false)]
    spin(0.7)
    let beforeOffscreenHover = mover.recorder.frames.count
    pointer.location = CGPoint(x: 5, y: 500)
    spin(0.8)
    expect(mover.recorder.frames.count == beforeOffscreenHover, "不在当前 Space 的窗口不展开")
    expect(coordinator.dockedCount == 1, "记录仍在（只是不触发）")
    layer.onScreenWindows = []
    layer.allWindows = []

    print("[17] 条带被别的应用盖住 → 画浮层；展开让位；取消停靠清空")
    pointer.location = CGPoint(x: 900, y: 900)
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    probe.isAlive = true
    probe.isMinimized = false
    probe.isFullScreen = false
    layer.onScreenWindows = []
    layer.allWindows = []
    coordinator.dockFocusedWindow(to: .left)
    spin(0.4)
    probe.frame = collapsedLeft
    // 先确认"没被盖住时不画浮层"
    layer.onScreenWindows = [WindowLayerEntry(owner: myPid, frame: collapsedLeft, isOnScreen: true)]
    layer.allWindows = layer.onScreenWindows
    spin(0.8)
    expect(presenter.plans.isEmpty, "条带可见时不画浮层（视觉零变化）")

    // 让一条别的进程的大窗口盖住条带
    layer.onScreenWindows = [
        WindowLayerEntry(owner: myPid + 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1055), isOnScreen: true),
        WindowLayerEntry(owner: myPid, frame: collapsedLeft, isOnScreen: true),
    ]
    layer.allWindows = layer.onScreenWindows
    spin(0.8)
    expect(presenter.plans.count == 1, "条带被盖住时出现 1 条浮层（实测 \(presenter.plans.count)）")
    expect(presenter.plans.first?.rect.width == 15, "浮层宽度 = 暴露宽度 15pt")
    expect(presenter.plans.first?.ownerPID == myPid, "浮层归属目标应用（用来画图标）")

    pointer.location = CGPoint(x: 5, y: 500)   // 展开
    spin(0.15)                                  // 展开动画（60ms）走完
    syncProbe()
    syncLayer()
    spin(0.6)                                   // 展开态下对账一次：把"条带被盖住"记进缓存
    expect(presenter.plans.isEmpty, "展开时浮层让位（不盖在滑出的窗口上）")

    pointer.location = CGPoint(x: 900, y: 900)  // 收起
    spin(0.25)                                  // 收起动画结束 → 浮层应当立刻回来
    syncProbe()
    syncLayer()
    expect(presenter.plans.count == 1, "收起动画结束后浮层立刻回来（实测 \(presenter.plans.count)）")
    coordinator.undockAll()
    spin(0.4)
    expect(presenter.plans.isEmpty, "取消停靠后浮层清空")

    print("[18] 展开时激活了目标应用 → 收起时归还键盘焦点")
    let otherApp: pid_t = myPid + 7
    pointer.location = CGPoint(x: 900, y: 900)
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    layer.onScreenWindows = []
    layer.allWindows = []
    coordinator.dockFocusedWindow(to: .left)
    spin(0.4)
    probe.frame = collapsedLeft
    // 前台是"别的应用"，条带被盖住 → 展开会激活目标应用
    activator.frontmost = otherApp
    layer.onScreenWindows = [
        WindowLayerEntry(owner: otherApp, frame: CGRect(x: 0, y: 0, width: 1920, height: 1055), isOnScreen: true),
        WindowLayerEntry(owner: myPid, frame: collapsedLeft, isOnScreen: true),
    ]
    layer.allWindows = layer.onScreenWindows
    pointer.location = CGPoint(x: 5, y: 500)
    spin(0.6)
    expect(mover.recorder.bringRequests.last?.activate == true, "被遮挡 → 激活目标应用")
    // 激活后系统里前台就是目标应用了
    activator.frontmost = myPid
    probe.frame = CGRect(x: 0, y: 200, width: 800, height: 600)
    pointer.location = CGPoint(x: 900, y: 900)   // 离开 → 收起
    spin(0.8)
    expect(activator.activated.last == otherApp, "收起时把焦点还给原来的前台应用（实测 \(String(describing: activator.activated.last))）")
    expect(coordinator.dockedCount == 1, "归还焦点不影响停靠记录")

    print("[19] 没激活过（条带没被遮挡）→ 收起不碰焦点")
    let activatedBefore = activator.activated.count
    probe.frame = collapsedLeft
    pointer.location = CGPoint(x: 900, y: 900)
    spin(0.6)
    activator.frontmost = myPid
    pointer.location = CGPoint(x: 5, y: 500)   // 展开：没被遮挡，只 AXRaise
    spin(0.6)
    activator.frontmost = myPid
    pointer.location = CGPoint(x: 900, y: 900) // 收起
    spin(0.8)
    expect(activator.activated.count == activatedBefore, "没激活过就不归还焦点")

    print("[20] 锁屏：AX 读不到窗口列表 → 记录保留；解锁后自愈（「锁屏后停靠失活」回归）")
    probe.frame = collapsedLeft
    probe.isAlive = false
    probe.reboundHandle = nil
    probe.rebindResult = .notFound(windowCount: 0)   // 实测锁屏时 kAXWindows 返回空数组
    coordinator.sessionDidLock()
    spin(3.0)
    expect(coordinator.dockedCount == 1, "锁屏 3 秒后停靠记录仍在（不再 1.5s 误删）")
    let writesWhileLocked = mover.recorder.frames.count
    spin(1.0)
    expect(mover.recorder.frames.count == writesWhileLocked, "锁屏期间不写窗口（系统会拒绝跨应用写入）")
    expect(presenter.plans.isEmpty, "锁屏期间不画条带浮层")

    probe.rebindResult = .rebound(handle)
    coordinator.sessionDidUnlock()
    spin(1.2)
    expect(coordinator.dockedCount == 1, "解锁后记录仍在")
    expect(mover.recorder.frames.last == collapsedLeft, "解锁后回写到收起位置（实测 \(String(describing: mover.recorder.frames.last))）")
    probe.isAlive = true
    probe.rebindResult = nil
    probe.reboundHandle = nil
    pointer.location = CGPoint(x: 5, y: 500)
    spin(0.7)
    expect(mover.recorder.frames.last?.origin.x == 0, "解锁后悬停仍能展开")
    syncProbe()
    pointer.location = CGPoint(x: 900, y: 900)
    spin(0.7)
    syncProbe()

    print("[21] 窗口真的被关闭（AX 列表为空、窗口服务器里也没有）→ 约 5s 后移除记录")
    layer.onScreenWindows = []
    layer.allWindows = []
    probe.frame = collapsedLeft
    probe.isAlive = false
    probe.rebindResult = .notFound(windowCount: 0)
    spin(6.0)
    expect(coordinator.dockedCount == 0, "窗口确认关闭后移除记录")

    print("[22] 窗口暂不可读（锁屏/应用重建）绝不因 3 拍失败删除")
    probe.frame = CGRect(x: 300, y: 200, width: 800, height: 600)
    pointer.location = CGPoint(x: 900, y: 900)
    probe.isAlive = true
    probe.rebindResult = nil
    coordinator.dockFocusedWindow(to: .left)
    spin(0.4)
    probe.isAlive = false
    probe.rebindResult = .notFound(windowCount: 0)
    layer.onScreenWindows = [WindowLayerEntry(owner: myPid, frame: collapsedLeft, isOnScreen: true)]
    layer.allWindows = layer.onScreenWindows
    spin(8.0)
    expect(coordinator.dockedCount == 1, "窗口服务器里还有窗口时，等 8 秒也不删记录")
    probe.isAlive = true
    probe.rebindResult = nil
    probe.reboundHandle = handle
    spin(1.0)
    probe.reboundHandle = nil
    coordinator.undockAll()
    spin(0.6)

    print("\n反馈文案：\(messages)")
    if failures.isEmpty {
        print("\n全部场景通过 ✅")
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
