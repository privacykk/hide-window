import CoreGraphics
import Foundation
import HideWindowCore

/// 展开 / 收起动画驱动。
///
/// 系统没有"给别人的窗口做动画"的公开 API，所以只能**分帧写窗口位置**（docs/02 §5）。
/// 这里只负责"第几帧该写哪个矩形"：真正写窗口由协调者注入的闭包完成，
/// 因此这个类不含任何系统调用，逻辑也容易推理。
///
/// 打断规则（docs/01 §2.3 第 7 条）：新的移动指令到来时，
/// 动画以**当前实际位置**为新起点重新开始，不跳变。
@MainActor
final class AnimationDriver {

    /// 一帧待写入的目标。
    struct Frame {
        let id: UUID
        let rect: CGRect
        let resize: Bool
    }

    private struct Entry {
        let from: CGRect
        let to: CGRect
        let start: TimeInterval
        let duration: TimeInterval
        /// 第一帧需要连带写尺寸（自动缩放场景），之后只写位置。
        var needsResize: Bool
        /// 最近一次算出的帧位置：被打断时从这里续接。
        var lastFrame: CGRect
    }

    private var entries: [UUID: Entry] = [:]

    var isAnimating: Bool { !entries.isEmpty }

    func isAnimating(id: UUID) -> Bool {
        entries[id] != nil
    }

    /// 开始（或打断并重启）一个动画。
    func start(
        id: UUID,
        from: CGRect,
        to: CGRect,
        resize: Bool,
        duration: TimeInterval,
        now: TimeInterval
    ) {
        guard duration > 0, from != to else {
            entries[id] = nil
            return
        }
        // 目标很近（< 1pt）时没必要逐帧写，直接结束。
        entries[id] = Entry(
            from: from,
            to: to,
            start: now,
            duration: duration,
            needsResize: resize,
            lastFrame: from
        )
    }

    /// 动画当前的插值位置（没有动画时为 nil）。
    func currentFrame(id: UUID) -> CGRect? {
        entries[id]?.lastFrame
    }

    /// 取消某个窗口的动画（取消停靠、窗口消失时必须调用）。
    func cancel(id: UUID) {
        entries[id] = nil
    }

    func cancelAll() {
        entries.removeAll()
    }

    /// 推进时间，返回本帧要写入的窗口位置。
    func tick(now: TimeInterval) -> [Frame] {
        guard !entries.isEmpty else { return [] }
        var frames: [Frame] = []
        frames.reserveCapacity(entries.count)

        for (id, entry) in entries {
            let elapsed = now - entry.start
            if AnimationPlanner.isFinished(elapsed: elapsed, duration: entry.duration) {
                entries[id] = nil
                frames.append(Frame(id: id, rect: entry.to, resize: entry.needsResize))
                continue
            }
            let rect = AnimationPlanner.frame(
                from: entry.from,
                to: entry.to,
                elapsed: elapsed,
                duration: entry.duration
            )
            frames.append(Frame(id: id, rect: rect, resize: entry.needsResize))
            entries[id]?.lastFrame = rect
            entries[id]?.needsResize = false
        }
        return frames
    }
}