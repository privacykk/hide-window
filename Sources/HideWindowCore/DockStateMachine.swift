import CoreGraphics
import Foundation

/// 一条已生效的停靠项（纯值类型）。
///
/// 只保存"停靠时需要记住的事实"：原始矩形（取消停靠要还原）、
/// 收起/展开目标矩形、触发区，以及当前是收起还是展开。
public struct DockedItem: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let edge: Edge
    public let screenID: UInt32
    /// 停靠前的原始矩形，取消停靠按它还原；换边时也不会被覆盖。
    public let originalFrame: CGRect
    /// 当前实际使用的窗口尺寸（开启自动缩放时可能小于原始尺寸）。
    public let windowSize: CGSize
    public let collapsedFrame: CGRect
    public let expandedFrame: CGRect
    /// 收起态触发区。
    public let triggerRect: CGRect
    public internal(set) var isExpanded: Bool

    /// 停靠导致窗口尺寸被改动过。
    public var didResize: Bool {
        windowSize != originalFrame.size
    }

    /// 当前状态对应的目标矩形。
    public var targetFrame: CGRect {
        isExpanded ? expandedFrame : collapsedFrame
    }

    /// 交给悬停判定使用的值。
    ///
    /// - Parameter isOnScreen: 这条窗口现在是不是在**当前 Space** 里可见（由 App 层提供；
    ///   不知道时传 `true`，保持"照常尝试展开"的老行为）。
    public func hoverItem(isOnScreen: Bool = true) -> HoverItem {
        HoverItem(
            id: id,
            screenID: screenID,
            edge: edge,
            collapsedFrame: collapsedFrame,
            expandedFrame: expandedFrame,
            triggerRect: triggerRect,
            isExpanded: isExpanded,
            isOnScreen: isOnScreen
        )
    }
}

/// 状态机要 App 层去执行的动作（副作用以命令值返回，便于回放测试）。
public enum DockCommand: Equatable, Sendable {
    /// 把窗口移到目标矩形。`animated` 为真时 App 层用 `AnimationPlanner` 分帧写入。
    case move(id: UUID, frame: CGRect, resize: Bool, animated: Bool)
    /// 把窗口带到最前（展开时用）。
    ///
    /// 状态机只表达"这条窗口现在该在别人上面"，具体怎么做到（`AXRaise` 还是激活应用）
    /// 由 App 层按设置项和窗口服务器的实际遮挡情况决定——Domain 层不碰系统能力。
    case raise(id: UUID)
    /// 取消停靠：把窗口放回原位（不做动画，退出路径要快且确定）。
    case restore(id: UUID, frame: CGRect, resize: Bool)
    /// 只丢记录，不动窗口（用户自己拖走 / 窗口关闭 / 权限丢失）。
    case forget(id: UUID)
    /// 有停靠项了，开始指针轮询。
    case startHoverPolling
    /// 没有停靠项了，必须停止轮询（docs/02 §3.3 不变式 4）。
    case stopHoverPolling
}

/// 供 App 层记日志 / 弹提示 / 刷新菜单的事件。
public enum DockNotice: Equatable, Sendable {
    case docked(title: String, edge: Edge)
    case redocked(title: String, edge: Edge)
    case undocked(title: String)
    case undockedAll(count: Int)
    case nothingDocked
    case dockFailed(title: String?, error: DockPlannerError)
    case expanded(title: String)
    case collapsed(title: String)
    case windowGone(title: String, reason: WindowLossReason)
}

/// 停靠项失效的原因。
public enum WindowLossReason: Equatable, Sendable {
    /// 窗口被关闭（B2）：静默移除。
    case closed
    /// 窗口被最小化（B3）：恢复原位置并移除记录。
    case minimized
    /// 窗口进入全屏（B4）：移除记录，不动窗口。
    case fullScreen
    /// 用户手动拖动（B1）：视为取消停靠，不再还原。
    case movedExternally
    /// 所属屏幕消失（B11）：恢复到主屏可见区居中。
    case screenLost
}

