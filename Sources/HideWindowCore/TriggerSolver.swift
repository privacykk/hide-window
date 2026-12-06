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

    /// 展开态的"保持展开"区域：窗口矩形向外扩 `slack` 作为迟滞带。
    ///
    /// 为什么是向外扩而不是向内缩（docs/01 §4.4 旧写法是向内缩，那是个 bug）：
    /// 触发展开时鼠标必然停在贴边条带里，而条带在展开矩形之内；
    /// 若把条带从判定区里扣掉，鼠标一进入就既"在触发区"又"不在保持区"，
    /// 展开/收起会在同一帧反复触发（抖动）。向外扩一段迟滞带后：
    /// - 鼠标在窗口内、或刚越过窗口边缘一小段 → 保持展开；
    /// - 鼠标真正离开到迟滞带之外 → 收起。
    public static func hoverRect(expanded: CGRect, edge: Edge, slack: CGFloat) -> CGRect {
        let slack = max(0, slack)
        guard slack > 0 else { return expanded }
        return expanded.insetBy(dx: -slack, dy: -slack)
    }
}
