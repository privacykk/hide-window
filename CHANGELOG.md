# Changelog

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，
版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

## [0.2.2] - 2026-12-06

### Added

- **GitHub Actions 自动发布**：只在 `main` 收到 push 时触发，依次跑私有 API 检查与
  单测、用 `package-dmg.sh` 打通用二进制 DMG、创建 GitHub Release 并附 SHA-256。
  Release 正文由 `Scripts/release-notes.sh` 生成「简洁版功能变更点」：只保留本文件每条
  变更的标题、按新增/修复/变更分组；本文件没内容时退化为 Conventional Commits 归类。
  同一版本重复推送会自动改用 `v<版本>-ci.<构建号>` tag，不覆盖旧 Release。
- **收起条浮层**（用户报告「条带被前台应用盖住 / 看起来像没渲染」）：前台应用铺满屏幕时，
  停靠窗口露出的那条边会被盖住，公开 API 无法把别人的窗口提到前台应用之上——
  由本应用自己画一条浮层兜底。面板用 `NSPanel` + `level = .statusBar`
  + `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]`
  + `ignoresMouseEvents`（与 `FeedbackHUD` 同一套配置），内容是停靠应用图标，
  左右边约 12pt、上下边约 6pt，按条带矩形自适应、淡入淡出。
  新设置项 `hw.strip.overlay`：关闭 / **仅被遮挡时（默认，正常情况视觉零变化）** / 总是显示
  （后者也能兜住"应用把自己边缘渲染成空白"）。展开 / 动画 / 别的 Space / 停用 / 无权限时一律不显示。
  `Scripts/smoke-strip.sh` 在真机创建浮层并复核层级、位置、是否在当前 Space 可见。
- **收起时归还键盘焦点**：展开时为置顶激活了目标应用后，鼠标离开、窗口收起时把焦点
  还给展开前的前台应用（新设置项 `hw.reveal.restoreFocus`，默认开）。
  只有"前台仍是目标应用"时才还——用户中途自己切到别处就不动。

### Fixed

- **锁屏 / 屏幕睡眠后停靠的应用"弹不出来"（用户报告，已在本机复现）**：
  复现路径是「停靠一个窗口 → 锁屏 → 解锁」——锁屏约 0.3s 后，AX 读目标应用的
  `kAXWindows` 会返回空数组（窗口明明还在，只是锁屏期间 AX 看不见）。旧逻辑在对账时
  把"句柄失效 + 重绑失败"连续 3 拍（1.5s）当成"窗口已关闭"，直接删掉停靠记录；
  记录一删，窗口还留在屏幕外的收起位置，悬停再也不会展开，只能重新停靠。
  修复分三层：
  - **锁屏 / 屏幕睡眠感知**：新增 `screensDidSleep/Wake`、`sessionDidResignActive/BecomeActive`
    与登录窗口 `com.apple.screenIsLocked/Unlocked` 观察者。非活动期间暂停悬停判定、
    窗口探测与写入（系统本来也会拒绝），但**一条记录都不删**；解锁后统一回写位置、
    刷新可见性并恢复轮询
  - **重绑结果分三态**：`WindowProbe.rebind` 不再只回 `AXWindow?`，而是区分
    「应用已退出 / 窗口列表读不到 / 列表可读但没匹配」。只有应用退出、或列表可读且
    窗口服务器里也确实没有该窗口时才允许移除；列表为空 / 读不到 / 系统非活动一律保留记录
    并持续重试（实测锁屏 3 秒、8 秒后记录都还在）
  - **移除前的时间门槛**：窗口确认关闭后也要等约 5–10 秒才移除，给应用重建窗口留时间；
    关键生命周期日志（暂停/恢复、重绑、移除记录）提升到 `notice`，以后能直接从
    `log show` 追到"哪一步把记录弄丢了"

- **`StripOverlayController` 的并发警告（Swift 6 语言模式下是错误）**：`StripPresenter` 是
  nonisolated 协议，实现类却是 `@MainActor`，编译期报 `ConformanceIsolation`——
  「主线程隔离的方法去满足非隔离的协议要求」。浮层端口本来只有主线程用法
  （建 `NSPanel`、跑 `NSAnimationContext`，调用方 `DockCoordinator` 也是 `@MainActor`），
  因此把 `StripPresenter` 协议本身标成 `@MainActor`，让要求与实现在同一隔离域；
  `Tools/CoordinatorSmoke` 的 `FakePresenter` 同步加上 `@MainActor`。现在整个 App 编译零警告
