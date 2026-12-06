import AppKit
import ApplicationServices
import HideWindowCore

/// 辅助功能适配器：全项目唯一读写其他应用窗口的地方。
///
/// 约束（见 docs/02 §6）：
/// - 所有 AX 调用在私有串行队列上执行，避免跨进程调用阻塞主线程；
/// - 每次调用 0.25s 消息超时，超时与失败一律降级；
/// - 每条请求额外挂一个主线程兜底（800ms）：目标应用彻底卡死时也不会让上层永远等；
/// - 回调统一切回主线程，状态只由协调者在主线程改写。
final class AXWindowService: WindowProbe, WindowMover {

    private let queue = DispatchQueue(label: "com.kevin.hidewindow.ax", qos: .userInitiated)

    /// AX 消息超时（秒）。超过即视为窗口无响应。
    private let messagingTimeout: Float = 0.25

    /// 单条请求的兜底超时（秒）：略大于消息超时，覆盖"消息超时本身没生效"的情况。
    private static let requestDeadline: TimeInterval = 0.8

    /// 系统公开属性，但 SDK 未导出常量。
    private static let fullScreenAttribute = "AXFullScreen"

    /// 最近一个非本应用的前台应用。
    ///
    /// 菜单栏路径会先让本应用成为活跃应用，`frontmostApplication` 这时返回自己，
    /// 直接读就拿不到"用户想停靠的那个窗口"。所以额外记住上一个外部前台应用。
    private let lastExternalApp = AppTracker()
    private var activationObserver: NSObjectProtocol?

