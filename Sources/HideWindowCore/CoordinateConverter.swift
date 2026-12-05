import CoreGraphics

/// Cocoa 全局坐标（左下原点、Y 向上）与 AX 全局坐标（主屏左上原点、Y 向下）的换算。
///
/// 只在适配器边界调用；Domain 层永远只见 Cocoa 坐标。
public enum CoordinateConverter {

    /// Cocoa 的 y → AX 的 y。
    public static func axY(
        fromCocoa cocoaY: CGFloat,
        windowHeight: CGFloat,
        primaryMaxY: CGFloat
    ) -> CGFloat {
        primaryMaxY - cocoaY - windowHeight
    }

    /// AX 的 y → Cocoa 的 y（与上式互逆）。
    public static func cocoaY(
        fromAX axY: CGFloat,
        windowHeight: CGFloat,
        primaryMaxY: CGFloat
    ) -> CGFloat {
        primaryMaxY - axY - windowHeight
    }

    /// Cocoa 矩形 → AX 矩形（X 不变，Y 以主屏顶边为轴翻转）。
    public static func axRect(fromCocoa rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryMaxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// AX 矩形 → Cocoa 矩形。
    public static func cocoaRect(fromAX rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryMaxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}