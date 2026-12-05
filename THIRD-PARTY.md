# Third-Party Notices

本项目当前**不含任何第三方代码**。`Sources/HideWindowCore` 全部为自行实现，仅使用 Apple 系统框架（CoreGraphics）。

## 当前依赖

无。

## 计划引入（M1 之后，均为 MIT 许可）

| 库 | 用途 | 许可 | 备注 |
|---|---|---|---|
| [Defaults](https://github.com/sindresorhus/Defaults) | 强类型设置持久化 | MIT | 可选，也可直接用 `UserDefaults` + Codable |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) | 快捷键录制 UI | MIT | 也可先用 Carbon `RegisterEventHotKey` 自研 |
| [LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern) | 开机自启封装 | MIT | macOS 13+ 可直接用 `SMAppService` |

引入时要求：

1. 版本号锁定（禁止 `branch` / 范围引用），保证构建可复现；
2. 在本文件补充版权行与许可全文链接；
3. 随发行包附带本文件（MIT 要求保留版权与许可声明）。

## 明确不引入

- 任何 GPL / LGPL / AGPL 许可的代码或依赖
- 任何需要链接私有框架（SkyLight 等）或使用 `_silgen_name` 私有符号的实现