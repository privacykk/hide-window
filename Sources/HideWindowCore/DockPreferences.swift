import CoreGraphics
import Foundation

/// 用户设置的只读快照。键名与取值范围以 `docs/05-preferences-schema.md` 为准。
///
/// 两件事必须在这一层保证，App 层才能"拿到就敢用"：
/// 1. 越界值一律夹取到合法范围（用户手改 plist 也不会让几何出错）；
/// 2. 类型与平台无关（`ModifierMask` 而非 `NSEvent.ModifierFlags`），可被单测覆盖。
public struct DockPreferences: Equatable, Sendable {

    // MARK: - 取值范围

    public static let exposedRange: ClosedRange<CGFloat> = 0...200
    public static let triggerExtendRange: ClosedRange<CGFloat> = 1...20
    /// 动画时长（毫秒）。
    public static let animationDurationRange: ClosedRange<Double> = 0...600
    public static let maxExpandedPerScreenRange: ClosedRange<Int> = 1...3
    /// 指针轮询帧率的可选值。
    public static let pollingFPSOptions: [Int] = [15, 30, 60]
    /// 展开态"离开判定"的额外容差（点）：鼠标要越过窗口边缘这么多才算离开，避免边界抖动。
    public static let hoverSlack: CGFloat = 6

    // MARK: - 字段

    /// 总开关。关闭时恢复所有停靠窗口并停止轮询。
    public let enabled: Bool
    public let exposedLeft: CGFloat
    public let exposedRight: CGFloat
    public let exposedTop: CGFloat
    public let exposedBottom: CGFloat
    /// 触发区向屏幕内侧的额外延伸（点）。
    public let triggerExtend: CGFloat
    /// 上边缘是否允许覆盖菜单栏（B7，默认关）。
    public let topOverlapsMenuBar: Bool
    /// 超大窗口是否自动缩到可见区 95%。
    public let autoScalesOversized: Bool
    /// 动画时长（毫秒），0 表示瞬时。
    public let animationDuration: Double
    /// 同一屏幕允许同时展开的窗口数。
    public let maxExpandedPerScreen: Int
    /// 展开修饰键：非空时必须按住才展开。
    public let expandModifier: ModifierMask
    /// 收起修饰键：非空时必须按住才收起。
    public let collapseModifier: ModifierMask
    public let pollingFPS: Int
    /// 展开时如何把窗口带到最前（`WindowZOrder`）。
    public let revealZOrder: RevealZOrder
    /// 展开时为置顶而激活了目标应用后，收起时是否把键盘焦点还给原来的前台应用。
    public let restoreFocusOnCollapse: Bool
    /// 收起条的浮层策略（`StripOverlay`）：前台应用盖住条带时用本应用的浮层兜底。
    public let stripOverlay: StripOverlayMode
    public let showNotifications: Bool
    /// 尊重 Space（当前仅用于「切 Space 时收起展开态」，见 TODO B6）。
    public let respectSpaces: Bool
    /// 允许跨屏停靠（保留字段，M4 使用）。
    public let allowCrossScreen: Bool

    // MARK: - 初始化（自动夹取）

