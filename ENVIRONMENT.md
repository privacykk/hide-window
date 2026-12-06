# 开发环境

## 必需

| 项 | 版本 | 说明 |
|---|---|---|
| macOS（开发机） | 13.5 或更高 | 当前开发机 26.6.2 |
| macOS（产品最低） | **13.5** | App target 的 `MACOSX_DEPLOYMENT_TARGET` |
| Xcode | 26.0.1（任意支持 Swift 6 的版本） | 提供 SDK 与 `xcodebuild` |
| Swift | 6.2 | Domain 包按 Swift 6 语言模式编译 |

**不需要** Tuist、mise、CocoaPods。工程结构只有两样：SwiftPM 包（Domain）与一个 `.xcodeproj`（App）。

## 两条构建路径

### 1. Domain 层（日常开发的主力）

```bash
cd ~/Desktop/study/hide-window
swift test
```

纯逻辑、无 AppKit、秒级反馈。**大部分功能开发都应该先在这里完成**。

> 若在受限沙箱/CI 容器里，SwiftPM 的子进程沙箱可能被拒绝，改用：
> ```bash
> swift test --disable-sandbox --cache-path .cache --config-path .config
> ```

### 1.5 协调者冒烟测试（无 GUI、无权限）

```bash
./Scripts/smoke-coordinator.sh
```

用假的 `WindowProbe` / `WindowMover` / `ScreenCatalog` / `PointerSource` 把
「停靠 → 悬停展开 → 离开收起 → 取消恢复」整条链路跑一遍（11 个场景），
不需要 Xcode、GUI 或辅助功能权限，适合 CI 与受限环境。

### 2. App 层（菜单栏应用）

第一次跑 App（两种方式二选一）：

**方式 A（推荐，稳定签名）**

```bash
./Scripts/build-app.sh        # 产物在 build/app/HideWindow.app
open build/app/HideWindow.app
```

**方式 B（Xcode，便于调试）**

```bash
xcodebuild -project HideWindow.xcodeproj -scheme HideWindow \
  -configuration Debug -derivedDataPath ./DerivedData build
```

> ⚠️ Xcode 的 **Sign to Run Locally** 产物 DR 是 cdhash，重建后辅助功能授权会丢。
> 需要稳定授权时用 `./Scripts/sign-stable.sh <App.app>` 补签，或直接用方式 A。

授权流程：系统会提示「辅助功能」授权（**每个应用版本最多自动弹一次**），去
「系统设置 → 隐私与安全性 → 辅助功能」勾选后**退出并重启 App**（TCC 对已运行进程不生效）。
之后重建 / 覆盖安装都不需要重新授权。

## 签名与辅助功能授权（TCC）

### 结论：脚本产出的 ad-hoc 签名是「稳定的」

TCC 按「bundle id + 代码签名」记账，判据是签名的**指定要求**（designated requirement，简称 DR）。
ad-hoc 签名的默认 DR 是代码哈希：

```bash
codesign -d -r- build/app/HideWindow.app
# 旧行为/默认行为：# designated => cdhash H"..."
```

cdhash 是代码哈希 → **每次重建都会变** → TCC 记录的旧 DR 不再匹配 →
覆盖安装 / 重建后要重新授权。这是签名机制决定的，不是构建脚本的 bug。

`Scripts/build-app.sh` 与 `Scripts/package-dmg.sh` 的 ad-hoc 路径现在会**显式嵌入
一条与代码哈希无关的稳定 DR**（实现集中在 `Scripts/lib-signing.sh`）：

```bash
codesign -d -r- build/app/HideWindow.app
# designated => identifier "com.kevin.hidewindow"
```

- bundle id 从产物 `Info.plist` 的 `CFBundleIdentifier` 读取，不在脚本里硬编码；
- 只要 bundle id 不变，**重建 / 覆盖安装后辅助功能授权保留，不需要重新授权**；
- 首次从旧版本升级需要清一次旧的 cdhash 条目（见「一次性迁移」）。

### 验证

