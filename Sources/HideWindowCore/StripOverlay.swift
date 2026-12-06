import CoreGraphics
import Foundation

/// 条带浮层的显示策略（设置项 `hw.strip.overlay`）。
///
/// 背景：停靠窗口收起后只剩一条 15pt / 8pt 的边。公开 API 无法把别人的窗口提到
/// 前台应用之上，所以前台应用铺满屏幕时这条边会被盖住；个别应用还会把自己
/// 贴在屏外的那条边渲染成空白。这两种情况都只能由**本应用自己的浮层**来兜底
/// （自己的窗口可以把层级设成 `.statusBar`，永远在最上层）。
public enum StripOverlayMode: Int, CaseIterable, Sendable {
    /// 关闭：只显示目标窗口自己露出的那条边。
    case off = 0
    /// 只在条带被别的应用盖住时补一条浮层（默认）——正常情况下视觉零变化。
    case whenHidden = 1
    /// 总是显示浮层：连"应用把自己边缘渲染成空白"的情况也有视觉锚点。
    case always = 2

    public static let `default`: StripOverlayMode = .whenHidden

    /// 非法值 / 手改坏的 plist 一律回落到默认值。
    public static func clamped(_ raw: Int) -> StripOverlayMode {
        StripOverlayMode(rawValue: raw) ?? `default`
    }
}

/// 一条条带浮层的显示计划（纯值类型，App 层照着画）。
///
/// Domain 层只负责"该不该显示、显示在哪个矩形"；怎么画（面板、图标、材质）全部在 App 层，
/// 所以这套判定可以脱离 AppKit 穷举测试。
public struct StripOverlayPlan: Equatable, Sendable, Identifiable {
    /// 停靠项 id（同一条窗口的浮层复用同一个面板）。
    public let id: UUID
    /// 归属应用：App 层用它取应用图标。
    public let ownerPID: Int32
    /// 浮层矩形，Cocoa 全局坐标（左下原点）。
    public let rect: CGRect
    public let edge: Edge
    /// 窗口标题，只用于调试日志。
    public let title: String

    public init(id: UUID, ownerPID: Int32, rect: CGRect, edge: Edge, title: String) {
        self.id = id
        self.ownerPID = ownerPID
        self.rect = rect
        self.edge = edge
        self.title = title
    }
}

/// 条带浮层的纯几何与策略。
public enum StripOverlay {

    /// 条带矩形：收起矩形里**真正露在屏幕上**的那一条。
    ///
    /// 直接取"收起矩形 ∩ 屏幕基准区"，四个方向同样适用；暴露宽度被设成 0 时结果为空，
    /// 调用方据此跳过（0 宽度的条带没有视觉锚点的意义）。
    public static func stripRect(
        collapsed: CGRect,
        edge: Edge,
        screen: ScreenSpace,
        overlapMenuBar: Bool = false
    ) -> CGRect {
        let reference = screen.referenceFrame(for: edge, overlapMenuBar: overlapMenuBar)
        let intersection = collapsed.intersection(reference)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { return .null }
        return intersection
    }

    /// 该不该显示浮层。
    ///
    /// - `off`：永远不显示；
    /// - `always`：显示（只要条带矩形有效、窗口在当前 Space）；
    /// - `whenHidden`：只在**确认**条带被别的应用盖住时显示。
    ///   认不出窗口（`windowIndex == nil`）时返回 `false`——浮层是兜底手段，
    ///   与其猜错平白多出一条，不如维持"看得见窗口自己的边"的原状。
    public static func shouldPresent(
        mode: StripOverlayMode,
        strip: CGRect,
        windowIndex: Int?,
        owner: Int32,
        windows: [WindowLayerEntry]
    ) -> Bool {
        guard mode != .off, strip.width > 0, strip.height > 0 else { return false }
        switch mode {
        case .off:
            return false
        case .always:
            return true
        case .whenHidden:
            return WindowZOrder.isObscured(frame: strip, at: windowIndex, owner: owner, in: windows)
        }
    }
}