- **`Scripts/build-app.sh` 失败时说明不清**：加了 `errtrace` + `ERR` 陷阱，失败时打印出错行号与
  命中的命令，并清掉只有空壳、没有可执行文件的半成品 `.app`；链接后补一条兜底断言，
  不会再出现「留着一个空 `HideWindow.app`、却不知道到底哪一步挂了」的情况
- **`Scripts/package-dmg.sh` 构建失败的诊断**：`xcodebuild` 现在把日志同时写到
  `build/dmg/xcodebuild.log` 与终端；失败时按日志内容给出可执行的处理办法——
  最常见的是受限终端 / 沙箱里 `~/Library/Caches/org.swift.swiftpm` 不可写
  （SwiftPM 解析本地包要写清单缓存，构建在第 0 步就挂，表现为「脚本跑完没有 dmg」），
  提示改成在普通终端重跑或用 `--skip-build` 复用已构建产物
- **停靠后长时间会"失活"（用户报告）**：条带消失 / 鼠标怎么划都不展开 / 只能重新停靠才恢复。
  根因是三条"过早就放弃"的逻辑，外加系统把后台菜单栏应用降频：
  - **句柄失效被当成窗口关闭**：`AXUIElement` 在应用重建窗口（浏览器刷新 / Electron 重载）、
    切 Space、休眠唤醒后都会失效，旧逻辑直接 `windowClosed` 删记录 → 轮询停掉。
    现在先按「进程 + 标题 + 位置就近」重新绑定同一条窗口并回写位置，连续 3 次认不回来才移除记录
  - **位置被搬走就取消停靠**：唤醒后系统/应用普遍会把窗口位置改回自己记住的值，
    旧逻辑"连续 3 次对不上就取消"直接把记录删掉，窗口留在屏外。
    现在先回写停靠位置（最多约 3 秒）；只有"鼠标就在窗口里、且这一拍鼠标确实在动"连续两拍成立
    才判为用户拖动（B1）；取消前若窗口已跑到屏外（可见 < 50%）先恢复原位——不允许"记录删了、
    窗口还在屏外"
  - **唤醒后不重排**：现在 `didWakeNotification` 会收起展开态并重新回写所有停靠位置
  - **App Nap**：菜单栏应用长时间没有可见窗口会被系统降频/挂起定时器。轮询期间用
    `ProcessInfo.beginActivity(.userInitiatedAllowingIdleSystemSleep)` 禁止 App Nap（不影响闲置休眠），
    对账定时器还会顺手把意外停止的悬停轮询重新拉起来
- **展开的窗口不在最上层（用户报告）**：鼠标滑入后窗口在别的窗口"下一层"。
  公开 API 下跨应用置顶只有两条路：`kAXRaiseAction`（只在同一应用内有效）与激活目标应用
  （会抢键盘焦点）。现在展开前恒发 `AXRaise`，并按新设置项 `hw.reveal.zOrder`
  （默认「被遮挡时切到前台」）决定是否激活：用 `CGWindowListCopyWindowInfo` 的「前 → 后」顺序
  判断展开后的窗口会不会被**别的应用**盖住（遮挡面积 ≥ 2%，同应用的兄弟窗口不算），
  只在真的被盖住时才激活应用并聚焦该窗口。目标窗口不在当前 Space 时一律不激活（否则会切 Space）
- **其他 Space / 被隐藏的停靠窗口不参与触发**（B6 的公开 API 近似实现）：
  用 `kCGWindowIsOnscreen` + 「进程 + 位置最近」认窗口；明确不可见的停靠项不触发展开，
  展开态直接收起。认不出窗口时按"可见"处理（宁可维持老行为，也不让功能整体失灵）

- **覆盖安装 / 重新构建后辅助功能要重复授权**（用户报告）：根因是 ad-hoc 签名的默认
  指定要求（DR）是 `cdhash H"..."`，而 cdhash 是代码哈希、每次构建都变，TCC 记录的旧 DR
  不再匹配 → 系统设置里看着已勾选、实际已失效，于是又弹一次授权。
  现在 ad-hoc 签名会显式嵌入与代码哈希无关的稳定 DR
  `designated => identifier "com.kevin.hidewindow"`（bundle id 从产物 `Info.plist` 读取，
  不硬编码），`codesign -d -r-` 输出 identifier，**重建 / 覆盖安装后授权保留**。
  `build-app.sh` 与 `package-dmg.sh` 的 ad-hoc 路径默认走稳定 DR，`--legacy-adhoc` /
  `--signing legacy-adhoc` 可退回旧行为做对比；`Scripts/sign-stable.sh` 给 Xcode 产物
  （Sign to Run Locally 仍是 cdhash）补稳定签名。从旧版本迁移只需
  `tccutil reset Accessibility com.kevin.hidewindow` 一次，之后长期有效
