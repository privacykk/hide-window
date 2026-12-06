import CoreGraphics

/// 窗口服务器里的一个窗口条目（`CGWindowList` 快照的一行，纯值类型）。
///
/// 只保留层级判定需要的事实：谁（进程）、在哪（Cocoa 全局矩形）、当前 Space 里可不可见。
/// 不保存窗口标题——读标题需要屏幕录制权限，而本项目只申请辅助功能一项权限。
public struct WindowLayerEntry: Equatable, Sendable {
    /// 窗口所属进程。
    public let owner: Int32
    /// 窗口矩形，Cocoa 全局坐标（左下原点，与 Domain 一致）。
    public let frame: CGRect
    /// 是否在当前 Space 里可见（别的 Space / 被隐藏的应用为假）。
    public let isOnScreen: Bool

    public init(owner: Int32, frame: CGRect, isOnScreen: Bool) {
        self.owner = owner
        self.frame = frame
        self.isOnScreen = isOnScreen
    }
}

/// 展开时把窗口带到最前的方式（设置项 `hw.reveal.zOrder`）。
///
/// 公开 API 下"让别人的窗口浮到最上层"只有两条路：
/// 1. `kAXRaiseAction`——只在**同一应用内**有效，不抢焦点；
/// 2. 把目标应用切到前台（激活）——跨应用唯一可靠的方式，但会抢走键盘焦点。
///
/// 所以默认取折中：只有窗口确实被别的应用压住时才激活（`activateWhenObscured`）。
public enum RevealZOrder: Int, CaseIterable, Sendable {
    /// 只用 `kAXRaiseAction`：绝不抢焦点，同一应用内可以到最前，跨应用可能仍被压住。
    case raiseOnly = 0
    /// 被别的应用窗口挡住时才激活目标应用（默认）。
    case activateWhenObscured = 1
    /// 每次展开都激活目标应用：最可靠，但会抢键盘焦点。
    case alwaysActivate = 2

    public static let `default`: RevealZOrder = .activateWhenObscured

    /// 越界 / 非法值一律回落到默认值（设置项手改坏了也不影响主流程）。
    public static func clamped(_ raw: Int) -> RevealZOrder {
        RevealZOrder(rawValue: raw) ?? `default`
    }
}

/// 窗口层级判定：全是纯函数，输入是窗口服务器快照，输出是"要不要把窗口带到最前、要不要激活应用"。
///
/// 拆出来的理由：这部分最容易出"看起来对了其实没对"的问题（顺序反了、同应用窗口没排除、
/// 阈值太松），而它又完全不依赖 AppKit，可以在单测里穷举。
public enum WindowZOrder {

    /// 匹配窗口时允许的最大位置偏差（点）。
    ///
    /// 给足容差是因为要匹配的窗口可能刚被系统/应用搬过（唤醒、换 Space、应用自己恢复位置），
    /// AX 读到的位置与窗口服务器里的位置不总是同一时刻的值。
    public static let matchTolerance: CGFloat = 160

    /// "被遮挡"的判定阈值：上方窗口盖住的面积占目标矩形的比例。
    ///
    /// 取 2% 而不是"有任何交集"：贴着窗口边的一条浮动面板 / 阴影不该导致激活应用。
    public static let obscuringCoverage: CGFloat = 0.02

    /// 在窗口列表里找属于 `owner`、矩形离 `frame` 最近的那一条（找不到返回 `nil`）。
    ///
    /// - Parameter windows: 「前 → 后」顺序的窗口列表。
    public static func match(
        owner: Int32,
        near frame: CGRect,
        in windows: [WindowLayerEntry],
        tolerance: CGFloat = matchTolerance
    ) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, window) in windows.enumerated() where window.owner == owner {
            let distance = offsetDistance(window.frame, frame)
            guard distance <= tolerance else { continue }
            if best == nil || distance < best?.distance ?? .greatestFiniteMagnitude {
                best = (index, distance)
            }
        }
        return best?.index
    }

    /// 该窗口是否在当前 Space 可见。`nil` / 越界下标视为不可见。
    public static func isOnScreen(_ windows: [WindowLayerEntry], at index: Int?) -> Bool {
        guard let index, windows.indices.contains(index) else { return false }
        return windows[index].isOnScreen
    }

    /// 排在第 `index` 条**之前**的窗口都在它上面；只要其中有一条别的应用的窗口盖住足够面积，
    /// 就判定为目标窗口被遮挡（`AXRaise` 在这种跨应用场景下无效，必须激活应用）。
    ///
    /// - Note: 同一个应用自己的窗口不算"遮挡"——那种情况 `AXRaise` 就能解决。
    public static func isObscured(
        frame: CGRect,
        at index: Int?,
        owner: Int32,
        in windows: [WindowLayerEntry],
        minimumCoverage: CGFloat = obscuringCoverage
    ) -> Bool {
        guard let index, index > 0, index <= windows.count,
              frame.width > 0, frame.height > 0
        else { return false }

        let threshold = frame.width * frame.height * max(0, minimumCoverage)
        guard threshold > 0 else { return false }

        for candidate in windows[..<index] where candidate.owner != owner {
            if intersectionArea(frame, candidate.frame) >= threshold { return true }
        }
        return false
    }

    /// 本次展开是否必须激活目标应用（`index` 是目标窗口在当前屏幕窗口列表里的下标）。
    ///
    /// - Parameter mode: 设置项 `hw.reveal.zOrder`。
    public static func needsAppActivation(
        mode: RevealZOrder,
        frame: CGRect,
        index: Int?,
        owner: Int32,
        windows: [WindowLayerEntry]
    ) -> Bool {
        switch mode {
        case .raiseOnly:
            return false
        case .alwaysActivate:
            return true
        case .activateWhenObscured:
            return isObscured(frame: frame, at: index, owner: owner, in: windows)
        }
    }

    // MARK: - 私有

    private static func offsetDistance(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        max(abs(lhs.origin.x - rhs.origin.x), abs(lhs.origin.y - rhs.origin.y))
    }

    private static func intersectionArea(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let overlap = lhs.intersection(rhs)
        guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return 0 }
        return overlap.width * overlap.height
    }
}