# 03 · 公开 API 对照表

> 目的：证明"完整版功能"**全部可以用公开 API 实现**，不需要任何私有框架。
> ⚠️ 文末附录（§7）只给决策者看，**不要给实现者看**。

---

## 1. 能力 → 公开 API

| # | 能力 | 公开 API | 权限 | 备注 |
|---|---|---|---|---|
| 1 | 枚举某个应用的窗口 | `AXUIElementCopyAttributeValue(kAXWindowsAttribute)` | 辅助功能 | 只枚举 AX 可见窗口，够用 |
| 2 | 枚举屏幕上的所有窗口（含不可见/其他空间） | `CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements])` | 无 | 只取 `kCGWindowNumber / kCGWindowOwnerPID / kCGWindowBounds / kCGWindowLayer / kCGWindowIsOnscreen` |
| 3 | 窗口标题 | `kAXTitleAttribute` | 辅助功能 | ⚠️ 不要用 `kCGWindowName`：macOS 10.15+ 需屏幕录制权限 |
| 4 | 读窗口位置/尺寸 | `kAXPositionAttribute` + `kAXSizeAttribute`（需 `AXValueGetValue`） | 辅助功能 | 分两次读并校验 |
| 5 | 写窗口位置/尺寸 | `AXUIElementSetAttributeValue` + `AXValueCreate` | 辅助功能 | 部分 App 拒绝，需容错 |
| 6 | 前台应用 | `NSWorkspace.shared.frontmostApplication` | 无 | — |
| 7 | 焦点窗口 | `kAXFocusedWindowAttribute` | 辅助功能 | — |
| 8 | 窗口 PID → 应用 | `NSRunningApplication(processIdentifier:)` | 无 | — |
| 9 | 应用图标 | `NSRunningApplication.icon` / `NSWorkspace.icon(forFile:)` | 无 | 替代缩略图的零权限方案 |
| 10 | 屏幕列表与几何 | `NSScreen.screens`、`frame`、`visibleFrame`、`backingScaleFactor`、`localizedName`、`NSScreenNumber` | 无 | 稳定标识用 `NSScreenNumber` |
| 11 | 屏幕变更通知 | `NSApplication.didChangeScreenParametersNotification` | 无 | 拔插/改分辨率 |
| 12 | 指针位置 | `NSEvent.mouseLocation`（轮询） | 无 | 不需要输入监控 |
| 13 | 修饰键状态 | `NSEvent.modifierFlags` | 无 | — |
| 14 | 当前空间切换 | `NSWorkspace.activeSpaceDidChangeNotification` | 无 | 公开但有已知时序抖动，需去抖 |
| 15 | 窗口是否在当前空间可见 | 组合判定：`kCGWindowIsOnscreen` + `kAXMinimizedAttribute` + 矩形归属屏 | 辅助功能 | 无单一公开 API，用组合近似。已落地：`CGWindowListCopyWindowInfo` 的 `kCGWindowIsOnscreen` + 按「所属进程 + 位置最近」认窗口（`WindowZOrder.match`），见 TODO B6 |
| 16 | 最小化 / 全屏判定 | `kAXMinimizedAttribute`、`kAXFullScreenAttribute` | 辅助功能 | — |
| 17 | 激活窗口 | `kAXRaiseAction` 或 `NSRunningApplication.activate()` | 辅助功能 | 不抢焦点时只用前者。已落地：`kAXRaiseAction` 恒发；另按窗口层级判定仅在被遮挡时用 `AXFrontmost`（失败退回 `NSRunningApplication.activate`）。⚠️ 后台应用的窗口靠 `AXRaise` **无法**越过前台应用，这是公开 API 的硬限制 |
| 18 | 全局快捷键 | `RegisterEventHotKey`（Carbon，仍受支持）或 MIT 库 | 无 | 不需要输入监控 |
| 19 | 轻提示 | `UNUserNotificationCenter`（需 app bundle + bundle id）或自绘浮层 | 无 | 自绘可避开授权询问 |
| 20 | 开机自启 | `SMAppService.mainApp`（macOS 13+） | 无 | 部署目标需 ≥ 13 |
| 21 | 设置持久化 | `UserDefaults` / JSON 文件 | 无 | 用值类型 + 编解码 |
| 22 | 窗口移动动画 | 分帧写 `AXPosition`（见 02 §5） | 辅助功能 | 不截图即可有"动画感" |
| 23 | 屏幕边缘的视觉兜底条（前台应用盖住条带时） | `NSPanel` + `level = .statusBar` + `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]` + `ignoresMouseEvents` | 无 | 自己的窗口可以随便定层级；这一层与 `FeedbackHUD` 共用配置，`Scripts/smoke-strip.sh` 有真机断言 |
| 24 | 应用图标（浮层 / 提示用） | `NSRunningApplication.icon` | 无 | 不截图、不要屏幕录制权限 |

