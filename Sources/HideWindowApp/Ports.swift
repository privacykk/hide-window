import ApplicationServices
import CoreGraphics
import HideWindowCore

/// 一次窗口快照。几何一律是 Cocoa 全局坐标（左下原点）。
struct WindowSnapshot: Equatable {
    let frame: CGRect
    let title: String
    let isMinimized: Bool
    let isFullScreen: Bool
}

/// 窗口探测结果。
///
/// 区分"窗口没了"和"这次没读到"非常重要：
/// 前者要静默移除停靠记录（B2），后者只是目标应用暂时忙，绝不能当成窗口关闭——
/// 否则一次 0.25s 的 AX 超时就会让窗口停在屏幕外且再也回不来。
enum WindowProbeResult: Equatable {
    /// 读到了窗口状态。
    case alive(WindowSnapshot)
    /// 窗口 / 进程已经不存在。
    case gone
    /// 窗口存在但本次没读到（AX 超时、目标应用忙、权限抖动）。
    case unresponsive
}

/// 句柄失效后重新绑定窗口的结果。
///
/// 只回一个 `AXWindow?` 不够：`nil` 既可能是"窗口真的被关了"，也可能是"锁屏 / 屏幕睡眠 /
/// 应用正在重建窗口 / AX 暂时读不到"。前者要移除记录，后者**绝不能**移除——
/// 否则窗口会被孤零零留在屏幕外，用户看到的就是"停靠的应用怎么划都不出来"。
struct WindowRebindResult {
    /// 重新认出来的句柄；认不出来时为 `nil`。
    let window: AXWindow?
    /// 目标进程已经退出（唯一能确定"窗口不可能再回来"的信号）。
    let appTerminated: Bool
    /// `kAXWindows` 是否读取成功（成功但列表可能为空）。
    let windowListReadable: Bool
    /// 读到的窗口数量（仅 `windowListReadable` 为真时有意义）。
    let windowCount: Int

    static func rebound(_ window: AXWindow) -> WindowRebindResult {
        WindowRebindResult(
            window: window,
            appTerminated: false,
            windowListReadable: true,
            windowCount: 1
        )
    }

    static let appGone = WindowRebindResult(
        window: nil,
        appTerminated: true,
        windowListReadable: false,
        windowCount: 0
    )

    /// AX 连窗口列表都读不到（锁屏、权限抖动、应用卡死）。
    static let unreadable = WindowRebindResult(
        window: nil,
        appTerminated: false,
        windowListReadable: false,
        windowCount: 0
    )

    /// 窗口列表读到了，但里面没有匹配的窗口。
    static func notFound(windowCount: Int) -> WindowRebindResult {
        WindowRebindResult(
            window: nil,
            appTerminated: false,
            windowListReadable: true,
            windowCount: windowCount
        )
    }
}

/// 窗口探测（只读）。
///
/// 实现必须把 AX 调用放到串行队列，并在主线程回调；调用方不做任何线程假设。
protocol WindowProbe: AnyObject {
    /// 前台应用的焦点窗口。前台是本应用时回退到"最近一个外部前台应用"。
    func focusedWindow(_ completion: @escaping (AXWindow?) -> Void)

    /// 读取完整快照（含标题）。停靠时用，需要标题做菜单文案。
    func snapshot(
        of window: AXWindow,
        primaryMaxY: CGFloat,
        _ completion: @escaping (WindowProbeResult) -> Void
    )

    /// 读取轻量状态（不读标题）。对账轮询用：少一次跨进程调用，降低空载开销。
    func state(
        of window: AXWindow,
        primaryMaxY: CGFloat,
        _ completion: @escaping (WindowProbeResult) -> Void
    )

    /// 句柄失效后重新定位同一条窗口。
    ///
    /// `AXUIElement` 会失效：应用重建窗口（Electron / 浏览器刷新、切 Space、休眠唤醒）后，
    /// 原来那条句柄读什么都返回 `invalidUIElement`。旧实现把这种情况当成"窗口已关闭"，
    /// 于是记录被静默删掉、轮询停掉——用户看到的就是"停靠失活，怎么划都不出来"。
    ///
    /// - Parameters:
    ///   - title: 停靠时缓存的窗口标题，用来在应用的多条窗口里认人。
    ///   - expectedFrame: 期望位置（Cocoa 坐标），标题匹配不上时按位置就近匹配。
    /// - Returns: 重新绑定的结果；调用方据 `WindowRebindResult` 区分
    ///   "应用没了 / 暂时读不到 / 窗口确实不在" 三种情况。
    func rebind(
        pid: pid_t,
        title: String,
        expectedFrame: CGRect,
        primaryMaxY: CGFloat,
        _ completion: @escaping (WindowRebindResult) -> Void
    )
}

