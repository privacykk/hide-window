import AppKit
import Carbon.HIToolbox
import HideWindowCore

/// 全局快捷键注册。
///
/// 使用 Carbon 的 `RegisterEventHotKey`（公开 API，仍受系统支持），
/// 因此不需要「输入监控」权限（见 docs/03 §1 第 18 项）。
final class HotkeyCenter {

    enum Action: Equatable {
        case dock(Edge)
        case undockCurrent
        case undockAll
    }

    private struct Binding {
        let name: String
        let action: Action
        let keyCode: UInt32
        let modifiers: UInt32
        /// 注册失败时的日志说明（多数是与其他应用的快捷键冲突）。
        let conflictHint: String
    }

    /// 「HDWN」的四字符码，作为本应用快捷键的签名。
    private static let signature: OSType = 0x4844_574E

    /// 默认绑定，与 docs/05「快捷键」表一致。
    private static let defaultBindings: [Binding] = [
        Binding(
            name: "dockLeft",
            action: .dock(.left),
            keyCode: UInt32(kVK_LeftArrow),
            modifiers: UInt32(cmdKey | shiftKey),
            conflictHint: "⌘⇧←"
        ),
        Binding(
            name: "dockRight",
            action: .dock(.right),
            keyCode: UInt32(kVK_RightArrow),
            modifiers: UInt32(cmdKey | shiftKey),
            conflictHint: "⌘⇧→"
        ),
        Binding(
            name: "dockUp",
            action: .dock(.top),
            keyCode: UInt32(kVK_UpArrow),
            modifiers: UInt32(cmdKey | shiftKey),
            conflictHint: "⌘⇧↑"
        ),
        Binding(
            name: "dockDown",
            action: .dock(.bottom),
            keyCode: UInt32(kVK_DownArrow),
            modifiers: UInt32(cmdKey | shiftKey),
            conflictHint: "⌘⇧↓"
        ),
        Binding(
            name: "undockCurrent",
            action: .undockCurrent,
            keyCode: UInt32(kVK_ANSI_H),
            modifiers: UInt32(cmdKey | shiftKey),
            conflictHint: "⌘⇧H"
        ),
    ]

    private var handler: ((Action) -> Void)?
    private var actionsByID: [UInt32: Action] = [:]
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?

    // MARK: - 安装与卸载

    /// 注册全部快捷键，返回注册失败的按键文案（空数组表示全部成功）。
    @discardableResult
    func install(handler: @escaping (Action) -> Void) -> [String] {
        // 重复安装时先把旧的卸掉：否则旧 EventHandlerRef 泄漏且会继续分发。
        if eventHandler != nil || !hotKeyRefs.isEmpty {
            uninstall()
        }
        self.handler = handler

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.eventCallback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        guard installStatus == noErr else {
            Log.dock.error("安装快捷键事件处理器失败：\(installStatus, privacy: .public)")
            return Self.defaultBindings.map(\.conflictHint)
        }

        var registered = 0
        var failures: [String] = []
        for (index, binding) in Self.defaultBindings.enumerated() {
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode,
                binding.modifiers,
                EventHotKeyID(signature: Self.signature, id: id),
                GetApplicationEventTarget(),
                0,
                &ref
            )
            guard status == noErr, let ref else {
                Log.dock.error(
                    "快捷键 \(binding.conflictHint, privacy: .public) 注册失败（\(status, privacy: .public)），可能已被其他应用占用"
                )
                failures.append(binding.conflictHint)
                continue
            }
            hotKeyRefs.append(ref)
            actionsByID[id] = binding.action
            registered += 1
        }

        Log.dock.info("已注册 \(registered, privacy: .public) 个全局快捷键")
        return failures
    }

    func uninstall() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actionsByID.removeAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
        eventHandler = nil
        handler = nil
    }

    // MARK: - 事件分发

    fileprivate func dispatch(id: UInt32) {
        guard let action = actionsByID[id] else { return }
        // Carbon 事件本身就在主线程派发，这里再切一次只是为了明确线程边界。
        DispatchQueue.main.async { [weak self] in
            self?.handler?(action)
        }
    }

    /// C 回调不能捕获上下文，因此用全局函数 + `userData` 回指实例。
    private static let eventCallback: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return OSStatus(eventNotHandledErr) }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr else { return OSStatus(eventNotHandledErr) }

        let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
        center.dispatch(id: hotKeyID.id)
        return noErr
    }
}