    init() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastExternalApp.update(front)
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return }
            self?.lastExternalApp.update(app)
        }
    }

    deinit {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
    }

    // MARK: - WindowProbe

    func focusedWindow(_ completion: @escaping (AXWindow?) -> Void) {
        guard let application = targetApplication() else {
            completion(nil)
            return
        }
        let pid = application.processIdentifier
        let token = RequestToken()
        scheduleDeadline(token: token) { completion(nil) }

        queue.async { [messagingTimeout] in
            let window = Self.readFocusedWindow(pid: pid, messagingTimeout: messagingTimeout)
            guard token.claim() else { return }
            DispatchQueue.main.async { completion(window) }
        }
    }

    func snapshot(
        of window: AXWindow,
        primaryMaxY: CGFloat,
        _ completion: @escaping (WindowProbeResult) -> Void
    ) {
        probe(window: window, primaryMaxY: primaryMaxY, includeTitle: true, completion)
    }

    func state(
        of window: AXWindow,
        primaryMaxY: CGFloat,
        _ completion: @escaping (WindowProbeResult) -> Void
    ) {
        probe(window: window, primaryMaxY: primaryMaxY, includeTitle: false, completion)
    }

    func rebind(
        pid: pid_t,
        title: String,
        expectedFrame: CGRect,
        primaryMaxY: CGFloat,
        _ completion: @escaping (WindowRebindResult) -> Void
    ) {
        let token = RequestToken()
        scheduleDeadline(token: token) { completion(.unreadable) }

        queue.async { [messagingTimeout] in
            let result = Self.resolveWindow(
                pid: pid,
                title: title,
                expectedFrame: expectedFrame,
                primaryMaxY: primaryMaxY,
                messagingTimeout: messagingTimeout
            )
            guard token.claim() else { return }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - WindowMover

    func setFrame(
        _ frame: CGRect,
        of window: AXWindow,
        primaryMaxY: CGFloat,
        resize: Bool,
        _ completion: @escaping (AXError) -> Void
    ) {
        let token = RequestToken()
        scheduleDeadline(token: token) { completion(.cannotComplete) }

        queue.async { [messagingTimeout] in
            let result = Self.writeFrame(
                frame,
                to: window,
                primaryMaxY: primaryMaxY,
                resize: resize,
                messagingTimeout: messagingTimeout
            )
            guard token.claim() else { return }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func bringToFront(
        _ window: AXWindow,
        activateApp: Bool,
        focusWindow: Bool,
        _ completion: @escaping (AXError) -> Void
    ) {
        let token = RequestToken()
        scheduleDeadline(token: token) { completion(.cannotComplete) }

        queue.async { [messagingTimeout] in
            let result = Self.raiseWindow(
                window,
                activateApp: activateApp,
                focusWindow: focusWindow,
                messagingTimeout: messagingTimeout
            )
            guard token.claim() else { return }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - 私有：调度

    private func probe(
        window: AXWindow,
        primaryMaxY: CGFloat,
        includeTitle: Bool,
        _ completion: @escaping (WindowProbeResult) -> Void
    ) {
        let token = RequestToken()
        scheduleDeadline(token: token) { completion(.unresponsive) }

        queue.async { [messagingTimeout] in
            let result = Self.readResult(
                of: window,
                primaryMaxY: primaryMaxY,
                includeTitle: includeTitle,
                messagingTimeout: messagingTimeout
            )
            guard token.claim() else { return }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// 主线程兜底：队列被前一条卡死的请求堵住时，最多等 `requestDeadline`。
    private func scheduleDeadline(token: RequestToken, fallback: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.requestDeadline) {
            guard token.claim() else { return }
            Log.ax.error("AX 请求超时，已降级返回")
            fallback()
        }
    }

    /// 前台应用（本应用在前台时退回最近一个外部前台应用）。
    private func targetApplication() -> NSRunningApplication? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ownPID,
           !front.isTerminated {
            return front
        }
        guard let last = lastExternalApp.current, !last.isTerminated else { return nil }
        Log.ax.debug("前台是本应用，回退到最近的前台应用 \(last.localizedName ?? "?", privacy: .public)")
        return last
    }

    // MARK: - 读（串行队列上执行）

    private static func readFocusedWindow(pid: pid_t, messagingTimeout: Float) -> AXWindow? {
        let appElement = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(appElement, messagingTimeout)

        guard let value = copyAttribute(appElement, kAXFocusedWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            Log.ax.debug("取不到 \(pid, privacy: .public) 的焦点窗口")
            return nil
        }

        // 上面的 CFGetTypeID 已确认类型，这里的强制转换是安全的。
        let element = value as! AXUIElement
        _ = AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return AXWindow(element: element, pid: pid)
    }

    private static func readResult(
        of window: AXWindow,
        primaryMaxY: CGFloat,
        includeTitle: Bool,
        messagingTimeout: Float
    ) -> WindowProbeResult {
        _ = AXUIElementSetMessagingTimeout(window.element, messagingTimeout)

        let position: CGPoint?
        let size: CGSize?
        let positionError: AXError

        (position, positionError) = readPointResult(window.element, kAXPositionAttribute)
        if position == nil {
            return classifyFailure(pid: window.pid, error: positionError)
        }
        size = readSize(window.element, kAXSizeAttribute)
        guard let position, let size, size.width > 0, size.height > 0,
              position.x.isFinite, position.y.isFinite
        else {
            Log.ax.error("读取窗口几何失败（尺寸或位置不可用）")
            return .unresponsive
        }

        let axRect = CGRect(origin: position, size: size)
        let cocoaRect = CoordinateConverter.cocoaRect(fromAX: axRect, primaryMaxY: primaryMaxY)

        return .alive(
            WindowSnapshot(
                frame: cocoaRect,
                title: includeTitle ? (readString(window.element, kAXTitleAttribute) ?? "") : "",
                isMinimized: readBool(window.element, kAXMinimizedAttribute),
                isFullScreen: readBool(window.element, fullScreenAttribute)
            )
        )
    }

    /// 失败分类：只有"窗口真的没了"才算 `gone`，其余一律 `unresponsive`（不要误删记录）。
    private static func classifyFailure(pid: pid_t, error: AXError) -> WindowProbeResult {
        if error == .invalidUIElement { return .gone }
        if let app = NSRunningApplication(processIdentifier: pid) {
            return app.isTerminated ? .gone : .unresponsive
        }
        // 查不到进程说明它已经退出了。
        return .gone
    }

    // MARK: - 写（串行队列上执行）

    private static func writeFrame(
        _ cocoaFrame: CGRect,
        to window: AXWindow,
        primaryMaxY: CGFloat,
        resize: Bool,
        messagingTimeout: Float
    ) -> AXError {
        _ = AXUIElementSetMessagingTimeout(window.element, messagingTimeout)

        let axRect = CoordinateConverter.axRect(fromCocoa: cocoaFrame, primaryMaxY: primaryMaxY)
        var size = axRect.size
        var origin = axRect.origin

        // 先尺寸后位置：窗口变小时不会因临时越界被系统夹回。
        if resize {
            if let sizeValue = AXValueCreate(.cgSize, &size) {
                let error = AXUIElementSetAttributeValue(window.element, kAXSizeAttribute as CFString, sizeValue)
                guard error == .success else {
                    Log.ax.error("写窗口尺寸失败：\(error.rawValue, privacy: .public)")
                    return error
                }
            } else {
                Log.ax.error("构造 AXValue(cgSize) 失败")
                return .failure
            }
        }

        if let originValue = AXValueCreate(.cgPoint, &origin) {
            let error = AXUIElementSetAttributeValue(window.element, kAXPositionAttribute as CFString, originValue)
            guard error == .success else {
                Log.ax.error("写窗口位置失败：\(error.rawValue, privacy: .public)")
                return error
            }
        } else {
            Log.ax.error("构造 AXValue(cgPoint) 失败")
            return .failure
        }

        return .success
    }

    /// 把窗口带到最前：激活应用（可选）→ 设为主窗口 / 焦点窗口（可选）→ `AXRaise`。
    ///
    /// 顺序很重要：`AXRaise` 只保证"在本应用里最前"，应用没被激活时跨应用仍然会被压住，
    /// 所以要先激活、再 `AXRaise` 一次，让这条窗口（而不是应用自己的主窗口）留在最上层。
    private static func raiseWindow(
        _ window: AXWindow,
        activateApp: Bool,
        focusWindow: Bool,
        messagingTimeout: Float
    ) -> AXError {
        _ = AXUIElementSetMessagingTimeout(window.element, messagingTimeout)
        let appElement = AXUIElementCreateApplication(window.pid)
        _ = AXUIElementSetMessagingTimeout(appElement, messagingTimeout)

        if activateApp {
            let activationError = AXUIElementSetAttributeValue(
                appElement,
                kAXFrontmostAttribute as CFString,
                kCFBooleanTrue
            )
            if activationError != .success {
                // AXFrontmost 少数应用不认；退回 LaunchServices 激活（只影响前台应用，不改窗口）。
                Log.ax.info("AXFrontmost 失败（\(activationError.rawValue, privacy: .public)），改用应用激活")
                DispatchQueue.main.async {
                    guard let app = NSRunningApplication(processIdentifier: window.pid) else { return }
                    if #available(macOS 14.0, *) {
                        app.activate(options: [.activateAllWindows])
                    } else {
                        app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
                    }
                }
            }
        }

        if focusWindow {
            // 让键盘焦点落在停靠的这条窗口上（失败无所谓，很多应用不允许改 main）。
            _ = AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
            _ = AXUIElementSetAttributeValue(window.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }

        let raiseError = AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        if raiseError != .success {
            Log.ax.debug("AXRaise 失败：\(raiseError.rawValue, privacy: .public)")
        }
        return raiseError
    }

    /// 句柄失效后按「标题 + 位置」在应用里重新认回同一条窗口。
    ///
    /// 返回值刻意区分三种"找不到"：
    /// - 进程退出 → `.appGone`：记录可以安全移除；
    /// - 窗口列表读不到 → `.unreadable`：锁屏 / 睡眠 / 应用卡死，**绝不能**当成窗口关闭；
    /// - 列表读到了但没有匹配 → `.notFound`：由调用方等一段时间再决定。
    private static func resolveWindow(
        pid: pid_t,
        title: String,
        expectedFrame: CGRect,
        primaryMaxY: CGFloat,
        messagingTimeout: Float
    ) -> WindowRebindResult {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            Log.ax.notice("重新绑定失败：进程 \(pid, privacy: .public) 已退出")
            return .appGone
        }

        let appElement = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
        guard let rawWindows = copyAttribute(appElement, kAXWindowsAttribute),
              CFGetTypeID(rawWindows) == CFArrayGetTypeID()
        else {
            Log.ax.notice("重新绑定失败：读不到 \(pid, privacy: .public) 的窗口列表（锁屏/忙碌/权限？）")
            return .unreadable
        }

        let array = rawWindows as! CFArray
        let count = CFArrayGetCount(array)
        var best: (element: AXUIElement, score: CGFloat)?

        for index in 0..<count {
            guard let pointer = CFArrayGetValueAtIndex(array, index) else { continue }
            let element = unsafeBitCast(pointer, to: AXUIElement.self)
            _ = AXUIElementSetMessagingTimeout(element, messagingTimeout)

            guard let position = readPointResult(element, kAXPositionAttribute).0,
                  let size = readSize(element, kAXSizeAttribute),
                  size.width > 0, size.height > 0
            else { continue }

            let frame = CoordinateConverter.cocoaRect(
                fromAX: CGRect(origin: position, size: size),
                primaryMaxY: primaryMaxY
            )
            let windowTitle = readString(element, kAXTitleAttribute) ?? ""
            let distance = max(
                abs(frame.origin.x - expectedFrame.origin.x),
                abs(frame.origin.y - expectedFrame.origin.y)
            )
            let titleMatches = !title.isEmpty && windowTitle == title
            // 标题都不匹配、位置又离得很远：不是同一条窗口。
            guard titleMatches || distance <= WindowZOrder.matchTolerance else { continue }

            // 标题匹配优先，其次位置最近。
            let score = (titleMatches ? 0 : 10_000) + distance
            if best == nil || score < best?.score ?? .greatestFiniteMagnitude {
                best = (element, score)
            }
        }

        guard let best else {
            Log.ax.notice("重新绑定失败：\(pid, privacy: .public) 的 \(count, privacy: .public) 条窗口里没有匹配项")
            return .notFound(windowCount: count)
        }
        Log.ax.notice("已重新绑定窗口句柄（pid \(pid, privacy: .public)，共 \(count, privacy: .public) 条窗口）")
        return .rebound(AXWindow(element: best.element, pid: pid))
    }

    // MARK: - 属性读取工具

    private static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else { return nil }
        return value
    }

    private static func readPointResult(_ element: AXUIElement, _ attribute: String) -> (CGPoint?, AXError) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return (nil, error)
        }
        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return (nil, .failure) }
        return (point, .success)
    }

    private static func readSize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let value = copyAttribute(element, attribute),
              CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }

        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    private static func readString(_ element: AXUIElement, _ attribute: String) -> String? {
        copyAttribute(element, attribute) as? String
    }

    private static func readBool(_ element: AXUIElement, _ attribute: String) -> Bool {
        (copyAttribute(element, attribute) as? NSNumber)?.boolValue ?? false
    }
}

/// 「只完成一次」的请求令牌，避免超时兜底与真实结果重复回调。
private final class RequestToken {
    private let lock = NSLock()
    private var finished = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return false }
        finished = true
        return true
    }
}

/// 线程安全地保存"最近一个外部前台应用"。
private final class AppTracker {
    private let lock = NSLock()
    private var app: NSRunningApplication?

    func update(_ application: NSRunningApplication) {
        lock.lock()
        app = application
        lock.unlock()
    }

    var current: NSRunningApplication? {
        lock.lock()
        defer { lock.unlock() }
        return app
    }
}