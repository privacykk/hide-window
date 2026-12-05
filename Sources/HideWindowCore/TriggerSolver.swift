import CoreGraphics

/// 触发区求解：决定"鼠标进哪里算进入"与"鼠标出哪里算离开"。
public enum TriggerSolver {

    /// 收起态窗口露出的条带，向屏幕内侧额外延伸 `extend` 后作为触发区。
    public static func triggerRect(
        collapsed: CGRect,
        edge: Edge,
        screen: ScreenSpace,
        exposed: CGFloat,
        extend: CGFloat,
        overlapMenuBar: Bool = false
    ) -> CGRect {
        let v = screen.referenceFrame(for: edge, overlapMenuBar: overlapMenuBar)
        let band = max(0, exposed)
        let pad = max(0, extend)

        var rect: CGRect
        switch edge {
        case .left:
            rect = CGRect(x: v.minX, y: collapsed.minY, width: band + pad, height: collapsed.height)
        case .right:
            rect = CGRect(x: v.maxX - band - pad, y: collapsed.minY, width: band + pad, height: collapsed.height)
        case .top:
            rect = CGRect(x: collapsed.minX, y: v.maxY - band - pad, width: collapsed.width, height: band + pad)
        case .bottom:
            rect = CGRect(x: collapsed.minX, y: v.minY, width: collapsed.width, height: band + pad)
        }

        // 超出基准矩形的部分裁掉（例如上边缘被菜单栏遮挡时）。
        rect = rect.intersection(v)

        // 暴露宽度为 0 时退化为屏幕边缘 1pt 的细线，保证仍可触发。
        if rect.isEmpty {
            let spanY = min(max(collapsed.height, 1), v.height)
            let spanX = min(max(collapsed.width, 1), v.width)
            switch edge {
            case .left:
                rect = CGRect(x: v.minX, y: collapsed.minY, width: 1, height: spanY)
            case .right:
                rect = CGRect(x: v.maxX - 1, y: collapsed.minY, width: 1, height: spanY)
            case .top:
                rect = CGRect(x: collapsed.minX, y: v.maxY - 1, width: spanX, height: 1)
            case .bottom:
                rect = CGRect(x: collapsed.minX, y: v.minY, width: spanX, height: 1)
            }
            rect = rect.intersection(v)
        }
        return rect
    }

    /// 展开态窗口的"离开判定"区域：从停靠侧向内缩进 `inset`，
    /// 避免鼠标停在触发区里导致来回抖动。
    public static func leaveRect(
        expanded: CGRect,
        edge: Edge,
        inset: CGFloat
    ) -> CGRect {
        var rect = expanded
        let inset = max(0, inset)
        switch edge {
        case .left:
            rect.origin.x += inset
            rect.size.width -= inset
        case .right:
            rect.size.width -= inset
        case .top:
            rect.origin.y += inset
            rect.size.height -= inset
        case .bottom:
            rect.size.height -= inset
        }
        rect.size.width = max(0, rect.size.width)
        rect.size.height = max(0, rect.size.height)
        return rect
    }

    /// `leaveRect` 的便捷入口：缩进量 = 暴露宽度 + 触发区延伸。
    public static func leaveRect(
        expanded: CGRect,
        edge: Edge,
        exposed: CGFloat,
        extend: CGFloat
    ) -> CGRect {
        leaveRect(expanded: expanded, edge: edge, inset: max(0, exposed) + max(0, extend))
    }
}