---

## 2. 权限矩阵

| 权限 | 是否需要 | 说明 |
|---|---|---|
| 辅助功能（Accessibility） | ✅ 必须 | 读写其他应用窗口的唯一途径；引导用户到系统设置并提示重启 |
| 屏幕录制（Screen Recording） | ❌ 不需要 | 只有做缩略图预览才需要，本方案用 App 图标替代 |
| 输入监控（Input Monitoring） | ❌ 不需要 | 只有做全局鼠标事件监听才需要，本方案用轮询 |
| Apple 事件（Apple Events） | ❌ 不需要 | 不用 AppleScript 控制其他 App |
| 通知 | 可选 | 用自绘浮层可完全免授权 |

> 只申请 1 项权限，是相对同类工具的显著优势：安装门槛低、隐私说明简单。

---

## 3. 私有 API 禁用清单

以下符号**一律不得出现**在代码中（它们来自逆向工程，既无法上架，也随系统升级失效）：

```
CGSMainConnectionID            CGSHWCaptureWindowList
CGSGetWindowOwner              CGSGetConnectionPSN
CGSCopyManagedDisplaySpaces    CGSSetWindowTags
SLPSMode / SkyLight.framework  _silgen_name("CGS…")
```

检查方式：构建后 `nm -u` 检查私有符号；CI 里 grep `_silgen_name` 与 `SkyLight` 必须为 0。

---

## 4. 可直接复用的第三方依赖（均为 MIT，不需重写）

| 依赖 | 用途 | 许可 |
|---|---|---|
| Defaults | 强类型设置持久化 | MIT |
| KeyboardShortcuts | 快捷键录制与注册 | MIT |
| LaunchAtLogin-Modern | 开机自启封装 | MIT |

> MIT 允许闭源商用，只要保留其版权与许可声明（随 App 附 THIRD-PARTY 文件）。
> ⚠️ 依赖请**锁定版本号**，不要用 branch/main 引用，否则构建不可复现。

---

## 5. 风险与缓解

| 风险 | 影响 | 缓解 |
|---|---|---|
| 部分 App 拒绝改窗口大小/位置 | 停靠失败 | 只移动不改尺寸；失败提示一次；维护已知不兼容列表 |
| 全屏 App 的窗口矩形等于屏幕 | 停靠逻辑异常 | 检测全屏属性，直接跳过/取消停靠（B4） |
| `activeSpaceDidChangeNotification` 抖动 | 误收起 | 去抖 150ms 后再处理 |
| AX 调用卡顿 | 界面卡死 | 消息超时 0.25s + 串行队列 + 失败降级 |
| 多屏缩放比不同 | 条带视觉厚度不一致 | 全程按点计算，渲染交给系统 |
| 轮询帧率高导致耗电 | 用户抱怨 | 无停靠项即停轮询；帧率可配；动画结束即回落 |
| 刘海/菜单栏遮挡上边缘 | 触发区不可见 | 以可见区为基准；覆盖菜单栏作为可选开关 |

---

## 6. 许可结论（clean-room 路径）

- 新项目**不含任何 GPL 代码**时，可自由选择 MIT / Apache-2.0 / 闭源商业许可。
- 一旦把上游任一文件搬进来，整体立刻受 GPL-3.0 约束，前功尽弃。
- 建议：新仓库第一行 commit 就带上 `LICENSE`（你自己选的许可）+ `THIRD-PARTY.md`（MIT 依赖清单）+ `docs/`（本规格包）。

---

## 7. 附录：上游文件清单（决策者自查用，不给实现者看）

这些文件是 GPL 污染源，**新项目里一个都不应出现**（连文件名都不要复用）：

| 上游文件 | 行数 | 来源 | 处理 |
|---|---|---|---|
| `Extensions/Api.swift` | 454 | Peninsula 100% 相同 | 删除，按 §1 第 1–8 项重写为适配器 |
| `Services/BackgroundWork.swift` | 86 | Peninsula 100% 相同 | 删除，用 GCD/async 自行实现 |
| `Extensions/AxEventHandler.swift` | 29 | 91% | 删除 |
| `Extensions/AxWindow.swift` | 174 | 80% | 删除 |
| `Extensions/CGWindow.swift` | 31 | 72% | 删除 |
| `Extensions/AxElement.swift` | 76 | 61% | 删除 |
| `Extensions/Applications.swift` | 93 | 57% | 删除 |
| `Extensions/Window.swift` / `Windows.swift` / `AxApplication.swift` / `Application.swift` / `CGGeometry+Extensions.swift` | 约 400 | 部分相似 | 一并重写，避免结构性雷同 |

> 自查命令：新仓库里 `grep -rn "CGS\|_silgen_name\|SkyLight"` 必须为空；
> 与上游做 `diff -r` 时不应存在同名文件。