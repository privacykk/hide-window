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

### 2. App 层（菜单栏应用）

```bash
open HideWindow.xcodeproj
# 或命令行：
xcodebuild -project HideWindow.xcodeproj -scheme HideWindow \
  -configuration Debug -derivedDataPath ./DerivedData \
  build CODE_SIGNING_ALLOWED=NO
```

第一次跑 App：

1. Xcode → Settings → Accounts 添加 Apple ID（免费账号即可）
2. 选中 HideWindow target → Signing & Capabilities → Team 选自己的账号
3. 运行后系统会弹出「辅助功能」授权提示，去系统设置勾选
4. **授权后必须退出并重启 App**（TCC 对已运行的进程不生效）

## 结构说明

```
Package.swift              Domain 包：HideWindowCore（+ 单测）
HideWindow.xcodeproj       App 工程，通过 XCLocalSwiftPackageReference 引用上面的包
Sources/HideWindowCore/    纯逻辑（几何、屏幕判定、坐标换算）
Sources/HideWindowApp/     App 层（菜单栏、权限引导、设置界面）
Tests/HideWindowCoreTests/ 33 条单测
docs/                      clean-room 规格包与工程文档
```

**为什么分两套**：Domain 用 SwiftPM 才能 `swift test` 秒级跑；App 必须是 Xcode 工程才能产出带 `Info.plist` 与签名的 `.app`——辅助功能权限是按 bundle id + 签名记账的，裸可执行文件（`swift run`）每次重建都会让授权失效。

## 常见问题

| 现象 | 原因与处理 |
|---|---|
| 授权后功能仍不可用 | 没有重启 App；或 bundle id 变了。改 `PRODUCT_BUNDLE_IDENTIFIER` 后需要在系统设置里删掉旧条目重新授权 |
| 每次编译都要重新授权 | 用了 ad-hoc 签名或 `swift run`。用 Xcode + 自己的 Team 正常签名 |
| 系统设置里残留多条 hide-window | 切换过 bundle id。`tccutil reset Accessibility com.kevin.hidewindow` 后重新授权 |
| `swift test` 报子进程沙箱错误 | 加 `--disable-sandbox`（见上） |
| Xcode 提示包未解析 | File → Packages → Reset Package Caches |

## 禁止

- ❌ 用 `swift run` 验证权限相关逻辑（签名不稳定，结论不可信）
- ❌ 频繁改动 bundle id（每次改都会丢授权）
- ❌ 引入需要私有框架的依赖（见 [docs/03-public-api-map.md](docs/03-public-api-map.md)）
