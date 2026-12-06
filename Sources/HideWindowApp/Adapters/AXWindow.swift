import ApplicationServices

/// 一个 AX 窗口句柄。
///
/// 只在辅助功能适配器内部构造；不携带任何几何，几何一律走 `WindowSnapshot` 快照。
///
/// `AXUIElement` 是 CF 对象，AX 客户端 API 本身支持跨线程调用（配合消息超时），
/// 这里标记 `@unchecked Sendable` 是承认"由调用方保证串行使用"。
struct AXWindow: Equatable, Hashable, @unchecked Sendable {
    let element: AXUIElement
    let pid: pid_t

    static func == (lhs: AXWindow, rhs: AXWindow) -> Bool {
        lhs.pid == rhs.pid && CFEqual(lhs.element, rhs.element)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(pid)
        hasher.combine(CFHash(element))
    }
}
