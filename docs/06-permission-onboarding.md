# 06 · 辅助功能权限引导

> 权限流程做不好，用户第一次打开就流失。本文件定义状态、文案与降级路径。

## 事实前提

- 唯一需要的权限：**辅助功能**（Accessibility）
- TCC 按 **bundle id + 代码签名** 记账：改 bundle id、换签名方式、或 ad-hoc 签名重建，都会让授权失效
- 已运行的进程不会立刻获得权限，**必须重启 App**
- 检查用 `AXIsProcessTrusted()`；请求用 `AXIsProcessTrustedWithOptions`（带 prompt 键）

## 状态

| 状态 | 判定 | 界面表现 |
|---|---|---|
| `unknown` | 尚未检查 | 无提示 |
| `granted` | 检查通过 | 所有停靠菜单项可用 |
| `denied` | 检查未通过且用户走过请求流程 | 停靠菜单项置灰；菜单顶部显示「未授权」；设置页显示引导按钮 |

## 首次启动流程

1. 启动 → 检查权限
2. 未授权 → 弹出说明（不是系统弹窗，先用自己的文案）：
   > hide-window 需要「辅助功能」权限才能移动窗口。
   > 授权后请退出并重新打开本应用。
   > [打开系统设置] [稍后]
3. 用户点「打开系统设置」→ 跳转
   `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`
4. 应用每 1 秒轮询一次，最多 20 次；检测到已授权 → 提示「权限已生效，请重启应用」并提供「立即重启」按钮
5. 用户选「稍后」→ 状态置为 `denied`，菜单项置灰，可随时从菜单重新进入引导

## 降级路径（运行中权限被撤销）

- 立即取消所有停靠（恢复窗口原位置）
- 停止指针轮询（能耗归零）
- 菜单项置灰 + 状态行显示「权限已被撤销」
- **只提示一次**，不循环弹窗
- 权限恢复后自动重新可用（轮询仍保留低频检查，如 5 秒一次）

## 文案表

| 位置 | 中文 | English |
|---|---|---|
| 首次说明标题 | 需要辅助功能权限 | Accessibility Permission Required |
| 说明正文 | hide-window 需要该权限来移动窗口。授权后请退出并重新打开应用。 | hide-window needs this permission to move windows. After granting, quit and reopen the app. |
| 按钮 | 打开系统设置 / 稍后 | Open System Settings / Later |
| 授权成功 | 权限已生效，请重启应用 | Permission granted. Please restart the app. |
| 权限被撤销 | 辅助功能权限已失效，停靠功能已暂停 | Accessibility permission was revoked. Docking is paused. |

## 设置页展示

- 当前权限状态（已授权 / 未授权）
- 「打开系统设置」按钮
- 重启提示（仅当本次会话内检测到权限从无到有）
- bundle id 与版本号（便于报障）

## 开发注意

- 固定 bundle id，不要在开发期来回改
- 用 Xcode + 自己的 Team 签名调试，不要用 `swift run`
- 残留条目清理：`tccutil reset Accessibility com.kevin.hidewindow`
- 测试三种路径：全新安装、先拒绝后授权、运行中撤销
