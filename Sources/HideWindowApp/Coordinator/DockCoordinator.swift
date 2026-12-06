import AppKit
import ApplicationServices
import HideWindowCore

/// 停靠编排者：把"状态机的命令"翻译成真实的 AX 写入，把系统事件翻译成状态机事件。
///
/// 分工（docs/02 §2.3）：
/// - 判定"该不该展开/收起、恢复到哪里"全部在 `DockStateMachine`（纯逻辑，可单测）；
/// - 这里只做三件事：探测窗口、按命令写窗口、驱动轮询与动画；
/// - 状态只在主线程改（单写者），AX 调用由适配器放到串行队列。
///
/// 五条防御性原则（都来自真机最容易踩的坑）：
/// 1. **"没读到"不等于"窗口没了"**：`.unresponsive` 只跳过本轮；`.gone` 也要先尝试重新绑定句柄，
///    连续认不回来才移除记录；
/// 2. **恢复失败不丢记录**：窗口没成功放回原位就进"待恢复"队列，菜单里可以重试；
/// 3. **动画末帧一定落地**：写入拥塞时把最后一帧挂起，等上一帧回来再补写；
/// 4. **位置被搬走先回写，别急着取消**：唤醒 / 换 Space / 应用自己恢复窗口位置都是"一次性事件"，
///    只有"鼠标在窗口里且在动"连续成立才算用户拖动（docs/01 §2.5）；
/// 5. **展开前先把窗口带到最前**：`AXRaise` 恒发，跨应用被压住时按设置决定要不要激活目标应用
///    （`WindowZOrder` + docs/01 §2.4）。
@MainActor
final class DockCoordinator {

    /// 命令来源，决定要不要给用户弹提示。
    private enum Origin {
        /// 用户主动操作（快捷键 / 菜单）：成功失败都要反馈。
        case user
        /// 悬停轮询：只记日志，不打扰用户。
        case hover
        /// 系统事件（屏幕变化、窗口关闭、退出）：只记日志。
        case system
    }

    /// 恢复失败的窗口：记录留着，等用户或下一次权限恢复时重试。
    private struct FailedRestore {
        let id: UUID
        let handle: AXWindow
        let title: String
        let frame: CGRect
        let resize: Bool
        var attempts: Int
    }

    // MARK: - 依赖

    private let probe: WindowProbe
    private let mover: WindowMover
    private let layerProbe: WindowLayerProbe
    private let stripPresenter: StripPresenter
    private let activator: AppActivator
    private let screens: ScreenCatalog
    private let pointer: PointerSource
    private let permission: PermissionGate

    // MARK: - 状态

    private var machine: DockStateMachine
    /// 停靠项 id → AX 窗口句柄。
    private var handles: [UUID: AXWindow] = [:]
    /// 最近一次成功写入的位置：动画被打断时从这里续接，避免跳变。
    private var writtenFrames: [UUID: CGRect] = [:]
    /// 最近一次"已下发"的目标矩形（写入是异步的，先记下来当动画起点）。
    private var requestedFrames: [UUID: CGRect] = [:]
    /// 动画帧写入中：上一帧没写完就跳过本帧，避免 AX 队列堆积。
    private var inFlightFrames: Set<UUID> = []
    /// 被拥塞跳过的动画帧：上一帧写完后补写，保证最后一帧不丢。
    private var pendingAnimationFrames: [UUID: AnimationDriver.Frame] = [:]
    /// 位置被外部搬走后的回写次数：先自愈，回写多次还不行才取消停靠。
    ///
    /// 旧实现是"连续 3 次位置不对就取消停靠"，那会让休眠唤醒 / 应用自己恢复窗口位置这类
    /// 一次性事件把停靠记录整个删掉——用户看到的就是"条带消失、怎么划都不出来"。
    private var reassertCounts: [UUID: Int] = [:]
    /// 连续读不到句柄的次数：句柄失效先尝试重新绑定，多次失败才认定窗口没了。
    private var goneCounts: [UUID: Int] = [:]
    /// 疑似用户拖动的次数：单拍不可信（AX 回读可能滞后），连续两拍才取消停靠。
    private var suspectedDragCounts: [UUID: Int] = [:]
    /// 连续读不到窗口的次数（目标应用忙，不是窗口没了）。
    private var unresponsiveCounts: [UUID: Int] = [:]
    /// 明确在别的 Space / 被隐藏的停靠项（不参与触发，展开态直接收起）。
    private var offscreenIDs: Set<UUID> = []
    /// 上次对账确认"条带被别的应用盖住"的矩形：条带浮层照着它画（doc/01 §2.4）。
    private var occludedStripRects: [UUID: CGRect] = [:]
    /// 为置顶而激活目标应用之前的前台进程：收起时把键盘焦点还回去。
    private var focusRestoreTargets: [UUID: pid_t] = [:]
    /// 每条停靠项上一次被**真正探测过**时的指针位置。
    ///
    /// 必须按项记：动画进行中的那一拍会跳过探测，如果用全局指针采样，
    /// 指针位移就被那一拍"吃掉"了，紧接着的一次探测会误以为鼠标没动。
    private var lastProbePointers: [UUID: CGPoint] = [:]
    /// 轮询期间禁止 App Nap 的令牌：菜单栏应用长时间无窗口时会被系统降频，轮询跟着停摆。
    private var pollActivity: NSObjectProtocol?
    /// 正在停靠中的窗口（防止连按快捷键产生重复记录）。
    private var pendingDocks: Set<AXWindow> = []
    /// 已经提示过"该窗口不支持停靠"的进程（B15：只提示一次）。
    private var warnedPIDs: Set<pid_t> = []
    /// 已经告警过的越界设置键，避免每次读设置都刷日志。
    private var warnedPreferenceKeys: Set<String> = []
    /// 恢复失败的窗口。
    private var failedRestores: [FailedRestore] = []
    /// 停靠窗口的标题缓存：状态机移除记录后（恢复阶段）仍需要窗口名做日志/菜单文案。
    private var titleCache: [UUID: String] = [:]
    /// 上一次的指针状态：没动就不做悬停判定（省电）。
    private var lastPointer: CGPoint?
    private var lastModifiers: ModifierMask = []
    /// 屏幕是否在睡眠。
    private var displayIsAsleep = false
    /// 会话是否锁屏（或已切到登录窗口 / 快速用户切换）。
    ///
    /// 锁屏期间系统会拒绝跨应用读写窗口（实测：`AXUIElement` 读窗口列表返回空数组），
    /// 这不是"窗口关闭"。这段时间必须暂停探测、保留全部停靠记录，解锁后再统一回写。
    private var sessionIsLocked = false
    /// 系统处于"不该碰窗口"的状态：锁屏、屏幕睡眠、或会话非活动。
    private var isSystemInactive: Bool { displayIsAsleep || sessionIsLocked }

    /// 位置被外部搬走时最多回写几次（每次对账 0.5s，约 3 秒）；超过就认定"搬不回去了"。
    private static let maxReasserts = 6

