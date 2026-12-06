import CoreGraphics

/// 判定窗口属于哪块屏幕。
public enum ScreenPicker {

    /// 与窗口重叠面积最大的屏幕；完全在屏外时取中心距离最近的一块。
    public static func pick(for windowRect: CGRect, among screens: [ScreenSpace]) -> ScreenSpace? {
        guard !screens.isEmpty else { return nil }

        var best: (screen: ScreenSpace, area: CGFloat)?
        for screen in screens {
            let area = intersectionArea(windowRect, screen.frame)
            if area > 0, area > (best?.area ?? 0) {
                best = (screen, area)
            }
        }
        if let best { return best.screen }

        let center = CGPoint(x: windowRect.midX, y: windowRect.midY)
        return screens.min { lhs, rhs in
            distanceSquared(center, lhs) < distanceSquared(center, rhs)
        }
    }

    /// 屏幕消失后的替代屏：优先主屏，否则取第一块。
    public static func fallback(in screens: [ScreenSpace]) -> ScreenSpace? {
        screens.first(where: \.isPrimary) ?? screens.first
    }

    /// 矩形落在容器内的面积占比（0…1）。用于"窗口是否还在屏内"的判定。
    public static func visibleRatio(_ rect: CGRect, in container: CGRect) -> CGFloat {
        let area = rect.width * rect.height
        guard area > 0 else { return 0 }
        return min(1, intersectionArea(rect, container) / area)
    }

    /// 跨多块屏幕的可见比例：分子是「与所有屏幕的交集面积之和」，分母取
    /// 「矩形面积」与「所有屏幕面积之和」中较小的那个。
    ///
    /// 用于"原始位置是否仍然可用"：窗口横跨两块屏时，`pick(for:)` 只挑面积最大的那块，
    /// 用单屏判定会把"完全可见但横跨两屏"的窗口误判成不可恢复（被强制居中）。
    public static func visibleRatioAcrossScreens(_ rect: CGRect, among screens: [ScreenSpace]) -> CGFloat {
        let rectArea = rect.width * rect.height
        guard rectArea > 0, !screens.isEmpty else { return 0 }
        let intersection = screens.reduce(CGFloat(0)) { total, screen in
            total + intersectionArea(rect, screen.frame)
        }
        let screenArea = screens.reduce(CGFloat(0)) { $0 + $1.frame.width * $1.frame.height }
        let base = min(rectArea, screenArea)
        guard base > 0 else { return 0 }
        return min(1, intersection / base)
    }

    // MARK: - 私有

    private static func intersectionArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let w = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let h = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        guard w > 0, h > 0 else { return 0 }
        return w * h
    }

    private static func distanceSquared(_ point: CGPoint, _ screen: ScreenSpace) -> CGFloat {
        let cx = screen.frame.midX
        let cy = screen.frame.midY
        let dx = point.x - cx
        let dy = point.y - cy
        return dx * dx + dy * dy
    }
}