```bash
# 推荐：构建两次，断言两次 DR 完全相同、不含 cdhash、且签名校验通过
./Scripts/smoke-signing.sh

# 单次检查
codesign -d -r- build/app/HideWindow.app        # 期望 designated => identifier "..."
codesign --verify --strict build/app/HideWindow.app
```

`./Scripts/smoke-signing.sh --skip-build` 复用 `build/smoke-signing/{a,b}` 的产物，
CI 里可以省两次构建。签名稳定性断言也可以单独用：

```bash
source Scripts/lib-signing.sh && hw_assert_stable_dr build/app/HideWindow.app
```

### 证书签名（可选；只有正式分发才必须）

本机当前 `security find-identity -v -p codesigning` 为 **0 个有效身份**。日常开发与自用
**不需要证书**：ad-hoc + 稳定 DR 已能满足「一次授权、长期有效」。正式分发仍要
Developer ID + 公证（TODO.md E5）：

1. Xcode → Settings → Accounts → 用 Apple ID 登录 → Manage Certificates → 左下 `+` → Apple Development / Developer ID Application
2. `./Scripts/build-app.sh` 会**自动检测钥匙串里的 Apple Development / Developer ID 身份并复用**，无需加参数
3. 分发：`./Scripts/package-dmg.sh --signing developer-id --notarize ...`

证书级 DR 形如 `identifier "..." and certificate leaf = H"..."`，同样不绑定 cdhash。

### Xcode 构建仍是 cdhash（重要）

Xcode 的 **Sign to Run Locally** 不会嵌入自定义 requirements，所以 `xcodebuild` / Xcode
直接产出的 app **DR 仍是 cdhash**，重建后仍会丢授权。要让 Xcode 产物也稳定：

- 用 `./Scripts/build-app.sh` 构建（推荐；签名参数与工程对齐，产物 `build/app/HideWindow.app`）；
- 或对 Xcode 产物补签（自动保留 entitlements，例如 Debug 的 `get-task-allow`）：

  ```bash
  ./Scripts/sign-stable.sh \
    ~/Library/Developer/Xcode/DerivedData/HideWindow-*/Build/Products/Debug/HideWindow.app
  ```

补签或重建之后都要退出并重新打开应用（TCC 对已运行进程不生效）。

### 一次性迁移：清掉旧的 cdhash 条目

旧产物在 TCC 里登记的 DR 是 cdhash。换成稳定 DR 后，**只需清一次旧记录并重新授权**：

```bash
tccutil reset Accessibility com.kevin.hidewindow
```

然后打开应用 → 系统提示授权（每个版本最多自动弹一次）→ 在
「系统设置 → 隐私与安全性 → 辅助功能」勾选 → **重启应用**。

- **只需做一次**；此后重建 / 覆盖安装都保留授权；
- `tccutil reset` 会连带清掉本应用的屏幕录制等授权，需要的话重新勾选；
- 迁移前已经重建过很多次、系统设置里有多条 hide-window 时，这条命令会把它们一起清掉。

### 常用命令

| 目的 | 命令 |
|---|---|
| 查看本机签名身份 | `security find-identity -v -p codesigning` |
| 查看产物签名方式 | `codesign -dvvv build/app/HideWindow.app` |
| 查看授权判据（DR） | `codesign -d -r- build/app/HideWindow.app` |
| 构建（自动选身份；无证书走稳定 ad-hoc） | `./Scripts/build-app.sh` |
| 强制 ad-hoc（稳定 DR） | `./Scripts/build-app.sh --adhoc` |
| 旧式 ad-hoc（cdhash，仅排查对比） | `./Scripts/build-app.sh --legacy-adhoc` |
| 给 Xcode 产物补稳定签名 | `./Scripts/sign-stable.sh <App.app>` |
| 签名稳定性回归 | `./Scripts/smoke-signing.sh` |
| 指定身份 | `./Scripts/build-app.sh --identity "Apple Development: 名字 (TEAMID)"` |
| 构建 Release | `./Scripts/build-app.sh --configuration Release` |

