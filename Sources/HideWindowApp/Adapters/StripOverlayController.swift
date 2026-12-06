import AppKit
import HideWindowCore

/// 条带浮层：停靠窗口收起后露出的那条边，在前台应用铺满屏幕时由本应用自己补一条。
///
/// 为什么能做到：浮层是**我们自己的**窗口，层级可以设成 `.statusBar`，
/// 再配合 `[.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]` 就能压在别人的窗口
/// （包括别的应用的全屏 Space）之上。这一层与 `FeedbackHUD` 用的是同一套配置，
/// 因此"能不能浮在别人上面"这件事在本项目里已经被验证过。
///
/// 设计约束：
/// - `ignoresMouseEvents`：浮层绝不能吃鼠标事件——悬停判定用的是几何轮询，不需要它参与；
/// - 只在条带被盖住 / 用户要求常显时出现（策略在 `StripOverlayMode`），正常情况视觉零变化；
/// - 展开 / 动画中不显示：否则图标会盖在正在滑出的窗口边缘上；
/// - 与停靠项一一对应，按 id 复用面板。
@MainActor
final class StripOverlayController: StripPresenter {

    private var panels: [UUID: StripOverlayPanel] = [:]
    /// 当前显示中的计划，用来避免每 0.5 秒对账时重复 setFrame / 重绘。
    private var current: [UUID: StripOverlayPlan] = [:]

    func present(_ plans: [StripOverlayPlan]) {
        let wanted = Dictionary(plans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 1) 不再需要的最先移除（先消失，避免残留）。
        for (id, panel) in panels where wanted[id] == nil {
            current[id] = nil
            panels[id] = nil
            panel.fadeOutAndClose()
        }

        // 2) 新增 / 更新。计划没变就跳过，避免每 0.5 秒对账都重设一次位置。
        for (id, plan) in wanted {
            if current[id] == plan, let panel = panels[id] {
                panel.update(plan)
                continue
            }
            if let panel = panels[id] {
                panel.update(plan)
            } else {
                let panel = StripOverlayPanel(plan: plan)
                panels[id] = panel
                panel.show()
            }
            current[id] = plan
        }
    }

    /// 应用退出 / 停用停靠时调用：立刻清空所有浮层。
    func dismissAll() {
        for panel in panels.values {
            panel.fadeOutAndClose()
        }
        panels.removeAll()
        current.removeAll()
    }
}

/// 单个条带浮层面板。
@MainActor
private final class StripOverlayPanel: NSPanel {

    private let icon: NSImageView
    private var plan: StripOverlayPlan

    /// 面板尺寸下限：太小的条带（例如暴露宽度 2pt）也至少能显示一条可见的细条。
    private static let minimumSide: CGFloat = 6

    init(plan: StripOverlayPlan) {
        self.plan = plan
        self.icon = NSImageView()

        super.init(
            contentRect: plan.rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // 与 FeedbackHUD 一致的浮层配置：状态栏层级、跨 Space、浮在全屏之上、不吃事件。
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // 浮层不属于任何"文档"，别让它出现在窗口菜单 / Mission Control 的窗口列表里。
        isExcludedFromWindowsMenu = true

        let container = StripOverlayContentView(frame: CGRect(origin: .zero, size: plan.rect.size))
        container.wantsLayer = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        container.addSubview(icon)
        contentView = container

        applyIcon()
        layoutIcon(in: plan.rect.size)
        updateAlphaTarget(isVisible: false, animated: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // MARK: - 对外

    func show() {
        setFrame(plan.rect, display: true)
        orderFrontRegardless()
        updateAlphaTarget(isVisible: true, animated: true)
    }

    func update(_ plan: StripOverlayPlan) {
        let sizeChanged = plan.rect.size != self.plan.rect.size
        let moved = plan.rect.origin != self.plan.rect.origin
        let ownerChanged = plan.ownerPID != self.plan.ownerPID
        self.plan = plan

        if ownerChanged { applyIcon() }
        if sizeChanged { layoutIcon(in: plan.rect.size) }
        if moved || sizeChanged { setFrame(plan.rect, display: true) }
        updateAlphaTarget(isVisible: true, animated: true)
    }

    func fadeOutAndClose() {
        updateAlphaTarget(isVisible: false, animated: true)
        // 动画很短；0.25s 后再真正关掉，避免"面板还在但已经不可见"的僵尸窗口。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.orderOut(nil)
            self?.close()
        }
    }

    // MARK: - 私有

    private func applyIcon() {
        let app = NSRunningApplication(processIdentifier: plan.ownerPID)
        icon.image = app?.icon ?? NSImage(systemSymbolName: "window", accessibilityDescription: nil)
        icon.toolTip = app?.localizedName
    }

    /// 图标跟着条带大小走：左右边条带宽 15pt → 图标约 12pt；上下边条带只有 8pt → 约 6pt。
    private func layoutIcon(in size: CGSize) {
        let side = max(Self.minimumSide, min(size.width, size.height) - 3)
        let frame = CGRect(
            x: (size.width - side) / 2,
            y: (size.height - side) / 2,
            width: side,
            height: side
        )
        icon.frame = frame
        icon.contentTintColor = nil
        icon.imageScaling = .scaleProportionallyUpOrDown
        (contentView as? StripOverlayContentView)?.iconRect = frame
        contentView?.needsDisplay = true
    }

    private func updateAlphaTarget(isVisible: Bool, animated: Bool) {
        let target: CGFloat = isVisible ? 1 : 0
        guard alphaValue != target else { return }
        guard animated else {
            alphaValue = target
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = target
        }
    }
}

/// 浮层面板的容器视图：只在**图标身后**画一个小圆角底（不是整条都涂黑），
/// 保证在亮 / 暗背景上都看得见图标，又不会在屏幕边缘拉出一条很长的暗带。
@MainActor
private final class StripOverlayContentView: NSView {

    /// 图标矩形（由面板在布局时写入，用于画底）。
    var iconRect: CGRect = .zero

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !iconRect.isEmpty else { return }

        // 图标外扩 2pt 作为胶囊底；短边不够时退化为正方形，避免画成负尺寸。
        let pill = iconRect.insetBy(dx: -2, dy: -2)
        let radius = min(pill.width, pill.height) / 2
        let path = NSBezierPath(roundedRect: pill, xRadius: radius, yRadius: radius)
        NSColor.black.withAlphaComponent(0.32).setFill()
        path.fill()
        // 1pt 高光描边：深色桌面上也能看出边界。
        NSColor.white.withAlphaComponent(0.18).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}