    /// 窗口列表可读、但连续这么多拍（0.5s/拍，约 10s）都认不回来才认定窗口被关掉。
    private static let staleRemovalAttempts = 20

    /// 窗口列表为空、且窗口服务器里也没有该应用的窗口：再等约 5s 才移除记录。
    private static let emptyListRemovalAttempts = 10

    private let animations = AnimationDriver()
    private let hoverLoop = HoverLoop()
    private var reconcileTimer: Timer?
    private var primaryMaxY: CGFloat = 0

    /// 退出前恢复的收尾。
    private var quitCompletion: (() -> Void)?
    private var quitWatchdog: Timer?
    private var pendingRestores = 0

    // MARK: - 对外回调

    /// 停靠项集合变化（刷新菜单栏）。
    var onChange: (() -> Void)?
    /// 需要给用户的轻提示（文案，是否错误）。
    var onFeedback: ((String, Bool) -> Void)?

    /// 菜单打开期间暂停悬停判定（B12：菜单里的操作不应触发展开/收起）。
    var isHoverSuspended = false

    // MARK: - 生命周期

    init(
        probe: WindowProbe,
        mover: WindowMover,
        layerProbe: WindowLayerProbe,
        stripPresenter: StripPresenter,
        activator: AppActivator,
        screens: ScreenCatalog,
        pointer: PointerSource,
        permission: PermissionGate,
        preferences: DockPreferences
    ) {
        self.probe = probe
        self.mover = mover
        self.layerProbe = layerProbe
        self.stripPresenter = stripPresenter
        self.activator = activator
        self.screens = screens
        self.pointer = pointer
        self.permission = permission
        self.machine = DockStateMachine(preferences: preferences)
        hoverLoop.onTick = { [weak self] now in
            self?.tick(now: now)
        }
    }

    /// 应用启动后调用一次：缓存屏幕信息，避免每帧都去问系统。
    func systemDidStart() {
        let snapshot = screens.snapshot()
        primaryMaxY = snapshot.primaryMaxY
        machine.handle(.screensChanged(snapshot.spaces))
    }

    // MARK: - 对外状态

    var dockedCount: Int { machine.dockedCount }
    var dockedItems: [DockedItem] { machine.sortedItems }
    var isEnabled: Bool { machine.preferences.enabled }
    var showsNotifications: Bool { machine.preferences.showNotifications }
    var isHoverPolling: Bool { hoverLoop.isRunning }
    var failedRestoreCount: Int { failedRestores.count }

    // MARK: - 指令（快捷键 / 菜单）

    func dockFocusedWindow(to edge: Edge) {
        guard preflight() else { return }

        probe.focusedWindow { [weak self] window in
            guard let self else { return }
            guard let window else {
                self.feedback("没有可停靠的前台窗口", isError: true)
                return
            }
            guard !self.pendingDocks.contains(window) else {
                Log.dock.debug("该窗口已有一条停靠指令在执行，忽略本次")
                return
            }
            self.pendingDocks.insert(window)
            self.dock(window: window, to: edge)
        }
    }

    func undockFocusedWindow() {
        guard preflight() else { return }

        probe.focusedWindow { [weak self] window in
            guard let self else { return }
            guard let window else {
                self.feedback("没有可操作的前台窗口", isError: true)
                return
            }
            guard let id = self.existingID(for: window) else {
                self.feedback("前台窗口没有停靠")
                return
            }
            self.apply(self.machine.handle(.undock(id: id)), origin: .user)
        }
    }

    func undock(id: UUID) {
        guard machine.item(id: id) != nil else {
            feedback("该窗口已不在停靠列表中")
            return
        }
        apply(machine.handle(.undock(id: id)), origin: .user)
    }

    /// 取消全部停靠。`announce` 为假时不弹提示（退出路径用）。
    func undockAll(completion: (() -> Void)? = nil, announce: Bool = true) {
        animations.cancelAll()
        quitCompletion = completion
        let transition = machine.handle(.undockAll)
        apply(transition, origin: announce ? .user : .system)
        finishQuitIfNeeded()
    }

    /// 重试恢复失败的窗口（菜单里的「重试恢复」）。
    func retryFailedRestores() {
        guard !failedRestores.isEmpty else {
            feedback("没有需要恢复的窗口")
            return
        }
        let pending = failedRestores
        failedRestores.removeAll()
        for entry in pending {
            attemptRestore(entry)
        }
        onChange?()
        finishQuitIfNeeded()
    }

    /// 权限丢失 / 总开关关闭时调用：尽量把窗口放回原位，然后清空记录。
    func dropAllRecords(reason: String) {
        guard machine.dockedCount > 0 else {
            onChange?()
            return
        }
        Log.dock.info("清空停靠记录：\(reason, privacy: .public)")
        animations.cancelAll()
        apply(machine.handle(.permissionLost), origin: .system)
    }

    // MARK: - 系统事件

    func screenParametersChanged() {
        let snapshot = screens.snapshot()
        primaryMaxY = snapshot.primaryMaxY
        animations.cancelAll()
        apply(machine.handle(.screensChanged(snapshot.spaces)), origin: .system)
    }

    func activeSpaceChanged() {
        // 切 Space 后不属于当前空间的窗口必须立刻收起（B5），并刷新可见性缓存，
        // 免得鼠标在新 Space 的边缘"凭空"展开另一个 Space 的窗口。
        apply(machine.handle(.spaceChanged), origin: .system)
        refreshWindowLayerState()
    }

    /// 锁屏 / 屏幕睡眠：暂停一切窗口探测与写入，但**保留全部停靠记录**。
    ///
    /// 用户报告：锁屏很久后解锁，停靠的窗口怎么划都不出来。实测复现到根因——
    /// 锁屏后 AX 读窗口列表返回空数组 / 句柄失效，旧逻辑连续 3 拍（1.5s）认不回来就当成
    /// "窗口关闭"删了记录；记录一删，窗口还留在屏幕外的收起位置，再也没有东西能把它拉回来。
    func systemDidEnterInactive(reason: String) {
        guard machine.dockedCount > 0 else { return }
        Log.dock.notice("系统进入非活动状态（\(reason, privacy: .public)）：暂停探测，保留 \(self.machine.dockedCount, privacy: .public) 条停靠记录")
        animations.cancelAll()
        // 只改状态、不写窗口：锁屏 / 睡眠期间跨应用写入会被系统拒绝（kAXErrorInvalidUIElement）。
        apply(machine.handle(.spaceChanged), origin: .system)
        stripPresenter.present([])
    }

    /// 屏幕睡眠结束（可能仍处于锁屏，等 `sessionDidUnlock` 再恢复）。
    func displayDidSleep() {
        let wasInactive = isSystemInactive
        displayIsAsleep = true
        if !wasInactive { systemDidEnterInactive(reason: "屏幕睡眠") }
    }

    func displayDidWake() {
        displayIsAsleep = false
        resumeIfSystemActive(reason: "屏幕唤醒")
    }