> `build-app.sh` 的签名参数与 Xcode 对齐：同一 bundle id、`--options runtime`（对应工程的
> `ENABLE_HARDENED_RUNTIME`）、Debug 带 `com.apple.security.get-task-allow`、Info.plist 键与
> 工程里的 `GENERATE_INFOPLIST_FILE` + `INFOPLIST_KEY_*` 一一对应。
> 唯一的刻意差异：ad-hoc 时额外嵌入稳定 requirements（生成规则见 `Scripts/lib-signing.sh`）。

## 结构说明

```
Package.swift              Domain 包：HideWindowCore（+ 单测）
HideWindow.xcodeproj       App 工程，通过 XCLocalSwiftPackageReference 引用上面的包
Sources/HideWindowCore/    纯逻辑（几何、屏幕判定、坐标换算）
Sources/HideWindowApp/     App 层（菜单栏、权限引导、设置界面）
Tests/HideWindowCoreTests/ 118 条单测
Resources/                 应用图标（AppIcon.png / Assets.xcassets / AppIcon.icns / 预览）
Tools/IconGen/             应用图标绘制脚本（Pillow，纯代码）
docs/                      clean-room 规格包与工程文档
```

**为什么分两套**：Domain 用 SwiftPM 才能 `swift test` 秒级跑；App 必须是 Xcode 工程才能产出带 `Info.plist` 与签名的 `.app`——辅助功能权限是按 bundle id + 签名记账的，裸可执行文件（`swift run`）每次重建都会让授权失效。

## 常见问题

| 现象 | 原因与处理 |
|---|---|
| 授权后功能仍不可用 | 没有重启 App；或 bundle id 变了。改 `PRODUCT_BUNDLE_IDENTIFIER` 后需要在系统设置里删掉旧条目重新授权 |
| 每次编译都要重新授权 | 产物是 cdhash 签名：用了 `--legacy-adhoc`、直接 Xcode Run（Sign to Run Locally）、或 `swift run`。改用 `./Scripts/build-app.sh` 或 `./Scripts/sign-stable.sh <app>` 补签；迁移时先 `tccutil reset Accessibility com.kevin.hidewindow` 一次 |
| 系统设置里残留多条 hide-window | 切换过 bundle id，或从旧 cdhash 签名迁移。`tccutil reset Accessibility com.kevin.hidewindow` 后重新授权一次 |
| `codesign -d -r-` 显示 `identifier "com.kevin.hidewindow"` 但授权仍失效 | 旧条目还在：做一次 `tccutil reset` 再授权；或授权后没重启应用 |
| `Codesign`/`--requirements` 报 No such file or directory | `--requirements` 只接受**文件路径**，不接内联表达式；本项目的路径由 `lib-signing.sh` 生成 |
| `swift test` 报子进程沙箱错误 | 加 `--disable-sandbox`（见上） |
| Xcode 提示包未解析 | File → Packages → Reset Package Caches |
| `xcodebuild` 报 `cannot open .../org.swift.swiftpm/manifests/...dia` | 在沙箱/受限终端里 `~/Library/Caches` 不可写；在普通终端重试，或改用 `./Scripts/smoke-coordinator.sh` 做验证 |
| 跑了 `./Scripts/build-app.sh` 却没有 dmg | `build-app.sh` **只出 `.app`**（`build/app/HideWindow.app`）。要 dmg（通用二进制 + 签名 + 校验）用 `./Scripts/package-dmg.sh`，产物在 `dist/HideWindow-<版本>-adhoc.dmg` |
| 编译报 `ConformanceIsolation` 警告 / 在 Swift 6 下变成错误 | 协议要求是 nonisolated，而实现类是 `@MainActor`，两者跨隔离域。给**协议本身**加 `@MainActor`（参照 `Ports.swift` 里的 `StripPresenter`），不要给实现放宽隔离 |

## 禁止

- ❌ 用 `swift run` 验证权限相关逻辑（签名不稳定，结论不可信）
- ❌ 频繁改动 bundle id（每次改都会丢授权）
- ❌ 引入需要私有框架的依赖（见 [docs/03-public-api-map.md](docs/03-public-api-map.md)）