/// 状态机的输入事件。
public enum DockEvent: Equatable, Sendable {
    case dock(id: UUID, windowFrame: CGRect, title: String, edge: Edge, screens: [ScreenSpace])
    case undock(id: UUID)
    case undockAll
    /// - Parameter offscreen: 明确在别的 Space / 被隐藏的停靠项（不参与触发，展开态直接收起）。
    case pointerTick(pointer: CGPoint, modifiers: ModifierMask, offscreen: Set<UUID>)
    case windowClosed(id: UUID)
    case windowMinimized(id: UUID)
    case windowFullScreen(id: UUID)
    case windowMovedExternally(id: UUID)
    case screensChanged([ScreenSpace])
    case spaceChanged
    case preferencesChanged(DockPreferences)
    case permissionLost
}

extension DockEvent {
    /// 不看 Space 可见性的便捷入口（单测与不需要该判定的调用方用）。
    /// 写成 `DockEvent.pointerTick(pointer:modifiers:)`，调用处可以直接 `.pointerTick(pointer:modifiers:)`。
    public static func pointerTick(pointer: CGPoint, modifiers: ModifierMask) -> DockEvent {
        .pointerTick(pointer: pointer, modifiers: modifiers, offscreen: [])
    }
}

/// 一次状态转移的结果。
public struct DockTransition: Equatable, Sendable {
    public internal(set) var commands: [DockCommand] = []
    public internal(set) var notices: [DockNotice] = []
    /// 停靠项集合是否变化（App 层据此刷新菜单栏）。
    public internal(set) var itemsChanged: Bool = false

    public var isEmpty: Bool {
        commands.isEmpty && notices.isEmpty && !itemsChanged
    }
}

/// 停靠会话状态机：唯一持有"哪些窗口停靠在哪儿"的地方。
///
/// 设计要点（docs/02 §3）：
/// - 所有状态变化都是纯函数式的：`handle(event) -> DockTransition`；
/// - 需要碰系统（移动窗口、轮询）的动作以 `DockCommand` 返回，由 `DockCoordinator` 执行；
/// - 因此"重复停靠幂等""展开互斥""切边不覆盖原始矩形"等规则可以在单测里逐条回放。
public struct DockStateMachine {

    public private(set) var items: [DockedItem]
    public private(set) var preferences: DockPreferences
    public private(set) var screens: [ScreenSpace]

    public init(
        preferences: DockPreferences = .default,
        screens: [ScreenSpace] = [],
        items: [DockedItem] = []
    ) {
        self.preferences = preferences
        self.screens = screens
        self.items = items
    }

    // MARK: - 对外状态

    public var isIdle: Bool { items.isEmpty }
    public var dockedCount: Int { items.count }
    public var expandedCount: Int { items.count(where: \.isExpanded) }

