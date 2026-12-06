import CoreGraphics
import Foundation

/// 展开 / 收起动画的纯计算部分。
///
/// 系统没有公开的"给别人的窗口做动画"的 API，所以动画只能是
/// **分帧写入窗口位置**（docs/02 §5）。这里只算"第 n 帧该在哪"，
/// 什么时候写、写失败怎么办，由 App 层的动画驱动决定。
public enum AnimationPlanner {

    /// 单次动画最多写多少帧（docs/02 §5 的性能约束）。
    public static let maximumFrameCount = 40

    /// 动画进度（0…1），带缓入缓出。
    public static func progress(elapsed: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 1 }
        let raw = min(max(elapsed / duration, 0), 1)
        return easeInOutCubic(raw)
    }

    /// 是否已经播完。
    public static func isFinished(elapsed: TimeInterval, duration: TimeInterval) -> Bool {
        duration <= 0 || elapsed >= duration
    }

    /// 给定起止矩形与时间，算出当前帧的矩形。
    public static func frame(
        from: CGRect,
        to: CGRect,
        elapsed: TimeInterval,
        duration: TimeInterval
    ) -> CGRect {
        let t = progress(elapsed: elapsed, duration: duration)
        return frame(from: from, to: to, progress: t)
    }

    /// 给定起止矩形与已缓动的进度，算出当前帧的矩形（位置与尺寸同时插值）。
    public static func frame(from: CGRect, to: CGRect, progress t: Double) -> CGRect {
        let t = min(max(t, 0), 1)
        if t <= 0 { return from }
        if t >= 1 { return to }
        return CGRect(
            x: lerp(from.minX, to.minX, t),
            y: lerp(from.minY, to.minY, t),
            width: lerp(from.width, to.width, t),
            height: lerp(from.height, to.height, t)
        )
    }

    /// 按帧率与时长算出这次动画要写多少帧（0 表示瞬时，不需要逐帧写）。
    public static func frameCount(duration: TimeInterval, fps: Int) -> Int {
        guard duration > 0, fps > 0 else { return 0 }
        let raw = Int((duration * Double(fps)).rounded(.up))
        return min(max(raw, 1), maximumFrameCount)
    }

    // MARK: - 私有

    /// 三次缓入缓出：起步与收尾都平滑，避免机械感。
    private static func easeInOutCubic(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        if t < 0.5 {
            return 4 * t * t * t
        }
        let f = -2 * t + 2
        return 1 - (f * f * f) / 2
    }

    private static func lerp(_ from: CGFloat, _ to: CGFloat, _ t: Double) -> CGFloat {
        from + (to - from) * CGFloat(t)
    }
}