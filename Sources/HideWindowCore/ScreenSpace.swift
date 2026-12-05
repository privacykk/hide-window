import CoreGraphics

/// 一块屏幕的纯数据快照，不持有任何系统对象。
public struct ScreenSpace: Equatable, Sendable {
    /// 稳定的显示器标识（取自显示器自身的 ID，不使用数组下标）。
    public let id: UInt32
    /// 屏幕全高矩形（Cocoa 坐标）。
    public let frame: CGRect
    /// 扣除菜单栏与 Dock 后的可见区域。
    public let visibleFrame: CGRect
    /// 缩放比（1.0 / 2.0 等）。仅用于展示，几何一律按点计算。
    public let scale: CGFloat
    /// 是否原点所在的主屏。
    public let isPrimary: Bool

    public init(
        id: UInt32,
        frame: CGRect,
        visibleFrame: CGRect,
        scale: CGFloat = 1,
        isPrimary: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.scale = scale
        self.isPrimary = isPrimary
    }

    /// 停靠计算使用的基准矩形。
    ///
    /// - 默认使用可见区，避免压住菜单栏与 Dock。
    /// - `overlapMenuBar` 为真且停靠边为上边时，使用屏幕全高矩形。
    public func referenceFrame(for edge: Edge, overlapMenuBar: Bool) -> CGRect {
        if overlapMenuBar, edge == .top { return frame }
        return visibleFrame
    }
}