- **每次启动都弹系统授权提示**：改为每个应用版本最多自动弹一次
  （`hw.permission.lastAutoPromptVersion` 记录 `版本 (构建号)`），其余情况走菜单栏
  「授予辅助功能权限…」与设置页引导，不再反复打扰

### Added

- **全新应用图标**（用户要求重新设计）：深海军蓝→靛蓝紫 squircle 上，一块冰蓝窗口被右缘的
  青薄荷「收纳条」切掉右角，隐喻「窗口被推入屏幕边缘、压成一条」的核心动效。
  `Tools/IconGen/main.py` 纯代码绘制（Pillow，4× 超采样），`Scripts/generate-icon.sh`
  一条命令重出 1024 PNG / 10 尺寸 `Assets.xcassets` / `AppIcon.icns` / 深浅桌面多尺寸预览；
  Xcode 工程接入 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`，`build-app.sh` 路径
  嵌入 `AppIcon.icns` 并写 `CFBundleIconFile`。预览：`Resources/icon-preview.png`
- `Scripts/lib-signing.sh`：签名辅助库（稳定 DR 生成、签名、`--strict` 校验、稳定性断言），
  `build-app.sh` / `package-dmg.sh` / `sign-stable.sh` / `smoke-signing.sh` 共用
- `Scripts/smoke-signing.sh`：签名稳定性回归——构建两次，断言两次 DR 完全相同、不含
  cdhash、等于 `identifier "com.kevin.hidewindow"` 且签名校验通过
- `Scripts/sign-stable.sh`：给已有 `.app`（例如 Xcode 产物）补稳定签名，保留 entitlements

### Changed

- **设置页重做**（用户要求美化 / 统一风格）：页头改为「应用图标 + 名称 + 一句话说明 + 启用状态胶囊」；
  分组改成「小节标题（SF Symbol + 次要色）+ 圆角卡片」，浅色=浅灰页 + 白卡片、深色=深灰页 +
  稍亮卡片（系统的 window/control 背景色在 macOS 13 上同为纯白或纯深灰，直接叠加卡片会"消失"）；
  所有设置行统一为「标题在左、控件在右、说明整行在下方」，分隔线 0.5pt 且与文字左缘对齐；
  下拉框一律右对齐；滑块行标题与数值同行、滑块独占下一行，并改为「无 step + 取整写回」——
  带 `step` 的 SwiftUI 滑块会在轨道正下方画一排刻度点，视觉上像每个滑块下面多了一条横线；
  快捷键改用键帽样式；
  底部固定页脚放版本 / Bundle ID / 恢复默认设置，窗口改为 600×700 并整页滚动。
  设置键名、位掩码与恢复默认值的行为完全不变
- `build-app.sh` / `package-dmg.sh` 的输出改为打印「签名方式 / 指定要求 / 稳定性（stable=yes|no）」，
  稳定断言失败直接报错；`package-dmg.sh` 增加图标产物断言（`Assets.car` / `AppIcon.icns`
  缺一即失败）
- DMG 内的 app 现在带自定义图标与稳定签名（`arm64 + x86_64` 通用二进制）
- 文档：`ENVIRONMENT.md` 重写「签名与辅助功能授权」（原理 / 验证 / 迁移 / 常见问题）；
  `docs/06` 更新权限流程与文案表；README 补「应用图标」与回归命令

## [0.2.1] - 2026-12-06

### Fixed

- **设置窗口打不开**（用户报告）：根因是 `LSUIElement`（仅菜单栏）应用没有应用菜单，
  SwiftUI 的 `Settings { }` 场景不会被实例化，`NSApp.sendAction("showSettingsWindow:")`
  在响应链里找不到目标 → 静默返回 false，点「设置…」什么都不发生。
  改为 `SettingsWindowController` 自己持有 `NSWindow` + `NSHostingController`：
  激活应用后前置窗口、记住用户拖动过的位置、重复打开复用同一个窗口；
  打开时临时切到 `.regular`（装一份最小主菜单，⌘W / ⌘Q / ⌘, 可用，窗口有正常标题栏），
  关窗后回到 `.accessory`（不常驻 Dock）
- **轻提示浮层重做**（用户要求美化）：毛玻璃胶囊 + 1px 高光描边 + 系统投影，
  左侧按语义着色的 SF Symbol（成功 / 失败 / 信息），13pt 半粗文本；
  出现时自上方 10pt 滑入淡入（0.2s 缓出），1.9s 后上浮淡出；
  显示在**鼠标所在那块屏**的顶部居中并避开菜单栏；深色毛玻璃配 `vibrantDark`，
  浅色模式下也不会出现"黑字压深底"
- 错误提示现在也会弹浮层（橙色警告图标 + 蜂鸣），不再只有声音

### Added

- `Scripts/build-app.sh`：一条命令构建 `build/app/HideWindow.app`，签名参数与 Xcode 对齐
  （同 bundle id、`--options runtime`、Debug 带 `get-task-allow`、Info.plist 键取自工程设置），
  并**自动优先使用钥匙串里的 Apple Development / Developer ID 证书**；没有证书时退回 ad-hoc 并
  明确说明"每次重建都要重新授权"的原因（TCC 判据是 cdhash）
- `Scripts/smoke-ui.sh` + `Tools/SettingsWindowSmoke`：在独立进程里真正创建设置窗口与浮层，
  断言"窗口可见 / 有 SwiftUI 内容 / 只保留一个窗口 / 浮层毛玻璃与对比度 / 不越出可见区"。
  这类 bug 编译期发现不了，真机点菜单又慢，用它可以秒级回归

## [0.2.0] - 2026-12-06

M2「悬停展开 / 收起」落地，并把「窗口状态判定」这一类最容易把窗口永久留在屏外的坑整体修掉。

### Added

- **Domain：`DockPreferences`** —— 设置项从 App 层搬进纯逻辑层，构造时自动夹取到合法范围
  （越界、NaN、非法帧率都有单测），键名与 `docs/05` 一一对应
- **Domain：`ModifierMask`** —— 与平台无关的修饰键位掩码，供「展开/收起修饰键」门控使用
- **Domain：`HoverResolver`** —— 纯函数化的悬停判定：触发区命中、迟滞带保持、修饰键门控、
  同屏展开互斥、两条触发区交界处不动作
- **Domain：`AnimationPlanner`** —— 缓入缓出插值 + 帧数上限（40 帧），供分帧写窗口位置使用
- **Domain：`DockStateMachine`** —— 显式状态机：`dock/undock/pointerTick/windowClosed/
  windowMinimized/windowFullScreen/windowMovedExternally/screensChanged/spaceChanged/
  preferencesChanged/permissionLost` 事件 → `DockCommand` + `DockNotice`，
  副作用以命令值返回，可整段回放测试
- **App：`NSEventPointerSource`** —— 轮询指针位置与修饰键，不需要输入监控权限
- **App：`HoverLoop`** —— 指针轮询节拍（帧率可配 15/30/60），无停靠项时停止（空载不耗电）
- **App：`AnimationDriver`** —— 分帧写窗口位置，支持打断后从"当前实际位置"续接、末帧补写
- **App：`FeedbackHUD`** —— 自绘轻提示浮层（不申请通知权限），受 `hw.showNotifications` 控制
- **App：完整设置面板** —— 通用 / 几何 / 行为三组，共 15 项，改完即时生效（无需重启）
- **App：菜单栏** —— 「启用停靠」开关、停靠列表显示所在边与展开状态、「重试恢复未能归位的窗口」
- **Tools：`CoordinatorSmoke` + `Scripts/smoke-coordinator.sh`** —— 用假 Ports 跑通
  「停靠 → 悬停展开 → 离开收起 → 取消恢复」整条链路，11 个场景，不需要 Xcode/GUI/权限
- 单测 56 → 118 条（悬停、动画、状态机回放、设置夹取、跨屏恢复）

### Fixed

- **悬停判定不再抖动**：`TriggerSolver` 的"离开判定"从「向内缩进」改为**向外扩迟滞带**
  （`hoverRect`）。旧写法会把"刚触发展开时鼠标所在的贴边条带"排除在保持区外，
  展开/收起会在同一帧反复触发
- **"没读到"不再等于"窗口已关闭"**：`WindowProbe` 改为返回
  `alive / gone / unresponsive`，只有确认进程/窗口消失才移除记录
- **外部拖动误判**：判定阈值从 3pt 提到 8pt、需连续 3 次一致，并与「已写入 / 已下发 / 收起 /
  展开」四个基线比对，避免 Electron / Java 类应用回读差几 pt 就被当成用户拖动
- **恢复失败不再丢记录**：窗口没放回原位就进「待恢复」队列，退出前最多等 2.5s，
  之后仍可从菜单栏重试（此前会直接清空记录，窗口永久停在屏外）
- **菜单项禁用真正生效**：关闭 `NSMenu.autoenablesItems`，权限未授予或停用停靠时菜单项确实置灰（B14）
- **失败提示不再被吞**：菜单栏 tooltip 不再被紧接着的状态刷新覆盖，错误信息能看见
- **B15 只提示一次**：AX 写入失败按 PID 去重，不再连按快捷键就反复提示
- **动画末帧保证落地**：写入拥塞时挂起最后一帧，等上一帧回来补写（此前会停在动画中途）
- **AX 请求有兜底超时**：每条请求额外挂 800ms 主线程兜底，目标应用彻底卡死时上层不会永远等
- **菜单路径能拿到窗口**：前台是本应用时回退到"最近一个外部前台应用"（此前从菜单点击
  会报"没有可停靠的前台窗口"）
- **跨屏窗口取消停靠不再被强制居中**：恢复判定改为"跨所有屏幕的覆盖率 ≥ 80%"
- **超屏窗口能回原位**：恢复判定不再用"窗口在单屏内的占比"（超屏窗口永远 < 80%）
- **切 Space / 唤醒 / 锁屏**：展开态一律收起；`hw.respectSpaces` 关闭时不收起
- **菜单打开期间**暂停悬停判定，避免在菜单里操作时窗口自己展开/收起（B12）
- 全局快捷键注册失败会明确提示（被其他应用占用时不再静默）
- 观察者按注册它的通知中心移除（此前 `NSWorkspace` 的观察者实际没被移除）
- 权限轮询定时器改用 `.common` 模式，菜单打开/窗口拖动期间不再暂停
- `HotkeyCenter.install` 可安全重入（先卸载旧 handler）
- **Xcode 工程漏登记 4 个新源文件**：`NSEventPointerSource` / `FeedbackHUD` / `AnimationDriver` /
  `HoverLoop` 只在 Build Phase 里、没进导航组，Release 构建会按工程根目录找文件而失败；
  已补进 `Adapters` / `Coordinator` 分组

### Changed

- 设置读取统一走 `DockPreferences`（补齐 `hw.modifier.*`、`hw.animation.duration`、
  `hw.maxExpandedPerScreen`、`hw.polling.fps`、`hw.respectSpaces` 等键）；
  App 层不再有第二份键名与夹取逻辑（原 `DockSettings.swift` 已删除）
- 停靠/取消的轻提示改为应用内浮层（docs/06 与本文件原写"系统通知"，现已明确用自绘浮层，免授权）
- 菜单栏「取消全部停靠」保持在菜单内（不占用全局快捷键），设置面板文案同步

## [0.1.0] - 2026-12-05

### Added

- Domain 层：`Edge`、`ScreenSpace`、`PlacementSolver`、`TriggerSolver`、`ScreenPicker`、`CoordinateConverter`
- 33 条单元测试：四边几何、触发区裁剪与退化、多屏（含负坐标）、坐标互逆换算
- clean-room 规格包：行为规格、架构设计、公开 API 对照、路线图与测试计划
- MIT 许可、`THIRD-PARTY.md`、`TODO.md`

### 变更（M1 停靠）

- Domain：新增 `DockPlanner`（停靠方案）与 `RestorePlanner`（恢复目标 / 主屏居中兜底），
  `ScreenPicker.visibleRatio` 支持 80% 可见阈值判定；单测 33 → 56 条
- App：新增 `AXWindowService`（枚举焦点窗口、读写几何、Cocoa ⇄ AX 换算、串行队列 + 0.25s 超时）
- App：新增 `DockCoordinator`，实现停靠 / 换边 / 取消 / 全部取消，退出前自动恢复窗口
- App：新增 `NSScreenCatalog`、`HotkeyCenter`（Carbon 全局快捷键）
- App：菜单栏改为真实动作，新增「已停靠 N 个窗口」列表与权限状态提示
- 打包：`Scripts/package-dmg.sh`（Release 通用二进制 → 签名 → DMG → SHA-256）
- 工程文档：`ENVIRONMENT.md`、`CONVENTIONS.md`、`CONTRIBUTING.md`、`docs/05`、`docs/06`