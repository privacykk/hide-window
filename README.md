# hide-window

> macOS 窗口贴边工具：把任意窗口停靠到屏幕的四条边缘，悬停自动展开、离开自动收起。
> 支持多显示器、上下左右四个方向。
>
> **项目名 `hide-window` 为暂定名**，商标与可用性尚未核查，随时可能变更。

---

## 状态

| 里程碑 | 内容 | 状态 |
|---|---|---|
| M0 | 规格冻结 + 骨架 + 几何单测 | ✅ 完成 |
| M1 | 单屏四边停靠 + 快捷键 + AX 适配器 | ✅ 代码完成（真机手测见 TODO E7） |
| M2 | 悬停展开/收起 + 分帧动画 + 修饰键门控 + 展开互斥 | ✅ 完成 |
| M3 | 上下停靠 + 菜单栏/Dock 共存 | 🚧 四边几何与可见区基准已可用；刘海屏规避（B9）未做 |
| M4 | 多屏（所属屏判定、逐屏触发区、拔插） | 🚧 所属屏判定 + 拔插恢复已可用；跨屏停靠开关未接线 |
| M5 | 空间与全屏鲁棒性 | 🚧 窗口关闭/最小化/全屏/外部拖动/锁屏唤醒已处理；其他 Space 判定（B6）受公开 API 限制 |
| M6 | 设置 / 开机自启 / 本地化 | 🚧 设置面板已可用（改完即时生效）；自启与三语未做 |
| M7 | 性能 / 签名 / 公证 / 发布 | ⬜ |

详细计划见 [docs/04-roadmap-testplan.md](docs/04-roadmap-testplan.md)，待办见 [TODO.md](TODO.md)。

---

## 使用

