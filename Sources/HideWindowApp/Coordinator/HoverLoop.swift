import AppKit
import Foundation

/// 指针轮询循环。
///
/// 不变式（docs/02 §3.3 第 4 条）：**没有停靠项时必须停止轮询**，空载能耗为 0。
/// 帧率来自设置（15 / 30 / 60），动画也用同一个节拍推进。
@MainActor
final class HoverLoop {

    /// 每次 tick 回调（参数是单调时钟时间，单位秒）。
    var onTick: ((TimeInterval) -> Void)?

    private var timer: Timer?
    private(set) var fps: Int = 0

    var isRunning: Bool { timer != nil }

    /// 启动或改帧率。重复调用同一帧率不会重建定时器。
    func start(fps: Int) {
        let fps = max(1, fps)
        if timer != nil, self.fps == fps { return }
        stop()
        self.fps = fps

        let timer = Timer(timeInterval: 1 / Double(fps), repeats: true) { [weak self] _ in
            // 时间戳在回调当下取，避免任务调度延迟影响动画进度。
            let now = ProcessInfo.processInfo.systemUptime
            Task { @MainActor in
                self?.fire(now: now)
            }
        }
        // .common 模式：菜单弹出、窗口拖动时轮询不中断（B12 依赖这一点）。
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Log.dock.debug("指针轮询启动：\(fps, privacy: .public)fps")
    }

    func stop() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        fps = 0
        Log.dock.debug("指针轮询已停止")
    }

    /// 设置里改帧率后调用：运行中则立即按新帧率重启。
    func updateFPS(_ newFPS: Int) {
        guard isRunning else { return }
        start(fps: newFPS)
    }

    private func fire(now: TimeInterval) {
        onTick?(now)
    }
}