    public init(
        enabled: Bool = true,
        exposedLeft: CGFloat = 15,
        exposedRight: CGFloat = 15,
        exposedTop: CGFloat = 8,
        exposedBottom: CGFloat = 8,
        triggerExtend: CGFloat = 3,
        topOverlapsMenuBar: Bool = false,
        autoScalesOversized: Bool = false,
        animationDuration: Double = 180,
        maxExpandedPerScreen: Int = 1,
        expandModifier: ModifierMask = [],
        collapseModifier: ModifierMask = [],
        pollingFPS: Int = 60,
        revealZOrder: RevealZOrder = .default,
        restoreFocusOnCollapse: Bool = true,
        stripOverlay: StripOverlayMode = .default,
        showNotifications: Bool = true,
        respectSpaces: Bool = true,
        allowCrossScreen: Bool = false
    ) {
        self.enabled = enabled
        self.exposedLeft = Self.clamp(exposedLeft, to: Self.exposedRange)
        self.exposedRight = Self.clamp(exposedRight, to: Self.exposedRange)
        self.exposedTop = Self.clamp(exposedTop, to: Self.exposedRange)
        self.exposedBottom = Self.clamp(exposedBottom, to: Self.exposedRange)
        self.triggerExtend = Self.clamp(triggerExtend, to: Self.triggerExtendRange)
        self.topOverlapsMenuBar = topOverlapsMenuBar
        self.autoScalesOversized = autoScalesOversized
        self.animationDuration = Self.clamp(animationDuration, to: Self.animationDurationRange)
        self.maxExpandedPerScreen = min(
            max(maxExpandedPerScreen, Self.maxExpandedPerScreenRange.lowerBound),
            Self.maxExpandedPerScreenRange.upperBound
        )
        self.expandModifier = expandModifier.normalized()
        self.collapseModifier = collapseModifier.normalized()
        self.pollingFPS = Self.clampPollingFPS(pollingFPS)
        self.revealZOrder = revealZOrder
        self.restoreFocusOnCollapse = restoreFocusOnCollapse
        self.stripOverlay = stripOverlay
        self.showNotifications = showNotifications
        self.respectSpaces = respectSpaces
        self.allowCrossScreen = allowCrossScreen
    }

    public static let `default` = DockPreferences()

    // MARK: - 派生值

    public func exposed(for edge: Edge) -> CGFloat {
        switch edge {
        case .left: return exposedLeft
        case .right: return exposedRight
        case .top: return exposedTop
        case .bottom: return exposedBottom
        }
    }

    /// 动画时长（秒）。0 表示瞬时。
    public var animationInterval: TimeInterval {
        max(0, animationDuration) / 1000
    }

    /// 指针轮询间隔（秒）。
    public var pollingInterval: TimeInterval {
        1 / Double(max(1, pollingFPS))
    }

    // MARK: - 读取