1. 构建并打开：

   ```bash
   ./Scripts/build-app.sh          # 产物在 build/app/HideWindow.app（稳定签名）
   open build/app/HideWindow.app
   ```

   也可以用 Xcode / `xcodebuild` 构建（调试方便）：

   ```bash
   xcodebuild -project HideWindow.xcodeproj -scheme HideWindow \
     -configuration Debug -derivedDataPath ./DerivedData build
   ```

   > Xcode 的 **Sign to Run Locally** 产物 DR 仍是 cdhash，重建后辅助功能授权会丢；
   > 需要稳定授权时用 `./Scripts/sign-stable.sh <app>` 补签，或改用 `build-app.sh`。
   >
   > `build-app.sh` 在没有证书时使用 **ad-hoc + 稳定指定要求**
   >（`designated => identifier "com.kevin.hidewindow"`）：重建 / 覆盖安装后辅助功能授权保留，
   > 不需要重新授权。原理与验证命令见
   > [ENVIRONMENT.md](ENVIRONMENT.md#签名与辅助功能授权tcc)。

2. 首次启动会提示**辅助功能**权限（**每个版本最多自动弹一次**；也可从菜单栏
   「授予辅助功能权限…」或设置页发起）。在「系统设置 → 隐私与安全性 → 辅助功能」里勾选本应用后
   **重启应用**（TCC 按 bundle id + 签名记账，不重启不生效）。

   > 从旧版本（cdhash 签名）升级：执行一次 `tccutil reset Accessibility com.kevin.hidewindow`
   > 再重新授权，之后长期有效。
3. 激活目标窗口，然后用菜单栏图标或快捷键停靠：

   | 操作 | 快捷键 |
   |---|---|
   | 停靠到左 / 右 / 上 / 下边 | ⌘⇧← / ⌘⇧→ / ⌘⇧↑ / ⌘⇧↓ |
   | 取消当前窗口停靠 | ⌘⇧H |
   | 单独取消某个窗口 | 菜单栏「已停靠 N 个窗口」子菜单里点该窗口 |
   | 取消全部停靠 | 菜单栏「取消全部停靠」 |
   | 启用 / 停用停靠 | 菜单栏「启用停靠」 |

4. 停靠后窗口只露出条带（左右 15pt、上下 8pt，可在设置里调整）。
   **鼠标移到条带上自动展开，移出窗口自动收起**，动画默认 180ms（可调 0–600ms，0 为瞬时）。
   展开前会把窗口带到最前；跨应用场景下公开 API 只有"激活目标应用"可靠，
   所以设置里可以选择「只置顶不切前台 / 被遮挡时切前台（默认）/ 总是切前台」。
5. 同一屏幕同一时刻最多一个窗口展开（默认，可在设置里调到 2–3）；需要按住修饰键才展开/收起时，
   在设置 →「行为」里配置。
6. 退出应用前会自动把所有停靠窗口放回原位；恢复失败的窗口会进入「重试恢复」列表，
   可从菜单栏重试。

> ⚠️ 默认快捷键 ⌘⇧←/→ 与文本编辑里的「选中到行首/行尾」冲突。按 docs/05 的规定实现，
> 是否更换默认值见 `TODO.md` Q5（快捷键可配置也在 TODO F-010）。

### 窗口行为（已处理的生命周期）

| 情况 | 行为 |
|---|---|
| 停靠中窗口被关闭 | 静默移除记录，不弹提示 |
| 窗口被最小化 | 自动取消停靠并恢复原位置 |
| 窗口进入全屏 | 移除记录，不动窗口 |
| 用户把停靠窗口拖走 | 判定为取消停靠，不再搬动它 |
| 拔掉显示器 / 改分辨率 | 重算所有停靠位置；所属屏消失则回主屏居中 |
| 切换 Space / 锁屏唤醒 | 展开态一律收起 |
| 辅助功能权限被撤销 | 清空记录、图标显示警告、停止轮询，不崩溃 |
| 长时间使用 / 休眠唤醒 / 切 Space 回来 | 句柄失效自动重绑、位置被系统改掉自动回写，条带与悬停都不掉线 |
| 展开时为目标应用置顶而激活了它 | 收起时若前台仍是它，把键盘焦点还给原来的应用（可关） |
| 展开时窗口被别的应用压住 | 先 `AXRaise`；按设置「展开时的置顶方式」决定要不要把目标应用切到前台（默认只在被遮挡时切） |
| 前台应用铺满屏幕、盖住条带 | 按设置「收起条浮层」画一条本应用的浮层（默认仅在被遮挡时出现，显示停靠应用的图标） |

「目标应用忙、AX 一次读不到」不会被当成窗口关闭——这是最容易让窗口永久留在屏外的坑，
见 `Sources/HideWindowApp/Coordinator/DockCoordinator.swift` 顶部注释与 `WindowProbeResult`。

---

## 打包 DMG（本地 ad-hoc）

M7 的签名与公证还没接证书，但本地 DMG 打包脚本已经可用：

```bash
./Scripts/package-dmg.sh
```

产物：

```
dist/HideWindow-0.2.1-adhoc.dmg
dist/HideWindow-0.2.1-adhoc.dmg.sha256
```

脚本流程：Release 构建 `arm64 + x86_64` 通用二进制 → ad-hoc 签名（开启 Hardened Runtime，
并嵌入稳定指定要求 `identifier`）→ 生成带 `/Applications` 快捷方式的 UDZO DMG → 校验映像、
挂载复核签名 / DR / 版本号 → 输出 SHA-256。

常用参数：

| 参数 | 说明 |
|---|---|
| `--signing adhoc` | 默认，本机验证用；嵌入稳定指定要求，重建后授权保留 |
| `--signing legacy-adhoc` | 旧式 ad-hoc（DR 是 cdhash），仅排查对比用 |
| `--signing developer-id --identity "Developer ID Application: ..."` | 正式分发签名；不填 `--identity` 会自动查找证书 |
| `--notarize --notary-profile <名字>` | Developer ID 签名后提交公证并装订；也可用 `APPLE_ID` / `APPLE_TEAM_ID` / `APPLE_APP_PASSWORD` |
| `--skip-build` | 复用 `build/dmg/.../HideWindow.app`，只重新签名打包 |
| `--version` / `--build-number` | 覆盖版本号 / 构建号（构建号默认时间戳） |

> ad-hoc 签名只适合本机验证：其他 Mac 首次打开需右键「打开」。签名已嵌入稳定指定要求，
> 覆盖安装 / 重建后辅助功能授权保留（从旧版本迁移需 `tccutil reset` 一次）。
> 正式分发仍需 Developer ID + 公证（见 `TODO.md` E5）。

---

## 自动发布（GitHub Actions）

工作流见 [`.github/workflows/ci.yml`](.github/workflows/ci.yml)，**只在 `master` 收到 push 时触发**：

> 分支名以工作流为准：本仓库本地默认分支目前叫 `main`。如果 GitHub 上也用 `main`，
> 把工作流里的 `master` 改成 `main`（或先执行 `git branch -m main master` 再推送）。

1. 校验：私有 API 静态检查 + `swift test`
2. 生成 Release Notes：`Scripts/release-notes.sh` 输出「简洁版功能变更点」
3. 打包：`Scripts/package-dmg.sh`（arm64 + x86_64，ad-hoc 稳定签名）
4. 发布：创建 GitHub Release，附 DMG 与 SHA-256

Release 正文只保留每条变更的标题，按「新增 / 修复 / 变更」分组；数据来自
`CHANGELOG.md` 的 `[Unreleased]` 段（为空时用对应版本段），CHANGELOG 没有内容时退化为
按 Conventional Commits 归类的提交标题。本地预览：

```bash
./Scripts/release-notes.sh --version 0.2.1
```

Tag 规则：`v<版本>` 未被占用时直接发布 `v<版本>`；同一版本再次推送时改用
`v<版本>-ci.<构建号>`，不会覆盖旧 Release。构建号 = UTC 日期 + Actions 运行序号。

> 当前发布包仍是 ad-hoc 签名（未公证）。接入 Developer ID 后，在「打包 DMG」前导入证书，
> 把命令改成 `./Scripts/package-dmg.sh --signing developer-id --notarize ...` 即可。

---

## 应用图标

`Resources/` 里是**纯代码生成**的应用图标（无第三方素材，Pillow 绘制、4× 超采样后各尺寸降采样）：

| 产物 | 用途 |
|---|---|
| `Resources/AppIcon.png` | 1024×1024 主图（透明背景） |
| `Resources/Assets.xcassets/AppIcon.appiconset/` | Xcode 资源目录（10 个尺寸 + `Contents.json`） |
| `Resources/AppIcon.icns` | `build-app.sh` 路径嵌入的 icns |
| `Resources/icon-preview.png` | 深/浅桌面 + 16/32px 放大的自检预览 |
| `Tools/IconGen/main.py` | 绘制脚本（几何、配色、候选方案都在里面） |

构图：深海军蓝→靛蓝紫的 squircle 上，一块冰蓝窗口被右缘的青薄荷「收纳条」切掉右角
——**窗口正被推入屏幕边缘、压成那一条**，即本应用的核心动效；青薄荷同时是应用强调色。
重新生成（改了脚本后一条命令重出全部产物）：

```bash
./Scripts/generate-icon.sh                # 默认精修方案
./Scripts/generate-icon.sh --concept a    # 看其它候选方向（a/b/c）
```

> Xcode 路径通过 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` 编译进 `Assets.car`，
> `build-app.sh` 路径则拷贝 `AppIcon.icns` 并写 `CFBundleIconFile`；`package-dmg.sh`
> 会断言产物里至少有其中一种图标。

---

## 设计原则

1. **只用公开 API**：不链接 SkyLight 等私有框架，不使用 `_silgen_name` 私有符号。
2. **只申请辅助功能一项权限**：不做截图预览（用 App 图标替代）、不做全局鼠标监听（用轮询替代）。
3. **几何与判定都是纯函数**：`HideWindowCore` 不依赖 AppKit，可穷举测试。
4. **状态显式**：`DockStateMachine` 用「事件 → 命令」的纯函数转移描述状态，不靠布尔量互相推断。
5. **失败不把窗口留在屏外**：读不到 ≠ 已关闭；恢复失败进待恢复队列而不是删记录。

许可选择与这些原则都记录在 [docs/](docs/) 规格包里。

---

## 目录

```
Package.swift                     SwiftPM 包定义（Domain 层 + 单测）
Sources/HideWindowCore/           纯逻辑：几何求解、停靠方案、状态机、悬停判定、窗口层级、条带浮层、动画插值、设置
Sources/HideWindowApp/            菜单栏应用
  Ports.swift                     协议：WindowProbe / WindowMover / ScreenCatalog / PointerSource / PermissionGate
  Coordinator/                    DockCoordinator（编排）+ HoverLoop（指针轮询）+ AnimationDriver（分帧动画）
  Adapters/                       AX 读写、窗口层级（CGWindowList）、条带浮层、应用激活、屏幕目录、指针采集、全局快捷键、轻提示浮层
Tests/HideWindowCoreTests/        154 条单元测试（几何 / 触发区 / 多屏 / 坐标 / 停靠 / 状态机 / 悬停 / 层级 / 浮层 / 动画 / 设置）
Tools/CoordinatorSmoke/           协调者集成冒烟测试（19 个场景，假 Ports，无 GUI、无权限）
Tools/SettingsWindowSmoke/        界面冒烟测试（真的建窗口，断言可见性与浮层样式）
Tools/StripOverlaySmoke/          条带浮层冒烟（真的建面板，用窗口服务器复核层级 / 位置 / 可见性）
Tools/IconGen/                    应用图标绘制脚本（Pillow，纯代码、可复现）
Resources/                        应用图标产物（1024 PNG / appiconset / icns / 预览）
Scripts/smoke-coordinator.sh      跑协调者冒烟测试
Scripts/smoke-ui.sh               跑界面冒烟测试
Scripts/smoke-strip.sh            跑条带浮层冒烟（会在屏幕边缘短暂显示两条浮层）
Scripts/generate-icon.sh          从 IconGen 重新生成全部图标产物
Scripts/lib-signing.sh            签名辅助库（稳定指定要求 / 签名校验 / DR 断言）
Scripts/build-app.sh              构建 .app（签名参数与 Xcode 对齐，自动选身份，默认稳定 ad-hoc）
Scripts/sign-stable.sh            给已有 .app（如 Xcode 产物）补稳定签名
Scripts/smoke-signing.sh          签名稳定性回归（两次构建 DR 必须相同且非 cdhash）
Scripts/package-dmg.sh            本地 DMG 打包
Scripts/release-notes.sh          生成「简洁版」Release Notes（CI 与本地共用）
docs/                             clean-room 规格包（行为规格、架构、公开 API 对照、路线图）
TODO.md                           待办与暂缓事项
THIRD-PARTY.md                    第三方依赖与许可
```

Xcode 工程 `HideWindow.xcodeproj` 负责产出 `HideWindow.app`，通过本地 SwiftPM 包引用 `HideWindowCore`。

---

## 构建与测试

```bash
# Domain 单测（秒级）
swift test

# 构建 App（产品路径固定为 build/app/HideWindow.app）
./Scripts/build-app.sh

# 重新生成应用图标（改了 Tools/IconGen/main.py 之后）
./Scripts/generate-icon.sh

# 签名稳定性回归：两次构建的 DR 必须相同、不含 cdhash（覆盖安装不重复授权的前提）
./Scripts/smoke-signing.sh

# 协调者集成冒烟（不需要 Xcode、GUI 或辅助功能权限）
./Scripts/smoke-coordinator.sh

# 界面冒烟：真的创建设置窗口与轻提示浮层并断言可见性/样式
./Scripts/smoke-ui.sh

# 条带浮层冒烟：真的建面板，并用窗口服务器复核层级 / 位置 / 当前 Space 可见性
./Scripts/smoke-strip.sh
```

单元测试覆盖：

- 四边停靠的收起/展开位置（含暴露宽度 0 与 200 的边界）
- 正交轴夹取、超大窗口处理、自动缩放
- 多屏（含负坐标屏）、跨屏恢复、屏幕消失兜底
- 触发区裁剪与退化、迟滞带（防抖动）
- 坐标互逆换算
- 停靠方案（四边、离屏拒绝、自动缩放、跨屏取屏）
- 状态机回放：幂等 / 换边 / 展开互斥 / 取消 / 窗口关闭 / 最小化 / 全屏 / 外部拖动 / 切 Space / 权限丢失 / 设置即时生效
- 悬停判定：修饰键门控、边界迟滞、交界处不动作
- 动画插值与帧数上限
- 设置夹取（越界值、NaN、非法帧率、置顶方式）
- 窗口层级：按「进程 + 位置」认窗口、遮挡判定（同应用窗口不算）、置顶策略取值
- 条带浮层：四边条带矩形与可见区裁剪、三档策略（关闭 / 仅被遮挡 / 总是）、认不出窗口时不画

> 若在受限沙箱环境中运行（如自动化工具），SwiftPM 的子进程沙箱可能被拒，需要：
> `swift test --disable-sandbox --cache-path .cache --config-path .config`。
> `xcodebuild` 在沙箱里可能因为无法写 `~/Library/Caches/org.swift.swiftpm` 而失败，
> 在普通终端里执行即可。

---

## 已知限制

- **条带的层级**：公开 API 无法把后台应用的窗口提到前台应用之上，所以前台应用铺满屏幕时
  条带本身（目标窗口露出的那条边）会被压在下面。已用「收起条浮层」兜底：本应用在屏幕边缘画一条
  `.statusBar` 层级的浮层（默认仅在被遮挡时出现，可设"总是显示"）。浮层是应用图标，不是窗口内容。
- **浮层在别的应用的全屏 Space 上**：配置成 `[.canJoinAllSpaces, .fullScreenAuxiliary]` 后理论上可见，
  但这一条无法自动化验证，需要人眼确认（见 `TODO.md` E-017）。
- **其他 Space 的停靠窗口**：已经用 `kCGWindowIsOnscreen` 做了近似判定（不触发展开），
  但这不是系统级 Space 归属，同一应用多窗口尺寸位置接近时可能认错，见 `TODO.md` Q6。
- **刘海屏**：`上边缘覆盖菜单栏` 打开后，条带可能落在刘海区域（B9，未实现规避）。
- **快捷键不可配置**，且 `取消全部停靠` 没有全局快捷键（只在菜单里）。
- **开机自启 / 多语言 / 日志级别** 还没接（M6/M7）。

---

## 合规说明

本项目为 **clean-room 实现**：只借鉴既有的产品思路（窗口贴边、悬停展开），不包含任何 GPL 项目的源代码。因此可自由选择许可（当前为 MIT）。

如果将来有人从上游 GPL 项目搬运任何文件进来，整体将立即受 GPL-3.0 约束——**这是本仓库最需要守住的一条线**。

---

## 许可

[MIT](LICENSE)