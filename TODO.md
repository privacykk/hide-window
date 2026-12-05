# TODO

优先级：P0 阻断、P1 本里程碑、P2 后续版本、P3 有空再说。

## 待确认（阻塞性）

| # | 事项 | 优先级 | 说明 |
|---|---|---|---|
| Q1 | 产品名 `hide-window` 商标与 App Store 可用性核查 | P1 | 暂定名；上架或正式发布前必须查重（含 GitHub、App Store、商标库） |
| ~~Q2~~ | ~~最低系统版本~~ | 已定 | **定案：macOS 13.5**（App target 部署目标）。SwiftPM 无法表达 `.v13_5`，`Package.swift` 保持 `.v13` 作下限 |
| Q3 | 是否上架 Mac App Store | P2 | 走 App Store 需沙盒与权限策略调整，与"改其他应用窗口"天然冲突，预计只能官网分发 |
| Q4 | 是否需要 Windows/Linux 版本 | P3 | 当前架构的 Domain 层已与平台无关，理论可复用 |

## 功能待办

| # | 功能 | 优先级 | 说明 |
|---|---|---|---|
| **F-001** | **拖动窗口到边缘自动停靠** | **P2（v2）** | 用户已明确先记 TODO。需要**输入监控（Input Monitoring）权限**，与"只申请一项权限"的原则冲突，实现前需重新评估权限策略。备选方案：不装事件监听，改为在窗口拖动结束后（轮询帧变化）判定是否贴边，可避免新权限。关联：`docs/01-behavior-spec.md` §5 B1、`docs/03-public-api-map.md` §5 |
| F-002 | 停靠位置记忆（按 App 记住上次停靠边） | P2 | 需持久化键为 bundleId + 窗口标题哈希，注意隐私 |
| F-003 | 更多边组合（角落停靠：左上/右下等） | P3 | Domain 层需扩展 `Edge` 为组合类型 |
| F-004 | 停靠时自动隐藏菜单栏图标 | P3 | — |
| F-005 | 触控板手势触发停靠 | P3 | 需手势 API，权限成本高 |
| F-006 | 中文/英文/繁中本地化 | P2（M6） | 见 docs/01 §6 |
| F-007 | 停靠窗口的白名单/黑名单（某些 App 不参与） | P2 | 解决"部分窗口拒绝移动"的体验问题 |
| F-008 | 诊断日志导出 | P2（M7） | 见 docs/02 §7 |

## 工程待办

| # | 事项 | 优先级 |
|---|---|---|
| E1 | App 层骨架（菜单栏 + 设置窗口）与 Xcode 工程 | P1（M1） |
| E2 | AX 适配器 + 坐标转换接入（`CoordinateConverter` 已就绪） | P1（M1） |
| E3 | 状态机实现与回放测试（用例见 docs/04 §3） | P1（M2） |
| E4 | CI：构建 + `swift test` + 私有 API 静态检查（`grep -rn "CGS\|_silgen_name\|SkyLight"` 必须为空） | P2 |
| E5 | 签名（Developer ID）+ 公证流水线 | P2（M7） |
| E6 | 演示 GIF 与官网/README 截图 | P2（M7） |

## 已完成

- [x] M0 前半：Domain 值类型（`Edge` / `ScreenSpace`）、`PlacementSolver`、`TriggerSolver`、`ScreenPicker`、`CoordinateConverter`
- [x] 33 条几何 / 触发区 / 多屏 / 坐标单测
- [x] clean-room 规格包（`docs/`）