/// 窗口几何写入（需辅助功能权限）。
protocol WindowMover: AnyObject {
    /// 写入位置（以及可选的尺寸，Cocoa 坐标）。失败时不重试，由调用方提示一次。
    ///
    /// - Parameter resize: 仅在窗口尺寸确实需要改变时为 `true`；
    ///   多数停靠只移动不缩放，跳过尺寸写入可减少对目标应用的干扰。
    func setFrame(
        _ frame: CGRect,
        of window: AXWindow,
        primaryMaxY: CGFloat,
        resize: Bool,
        _ completion: @escaping (AXError) -> Void
    )

    /// 把窗口带到最前（展开时用）。
    ///
    /// - Parameters:
    ///   - activateApp: 是否把目标应用切到前台。公开 API 下这是**跨应用置顶唯一可靠**的方式；
    ///     它会抢走键盘焦点，所以只在窗口确实被别的应用压住时（或用户显式要求时）才为真。
    ///   - focusWindow: 是否把该窗口设为目标应用的主窗口 / 焦点窗口。
    func bringToFront(
        _ window: AXWindow,
        activateApp: Bool,
        focusWindow: Bool,
        _ completion: @escaping (AXError) -> Void
    )
}

/// 屏幕目录快照。
struct ScreenSnapshot {
    /// 全部屏幕的纯数据快照，顺序与系统一致。
    let spaces: [ScreenSpace]
    /// 主屏 `frame.maxY`：AX 与 Cocoa 坐标换算的翻转轴（见 docs/02 §4）。
    let primaryMaxY: CGFloat
}

/// 窗口层级快照（只读）。
///
/// 用 `CGWindowList` 实现：公开 API、**不需要任何权限**（窗口标题才需要屏幕录制权限，
/// 这里只读所属进程与几何）。用途有两个：
/// 1. 判断停靠窗口是否在当前 Space 可见（B6 的近似实现，防止在别的 Space 上凭空展开 / 激活）；
/// 2. 判断展开后的窗口会不会被别的应用挡住（决定要不要把目标应用切到前台）。
protocol WindowLayerProbe: AnyObject {
    /// 窗口列表，顺序为「前 → 后」（与窗口服务器一致），坐标已换算成 Cocoa 全局坐标。
    ///
    /// - Parameters:
    ///   - onScreenOnly: 为真时只返回当前 Space 里可见的窗口。
    ///   - primaryMaxY: 主屏 `frame.maxY`，用于 CG（左上原点）→ Cocoa（左下原点）换算。
    func windows(onScreenOnly: Bool, primaryMaxY: CGFloat) -> [WindowLayerEntry]
}

/// 条带浮层（只写）。
///
/// 前台应用铺满屏幕时，停靠窗口露出的那条边会被盖住——公开 API 无法把别人的窗口提到
/// 前台应用之上，所以由本应用自己画一条浮层兜底（自己的窗口可以设成 `.statusBar` 层级）。
///
/// 主线程绑定：实现方要建 / 改 `NSPanel` 与 `NSAnimationContext`，只能在主线程跑；
/// 调用方（`DockCoordinator`）本身也是 `@MainActor`。因此这里显式标注 `@MainActor`，
/// 让协议要求与实现处于同一个隔离域——否则 Swift 6 会把「非隔离要求由主线程隔离方法
/// 满足」判定为数据竞争（`#ConformanceIsolation`，Swift 6 语言模式下是错误）。
@MainActor
protocol StripPresenter: AnyObject {
    /// 同步浮层集合。实现方负责按 id 复用 / 创建 / 移除面板，并做淡入淡出。
    /// 传空数组等于"全部隐藏"。
    func present(_ plans: [StripOverlayPlan])
}

/// 应用级激活（用于"展开时激活目标应用"与"收起时归还焦点"）。
///
/// 与 `WindowMover.bringToFront` 的区别：这里只关心"哪个应用在前台"，不碰窗口。
/// 归还焦点的目标通常是不属于停靠项的应用，所以单独抽一个端口。
protocol AppActivator: AnyObject {
    /// 当前前台应用的进程号；本应用自己在前台时返回 `nil`。
    func frontmostPID() -> pid_t?

    /// 把指定进程的应用切到前台。
    func activate(pid: pid_t)
}

/// 屏幕目录（只读）。
protocol ScreenCatalog: AnyObject {
    /// 必须在主线程调用。
    func snapshot() -> ScreenSnapshot
}

/// 指针与修饰键来源（轮询式）。
///
/// 用「定时读 `NSEvent.mouseLocation` / `NSEvent.modifierFlags`」代替全局事件监听，
/// 因此**不需要输入监控权限**（docs/03 §1 第 12、13 项）。
protocol PointerSource: AnyObject {
    /// 当前指针位置，Cocoa 全局坐标（主屏左下原点，Y 向上）。
    func pointerLocation() -> CGPoint

    /// 当前按住的修饰键。
    func pressedModifiers() -> ModifierMask
}

/// 辅助功能权限的"只读门"。
///
/// 协调者只关心"现在能不能写窗口"，因此依赖这个最小协议而不是权限管理器本身，
/// 这样状态机能被假实现驱动做回放测试（docs/02 §2.2 的 Ports 思路）。
@MainActor
protocol PermissionGate: AnyObject {
    var isGranted: Bool { get }
}