# TODO

优先级：P0 阻断、P1 本里程碑、P2 后续版本、P3 有空再说。
（2026-12-06：M2 悬停展开完成，本文件按现状重排。）

## 待确认（阻塞性）

| # | 事项 | 优先级 | 说明 |
|---|---|---|---|
| Q1 | 产品名 `hide-window` 商标与 App Store 可用性核查 | P1 | 暂定名；上架或正式发布前必须查重（含 GitHub、App Store、商标库） |
| ~~Q2~~ | ~~最低系统版本~~ | 已定 | **定案：macOS 13.5**（App target 部署目标）。SwiftPM 无法表达 `.v13_5`，`Package.swift` 保持 `.v13` 作下限 |
| Q5 | 默认快捷键 ⌘⇧←/→ 与文本编辑冲突 | P1 | 全局注册会抢走「选中到行首/行尾」。M6 做快捷键可配置时同步换默认值（候选：⌃⌥←/→）。当前只做提示，不改默认 |
| Q3 | 是否上架 Mac App Store | P2 | 走 App Store 需沙盒与权限策略调整，与"改其他应用窗口"天然冲突，预计只能官网分发 |
| Q4 | 是否需要 Windows/Linux 版本 | P3 | 当前架构的 Domain 层已与平台无关，理论可复用 |
| ~~Q6~~ | ~~B6「其他 Space 的停靠窗口不响应鼠标」~~ | 已实现 | 用 `CGWindowListCopyWindowInfo` 的 `kCGWindowIsOnscreen` + 「所属进程 + 位置最近」认窗口（`WindowZOrder.match`）：明确不在当前 Space 的停靠项不触发展开、展开态直接收起；认不出时按可见处理。跨屏 / 同一应用多窗口同尺寸重叠时仍可能认错，属近似方案 |
| Q7 | 上边缘覆盖菜单栏 + 刘海屏（B9） | P2 | `hw.topOverlapsMenuBar` 打开后条带可能落在刘海区域。规避需要 `NSScreen.safeAreaInsets` / `auxiliaryTopLeftArea`（macOS 12+），属 M3 收尾 |

## 功能待办

| # | 功能 | 优先级 | 说明 |
|---|---|---|---|
| F-010 | **快捷键可配置** | P1（M6） | `docs/05` 要求「可改、可清空」，键名 `hw.shortcut.<action>`。`HotkeyCenter` 需改成接受绑定列表并持久化 |
| F-011 | 开机自启（`SMAppService`） | P1（M6） | 键 `hw.launchAtLogin` 已读入 `DockPreferences`，缺写入与系统调用 |
| F-012 | 日志级别（`hw.log.level`） | P2 | `Log` 目前固定分级，无运行时开关；诊断导出依赖它 |
| F-013 | 本地化（中/繁/英） | P2（M6） | 目前用户可见文案硬编码在 `StatusBarController` / `DockCoordinator` / `SettingsView`；按 CONVENTIONS 应进 `Localizable.strings` |
| F-014 | 跨屏停靠 | P2（M4） | 键 `hw.allowCrossScreen` 已读入但未参与 `DockPlanner` 决策 |
| F-015 | 每屏多展开的可视化提示 | P3 | `hw.maxExpandedPerScreen` 调到 2–3 后没有任何"哪个窗口是活跃的"提示 |
| F-016 | 停靠窗口缩略图/图标预览 | P3 | 需屏幕录制权限，与"只申请一项权限"冲突，暂不做 |
| **F-001** | **拖动窗口到边缘自动停靠** | **P2（v2）** | 需要**输入监控**权限，与项目原则冲突。备选：轮询刚结束拖动的窗口判定贴边（现已有对账轮询基础，可复用） |
| F-002 | 停靠位置记忆（按 App 记住上次停靠边） | P2 | 键为 bundleId + 窗口标题哈希，注意隐私 |
| F-003 | 角落停靠（左上/右下等） | P3 | Domain 层需扩展 `Edge` 为组合类型 |
| F-004 | 停靠时自动隐藏菜单栏图标 | P3 | — |
| F-005 | 触控板手势触发停靠 | P3 | 权限成本高 |
| F-007 | 停靠窗口白名单/黑名单 | P2 | 解决"部分窗口拒绝移动"的体验问题（当前只提示一次） |
| F-008 | 诊断日志导出 | P2（M7） | 见 docs/02 §7 |

