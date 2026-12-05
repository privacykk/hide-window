import CoreGraphics

/// 窗口几何求解：纯函数，不产生任何副作用，可被穷举测试。
public enum PlacementSolver {

    /// 收起态矩形：窗口大部分移出屏幕，只留 `exposed` 厚的条带。
    public static func collapsedRect(
        windowSize: CGSize,
        edge: Edge,
        screen: ScreenSpace,
        exposed: CGFloat,
        currentOrigin: CGPoint,
        overlapMenuBar: Bool = false
    ) -> CGRect {
        let v = screen.referenceFrame(for: edge, overlapMenuBar: overlapMenuBar)
        let band = max(0, exposed)
        var rect = CGRect(origin: currentOrigin, size: windowSize)

        switch edge {
        case .left:
            rect.origin.x = v.minX - windowSize.width + band
        case .right:
            rect.origin.x = v.maxX - band
        case .top:
            rect.origin.y = v.maxY - band
        case .bottom:
            rect.origin.y = v.minY - windowSize.height + band
        }

        rect.origin = clampedOrigin(rect.origin, size: windowSize, edge: edge, reference: v)
        return rect
    }

    /// 展开态矩形：窗口完整停在基准矩形内。
    public static func expandedRect(
        windowSize: CGSize,
        edge: Edge,
        screen: ScreenSpace,
        currentOrigin: CGPoint,
        overlapMenuBar: Bool = false
    ) -> CGRect {
        let v = screen.referenceFrame(for: edge, overlapMenuBar: overlapMenuBar)
        var rect = CGRect(origin: currentOrigin, size: windowSize)

        switch edge {
        case .left:
            rect.origin.x = v.minX
        case .right:
            rect.origin.x = v.maxX - windowSize.width
        case .top:
            rect.origin.y = v.maxY - windowSize.height
        case .bottom:
            rect.origin.y = v.minY
        }

        rect.origin = clampedOrigin(rect.origin, size: windowSize, edge: edge, reference: v)
        return rect
    }

    /// 超大窗口处理：默认只移动不缩放；开启自动缩放时缩到基准矩形的 95%。
    public static func fitSize(
        windowSize: CGSize,
        screen: ScreenSpace,
        edge: Edge = .left,
        overlapMenuBar: Bool = false,
        autoScale: Bool
    ) -> CGSize {
        let v = screen.referenceFrame(for: edge, overlapMenuBar: overlapMenuBar)
        guard autoScale else { return windowSize }
        guard windowSize.width > v.width || windowSize.height > v.height else { return windowSize }
        guard windowSize.width > 0, windowSize.height > 0 else { return windowSize }

        let ratio = min(v.width * 0.95 / windowSize.width, v.height * 0.95 / windowSize.height)
        guard ratio > 0 else { return windowSize }
        return CGSize(width: (windowSize.width * ratio).rounded(), height: (windowSize.height * ratio).rounded())
    }

    // MARK: - 私有

    /// 垂直于停靠边的那一个轴必须夹取到基准矩形内，保证整窗可见。
    private static func clampedOrigin(
        _ origin: CGPoint,
        size: CGSize,
        edge: Edge,
        reference v: CGRect
    ) -> CGPoint {
        var origin = origin
        switch edge.axis {
        case .horizontal:
            let lower = v.minY
            let upper = v.maxY - size.height
            origin.y = max(lower, min(upper, origin.y))
        case .vertical:
            let lower = v.minX
            let upper = v.maxX - size.width
            origin.x = max(lower, min(upper, origin.x))
        }
        return origin
    }
}