# hide-window

> macOS 窗口贴边工具：把任意窗口停靠到屏幕的四条边缘，悬停展开、离开收起。
> 支持多显示器、上下左右四个方向。
>
> **项目名 `hide-window` 为暂定名**，商标与可用性尚未核查，随时可能变更。

---

## 状态

| 里程碑 | 内容 | 状态 |
|---|---|---|
| M0 | 规格冻结 + 骨架 + 几何单测 | 🚧 进行中（Domain 层与 33 条单测已完成） |
| M1 | 单屏左右停靠 + 快捷键 + AX 适配器 | ⬜ |
| M2 | 悬停展开/收起 + 动画 | ⬜ |
| M3 | 上下停靠 + 菜单栏/Dock 共存 | ⬜ |
| M4 | 多屏（所属屏判定、逐屏触发区、拔插） | ⬜ |
| M5 | 空间与全屏鲁棒性 | ⬜ |
| M6 | 设置 / 开机自启 / 本地化 | ⬜ |
| M7 | 性能 / 签名 / 公证 / 发布 | ⬜ |

详细计划见 [docs/04-roadmap-testplan.md](docs/04-roadmap-testplan.md)。

---

## 设计原则

1. **只用公开 API**：不链接 SkyLight 等私有框架，不使用 `_silgen_name` 私有符号。
2. **只申请辅助功能一项权限**：不做截图预览（用 App 图标替代）、不做全局鼠标监听（用轮询替代）。
3. **几何是纯函数**：`HideWindowCore` 不依赖 AppKit，可穷举测试。
4. **状态显式**：用状态机而非布尔量推导。

许可选择与这些原则都记录在 [docs/](docs/) 规格包里。

---

## 目录

```
Package.swift                     SwiftPM 包定义（当前只有 Domain 层）
Sources/HideWindowCore/           纯逻辑：几何求解、屏幕判定、坐标换算
Tests/HideWindowCoreTests/        33 条单元测试（几何 / 触发区 / 多屏 / 坐标）
docs/                             clean-room 规格包（行为规格、架构、公开 API 对照、路线图）
TODO.md                           待办与暂缓事项
THIRD-PARTY.md                    第三方依赖与许可
```

App 层（菜单栏、AX 适配器、设置界面）在 M1 加入；届时会新增 `Sources/HideWindowApp/` 与 `.xcodeproj`（或 Tuist 配置）。

---

## 构建与测试

```bash
swift test
```

当前 33 条测试全部通过，覆盖：

- 四边停靠的收起/展开位置（含暴露宽度 0 与 200 的边界）
- 正交轴夹取、超大窗口处理
- 多屏（含负坐标屏）位置计算
- 触发区裁剪与退化
- 坐标互逆换算

> 若在受限沙箱环境中运行（如自动化工具），SwiftPM 的子进程沙箱可能被拒，需要：
> `swift test --disable-sandbox --cache-path .cache --config-path .config`

---

## 合规说明

本项目为 **clean-room 实现**：只借鉴既有的产品思路（窗口贴边、悬停展开），不包含任何 GPL 项目的源代码。因此可自由选择许可（当前为 MIT）。

如果将来有人从上游 GPL 项目搬运任何文件进来，整体将立即受 GPL-3.0 约束——**这是本仓库最需要守住的一条线**。

---

## 许可

[MIT](LICENSE)