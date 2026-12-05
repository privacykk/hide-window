import CoreGraphics

/// 停靠边。
///
/// 约定：本模块内所有坐标均为 Cocoa 全局坐标系（原点在主屏左下角，Y 轴向上）。
public enum Edge: String, CaseIterable, Sendable {
    case left
    case right
    case top
    case bottom

    /// 停靠时窗口沿哪条轴移动。
    public var axis: Axis {
        switch self {
        case .left, .right: .horizontal
        case .top, .bottom: .vertical
        }
    }

    /// 窗口被推出屏幕时的方向：垂直于该边的坐标取屏幕的哪一侧。
    public var outwardSign: CGFloat {
        switch self {
        case .left, .bottom: -1
        case .right, .top: 1
        }
    }

    public enum Axis: Sendable {
        case horizontal
        case vertical
    }
}