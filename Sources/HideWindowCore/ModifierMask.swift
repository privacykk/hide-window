import Foundation

/// 修饰键位掩码（与平台无关）。
///
/// Domain 层不 import AppKit，因此不能直接用 `NSEvent.ModifierFlags`；
/// 适配器在边界处把系统值映射成这个纯值类型，Domain 与设置层只认它。
public struct ModifierMask: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let shift = ModifierMask(rawValue: 1 << 0)
    public static let control = ModifierMask(rawValue: 1 << 1)
    public static let option = ModifierMask(rawValue: 1 << 2)
    public static let command = ModifierMask(rawValue: 1 << 3)

    /// 本应用关心的全部修饰键（用于剔除 CapsLock / Fn 等无关位）。
    public static let all: ModifierMask = [.shift, .control, .option, .command]

    /// 是否没有任何修饰键要求（注意不要覆盖 `OptionSet.isEmpty`）。
    public var isNeutral: Bool {
        intersection(.all).isEmpty
    }

    /// 判断「用户当前按住的键」是否满足本掩码的要求。
    ///
    /// 空掩码表示"不需要任何键"，永远满足。
    public func isSatisfied(by pressed: ModifierMask) -> Bool {
        isNeutral || pressed.intersection(.all).isSuperset(of: intersection(.all))
    }

    /// 只保留本应用关心的位，避免比较时被 CapsLock 等无关位干扰。
    public func normalized() -> ModifierMask {
        intersection(.all)
    }

    /// 用于菜单与日志的符号文案，顺序固定为 ⌃⌥⇧⌘。
    public var symbolDescription: String {
        var text = ""
        if contains(.control) { text += "⌃" }
        if contains(.option) { text += "⌥" }
        if contains(.shift) { text += "⇧" }
        if contains(.command) { text += "⌘" }
        return text
    }

    /// 人类可读名称（用于设置界面）。
    public var displayName: String {
        isNeutral ? "无" : symbolDescription
    }
}