    func sessionDidLock() {
        let wasInactive = isSystemInactive
        sessionIsLocked = true
        if !wasInactive { systemDidEnterInactive(reason: "锁屏") }
    }

    func sessionDidUnlock() {
        sessionIsLocked = false
        resumeIfSystemActive(reason: "解锁")
    }

    /// 系统睡眠唤醒：屏幕/会话的锁状态不一定变了，所以只清"屏幕睡眠"，由 `resumeIfSystemActive` 判断。
    ///
    /// 这里**不要求**先收到过 `didSleep`：应用刚启动、通知丢失、或只收到唤醒通知时也要把窗口按回去。
    func systemDidSuspendOrWake() {
        displayIsAsleep = false
        resumeIfSystemActive(reason: "系统唤醒")
    }

    /// 只有确认系统已经可用（既没锁屏、也没在屏幕睡眠）时才恢复：回写位置、刷新可见性、拉起轮询。
    private func resumeIfSystemActive(reason: String) {
        guard !isSystemInactive else { return }
        guard machine.dockedCount > 0 else { return }
        Log.dock.notice("系统恢复活动（\(reason, privacy: .public)）：重新回写 \(self.machine.dockedCount, privacy: .public) 条停靠记录")
        reassertAllFrames(reason: reason)
        refreshWindowLayerState()
        if !hoverLoop.isRunning {
            hoverLoop.start(fps: machine.preferences.pollingFPS)
        }
        if reconcileTimer == nil {
            startReconcile()
        }
    }

    func reloadPreferences() {
        let preferences = DockPreferences.load { [weak self] key, raw, clamped in
            guard let self else { return }
            // 越界只提示一次（docs/05：记录一次警告，不写回）。
            guard self.warnedPreferenceKeys.insert(key).inserted else { return }
            Log.settings.error("设置 \(key, privacy: .public) = \(raw) 越界，按 \(clamped) 使用")
        }
        hoverLoop.updateFPS(preferences.pollingFPS)
        apply(machine.handle(.preferencesChanged(preferences)), origin: .system)
    }

