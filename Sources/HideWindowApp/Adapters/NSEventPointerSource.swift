import AppKit
import HideWindowCore

/// 指针与修饰键采集。
///
/// 完全靠轮询 `NSEvent` 的静态属性实现，不需要任何权限、不装全局事件监听
/// （docs/03 §1 第 12、13 项）。坐标天然是 Cocoa 全局坐标（左下原点），
/// 与 Domain 层约定一致，不需要换算。
final class NSEventPointerSource: PointerSource {

    func pointerLocation() -> CGPoint {
        NSEvent.mouseLocation
    }

    func pressedModifiers() -> ModifierMask {
        let flags = NSEvent.modifierFlags
        var mask: ModifierMask = []
        if flags.contains(.shift) { mask.insert(.shift) }
        if flags.contains(.control) { mask.insert(.control) }
        if flags.contains(.option) { mask.insert(.option) }
        if flags.contains(.command) { mask.insert(.command) }
        return mask
    }
}