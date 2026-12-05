# 代码规范

## 语言

| 场景 | 语言 |
|---|---|
| 文档、提交信息 | 中文 |
| 代码注释 | 中文 |
| 标识符（类型/方法/变量） | 英文 |
| 日志文案、用户可见字符串 | 以 `Localizable.strings` 为准，不硬编码在视图里 |

## 分层硬约束

```
App（菜单栏/设置）
  └─ Coordinator（编排）
       ├─ Domain（纯逻辑）      ← 禁止 import AppKit / ApplicationServices
       └─ Ports（协议）
            └─ Adapters（系统能力）  ← 唯一允许调用系统 API 的地方
```

- `HideWindowCore` 只能 `import CoreGraphics` / `Foundation`。**一旦 import AppKit 就破坏可测试性**。
- 屏幕信息必须经 `ScreenSpace` 值类型传入 Domain，**Domain 里不允许出现 `NSScreen.main`**。
- 系统 API 调用集中在 `Sources/HideWindowApp/Adapters/`，其他层只依赖协议。

## 命名

| 种类 | 规则 | 例 |
|---|---|---|
| 类型 | PascalCase 名词 | `PlacementSolver`、`ScreenSpace` |
| 协议 | 能力名，不加 `Protocol` 后缀 | `WindowProbe`、`ScreenCatalog` |
| 方法 | 动词短语，读起来像句子 | `collapsedRect(...)`、`pick(for:among:)` |
| 布尔 | `is` / `has` / `should` 开头 | `isGranted`、`shouldExpand` |
| 单位后缀 | 几何量带单位 | `exposedPixels` 写作 `exposedWidth`，并在注释注明「点」 |
| 测试 | `test_被测行为_条件_期望` | `test_collapsedRect_zeroExposed_fullyOffscreen` |

## 值类型与并发

- 优先 `struct` + `let`；跨线程传递的类型必须 `Sendable`。
- 状态变更集中在单一写者（主线程），其他线程只读快照。
- AX 调用放在串行队列，单次调用设置 0.25s 消息超时，失败即降级。

## 错误处理

- 禁止 `try!` 与强制解包（`IBOutlet`/`NSImage` 初始化等 Apple 约定场景除外）。
- AX 失败路径必须：记日志 → 提示一次 → 不重试。
- 用户可见错误文案要说明"发生了什么 + 能做什么"，不要只抛系统错误。

## 日志

统一用 `os.Logger`，subsystem 为 bundle id，按模块分 category（`dock` / `screen` / `permission`）。**禁止 `print`**。

## 测试

- 表驱动优先；边界值（0、上限、负坐标、跨屏）必须覆盖。
- 夹具集中在 `Tests/HideWindowCoreTests/Fixtures.swift`。
- 断言失败时给出期望公式，例如 `XCTAssertEqual(rect.origin.x, -785, "0 - 800 + 15")`。

## 禁止清单

- ❌ `_silgen_name`、`CGS*` 系列、`SkyLight` 或任何私有框架
- ❌ 截图/录屏 API（会引入屏幕录制权限）
- ❌ 全局事件监听（会引入输入监控权限）
- ❌ 直接使用 `NSScreen.main` / `NSScreen.screens`（必须经适配器）
- ❌ 引入 GPL / LGPL / AGPL 依赖
