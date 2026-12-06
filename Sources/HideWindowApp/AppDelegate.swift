import AppKit
import HideWindowCore

/// 应用代理：唯一的组合根，负责创建适配器与协调者并接线。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let axService = AXWindowService()
    private let layerProbe = CGWindowLayerProbe()
    private let stripOverlays = StripOverlayController()
    private let appActivator = NSWorkspaceAppActivator()
    private let screenCatalog = NSScreenCatalog()
    private let pointerSource = NSEventPointerSource()
    private let hotkeys = HotkeyCenter()

    private var coordinator: DockCoordinator?
    private var statusBar: StatusBarController?
    private let settingsWindow = SettingsWindowController()

    /// 观察者连同注册它的通知中心一起记下来：`NSWorkspace` 的通知必须从它自己的中心移除。
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var preferencesDebounce: Timer?
    private var spaceDebounce: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let coordinator = DockCoordinator(
            probe: axService,
            mover: axService,
            layerProbe: layerProbe,
            stripPresenter: stripOverlays,
            activator: appActivator,
            screens: screenCatalog,
            pointer: pointerSource,
            permission: AccessibilityPermission.shared,
            preferences: Self.loadPreferences()
        )
        self.coordinator = coordinator
        coordinator.systemDidStart()

        let controller = StatusBarController(
            permission: AccessibilityPermission.shared,
            coordinator: coordinator,
            onOpenSettings: { [weak self] in self?.settingsWindow.show() }
        )
        coordinator.onChange = { [weak controller] in
            controller?.refresh()
        }
        coordinator.onFeedback = { [weak controller] message, isError in
            controller?.showFeedback(message, isError: isError)
        }
        controller.install()
        statusBar = controller

        installHotkeys(coordinator: coordinator)
        installObservers()
        installPermissionWatcher(controller: controller)

        AccessibilityPermission.shared.startMonitoring(interval: 5)
        requestPermissionPromptIfNeeded()
    }

    // MARK: - 权限提示节流

    /// 记录「上一次自动弹过系统授权提示」的应用版本。
    ///
    /// 覆盖安装 / 重建后版本号通常不变，因此不会每次启动都被系统弹窗打扰；
    /// 只有升级版本（`CFBundleShortVersionString` 或 `CFBundleVersion` 变化）后
    /// 才会再自动提示一次。其余情况交给菜单栏「授予辅助功能权限…」与设置页引导。
    private static let lastAutoPromptVersionKey = "hw.permission.lastAutoPromptVersion"

    /// 形如 `0.2.1 (1)`，同时覆盖营销版本与构建号。
    private static var currentVersionIdentifier: String {
        let info = Bundle.main.infoDictionary
        let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(shortVersion) (\(build))"
    }

    /// 未授权时，每个应用版本最多自动弹一次系统授权提示。
    private func requestPermissionPromptIfNeeded() {
        guard !AccessibilityPermission.shared.isGranted else { return }
        let defaults = UserDefaults.standard
        let version = Self.currentVersionIdentifier
        if defaults.string(forKey: Self.lastAutoPromptVersionKey) == version {
            Log.permission.info("本版本已自动提示过辅助功能授权，等待用户从菜单或设置页发起")
            return
        }
        defaults.set(version, forKey: Self.lastAutoPromptVersionKey)
        Log.permission.info("本版本首次自动提示辅助功能授权（\(version, privacy: .public)）")
        AccessibilityPermission.shared.requestWithPrompt()
    }

    // MARK: - 退出

    /// 退出前把所有停靠窗口放回原位；没有停靠项时直接放行。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator,
              coordinator.dockedCount > 0 || coordinator.failedRestoreCount > 0
        else {
            return .terminateNow
        }
        coordinator.prepareForTermination {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        stripOverlays.dismissAll()
        AccessibilityPermission.shared.stopMonitoring()
        hotkeys.uninstall()
        preferencesDebounce?.invalidate()
        spaceDebounce?.invalidate()
        observers.forEach { observers in
            observers.center.removeObserver(observers.token)
        }
        observers.removeAll()
    }

    // MARK: - 接线

    private func installHotkeys(coordinator: DockCoordinator) {
        let failures = hotkeys.install { [weak coordinator] action in
            guard let coordinator else { return }
            switch action {
            case let .dock(edge):
                coordinator.dockFocusedWindow(to: edge)
            case .undockCurrent:
                coordinator.undockFocusedWindow()
            case .undockAll:
                coordinator.undockAll()
            }
        }
        guard !failures.isEmpty else { return }
        // 注册失败通常是默认快捷键被别的应用占了（例如 ⌘⇧← 在文本编辑里是"选中到行首"）。
        statusBar?.showFeedback(
            "快捷键 \(failures.joined(separator: "、")) 注册失败，可能已被其他应用占用",
            isError: true
        )
    }

    private func installObservers() {
        let center = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        // 屏幕拔插 / 分辨率 / 缩放变化（B11）。
        observers.append(
            (
                center,
                center.addObserver(
                    forName: NSApplication.didChangeScreenParametersNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.coordinator?.screenParametersChanged()
                    }
                }
            )
        )

        // 设置变更即时生效：任何写 UserDefaults 的地方都会走到这里。
        observers.append(
            (
                center,
                center.addObserver(
                    forName: UserDefaults.didChangeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.schedulePreferencesReload()
                    }
                }
            )
        )

        // 睡眠 / 唤醒：唤醒后所有停靠窗口保持收起态（B13）。
        observers.append(
            (
                workspaceCenter,
                workspaceCenter.addObserver(
                    forName: NSWorkspace.didWakeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.coordinator?.systemDidSuspendOrWake()
                    }
                }
            )
        )

        // 锁屏 / 屏幕睡眠：AX 在这段时间读不到别的应用的窗口（实测窗口列表返回空数组），
        // 必须暂停探测并保留停靠记录，否则记录会被误删、窗口留在屏幕外再也回不来。
        observers.append(
            (
                workspaceCenter,
                workspaceCenter.addObserver(
                    forName: NSWorkspace.screensDidSleepNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.coordinator?.displayDidSleep()
                    }
                }
            )
        )
        observers.append(
            (
                workspaceCenter,
                workspaceCenter.addObserver(
                    forName: NSWorkspace.screensDidWakeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.coordinator?.displayDidWake()
                    }
                }
            )
        )
        observers.append(
            (
                workspaceCenter,
                workspaceCenter.addObserver(
                    forName: NSWorkspace.sessionDidResignActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.coordinator?.sessionDidLock()
                    }
                }
            )
        )
        observers.append(
            (
                workspaceCenter,
                workspaceCenter.addObserver(
                    forName: NSWorkspace.sessionDidBecomeActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.coordinator?.sessionDidUnlock()
                    }
                }
            )
        )

        // 登录窗口发出的锁屏 / 解锁通知：比 session 通知更直接，两个都收着（幂等）。
        let distributed = DistributedNotificationCenter.default()
        for (name, locked) in [
            ("com.apple.screenIsLocked", true),
            ("com.apple.screenIsUnlocked", false),
        ] {
            observers.append(
                (
                    distributed,
                    distributed.addObserver(
                        forName: Notification.Name(name),
                        object: nil,
                        queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated {
                            if locked {
                                self?.coordinator?.sessionDidLock()
                            } else {
                                self?.coordinator?.sessionDidUnlock()
                            }
                        }
                    }
                )
            )
        }

        // 切 Space：收起不是当前空间的展开态（B5）。公开通知有抖动，去抖 150ms。
        observers.append(
            (
                workspaceCenter,
                workspaceCenter.addObserver(
                    forName: NSWorkspace.activeSpaceDidChangeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.scheduleSpaceChange()
                    }
                }
            )
        )
    }

    private func installPermissionWatcher(controller: StatusBarController) {
        AccessibilityPermission.shared.onChange = { [weak self, weak controller] granted in
            controller?.refresh()
            guard !granted else {
                self?.statusBar?.showFeedback("辅助功能已授权，请重启应用后使用", isError: false)
                return
            }
            // 权限被撤销：不能继续停靠，尽量把窗口放回原位（写入可能失败）。
            self?.coordinator?.dropAllRecords(reason: "辅助功能权限被撤销")
        }
    }

    // MARK: - 去抖

    private func schedulePreferencesReload() {
        preferencesDebounce?.invalidate()
        let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.coordinator?.reloadPreferences()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        preferencesDebounce = timer
    }

    private func scheduleSpaceChange() {
        spaceDebounce?.invalidate()
        let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.coordinator?.activeSpaceChanged()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        spaceDebounce = timer
    }

    // MARK: - 设置

    private static func loadPreferences() -> DockPreferences {
        DockPreferences.load { key, raw, clamped in
            Log.settings.error(
                "设置 \(key, privacy: .public) = \(raw) 越界，按 \(clamped) 使用"
            )
        }
    }
}