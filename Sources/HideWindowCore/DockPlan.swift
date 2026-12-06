import CoreGraphics

/// 一次停靠的全部几何结果（Cocoa 全局坐标，纯值类型）。
///
/// 由 `DockPlanner` 生成，`DockCoordinator` 只负责把窗口搬到 `collapsedFrame`，
/// 取消停靠时再按 `originalFrame` 还原。
public struct DockPlan: Equatable, Sendable {
    public let edge: Edge
    /// 窗口所属屏幕的稳定标识（`ScreenSpace.id`）。
    public let screenID: UInt32
    /// 停靠前的原始矩形：取消停靠时按它恢复，换边时也不会被覆盖。
    public let originalFrame: CGRect
    /// 实际使用的窗口尺寸（开启自动缩放时可能小于原始尺寸）。
    public let windowSize: CGSize
    /// 收起态矩形（大部分移出屏幕，只留暴露条带）。
    public let collapsedFrame: CGRect
    /// 展开态矩形（M2 悬停展开使用）。
    public let expandedFrame: CGRect

    public init(
        edge: Edge,
        screenID: UInt32,
        originalFrame: CGRect,
        windowSize: CGSize,
        collapsedFrame: CGRect,
        expandedFrame: CGRect
    ) {
        self.edge = edge
        self.screenID = screenID
        self.originalFrame = originalFrame
        self.windowSize = windowSize
        self.collapsedFrame = collapsedFrame
        self.expandedFrame = expandedFrame
    }

    /// 停靠导致窗口尺寸被改动过（自动缩放）。
    public var didResize: Bool {
        windowSize != originalFrame.size
    }
}

public enum DockPlannerError: Error, Equatable, Sendable {
    /// 窗口尺寸为零或非有限值。
    case invalidWindowSize
    /// 没有任何可用屏幕。
    case noScreen
    /// 窗口完全落在屏幕可视区域之外，停靠没有意义。
    case windowOffscreen
}

/// 停靠求解：把"窗口现在在哪 + 要停到哪条边"变成一份可执行的 `DockPlan`。
///
/// 纯函数，不触碰任何系统 API；屏幕信息由调用方以 `ScreenSpace` 传入。
public enum DockPlanner {

    public static func makePlan(
        windowFrame: CGRect,
        screens: [ScreenSpace],
        edge: Edge,
        exposed: CGFloat,
        overlapMenuBar: Bool = false,
        autoScale: Bool = false
    ) throws -> DockPlan {
        guard windowFrame.width > 0, windowFrame.height > 0,
              windowFrame.origin.x.isFinite, windowFrame.origin.y.isFinite,
              windowFrame.width.isFinite, windowFrame.height.isFinite
        else {
            throw DockPlannerError.invalidWindowSize
        }
        guard let screen = ScreenPicker.pick(for: windowFrame, among: screens) else {
            throw DockPlannerError.noScreen
        }
        // 完全在屏外的窗口不掉边，否则用户会看到窗口"凭空"贴到某条边。
        guard ScreenPicker.visibleRatio(windowFrame, in: screen.frame) > 0 else {
            throw DockPlannerError.windowOffscreen
        }

        let size = PlacementSolver.fitSize(
            windowSize: windowFrame.size,
            screen: screen,
            edge: edge,
            overlapMenuBar: overlapMenuBar,
            autoScale: autoScale
        )
        let collapsed = PlacementSolver.collapsedRect(
            windowSize: size,
            edge: edge,
            screen: screen,
            exposed: exposed,
            currentOrigin: windowFrame.origin,
            overlapMenuBar: overlapMenuBar
        )
        let expanded = PlacementSolver.expandedRect(
            windowSize: size,
            edge: edge,
            screen: screen,
            currentOrigin: windowFrame.origin,
            overlapMenuBar: overlapMenuBar
        )

        return DockPlan(
            edge: edge,
            screenID: screen.id,
            originalFrame: windowFrame,
            windowSize: size,
            collapsedFrame: collapsed,
            expandedFrame: expanded
        )
    }
}