    /// 菜单里的「启用停靠」开关。
    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: DockPreferences.Key.enabled)
        reloadPreferences()
    }

    // MARK: - 停靠实现

    private func dock(window: AXWindow, to edge: Edge) {
        let snapshot = screens.snapshot()
        primaryMaxY = snapshot.primaryMaxY

        probe.snapshot(of: window, primaryMaxY: snapshot.primaryMaxY) { [weak self] result in
            guard let self else { return }
            self.pendingDocks.remove(window)

            switch result {
            case .gone:
                self.feedback("该窗口已经关闭", isError: true)
                return
            case .unresponsive:
                self.feedback("目标窗口暂时无响应，请稍后重试", isError: true)
                return
            case .alive(let info):
                guard !info.isMinimized else {
                    self.feedback("最小化的窗口不能停靠，请先恢复窗口", isError: true)
                    return
                }
                guard !info.isFullScreen else {
                    self.feedback("全屏窗口不能停靠，请先退出全屏", isError: true)
                    return
                }
                self.performDock(window: window, info: info, edge: edge, spaces: snapshot.spaces)
            }
        }
    }

    private func performDock(
        window: AXWindow,
        info: WindowSnapshot,
        edge: Edge,
        spaces: [ScreenSpace]
    ) {
        let id = existingID(for: window) ?? UUID()
        handles[id] = window
        let title = info.title.isEmpty ? "未命名窗口" : info.title
        let transition = machine.handle(
            .dock(id: id, windowFrame: info.frame, title: title, edge: edge, screens: spaces)
        )
        apply(transition, origin: .user)

        if let item = machine.item(id: id) {
            titleCache[id] = item.title
        } else {
            // 停靠失败（离屏 / 无屏幕 / 尺寸异常）时不要把句柄留在表里。
            handles[id] = nil
            writtenFrames[id] = nil
            requestedFrames[id] = nil
        }
    }

    // MARK: - 命令执行

    private func apply(_ transition: DockTransition, origin: Origin) {
        for command in transition.commands {
            execute(command, origin: origin)
        }
        for notice in transition.notices {
            handle(notice, origin: origin)
        }
        if transition.itemsChanged {
            onChange?()
        }
        if !transition.isEmpty {
            // 停靠项 / 展开态变了：条带的显隐要立刻跟上（展开时浮层必须让位）。
            syncStripOverlays()
        }
    }

    private func execute(_ command: DockCommand, origin: Origin) {
        switch command {
        case let .move(id, frame, resize, animated):
            guard let handle = handles[id] else {
                Log.dock.error("找不到窗口句柄，跳过移动")
                return
            }
            // 锁屏 / 睡眠期间系统拒绝跨应用写窗口（kAXErrorInvalidUIElement）。
            // 只改状态机，不写窗口，也不覆盖 requestedFrames（避免把"没写成功"当成基线）；
            // 解锁后 resumeIfSystemActive → reassertAllFrames 会把窗口按回目标位置。
            guard !isSystemInactive else {
                Log.dock.debug("系统非活动，暂缓写入窗口位置")
                return
            }
            if animated, machine.preferences.animationInterval > 0 {
                let from = writtenFrames[id]
                    ?? animations.currentFrame(id: id)
                    ?? requestedFrames[id]
                    ?? frame
                animations.start(
                    id: id,
                    from: from,
                    to: frame,
                    resize: resize,
                    duration: machine.preferences.animationInterval,
                    now: ProcessInfo.processInfo.systemUptime
                )
            } else {
                animations.cancel(id: id)
                write(id: id, handle: handle, frame: frame, resize: resize)
            }

            // 展开 → 收起：把键盘焦点还给"展开时被我们顶掉"的应用。
            // 只在**鼠标离开触发的收起**时还：切 Space / 唤醒 / 停用的收起不该改前台应用
            // （那样会把用户带到另一个 Space 去）。
            if origin == .hover,
               let item = machine.item(id: id), !item.isExpanded, frame == item.collapsedFrame {
                restoreFocusIfNeeded(id: id)
            }

        case let .raise(id):
            bringToFront(id: id)

        case let .restore(id, frame, resize):
            animations.cancel(id: id)
            guard let handle = handles.removeValue(forKey: id) else {
                writtenFrames[id] = nil
                requestedFrames[id] = nil
                forgetBookkeeping(id: id)
                return
            }
            let title = titleCache[id] ?? "未命名窗口"
            writtenFrames[id] = nil
            requestedFrames[id] = nil
            forgetBookkeeping(id: id)
            attemptRestore(
                FailedRestore(id: id, handle: handle, title: title, frame: frame, resize: resize, attempts: 0)
            )

        case let .forget(id):
            animations.cancel(id: id)
            handles[id] = nil
            writtenFrames[id] = nil
            requestedFrames[id] = nil
            forgetBookkeeping(id: id)
            titleCache[id] = nil

        case .startHoverPolling:
            startPolling()

        case .stopHoverPolling:
            stopPolling()
        }
    }

    /// 写一次窗口位置（非动画帧，不做节流）。
    private func write(
        id: UUID,
        handle: AXWindow,
        frame: CGRect,
        resize: Bool,
        completion: ((AXError) -> Void)? = nil
    ) {
        requestedFrames[id] = frame
        mover.setFrame(frame, of: handle, primaryMaxY: primaryMaxY, resize: resize) { [weak self] error in
            guard let self else { return }
            if error == .success {
                self.writtenFrames[id] = frame
            } else {
                self.reportWriteFailure(pid: handle.pid, error: error)
            }
            completion?(error)
        }
    }

    /// 尝试恢复一个窗口；失败就进"待恢复"队列，不丢记录。
    ///
    /// - Parameter isRetry: 内部立即重试时为真（不重复占用退出等待计数）。
    private func attemptRestore(_ entry: FailedRestore, isRetry: Bool = false) {
        var entry = entry
        entry.attempts += 1
        if !isRetry {
            pendingRestores += 1
        }

        mover.setFrame(entry.frame, of: entry.handle, primaryMaxY: primaryMaxY, resize: entry.resize) {
            [weak self] error in
            guard let self else { return }

            if error == .success {
                self.failedRestores.removeAll { $0.id == entry.id }
                self.titleCache[entry.id] = nil
                self.settleRestore(isRetry: isRetry)
                return
            }

            if entry.attempts < 2 {
                // 立刻重试一次：多数失败是目标应用瞬时忙。
                self.attemptRestore(entry, isRetry: true)
                return
            }

            self.reportWriteFailure(pid: entry.handle.pid, error: error)
            if !self.failedRestores.contains(where: { $0.id == entry.id }) {
                self.failedRestores.append(entry)
            }
            Log.dock.error("恢复窗口「\(entry.title, privacy: .public)」失败，已加入待恢复列表")
            self.onChange?()
            self.settleRestore(isRetry: isRetry)
        }
    }

    private func settleRestore(isRetry: Bool) {
        guard !isRetry else { return }
        pendingRestores = max(0, pendingRestores - 1)
        finishQuitIfNeeded()
    }

    private func writeAnimationFrame(id: UUID, handle: AXWindow, frame: CGRect, resize: Bool) {
        guard !inFlightFrames.contains(id) else {
            // 上一帧还没写完：挂起本帧，等它回来再补，避免动画末帧永远不落地。
            pendingAnimationFrames[id] = AnimationDriver.Frame(id: id, rect: frame, resize: resize)
            return
        }
        inFlightFrames.insert(id)
        pendingAnimationFrames[id] = nil
        requestedFrames[id] = frame

        mover.setFrame(frame, of: handle, primaryMaxY: primaryMaxY, resize: resize) { [weak self] error in
            guard let self else { return }
            self.inFlightFrames.remove(id)
            if error == .success {
                self.writtenFrames[id] = frame
            } else {
                self.reportWriteFailure(pid: handle.pid, error: error)
            }
            if let pending = self.pendingAnimationFrames.removeValue(forKey: id) {
                self.writeAnimationFrame(id: id, handle: handle, frame: pending.rect, resize: pending.resize)
            }
        }
    }

    // MARK: - 轮询

    private func startPolling() {
        hoverLoop.start(fps: machine.preferences.pollingFPS)
        startReconcile()
        beginPollingActivity()
        // 刚停靠时先算一次可见性，第一下悬停就能正确判断"是不是在别的 Space"。
        refreshWindowLayerState()
    }

    private func stopPolling() {
        hoverLoop.stop()
        reconcileTimer?.invalidate()
        reconcileTimer = nil
        animations.cancelAll()
        inFlightFrames.removeAll()
        pendingAnimationFrames.removeAll()
        reassertCounts.removeAll()
        suspectedDragCounts.removeAll()
        goneCounts.removeAll()
        unresponsiveCounts.removeAll()
        offscreenIDs.removeAll()
        lastProbePointers.removeAll()
        lastPointer = nil
        endPollingActivity()
        occludedStripRects.removeAll()
        focusRestoreTargets.removeAll()
        stripPresenter.present([])
    }

    /// 轮询期间禁止 App Nap。
    ///
    /// 菜单栏应用（`.accessory`）长时间没有可见窗口时会被系统判成"后台空闲"而降频 / 挂起定时器，
    /// 表现就是"放一段时间后鼠标怎么划都不展开"。`userInitiatedAllowingIdleSystemSleep`
    /// 只关掉 App Nap，不阻止闲置休眠，所以不会影响合盖 / 系统睡眠。
    private func beginPollingActivity() {
        guard pollActivity == nil else { return }
        pollActivity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "停靠窗口的悬停轮询需要稳定节拍"
        )
    }

    private func endPollingActivity() {
        guard let pollActivity else { return }
        ProcessInfo.processInfo.endActivity(pollActivity)
        self.pollActivity = nil
    }

    /// 每帧：先推进动画，再做一次悬停判定。
    private func tick(now: TimeInterval) {
        // 锁屏 / 屏幕睡眠期间不探测指针，也不碰窗口；解锁后由 resumeIfSystemActive 统一恢复。
        guard !isSystemInactive else { return }
        let wasAnimating = animations.isAnimating
        for frame in animations.tick(now: now) {
            guard let handle = handles[frame.id] else { continue }
            writeAnimationFrame(id: frame.id, handle: handle, frame: frame.rect, resize: frame.resize)
        }
        // 收起动画刚结束：立刻把条带浮层放回去（不等下一次对账）。
        if wasAnimating, !animations.isAnimating {
            syncStripOverlays()
        }

        guard !isHoverSuspended,
              machine.dockedCount > 0,
              machine.preferences.enabled,
              permission.isGranted
        else { return }

        let point = pointer.pointerLocation()
        let modifiers = pointer.pressedModifiers()

        // 指针与修饰键都没变、也没有动画在跑：悬停状态不可能变化，直接跳过（省电）。
        if !animations.isAnimating,
           let lastPointer,
           lastPointer == point,
           lastModifiers == modifiers {
            return
        }
        lastPointer = point
        lastModifiers = modifiers

        let transition = machine.handle(
            .pointerTick(pointer: point, modifiers: modifiers, offscreen: offscreenIDs)
        )
        apply(transition, origin: .hover)
    }

    // MARK: - 对账（窗口关闭 / 最小化 / 全屏 / 被拖动 / 屏幕变化）

    private func startReconcile() {
        guard reconcileTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.reconcile()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        reconcileTimer = timer
    }

    private func reconcile() {
        guard machine.dockedCount > 0 else {
            stopPolling()
            return
        }
        // 锁屏 / 睡眠期间 AX 读不到别的应用的窗口（实测 kAXWindows 返回空数组）。
        // 这段时间不做任何探测，更不能据此删记录；解锁后 resumeIfSystemActive 会回写并恢复轮询。
        guard !isSystemInactive else { return }
        guard permission.isGranted else { return }

        // 保险：悬停轮询的定时器如果被系统 / 别的原因弄停了，这里把它重新拉起来。
        // 表现上"鼠标怎么划都不展开"就可能是它停了，而对账是同一个 runloop 上的另一个定时器，
        // 只要对账还活着就能自愈。
        if !hoverLoop.isRunning {
            Log.dock.notice("悬停轮询意外停止，重新启动")
            hoverLoop.start(fps: machine.preferences.pollingFPS)
        }

        let snapshot = screens.snapshot()
        primaryMaxY = snapshot.primaryMaxY
        if snapshot.spaces != machine.screens {
            animations.cancelAll()
            apply(machine.handle(.screensChanged(snapshot.spaces)), origin: .system)
        }

        refreshWindowLayerState()

        // 指针位移用来区分"用户在拖窗口"和"窗口被外部搬走"；按项记录，跳过探测的那一拍不消耗位移。
        let pointerNow = pointer.pointerLocation()

        for item in machine.items {
            guard let handle = handles[item.id], !animations.isAnimating(id: item.id) else { continue }

            let previousPointer = lastProbePointers[item.id]
            lastProbePointers[item.id] = pointerNow
            let pointerDelta = previousPointer.map {
                CGSize(width: pointerNow.x - $0.x, height: pointerNow.y - $0.y)
            } ?? .zero

            probe.state(of: handle, primaryMaxY: snapshot.primaryMaxY) { [weak self] result in
                guard let self, let current = self.machine.item(id: item.id) else { return }

                switch result {
                case .gone:
                    self.handleStaleWindow(item: current, handle: handle)

                case .unresponsive:
                    let count = (self.unresponsiveCounts[item.id] ?? 0) + 1
                    self.unresponsiveCounts[item.id] = count
                    if count == 4 {
                        Log.dock.info("窗口「\(item.title, privacy: .public)」连续无响应，本轮跳过")
                    }

                case .alive(let windowSnapshot):
                    self.unresponsiveCounts[item.id] = 0
                    self.goneCounts[item.id] = 0
                    if windowSnapshot.isMinimized {
                        self.apply(self.machine.handle(.windowMinimized(id: item.id)), origin: .system)
                        return
                    }
                    if windowSnapshot.isFullScreen {
                        self.apply(self.machine.handle(.windowFullScreen(id: item.id)), origin: .system)
                        return
                    }
                    if self.hasDrifted(item: current, actual: windowSnapshot.frame) {
                        self.handleDrift(
                            item: current,
                            handle: handle,
                            actual: windowSnapshot.frame,
                            pointer: pointerNow,
                            pointerDelta: pointerDelta,
                            spaces: snapshot.spaces
                        )
                    } else {
                        self.reassertCounts[item.id] = 0
                    }
                }
            }
        }
    }

    // MARK: - 自愈（句柄失效 / 位置被外部搬走）

    /// 句柄读不到了：先判断应用是不是真的退出了，再尝试重新认回同一条窗口。
    ///
    /// 这里是"锁屏后停靠失活"的根因所在：旧逻辑只要连续 3 拍（1.5s）认不回来就当成窗口关闭、
    /// 把记录删掉。但锁屏 / 睡眠期间 AX 读窗口列表会返回空数组——窗口明明还在，只是看不见。
    /// 记录一删，窗口就永远留在屏幕外的收起位置。现在的规则：
    /// - 应用退出 → 可以移除（唯一确定的"回不来"）；
    /// - 系统非活动 / 窗口列表读不到 / 列表为空但窗口服务器里还有窗口 → 保留，一直重试；
    /// - 列表可读且确实没有我们的窗口 → 等约 10s 再移除（期间可能是应用在重建窗口）。
    private func handleStaleWindow(item: DockedItem, handle: AXWindow) {
        let id = item.id
        let attempts = (goneCounts[id] ?? 0) + 1
        goneCounts[id] = attempts

        let title = titleCache[id] ?? item.title
        let expected = writtenFrames[id] ?? item.targetFrame
        probe.rebind(pid: handle.pid, title: title, expectedFrame: expected, primaryMaxY: primaryMaxY) {
            [weak self] result in
            guard let self, let current = self.machine.item(id: id) else { return }

            if let rebound = result.window {
                Log.dock.notice("窗口「\(current.title, privacy: .public)」句柄失效，已重新绑定（第 \(attempts, privacy: .public) 次尝试）")
                self.handles[id] = rebound
                self.goneCounts[id] = 0
                self.reassertCounts[id] = 0
                self.write(id: id, handle: rebound, frame: current.targetFrame, resize: current.didResize)
                self.refreshWindowLayerState()
                return
            }

            if result.appTerminated {
                Log.dock.notice("目标应用已退出，移除停靠记录「\(current.title, privacy: .public)」")
                self.apply(self.machine.handle(.windowClosed(id: id)), origin: .system)
                return
            }

            // 锁屏 / 睡眠 / 读不到窗口列表：不是窗口关闭，保留记录等系统恢复。
            let screenLocked = self.isScreenLockedNow
            if self.isSystemInactive || screenLocked || !result.windowListReadable {
                self.logStaleRetry(
                    title: current.title,
                    attempts: attempts,
                    detail: self.isSystemInactive
                        ? "系统非活动"
                        : (screenLocked ? "系统报告已锁屏" : "窗口列表读不到")
                )
                return
            }

            if result.windowCount == 0 {
                // AX 列表为空，但窗口服务器里还有该应用的窗口：多半是 AX 暂时没列出来。
                if self.hasAnyWindowFromWindowServer(pid: handle.pid) {
                    self.logStaleRetry(title: current.title, attempts: attempts, detail: "AX 列表为空但窗口仍存在")
                    return
                }
                guard attempts >= Self.emptyListRemovalAttempts else { return }
                Log.dock.notice("应用仍在运行但已没有窗口（等了 \(attempts, privacy: .public) 拍），移除停靠记录「\(current.title, privacy: .public)」")
                self.apply(self.machine.handle(.windowClosed(id: id)), origin: .system)
                return
            }

            // 窗口列表可读、里面也有窗口，但就是没有我们这条：给应用重建窗口留足时间。
            guard attempts >= Self.staleRemovalAttempts else {
                self.logStaleRetry(title: current.title, attempts: attempts, detail: "列表里有 \(result.windowCount) 条窗口但没有匹配项")
                return
            }
            Log.dock.notice("连续 \(attempts, privacy: .public) 次认不回来（窗口列表可读，共 \(result.windowCount, privacy: .public) 条），移除停靠记录「\(current.title, privacy: .public)」")
            self.apply(self.machine.handle(.windowClosed(id: id)), origin: .system)
        }
    }

    /// 窗口服务器（`CGWindowList`）里是否还有该应用的普通窗口。
    ///
    /// 用来区分"AX 暂时列不出来"和"窗口真的没了"：只要窗口服务器里还在，就绝不能删记录。
    private func hasAnyWindowFromWindowServer(pid: pid_t) -> Bool {
        layerProbe.windows(onScreenOnly: false, primaryMaxY: primaryMaxY)
            .contains { $0.owner == Int32(pid) }
    }

    /// 直接问系统"现在是否锁屏"（公开 API）。
    ///
    /// 锁屏通知万一丢失，这里还有一道兜底：锁屏期间 AX 读不到窗口是正常现象，
    /// 绝不能因为读不到就删记录。解锁状态下这个键不存在，返回 `false`。
    private var isScreenLockedNow: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
    }

    /// 认不回来时的日志：第 1 次和之后每 20 拍（约 10s）记一条，避免刷屏但又能从统一日志里追溯。
    private func logStaleRetry(title: String, attempts: Int, detail: String) {
        guard attempts == 1 || attempts % 20 == 0 else { return }
        Log.dock.notice("窗口「\(title, privacy: .public)」暂时认不回来（第 \(attempts, privacy: .public) 次：\(detail, privacy: .public)），保留停靠记录")
    }

    /// 位置和期望值对不上：先分清是谁搬的，再决定"回写"还是"取消停靠"。
    private func handleDrift(
        item: DockedItem,
        handle: AXWindow,
        actual: CGRect,
        pointer: CGPoint,
        pointerDelta: CGSize,
        spaces: [ScreenSpace]
    ) {
        let id = item.id

        // 尺寸变了：只在停靠时写过一次尺寸，之后变了就是用户 / 应用自己干的，恢复原位再取消。
        let sizeChanged = abs(actual.width - item.windowSize.width) > 8
            || abs(actual.height - item.windowSize.height) > 8
        if sizeChanged {
            Log.dock.info("窗口「\(item.title, privacy: .public)」尺寸被改变，取消停靠并恢复原位")
            apply(machine.handle(.undock(id: id)), origin: .system)
            return
        }

        // 窗口跟着鼠标一起动 → 用户在拖它（B1：视为取消停靠，不再搬动）。
        //
        // 单拍不结论：AX 回读可能滞后半拍（我们刚写完窗口就对上账），一两拍的"位移 + 鼠标在动"
        // 会误判成拖动并丢掉记录。连续两拍都成立才认定为拖动；确认前也不回写，免得和用户抢窗口。
        if isUserDragging(actual: actual, pointer: pointer, pointerDelta: pointerDelta) {
            let confirmations = (suspectedDragCounts[id] ?? 0) + 1
            suspectedDragCounts[id] = confirmations
            guard confirmations >= 2 else {
                Log.dock.debug("窗口「\(item.title, privacy: .public)」疑似被拖动，下一拍确认")
                return
            }
            Log.dock.notice("确认用户拖动停靠窗口「\(item.title, privacy: .public)」，取消停靠")
            cancelDockAfterExternalMove(item: item, actual: actual, spaces: spaces)
            return
        }
        suspectedDragCounts[id] = 0

        // 其余情况当作"被系统 / 应用搬走了"（唤醒、换 Space、应用恢复自己的窗口位置）：
        // 回写几次，把窗口按回停靠位置。绝不能因为一次外部搬运就把记录删掉。
        let attempts = (reassertCounts[id] ?? 0) + 1
        reassertCounts[id] = attempts
        guard attempts <= Self.maxReasserts else {
            Log.dock.notice("窗口「\(item.title, privacy: .public)」连续 \(attempts) 次被搬走，取消停靠")
            reassertCounts[id] = 0
            cancelDockAfterExternalMove(item: item, actual: actual, spaces: spaces)
            return
        }

        Log.dock.info(
            "窗口「\(item.title, privacy: .public)」位置被外部改变（实际 \(Self.describe(actual))），第 \(attempts) 次回写"
        )
        write(id: id, handle: handle, frame: item.targetFrame, resize: item.didResize)
    }

    /// 取消停靠，但先把窗口放回可见位置：绝不允许"记录删了、窗口还在屏外"。
    private func cancelDockAfterExternalMove(item: DockedItem, actual: CGRect, spaces: [ScreenSpace]) {
        let visible = ScreenPicker.visibleRatioAcrossScreens(actual, among: spaces)
        if visible < 0.5 {
            Log.dock.notice("窗口「\(item.title, privacy: .public)」已跑到屏外（可见 \(Int(visible * 100), privacy: .public)%），先恢复原位")
            apply(machine.handle(.undock(id: item.id)), origin: .system)
        } else {
            apply(machine.handle(.windowMovedExternally(id: item.id)), origin: .system)
        }
    }

    /// 用户拖动判定：窗口位置变了，且**鼠标就在这条窗口里、而且在动**。
    ///
    /// 为什么不去精确比对"窗口位移 == 指针位移"：拖动时系统读回来的窗口位置总是滞后一点点，
    /// 精确比对会在拖动过程中频繁判错。这里只取两个必要条件：
    /// - 指针落在窗口里（拖动时必然如此，因为窗口跟着指针走）；
    /// - 指针这一拍确实在动（用户没动鼠标、窗口却被搬走 = 系统 / 应用自己搬的，要回写不能取消）。
    ///
    /// 误判代价不对称：把"系统搬走"误判成拖动会丢掉停靠记录（用户报告过的失活），
    /// 把"拖动"误判成系统搬走只会让窗口被回写几次、最多 3 秒后自动取消停靠。
    private func isUserDragging(actual: CGRect, pointer: CGPoint, pointerDelta: CGSize) -> Bool {
        guard actual.insetBy(dx: -40, dy: -40).contains(pointer) else { return false }
        return hypot(pointerDelta.width, pointerDelta.height) >= 2
    }

    /// 重新回写所有停靠窗口的位置（唤醒、屏幕变化这类"系统把窗口搬走了"的场景）。
    private func reassertAllFrames(reason: String) {
        guard !machine.items.isEmpty else { return }
        Log.dock.notice("重新回写停靠位置：\(reason, privacy: .public)")
        inFlightFrames.removeAll()
        pendingAnimationFrames.removeAll()
        for item in machine.items {
            guard let handle = handles[item.id] else { continue }
            animations.cancel(id: item.id)
            write(id: item.id, handle: handle, frame: item.targetFrame, resize: item.didResize)
        }
    }

    // MARK: - 窗口层级（展开时把窗口带到最前）

    /// 展开前把窗口带到最前。
    ///
    /// 公开 API 只有两种手段：
    /// - `AXRaise`：不抢焦点，但只在同一应用内有效；
    /// - 激活目标应用：跨应用唯一可靠，但会抢走键盘焦点。
    ///
    /// 所以默认（`activateWhenObscured`）先用窗口服务器列表判断"这条窗口会不会被别的应用压住"，
    /// 只有确实被压住时才激活；`raiseOnly` 绝不激活，`alwaysActivate` 总是激活。
    /// 窗口不在当前 Space 时一律不激活——否则鼠标一划，系统会跟着切 Space。
    private func bringToFront(id: UUID) {
        guard let handle = handles[id], let item = machine.item(id: id) else { return }
        let mode = machine.preferences.revealZOrder

        guard mode != .raiseOnly else {
            raiseOnly(handle)
            return
        }

        let onScreen = layerProbe.windows(onScreenOnly: true, primaryMaxY: primaryMaxY)
        let expected = writtenFrames[id] ?? item.targetFrame
        let index = WindowZOrder.match(owner: Int32(handle.pid), near: expected, in: onScreen)
        guard index != nil else {
            // 当前 Space 里找不到这条窗口：可能在别的 Space / 被隐藏，激活会带着用户切 Space。
            Log.dock.debug("窗口「\(item.title, privacy: .public)」不在当前 Space，只做 AXRaise")
            raiseOnly(handle)
            return
        }

        let needsActivation = WindowZOrder.needsAppActivation(
            mode: mode,
            frame: item.expandedFrame,
            index: index,
            owner: Int32(handle.pid),
            windows: onScreen
        )
        if needsActivation {
            Log.dock.debug("展开窗口「\(item.title, privacy: .public)」被遮挡，激活目标应用以保证在最上层")
            // 先记下"现在是谁在前台"，收起时好还回去（设置项 hw.reveal.restoreFocus）。
            if let front = activator.frontmostPID(), front != handle.pid {
                focusRestoreTargets[id] = front
            } else {
                focusRestoreTargets[id] = nil
            }
        }
        mover.bringToFront(handle, activateApp: needsActivation, focusWindow: needsActivation) { [weak self] error in
            guard error != .success else { return }
            Log.ax.debug("置顶窗口失败：\(error.rawValue, privacy: .public)")
            self?.raiseOnly(handle)
        }
    }

    private func raiseOnly(_ handle: AXWindow) {
        mover.bringToFront(handle, activateApp: false, focusWindow: false) { error in
            guard error != .success else { return }
            Log.ax.debug("AXRaise 失败：\(error.rawValue, privacy: .public)")
        }
    }

    // MARK: - Space 可见性

    /// 刷新"哪些停靠项当前根本看不见"。
    ///
    /// 判定口径：能在这块屏当前的可见窗口里匹配到 → 可见；否则再去全量列表里看能不能匹配到，
    /// 匹配到但标记为不可见 → 明确不可见（别的 Space / 被 Cmd+H 隐藏）。
    /// 两边都匹配不到时按"可见"处理：宁可维持老行为，也不要让功能整体失灵。
    private func refreshWindowLayerState() {
        guard machine.dockedCount > 0 else {
            if !offscreenIDs.isEmpty { offscreenIDs.removeAll() }
            if !occludedStripRects.isEmpty { occludedStripRects.removeAll() }
            stripPresenter.present([])
            return
        }

        let onScreen = layerProbe.windows(onScreenOnly: true, primaryMaxY: primaryMaxY)
        let stripMode = machine.preferences.stripOverlay
        var allWindows: [WindowLayerEntry]?
        var offscreen: Set<UUID> = []
        // 以旧值打底：某一拍认不出窗口时保留上次的判定，
        // 否则展开/收起动画期间的一次对账就会把缓存清掉，浮层要迟到半秒才回来。
        var occluded: [UUID: CGRect] = stripMode == .whenHidden ? occludedStripRects : [:]

        for item in machine.items {
            guard let handle = handles[item.id] else { continue }
            let owner = Int32(handle.pid)
            let expected = writtenFrames[item.id] ?? item.targetFrame

            guard let windowIndex = WindowZOrder.match(owner: owner, near: expected, in: onScreen) else {
                // 当前 Space 里找不到：可能在其他 Space / 被 Cmd+H 隐藏。
                if allWindows == nil {
                    allWindows = layerProbe.windows(onScreenOnly: false, primaryMaxY: primaryMaxY)
                }
                let all = allWindows ?? []
                if let index = WindowZOrder.match(owner: owner, near: expected, in: all),
                   !WindowZOrder.isOnScreen(all, at: index) {
                    offscreen.insert(item.id)
                }
                continue
            }

            // 收集"条带被别的应用盖住"的矩形，交给浮层兜底。
            //
            // 展开中的项也要算：收起动画一结束就要把浮层放回来，不能等到下一次对账
            // （否则每次展开/收起都会看到条带"迟到 0.5 秒"）。
            guard stripMode == .whenHidden, !offscreen.contains(item.id),
                  let screen = machine.screens.first(where: { $0.id == item.screenID })
            else { continue }

            let strip = StripOverlay.stripRect(
                collapsed: item.collapsedFrame,
                edge: item.edge,
                screen: screen,
                overlapMenuBar: machine.preferences.topOverlapsMenuBar
            )
            guard !strip.isNull else { continue }
            if StripOverlay.shouldPresent(
                mode: stripMode,
                strip: strip,
                windowIndex: windowIndex,
                owner: owner,
                windows: onScreen
            ) {
                occluded[item.id] = strip
            } else {
                occluded[item.id] = nil   // 条带看得见：不需要浮层
            }
        }

        if offscreen != offscreenIDs {
            Log.dock.debug("当前 Space 里不可见的停靠项：\(offscreen.count, privacy: .public) 个")
        }
        offscreenIDs = offscreen
        occludedStripRects = occluded
        syncStripOverlays()
    }

    // MARK: - 条带浮层（前台应用盖住条带时的视觉兜底）

    /// 把"该画哪些条带"同步给 App 层。
    ///
    /// 只在三种情况下出现浮层：① 策略是"总是显示"；② 对账确认条带被别的应用盖住；
    /// ③ 不需要（展开中 / 动画中 / 不在当前 Space / 停用 / 无权限）——这时一律隐藏。
    private func syncStripOverlays() {
        guard machine.preferences.enabled, permission.isGranted else {
            stripPresenter.present([])
            return
        }

        let mode = machine.preferences.stripOverlay
        guard mode != .off else {
            stripPresenter.present([])
            return
        }

        var plans: [StripOverlayPlan] = []
        for item in machine.items {
            guard !item.isExpanded,
                  !animations.isAnimating(id: item.id),
                  !offscreenIDs.contains(item.id),
                  let handle = handles[item.id]
            else { continue }

            let rect: CGRect
            switch mode {
            case .off:
                continue
            case .always:
                guard let screen = machine.screens.first(where: { $0.id == item.screenID }) else { continue }
                rect = StripOverlay.stripRect(
                    collapsed: item.collapsedFrame,
                    edge: item.edge,
                    screen: screen,
                    overlapMenuBar: machine.preferences.topOverlapsMenuBar
                )
            case .whenHidden:
                guard let cached = occludedStripRects[item.id] else { continue }
                rect = cached
            }
            guard !rect.isNull else { continue }
            plans.append(
                StripOverlayPlan(
                    id: item.id,
                    ownerPID: Int32(handle.pid),
                    rect: rect,
                    edge: item.edge,
                    title: item.title
                )
            )
        }
        stripPresenter.present(plans)
    }

    /// 收起后把键盘焦点还给"展开时被我们顶掉"的应用。
    ///
    /// 只有同时满足以下条件才还：
    /// - 设置项 `hw.reveal.restoreFocus` 开着；
    /// - 这次展开确实是**我们**激活的目标应用（记过原前台进程）；
    /// - 现在前台仍然是目标应用（用户没有自己切到别处）；
    /// - 原来那个应用还在运行。
    private func restoreFocusIfNeeded(id: UUID) {
        guard machine.preferences.restoreFocusOnCollapse,
              let target = focusRestoreTargets.removeValue(forKey: id)
        else { return }
        guard let handle = handles[id], activator.frontmostPID() == handle.pid else {
            Log.dock.debug("收起时前台已经不是目标应用，不归还焦点")
            return
        }
        Log.dock.debug("收起停靠窗口，把键盘焦点还给进程 \(target, privacy: .public)")
        activator.activate(pid: target)
    }

    private func forgetBookkeeping(id: UUID) {
        lastProbePointers[id] = nil
        occludedStripRects[id] = nil
        focusRestoreTargets[id] = nil
        suspectedDragCounts[id] = nil
        reassertCounts[id] = nil
        goneCounts[id] = nil
        unresponsiveCounts[id] = nil
        offscreenIDs.remove(id)
    }

    private static func describe(_ rect: CGRect) -> String {
        String(format: "%.0f,%.0f %.0f×%.0f", rect.origin.x, rect.origin.y, rect.width, rect.height)
    }

    /// 位置偏差判定：必须离**所有**已知基线都超过 8pt 才算"被外部移动"。
    ///
    /// 只看 origin 且阈值很小时，很多应用（Electron / Java / VS Code）写入后回读差几 pt 就会被
    /// 误判成用户拖动，进而把窗口丢在屏幕外——所以这里对比"已写入位置 / 已下发位置 / 收起 /
    /// 展开"四个基线，取最宽容的结果。
    private func hasDrifted(item: DockedItem, actual: CGRect) -> Bool {
        let tolerance: CGFloat = 8
        let baselines = [
            writtenFrames[item.id],
            requestedFrames[item.id],
            item.collapsedFrame,
            item.expandedFrame,
        ].compactMap { $0 }

        for baseline in baselines {
            let dx = abs(actual.origin.x - baseline.origin.x)
            let dy = abs(actual.origin.y - baseline.origin.y)
            if dx <= tolerance, dy <= tolerance {
                return false
            }
        }
        return true
    }

    // MARK: - 提示与日志

    private func handle(_ notice: DockNotice, origin: Origin) {
        switch notice {
        case let .docked(title, edge):
            Log.dock.info("停靠「\(title, privacy: .public)」→ \(edge.rawValue, privacy: .public)")
            if origin == .user {
                feedback("已停靠到\(Self.label(for: edge))")
            }

        case let .redocked(title, edge):
            Log.dock.info("换边「\(title, privacy: .public)」→ \(edge.rawValue, privacy: .public)")
            if origin == .user {
                feedback("已换到\(Self.label(for: edge))")
            }

        case let .undocked(title):
            Log.dock.info("取消停靠「\(title, privacy: .public)」")
            if origin == .user {
                feedback("已取消停靠")
            }

        case let .undockedAll(count):
            Log.dock.info("取消全部停靠：\(count, privacy: .public) 个窗口")
            if origin == .user {
                feedback(count > 0 ? "已取消 \(count) 个窗口的停靠" : "当前没有停靠的窗口")
            }

        case .nothingDocked:
            Log.dock.debug("没有可取消的停靠项")
            if origin == .user {
                feedback("当前没有停靠的窗口")
            }

        case let .dockFailed(title, error):
            Log.dock.error("停靠失败：\(String(describing: error), privacy: .public)")
            feedback(Self.message(for: error, title: title), isError: true)

        case let .expanded(title):
            Log.dock.debug("展开「\(title, privacy: .public)」")

        case let .collapsed(title):
            Log.dock.debug("收起「\(title, privacy: .public)」")

        case let .windowGone(title, reason):
            Log.dock.notice("移除停靠记录「\(title, privacy: .public)」：\(String(describing: reason), privacy: .public)")
        }
    }

    /// AX 写入失败的统一提示：同一个进程只提示一次（B15）。
    private func reportWriteFailure(pid: pid_t, error: AXError) {
        switch error {
        case .apiDisabled, .notImplemented:
            feedback("辅助功能权限已失效，请在系统设置里重新授权", isError: true)
            return
        default:
            break
        }
        guard !warnedPIDs.contains(pid) else {
            Log.dock.debug("进程 \(pid, privacy: .public) 已提示过不支持停靠")
            return
        }
        warnedPIDs.insert(pid)
        feedback("该窗口不支持停靠（部分应用会拒绝被移动）", isError: true)
    }

    private func feedback(_ message: String, isError: Bool = false) {
        onFeedback?(message, isError)
    }

    private func preflight() -> Bool {
        guard permission.isGranted else {
            feedback("需要辅助功能权限：请在系统设置里勾选本应用，然后重启应用", isError: true)
            return false
        }
        guard machine.preferences.enabled else {
            feedback("停靠功能已关闭，可在菜单栏里重新启用")
            return false
        }
        return true
    }

    private func existingID(for window: AXWindow) -> UUID? {
        handles.first { $0.value == window }?.key
    }

    // MARK: - 退出收尾

    private func finishQuitIfNeeded() {
        guard pendingRestores == 0, let completion = quitCompletion else { return }
        quitCompletion = nil
        quitWatchdog?.invalidate()
        quitWatchdog = nil

        if !failedRestores.isEmpty {
            Log.dock.error("退出时仍有 \(self.failedRestores.count, privacy: .public) 个窗口未恢复，已记录待恢复")
        }
        completion()
    }

    /// 退出时最多等 2.5 秒：哪怕某个应用不响应，也不能卡住退出流程。
    func prepareForTermination(completion: @escaping () -> Void) {
        var completed = false
        let finish = {
            guard !completed else { return }
            completed = true
            completion()
        }

        quitCompletion = finish

        // 先挂看门狗：无论后面哪条路径卡住，2.5s 后都放行。
        let watchdog = Timer(timeInterval: 2.5, repeats: false) { _ in
            Task { @MainActor in
                Log.dock.error("退出前恢复窗口超时，强制放行")
                finish()
            }
        }
        RunLoop.main.add(watchdog, forMode: .common)
        quitWatchdog = watchdog

        if machine.dockedCount > 0 {
            undockAll(completion: finish, announce: false)
        } else if !failedRestores.isEmpty {
            // 上一轮没恢复成功的窗口：退出前再试一次。
            retryFailedRestores()
        }
        finishQuitIfNeeded()
    }

    // MARK: - 文案

    private static func label(for edge: Edge) -> String {
        switch edge {
        case .left: return "左边"
        case .right: return "右边"
        case .top: return "上边"
        case .bottom: return "下边"
        }
    }

    private static func message(for error: DockPlannerError, title: String?) -> String {
        let name = title.map { "「\($0)」" } ?? "该窗口"
        switch error {
        case .noScreen:
            return "没有检测到可用屏幕"
        case .windowOffscreen:
            return "\(name)不在任何屏幕内，无法停靠"
        case .invalidWindowSize:
            return "\(name)尺寸异常，无法停靠"
        }
    }
}