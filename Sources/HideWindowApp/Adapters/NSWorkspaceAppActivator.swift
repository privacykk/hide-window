import AppKit

/// 应用级激活：把某个进程的应用切到前台 / 读当前前台应用。
///
/// 只用在两处：
/// 1. `WindowMover.bringToFront` 里 `AXFrontmost` 失败时的兜底（真正置顶仍走 AX）；
/// 2. 收起停靠窗口时，把键盘焦点还给"展开时被我们顶掉"的那个应用。
///
/// 用 `NSWorkspace` / `NSRunningApplication` 的公开 API，不需要任何权限。
final class NSWorkspaceAppActivator: AppActivator {

    private let ownPID = ProcessInfo.processInfo.processIdentifier

    func frontmostPID() -> pid_t? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ownPID,
              !front.isTerminated
        else { return nil }
        return front.processIdentifier
    }

    func activate(pid: pid_t) {
        guard pid != ownPID,
              let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated
        else {
            Log.dock.debug("归还焦点失败：进程 \(pid, privacy: .public) 已不在")
            return
        }
        if #available(macOS 14.0, *) {
            app.activate(options: [.activateAllWindows])
        } else {
            app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
    }
}