    /// 从 `UserDefaults` 读取并夹取。
    ///
    /// - Parameter onClamp: 某个键越界时回调 `(键名, 原始值, 采用值)`，由 App 层记日志；
    ///   Domain 层不 import os，避免把日志依赖带进纯逻辑层。
    public static func load(
        from defaults: UserDefaults = .standard,
        onClamp: ((String, Double, Double) -> Void)? = nil
    ) -> DockPreferences {
        func double(_ key: String, fallback: Double) -> Double {
            guard let raw = defaults.object(forKey: key) as? NSNumber else { return fallback }
            let value = raw.doubleValue
            return value.isFinite ? value : fallback
        }

        func bool(_ key: String, fallback: Bool) -> Bool {
            guard let raw = defaults.object(forKey: key) as? NSNumber else { return fallback }
            return raw.boolValue
        }

        func clampedCGFloat(_ key: String, fallback: CGFloat, range: ClosedRange<CGFloat>) -> CGFloat {
            let fallbackValue = Double(fallback)
            let raw = double(key, fallback: fallbackValue)
            let clamped = Double(clamp(CGFloat(raw), to: range))
            if clamped != raw { onClamp?(key, raw, clamped) }
            return CGFloat(clamped)
        }

        func clampedDouble(_ key: String, fallback: Double, range: ClosedRange<Double>) -> Double {
            let raw = double(key, fallback: fallback)
            let clamped = min(max(raw, range.lowerBound), range.upperBound)
            if clamped != raw { onClamp?(key, raw, clamped) }
            return clamped
        }

        func clampedInt(_ key: String, fallback: Int, range: ClosedRange<Int>) -> Int {
            let raw = double(key, fallback: Double(fallback))
            let clamped = min(max(Int(raw.rounded()), range.lowerBound), range.upperBound)
            if Double(clamped) != raw { onClamp?(key, raw, Double(clamped)) }
            return clamped
        }

        let rawRevealZOrder = double(Key.revealZOrder, fallback: Double(RevealZOrder.default.rawValue))
        let revealZOrder = RevealZOrder.clamped(Int(rawRevealZOrder.rounded()))
        if Double(revealZOrder.rawValue) != rawRevealZOrder {
            onClamp?(Key.revealZOrder, rawRevealZOrder, Double(revealZOrder.rawValue))
        }

        let rawStripOverlay = double(Key.stripOverlay, fallback: Double(StripOverlayMode.default.rawValue))
        let stripOverlay = StripOverlayMode.clamped(Int(rawStripOverlay.rounded()))
        if Double(stripOverlay.rawValue) != rawStripOverlay {
            onClamp?(Key.stripOverlay, rawStripOverlay, Double(stripOverlay.rawValue))
        }

        let rawFPS = double(Key.pollingFPS, fallback: 60)
        let fps = clampPollingFPS(Int(rawFPS.rounded()))
        if Double(fps) != rawFPS { onClamp?(Key.pollingFPS, rawFPS, Double(fps)) }

        return DockPreferences(
            enabled: bool(Key.enabled, fallback: true),
            exposedLeft: clampedCGFloat(Key.exposedLeft, fallback: 15, range: exposedRange),
            exposedRight: clampedCGFloat(Key.exposedRight, fallback: 15, range: exposedRange),
            exposedTop: clampedCGFloat(Key.exposedTop, fallback: 8, range: exposedRange),
            exposedBottom: clampedCGFloat(Key.exposedBottom, fallback: 8, range: exposedRange),
            triggerExtend: clampedCGFloat(Key.triggerExtend, fallback: 3, range: triggerExtendRange),
            topOverlapsMenuBar: bool(Key.topOverlapsMenuBar, fallback: false),
            autoScalesOversized: bool(Key.autoScaleOversized, fallback: false),
            animationDuration: clampedDouble(Key.animationDuration, fallback: 180, range: animationDurationRange),
            maxExpandedPerScreen: clampedInt(
                Key.maxExpandedPerScreen,
                fallback: 1,
                range: maxExpandedPerScreenRange
            ),
            expandModifier: ModifierMask(rawValue: Int(double(Key.expandModifier, fallback: 0))),
            collapseModifier: ModifierMask(rawValue: Int(double(Key.collapseModifier, fallback: 0))),
            pollingFPS: fps,
            revealZOrder: revealZOrder,
            restoreFocusOnCollapse: bool(Key.restoreFocusOnCollapse, fallback: true),
            stripOverlay: stripOverlay,
            showNotifications: bool(Key.showNotifications, fallback: true),
            respectSpaces: bool(Key.respectSpaces, fallback: true),
            allowCrossScreen: bool(Key.allowCrossScreen, fallback: false)
        )
    }

    // MARK: - 键名

    public enum Key {
        public static let schemaVersion = "hw.schemaVersion"
        public static let enabled = "hw.enabled"
        public static let launchAtLogin = "hw.launchAtLogin"
        public static let showNotifications = "hw.showNotifications"
        public static let exposedLeft = "hw.exposed.left"
        public static let exposedRight = "hw.exposed.right"
        public static let exposedTop = "hw.exposed.top"
        public static let exposedBottom = "hw.exposed.bottom"
        public static let triggerExtend = "hw.trigger.extend"
        public static let topOverlapsMenuBar = "hw.topOverlapsMenuBar"
        public static let expandModifier = "hw.modifier.expand"
        public static let collapseModifier = "hw.modifier.collapse"
        public static let animationDuration = "hw.animation.duration"
        public static let maxExpandedPerScreen = "hw.maxExpandedPerScreen"
        public static let respectSpaces = "hw.respectSpaces"
        public static let allowCrossScreen = "hw.allowCrossScreen"
        public static let autoScaleOversized = "hw.autoScaleOversized"
        public static let pollingFPS = "hw.polling.fps"
        public static let revealZOrder = "hw.reveal.zOrder"
        public static let restoreFocusOnCollapse = "hw.reveal.restoreFocus"
        public static let stripOverlay = "hw.strip.overlay"
        public static let logLevel = "hw.log.level"
    }

    // MARK: - 夹取工具

    private static func clamp(_ value: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// 帧率只允许 15 / 30 / 60，其他值取最接近的合法值。
    static func clampPollingFPS(_ fps: Int) -> Int {
        pollingFPSOptions.min { lhs, rhs in
            abs(lhs - fps) < abs(rhs - fps)
        } ?? 60
    }
}