## 工程待办

| # | 事项 | 优先级 | 说明 |
|---|---|---|---|
| E7 | M1/M2 真机手测 | **P1** | Finder / Safari / 终端 / VS Code 各自停靠四边，验证：条带厚度、悬停展开无抖动、离开收起、取消回原位误差 ≤ 1pt、退出前恢复 |
| E10 | App 层单元测试 target | P1 | 现在 `Tests/` 只能测 `HideWindowCore`，Xcode 里 ⌘U 跑不到 App 逻辑。建议加 `HideWindowAppTests`（XCTest）并把 `Tools/CoordinatorSmoke` 的场景逐步搬进去 |
| E11 | 协作者冒烟测试接进 CI | P2 | `Scripts/smoke-coordinator.sh` 已可在无 GUI 环境跑，可和 `swift test` 一起进 CI |
| E4 | CI：构建 + `swift test` + 私有 API 静态检查 | P2 | 检查命令：`grep -rnE "CGSMainConnectionID\|CGSCopyManagedDisplaySpaces\|CGSetWindowTags\|_silgen_name\|SkyLight" Sources/` 必须为空 |
| E12 | `PreferenceStore` 抽象 | P2 | docs/05 要求"业务层不直接读 `UserDefaults`"，当前 `DockCoordinator.setEnabled` 直接写。抽一个读写+变更通知的小类型 |
| E13 | 严格并发检查 | P2 | App target 仍是 `SWIFT_VERSION = 5.0`（宽松并发规则）。建议加 `SWIFT_STRICT_CONCURRENCY = minimal` 并逐步清理 AX 回调的 Sendable 告警 |
| E14 | 减少空载 AX 读取 | P2 | 对账轮询已用"轻量快照"（不读标题）并跳过动画中的窗口；若 CPU 仍偏高，把对账降到 1s 或改用 `AXObserver` 事件 |
| E5 | 签名（Developer ID）+ 公证 | P2（M7） | 脚本参数已就绪，待证书。ad-hoc 稳定指定要求已完成（见已完成项），覆盖安装不再重复授权；剩下的是拿 Developer ID 证书 + 公证 |
| E6 | 演示 GIF 与官网/README 截图 | P2（M7） | — |

## 新增待办（2026-12-06 夜间这轮）

| # | 事项 | 优先级 | 说明 |
|---|---|---|---|
| ~~B-020~~ | ~~条带被前台应用窗口盖住~~ | 已完成 | 新增「收起条浮层」（`hw.strip.overlay`，默认仅被遮挡时）+ `Scripts/smoke-strip.sh` 真机复核层级/可见性 |
| ~~B-021~~ | ~~展开时激活应用后不归还焦点~~ | 已完成 | 新增 `hw.reveal.restoreFocus`（默认开）：收起时若前台仍是目标应用，把焦点还给展开前的应用 |
| E-015 | `WindowZOrder` 的误判兜底 | P2 | `CGWindowList` 与 AX 位置在个别应用（自绘标题栏 / 阴影偏移）上可能对不上；当前"认不出就按可见处理"是保守策略，可用日志统计长期观察 |
| E-016 | 真机回归：长时间失活 | P1 | 人为制造三种场景：① 目标应用重载窗口（浏览器刷新）② 切 Space 再回来 ③ 合盖唤醒，验证条带与悬停都还在 |
| E-017 | 真机回归：浮层全屏 Space | P1 | `smoke-strip.sh` 只能自动验证层级与可见性；**别的应用的全屏 Space** 是否被浮层盖住需要人眼确认（切到全屏应用看屏幕边缘） |
| E-018 | 浮层视觉打磨 | P2 | 目前是图标 + 很淡的圆角底；可再做：多应用时的堆叠、强调色、只在鼠标靠近时高亮 |

## 已完成（2026-12-06 这轮）

