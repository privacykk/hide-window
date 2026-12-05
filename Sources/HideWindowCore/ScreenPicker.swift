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