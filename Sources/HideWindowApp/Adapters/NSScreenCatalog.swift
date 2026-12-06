import AppKit
import HideWindowCore

/// 屏幕目录适配器：全项目唯一读取 `NSScreen` 的地方（CONVENTIONS 禁止其他层直接用）。
///
/// `NSScreen` 必须在主线程访问，`snapshot()` 只应被主线程调用。
final class NSScreenCatalog: ScreenCatalog {

    func snapshot() -> ScreenSnapshot {
        let screens = NSScreen.screens
        let primary = screens.first { $0.frame.origin == .zero } ?? screens.first
        let primaryMaxY = primary?.frame.maxY ?? 0

        let spaces = screens.compactMap(Self.space(for:))
        if spaces.isEmpty {
            Log.screen.error("没有读到任何屏幕，停靠将不可用")
        }
        return ScreenSnapshot(spaces: spaces, primaryMaxY: primaryMaxY)
    }

    private static func space(for screen: NSScreen) -> ScreenSpace? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else {
            Log.screen.error("屏幕缺少 NSScreenNumber，跳过")
            return nil
        }
        return ScreenSpace(
            id: number.uint32Value,
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            scale: screen.backingScaleFactor,
            isPrimary: screen.frame.origin == .zero
        )
    }
}