- [x] **M2 悬停展开/收起**：`HoverResolver`（触发区 + 迟滞带 + 修饰键门控 + 同屏互斥 + 交界不动作）
- [x] **分帧动画**：`AnimationPlanner` + `AnimationDriver`，支持打断后从实际位置续接、末帧补写
- [x] **指针轮询**：`NSEventPointerSource` + `HoverLoop`，无停靠项即停（空载不耗电），指针不动不做判定
- [x] **状态机落地**（E3）：`DockStateMachine` + 回放测试（S1–S12 对应场景均有用例）
- [x] **协调者回放测试**（E9）：`Tools/CoordinatorSmoke` + `Scripts/smoke-coordinator.sh`，11 个场景
- [x] **E8 窗口生命周期清理**：关闭 / 最小化 / 全屏 / 外部拖动 / 拔屏 / 切 Space / 唤醒 / 权限撤销
- [x] 设置面板（除快捷键、自启、日志级别外的全部键），改完即时生效
- [x] 轻提示浮层（自绘，免通知权限）
- [x] 修复：悬停抖动（`leaveRect` 方向反了）、"读不到 = 已关闭"误判、外部拖动阈值过紧、
      恢复失败丢记录、菜单项禁用失效、提示被刷新覆盖、B15 重复提示、动画末帧丢失、
      AX 请求无兜底超时、菜单路径取不到前台窗口、跨屏/超屏窗口恢复被强制居中、
      观察者移除用的通知中心不对、快捷键注册失败静默、`HotkeyCenter` 不可重入
- [x] **签名：ad-hoc 稳定指定要求**（修「覆盖安装 / 重建后辅助功能重复授权」）：
      `Scripts/lib-signing.sh` 生成并嵌入 `designated => identifier "<bundle id>"`，
      `build-app.sh` / `package-dmg.sh` 默认走稳定 DR（`--legacy-adhoc` 可退回旧行为），
      `sign-stable.sh` 给 Xcode 产物补签，`smoke-signing.sh` 两次构建回归；
      首次从旧 cdhash 条目迁移：`tccutil reset Accessibility com.kevin.hidewindow` 一次
- [x] **应用图标重做**：`Tools/IconGen/main.py` 纯代码绘制（Pillow，4× 超采样），
      `Scripts/generate-icon.sh` 重出 1024 PNG / 10 尺寸 appiconset / icns / 预览；
      Xcode 走 `Assets.xcassets`（`ASSETCATALOG_COMPILER_APPICON_NAME`），
      `build-app.sh` 嵌入 `AppIcon.icns` + `CFBundleIconFile`；预览 `Resources/icon-preview.png`
- [x] M1 代码：`DockPlanner` / `RestorePlanner`、`AXWindowService`、`DockCoordinator`、
      `NSScreenCatalog`、`HotkeyCenter`、DMG 打包脚本
- [x] M0：Domain 值类型与几何求解器、clean-room 规格包
- [x] **修「长时间停靠失活」**：句柄失效重绑（`WindowProbe.rebind`）、位置被搬走先回写、
      唤醒后重排、轮询期间禁 App Nap、拖动判定改"连续两拍确认"、取消停靠前先保证窗口在可见区
- [x] **修「展开窗口在下一层」**：`DockCommand.raise` + `WindowZOrder`（遮挡判定）+ 新设置项
      `hw.reveal.zOrder`（默认只在被遮挡时激活目标应用）+ `CGWindowLayerProbe`（`CGWindowList`，零权限）
- [x] **B6 近似实现**：不在当前 Space / 被隐藏的停靠窗口不触发展开、展开态自动收起
- [x] **条带浮层**（B-020）：`StripOverlay`（纯几何/策略）+ `StripOverlayController`（`NSPanel` `.statusBar`）
      + `hw.strip.overlay` 三档策略 + `Scripts/smoke-strip.sh`（真机窗口服务器复核）
- [x] **收起时归还焦点**（B-021）：`AppActivator` + `hw.reveal.restoreFocus`
- [x] 单测 118 → 154 条（`WindowZOrderTests` 新增 17 条 + 悬停/设置/状态机补充）、
      协调者冒烟场景 11 → 16（含句柄失效重绑、唤醒重排、Space 抑制、遮挡激活、拖动确认）