    /// 菜单栏展示用：按标题排序的停靠项。
    public var sortedItems: [DockedItem] {
        items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    public func item(id: UUID) -> DockedItem? {
        items.first { $0.id == id }
    }

    // MARK: - 事件入口

    @discardableResult
    public mutating func handle(_ event: DockEvent) -> DockTransition {
        switch event {
        case let .dock(id, windowFrame, title, edge, screens):
            return dock(id: id, windowFrame: windowFrame, title: title, edge: edge, screens: screens)
        case let .undock(id):
            return undock(id: id)
        case .undockAll:
            return undockAll()
        case let .pointerTick(pointer, modifiers, offscreen):
            return pointerTick(pointer: pointer, modifiers: modifiers, offscreen: offscreen)
        case let .windowClosed(id):
            return loseWindow(id: id, reason: .closed)
        case let .windowMinimized(id):
            return loseWindow(id: id, reason: .minimized)
        case let .windowFullScreen(id):
            return loseWindow(id: id, reason: .fullScreen)
        case let .windowMovedExternally(id):
            return loseWindow(id: id, reason: .movedExternally)
        case let .screensChanged(screens):
            return screensChanged(screens)
        case .spaceChanged:
            return collapseAllExpanded()
        case let .preferencesChanged(preferences):
            return preferencesChanged(preferences)
        case .permissionLost:
            return permissionLost()
        }
    }

    // MARK: - 停靠

    private mutating func dock(
        id: UUID,
        windowFrame: CGRect,
        title: String,
        edge: Edge,
        screens: [ScreenSpace]
    ) -> DockTransition {
        self.screens = screens
        var transition = DockTransition()

        if let existing = item(id: id) {
            guard existing.edge != edge else {
                // 同一窗口同一条边：幂等，什么都不做（S3）。
                return transition
            }
            do {
                let plan = try DockPlanner.makePlan(
                    windowFrame: existing.originalFrame,
                    screens: screens,
                    edge: edge,
                    exposed: preferences.exposed(for: edge),
                    overlapMenuBar: preferences.topOverlapsMenuBar,
                    autoScale: preferences.autoScalesOversized
                )
                let updated = makeItem(
                    id: existing.id,
                    title: existing.title,
                    plan: plan,
                    isExpanded: false
                )
                replace(updated)
                transition.itemsChanged = true
                transition.commands.append(
                    .move(
                        id: updated.id,
                        frame: updated.collapsedFrame,
                        resize: updated.windowSize != existing.windowSize,
                        animated: preferences.animationInterval > 0
                    )
                )
                transition.notices.append(.redocked(title: updated.title, edge: edge))
            } catch let error as DockPlannerError {
                transition.notices.append(.dockFailed(title: existing.title, error: error))
            } catch {
                transition.notices.append(.dockFailed(title: existing.title, error: .invalidWindowSize))
            }
            return transition
        }

        do {
            let plan = try DockPlanner.makePlan(
                windowFrame: windowFrame,
                screens: screens,
                edge: edge,
                exposed: preferences.exposed(for: edge),
                overlapMenuBar: preferences.topOverlapsMenuBar,
                autoScale: preferences.autoScalesOversized
            )
            let wasIdle = items.isEmpty
            let newItem = makeItem(id: id, title: title, plan: plan, isExpanded: false)
            items.append(newItem)
            transition.itemsChanged = true
            transition.commands.append(
                .move(
                    id: newItem.id,
                    frame: newItem.collapsedFrame,
                    resize: newItem.didResize,
                    animated: false
                )
            )
            if wasIdle {
                transition.commands.append(.startHoverPolling)
            }
            transition.notices.append(.docked(title: newItem.title, edge: edge))
        } catch let error as DockPlannerError {
            transition.notices.append(.dockFailed(title: title.isEmpty ? nil : title, error: error))
        } catch {
            transition.notices.append(.dockFailed(title: title.isEmpty ? nil : title, error: .invalidWindowSize))
        }
        return transition
    }

    // MARK: - 取消停靠

    private mutating func undock(id: UUID) -> DockTransition {
        var transition = DockTransition()
        guard let item = item(id: id) else {
            transition.notices.append(.nothingDocked)
            return transition
        }
        removeAndRestore(item, into: &transition)
        transition.notices.append(.undocked(title: item.title))
        return transition
    }

    private mutating func undockAll() -> DockTransition {
        var transition = DockTransition()
        guard !items.isEmpty else {
            transition.notices.append(.nothingDocked)
            return transition
        }
        let count = items.count
        for item in items {
            removeAndRestore(item, into: &transition)
        }
        transition.notices.append(.undockedAll(count: count))
        return transition
    }

    /// 权限丢失：能恢复就尝试恢复（可能失败，App 层会记日志），然后清空。
    private mutating func permissionLost() -> DockTransition {
        var transition = DockTransition()
        guard !items.isEmpty else {
            transition.commands.append(.stopHoverPolling)
            return transition
        }
        for item in items {
            let frame = restoreFrame(for: item)
            transition.commands.append(
                .restore(id: item.id, frame: frame, resize: frame.size != item.windowSize)
            )
        }
        items.removeAll()
        transition.itemsChanged = true
        transition.commands.append(.stopHoverPolling)
        return transition
    }

    // MARK: - 悬停

    private mutating func pointerTick(
        pointer: CGPoint,
        modifiers: ModifierMask,
        offscreen: Set<UUID>
    ) -> DockTransition {
        var transition = DockTransition()
        guard preferences.enabled, !items.isEmpty else { return transition }

        let actions = HoverResolver.actions(
            pointer: pointer,
            modifiers: modifiers,
            items: items.map { $0.hoverItem(isOnScreen: !offscreen.contains($0.id)) },
            preferences: preferences
        )
        guard !actions.isEmpty else { return transition }

        let animated = preferences.animationInterval > 0
        for action in actions {
            switch action {
            case let .collapse(id):
                guard let index = items.firstIndex(where: { $0.id == id }), items[index].isExpanded else { continue }
                items[index].isExpanded = false
                let item = items[index]
                transition.commands.append(
                    .move(id: item.id, frame: item.collapsedFrame, resize: false, animated: animated)
                )
                transition.notices.append(.collapsed(title: item.title))
            case let .expand(id):
                guard let index = items.firstIndex(where: { $0.id == id }), !items[index].isExpanded else { continue }
                items[index].isExpanded = true
                let item = items[index]
                // 先置顶再滑动：否则滑出来的窗口会停在别的窗口下面（用户报告的真机 bug）。
                transition.commands.append(.raise(id: item.id))
                transition.commands.append(
                    .move(id: item.id, frame: item.expandedFrame, resize: false, animated: animated)
                )
                transition.notices.append(.expanded(title: item.title))
            }
        }
        return transition
    }

    /// 切 Space：不属于当前空间的窗口一律收起（B5，公开 API 无法逐窗口判定，见 TODO B6）。
    private mutating func collapseAllExpanded() -> DockTransition {
        var transition = DockTransition()
        // 「尊重 Space」关闭时，别的 Space 的窗口也算"在用"，切 Space 不收起。
        guard preferences.respectSpaces else { return transition }
        let animated = preferences.animationInterval > 0
        for index in items.indices where items[index].isExpanded {
            items[index].isExpanded = false
            let item = items[index]
            transition.commands.append(
                .move(id: item.id, frame: item.collapsedFrame, resize: false, animated: animated)
            )
            transition.notices.append(.collapsed(title: item.title))
        }
        return transition
    }

    // MARK: - 生命周期

    private mutating func loseWindow(id: UUID, reason: WindowLossReason) -> DockTransition {
        var transition = DockTransition()
        guard let item = item(id: id) else { return transition }

        switch reason {
        case .minimized, .screenLost:
            removeAndRestore(item, into: &transition)
        case .closed, .fullScreen, .movedExternally:
            removeWithoutRestore(item, into: &transition)
        }
        transition.notices.append(.windowGone(title: item.title, reason: reason))
        return transition
    }

    // MARK: - 屏幕 / 设置变化

    private mutating func screensChanged(_ screens: [ScreenSpace]) -> DockTransition {
        self.screens = screens
        var transition = DockTransition()
        guard !items.isEmpty else { return transition }

        for item in items {
            guard let screen = screens.first(where: { $0.id == item.screenID }) else {
                // 所属屏幕没了：恢复到主屏并取消停靠（B11 / M6）。
                removeAndRestore(item, into: &transition)
                transition.notices.append(.windowGone(title: item.title, reason: .screenLost))
                continue
            }

            let plan: DockPlan
            do {
                plan = try DockPlanner.makePlan(
                    windowFrame: item.originalFrame,
                    screens: [screen] + screens.filter { $0.id != screen.id },
                    edge: item.edge,
                    exposed: preferences.exposed(for: item.edge),
                    overlapMenuBar: preferences.topOverlapsMenuBar,
                    autoScale: preferences.autoScalesOversized
                )
            } catch {
                removeAndRestore(item, into: &transition)
                transition.notices.append(.windowGone(title: item.title, reason: .screenLost))
                continue
            }

            let updated = makeItem(id: item.id, title: item.title, plan: plan, isExpanded: item.isExpanded)
            guard updated != item else { continue }
            replace(updated)
            transition.itemsChanged = true
            transition.commands.append(
                .move(
                    id: updated.id,
                    frame: updated.targetFrame,
                    resize: updated.windowSize != item.windowSize,
                    animated: false
                )
            )
        }
        return transition
    }

    private mutating func preferencesChanged(_ preferences: DockPreferences) -> DockTransition {
        let wasEnabled = self.preferences.enabled
        self.preferences = preferences

        // 总开关关闭 → 恢复全部停靠窗口（docs/01 §6）。
        if wasEnabled, !preferences.enabled {
            var transition = undockAll()
            transition.notices = transition.notices.filter {
                if case .nothingDocked = $0 { return false }
                return true
            }
            if !transition.commands.contains(.stopHoverPolling) {
                transition.commands.append(.stopHoverPolling)
            }
            return transition
        }
        guard preferences.enabled, !items.isEmpty else {
            return preferences.enabled ? DockTransition() : DockTransition(commands: [.stopHoverPolling])
        }

        // 暴露宽度 / 菜单栏 / 自动缩放变化：按新参数重算所有停靠项。
        var transition = DockTransition()
        for item in items {
            let plan: DockPlan
            do {
                plan = try DockPlanner.makePlan(
                    windowFrame: item.originalFrame,
                    screens: screens,
                    edge: item.edge,
                    exposed: preferences.exposed(for: item.edge),
                    overlapMenuBar: preferences.topOverlapsMenuBar,
                    autoScale: preferences.autoScalesOversized
                )
            } catch {
                removeAndRestore(item, into: &transition)
                transition.notices.append(.windowGone(title: item.title, reason: .screenLost))
                continue
            }
            let updated = makeItem(id: item.id, title: item.title, plan: plan, isExpanded: item.isExpanded)
            guard updated != item else { continue }
            replace(updated)
            transition.itemsChanged = true
            transition.commands.append(
                .move(
                    id: updated.id,
                    frame: updated.targetFrame,
                    resize: updated.windowSize != item.windowSize,
                    animated: false
                )
            )
        }
        return transition
    }

    // MARK: - 内部工具

    private func makeItem(id: UUID, title: String, plan: DockPlan, isExpanded: Bool) -> DockedItem {
        let screen = screens.first { $0.id == plan.screenID }
        let trigger = screen.map {
            TriggerSolver.triggerRect(
                collapsed: plan.collapsedFrame,
                edge: plan.edge,
                screen: $0,
                exposed: preferences.exposed(for: plan.edge),
                extend: preferences.triggerExtend,
                overlapMenuBar: preferences.topOverlapsMenuBar
            )
        } ?? .null
        return DockedItem(
            id: id,
            title: title,
            edge: plan.edge,
            screenID: plan.screenID,
            originalFrame: plan.originalFrame,
            windowSize: plan.windowSize,
            collapsedFrame: plan.collapsedFrame,
            expandedFrame: plan.expandedFrame,
            triggerRect: trigger,
            isExpanded: isExpanded
        )
    }

    private mutating func replace(_ item: DockedItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
    }

    private mutating func removeAndRestore(_ item: DockedItem, into transition: inout DockTransition) {
        let frame = restoreFrame(for: item)
        transition.commands.append(
            .restore(id: item.id, frame: frame, resize: frame.size != item.windowSize)
        )
        items.removeAll { $0.id == item.id }
        transition.itemsChanged = true
        if items.isEmpty {
            transition.commands.append(.stopHoverPolling)
        }
    }

    private mutating func removeWithoutRestore(_ item: DockedItem, into transition: inout DockTransition) {
        transition.commands.append(.forget(id: item.id))
        items.removeAll { $0.id == item.id }
        transition.itemsChanged = true
        if items.isEmpty {
            transition.commands.append(.stopHoverPolling)
        }
    }

    /// 原始位置仍可用就回去；否则落到主屏可见区居中（docs/01 §2.2）。
    private func restoreFrame(for item: DockedItem) -> CGRect {
        if let target = RestorePlanner.target(originalFrame: item.originalFrame, screens: screens) {
            return target
        }
        return RestorePlanner.fallbackRect(size: item.originalFrame.size, screens: screens)
    }
}

private extension DockTransition {
    init(commands: [DockCommand]) {
        self.commands = commands
    }
}