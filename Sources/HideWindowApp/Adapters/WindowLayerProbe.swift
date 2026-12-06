import AppKit
import CoreGraphics
import HideWindowCore

/// 窗口层级探针：读 `CGWindowList`（公开 API，**不需要任何权限**）。
///
/// 为什么不用 AX：`AXWindowNumber` 没有公开；而窗口标题需要屏幕录制权限，
/// 与"只申请辅助功能一项权限"的原则冲突。所以这里只拿三样东西：
/// 所属进程、窗口矩形、是否在当前 Space 可见——恰好够做层级判定。
final class CGWindowLayerProbe: WindowLayerProbe {

    /// 本应用自己的窗口不参与判定（提示浮层、设置窗口都可能在鼠标附近）。
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    func windows(onScreenOnly: Bool, primaryMaxY: CGFloat) -> [WindowLayerEntry] {
        var options: CGWindowListOption = [.excludeDesktopElements]
        options.insert(onScreenOnly ? .optionOnScreenOnly : .optionAll)

        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            Log.screen.error("读取窗口列表失败")
            return []
        }

        var entries: [WindowLayerEntry] = []
        entries.reserveCapacity(list.count)

        for item in list {
            // 只看普通窗口层：菜单栏、Dock、浮动面板（HUD）都不该算"挡住了停靠窗口"。
            guard let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0 else {
                continue
            }
            guard let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid != ownPID
            else { continue }

            // 全透明窗口（很多应用会常驻一个不可见的 helper 窗口）不算遮挡。
            if let alpha = (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha <= 0.01 {
                continue
            }

            guard let bounds = item[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  width > 0, height > 0
            else { continue }

            // CGWindowList 的矩形是左上原点、Y 向下；Domain 一律用 Cocoa 左下原点。
            let cocoa = CoordinateConverter.cocoaRect(
                fromAX: CGRect(x: x, y: y, width: width, height: height),
                primaryMaxY: primaryMaxY
            )
            let isOnScreen = (item[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
            entries.append(WindowLayerEntry(owner: pid, frame: cocoa, isOnScreen: isOnScreen))
        }

        return entries
    }
}