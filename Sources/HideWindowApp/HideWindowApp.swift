import SwiftUI

/// 应用入口。菜单栏常驻（LSUIElement）。
///
/// 注意：设置窗口**不**依赖这里的 `Settings` 场景。
/// `LSUIElement` 应用没有应用菜单，SwiftUI 的 Settings 场景不会实例化，
/// `showSettingsWindow:` 选择器也找不到目标（这正是"设置页面打不开"的根因）。
/// 真正的窗口由 `SettingsWindowController` 自己管理；这里保留一个空的 `Settings`
/// 场景只是为了满足 `App` 协议必须有 `Scene` 的要求。
@main
struct HideWindowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
