import CoreGraphics
import Foundation

/// 参与悬停判定的一条停靠项（纯值类型，由 `DockStateMachine` 提供）。
public struct HoverItem: Equatable, Sendable {
    public let id: UUID
    public let screenID: UInt32
    public let edge: Edge
    public let collapsedFrame: CGRect
    public let expandedFrame: CGRect
    /// 收起态触发区（已在停靠时用 `TriggerSolver` 算好）。
    public let triggerRect: CGRect
    public let isExpanded: Bool
    /// 这条窗口当前是否在**当前 Space** 里可见（别的 Space / 被隐藏的应用为假）。
    ///
    /// 不知道的时候必须是 `true`（保守：宁可像以前一样尝试展开，也不要让功能整体失灵）。
    /// 明确不可见时不能触发：否则会在别的 Space 上"凭空"展开一条看不见的窗口，
    /// 更糟的是展开时可能会把那个应用激活，带着用户一起切 Space。
    public let isOnScreen: Bool

    public init(
        id: UUID,
        screenID: UInt32,
        edge: Edge,
        collapsedFrame: CGRect,
        expandedFrame: CGRect,
        triggerRect: CGRect,
        isExpanded: Bool,
        isOnScreen: Bool = true
    ) {
        self.id = id
        self.screenID = screenID
        self.edge = edge
        self.collapsedFrame = collapsedFrame
        self.expandedFrame = expandedFrame
        self.triggerRect = triggerRect
        self.isExpanded = isExpanded
        self.isOnScreen = isOnScreen
    }
}

/// 一次指针轮询得出的动作。
public enum HoverAction: Equatable, Sendable {
    case expand(UUID)
    case collapse(UUID)
}

/// 悬停判定：给定"鼠标在哪 + 按了哪些修饰键 + 当前停靠项"，决定该展开谁、收起谁。
///
/// 纯函数，不读系统状态、不产生副作用 —— 因此"抖动""互斥"这类最容易出错的规则可以穷举测试。
public enum HoverResolver {

    /// 解析一次指针轮询。
    ///
    /// 返回顺序固定为「先收起、后展开」，调用方按序执行即可满足互斥不变式。
    /// - 同一屏幕同一时刻展开数不超过 `preferences.maxExpandedPerScreen`；
    /// - 需要展开而位置不够时，自动收起同屏已展开项（互斥优先于修饰键门控）；
    /// - 鼠标停在两条触发区交界、距中心距离相同 → 不动作（docs/01 §4.4）。
    public static func actions(
        pointer: CGPoint,
        modifiers: ModifierMask,
        items: [HoverItem],
        preferences: DockPreferences
    ) -> [HoverAction] {
        guard !items.isEmpty else { return [] }

        let canExpand = preferences.expandModifier.isSatisfied(by: modifiers)
        let canCollapse = preferences.collapseModifier.isSatisfied(by: modifiers)

        var actions: [HoverAction] = []
        var collapsing: Set<UUID> = []

        // 1a) 可见性不变式：跑到别的 Space / 被隐藏的展开项立刻收起。
        //     与「收起修饰键」无关——它不是用户手势，而是"看不见了就应该收起"。
        for item in items where item.isExpanded && !item.isOnScreen {
            collapsing.insert(item.id)
            actions.append(.collapse(item.id))
        }

        // 1b) 收起：已展开且鼠标确实离开（含迟滞带与触发区）的项。
        if canCollapse {
            for item in items where item.isExpanded && !collapsing.contains(item.id) {
                if isKeptExpanded(item, pointer: pointer) { continue }
                actions.append(.collapse(item.id))
            }
        }

        // 2) 展开：鼠标落在触发区里的收起项，取沿条带方向最近的一个。
        guard canExpand, let target = triggerCandidate(pointer: pointer, items: items) else {
            return actions
        }

        let expandedOnScreen = items.filter { $0.isExpanded && $0.screenID == target.screenID }
        if expandedOnScreen.count >= preferences.maxExpandedPerScreen {
            for item in expandedOnScreen where !actions.contains(.collapse(item.id)) {
                actions.append(.collapse(item.id))
            }
        }
        actions.append(.expand(target.id))
        return actions
    }

    // MARK: - 私有

    /// 鼠标是否仍"属于"这个已展开窗口：在窗口内、迟滞带内、或贴边条带内都算。
    private static func isKeptExpanded(_ item: HoverItem, pointer: CGPoint) -> Bool {
        let hover = TriggerSolver.hoverRect(
            expanded: item.expandedFrame,
            edge: item.edge,
            slack: DockPreferences.hoverSlack
        )
        return hover.contains(pointer) || item.triggerRect.contains(pointer)
    }

    /// 选出鼠标命中的触发区里、沿条带方向离中心最近的那个；距离相同则不动作。
    ///
    /// 当前 Space 里看不见的窗口不参与命中（B6 的公开 API 近似实现）。
    private static func triggerCandidate(pointer: CGPoint, items: [HoverItem]) -> HoverItem? {
        let hits = items
            .filter {
                $0.isOnScreen && !$0.isExpanded && !$0.triggerRect.isEmpty && $0.triggerRect.contains(pointer)
            }
            .map { (item: $0, distance: bandDistance(pointer: pointer, item: $0)) }
        guard !hits.isEmpty else { return nil }

        let nearestDistance = hits.map(\.distance).min() ?? 0
        let nearest = hits.filter { abs($0.distance - nearestDistance) <= 0.5 }
        return nearest.count == 1 ? nearest[0].item : nil
    }

    /// 条带长度方向上的距离：左右边比 y，上下边比 x。
    private static func bandDistance(pointer: CGPoint, item: HoverItem) -> CGFloat {
        switch item.edge.axis {
        case .horizontal:
            return abs(pointer.y - item.collapsedFrame.midY)
        case .vertical:
            return abs(pointer.x - item.collapsedFrame.midX)
        }
    }
}