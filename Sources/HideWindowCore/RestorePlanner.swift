import CoreGraphics

/// 恢复目标求解：取消停靠时窗口该回到哪里。
///
/// 纯函数，规则见 docs/01 §2.2：
/// - 原始位置仍然可用（覆盖率 ≥ 80%，见 `ScreenPicker.coverageRatio`）→ 回到原始矩形；
/// - 否则返回 `nil`，由调用方决定兜底（主屏可见区居中）。
///
/// 用"跨屏覆盖率"而不是"窗口在单块屏内的占比"：
/// - 比屏幕还大的窗口：单屏占比永远小于 80%，每次取消停靠都会被强行缩小并居中；
/// - 横跨两块屏的窗口：`ScreenPicker.pick` 只挑面积最大的那块，同样会被误判。
/// 现在的口径是"窗口至少有 80% 面积落在**所有屏幕的并集**里"。
public enum RestorePlanner {

    /// 判定"原始位置仍可用"的阈值。
    public static let minimumVisibleRatio: CGFloat = 0.8

    /// 可恢复时返回原始矩形；不可恢复返回 `nil`。
    public static func target(
        originalFrame: CGRect,
        screens: [ScreenSpace],
        minimumVisibleRatio: CGFloat = RestorePlanner.minimumVisibleRatio
    ) -> CGRect? {
        guard originalFrame.width > 0, originalFrame.height > 0 else { return nil }
        guard !screens.isEmpty else { return nil }
        guard ScreenPicker.visibleRatioAcrossScreens(originalFrame, among: screens) >= minimumVisibleRatio else {
            return nil
        }
        return originalFrame
    }

    /// 兜底位置：主屏（没有主屏时取第一块）可见区居中，尺寸不超出可见区。
    public static func fallbackRect(size: CGSize, screens: [ScreenSpace]) -> CGRect {
        let screen = ScreenPicker.fallback(in: screens)
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let width = min(max(size.width, 1), visible.width)
        let height = min(max(size.height, 1), visible.height)
        let origin = CGPoint(
            x: (visible.midX - width / 2).rounded(),
            y: (visible.midY - height / 2).rounded()
        )
        return CGRect(origin: origin, size: CGSize(width: width, height: height))
    }
}