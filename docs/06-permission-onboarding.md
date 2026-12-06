# 06 · 辅助功能权限引导

> 权限流程做不好，用户第一次打开就流失。本文件定义状态、文案与降级路径。

## 事实前提

- 唯一需要的权限：**辅助功能**（Accessibility）
- TCC 按 **bundle id + 代码签名** 记账，判据是签名的**指定要求**（DR）
- 本项目的构建脚本（`Scripts/build-app.sh` / `Scripts/package-dmg.sh`）在 ad-hoc 签名时
  显式嵌入稳定 DR `designated => identifier "com.kevin.hidewindow"`：
  **只要 bundle id 不变，重建 / 覆盖安装后授权保留**
- 仍会让授权失效的情况：改 bundle id、在 ad-hoc 与证书签名之间切换、
  用 Xcode 直接 Run（Sign to Run Locally 的 DR 是 cdhash）、`swift run`、`--legacy-adhoc`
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
2. 未授权 → **每个应用版本最多自动弹一次**系统授权提示（不是每次启动都弹）：
   - `AppDelegate.requestPermissionPromptIfNeeded()` 用 `UserDefaults` 键
     `hw.permission.lastAutoPromptVersion` 记录 `CFBundleShortVersionString (CFBundleVersion)`；
   - 覆盖安装 / 重建后版本号通常不变 → 不会反复打扰；升级版本后再给一次自动提示；
   - 其余情况完全交给用户主动入口：
     - 菜单栏「授予辅助功能权限…」（`StatusBarController.requestPermission`，
       会先调 `requestWithPrompt()` 再打开系统设置）
     - 设置页「打开系统设置」（`AccessibilityPermission.openSystemSettings()`）
3. 跳转 `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`
4. 应用每 5 秒检查一次权限（定时器挂在 `.common` 模式，菜单打开/窗口拖动期间也不中断）；
   检测到已授权 → 提示「辅助功能已授权，请重启应用后使用」
   （实现：`AccessibilityPermission.startMonitoring(interval: 5)` + `AppDelegate` 的 `onChange` 回调；
   没有做"立即重启"按钮——TCC 变更后必须由用户重启进程）
5. 用户暂不授权 → 停靠菜单项置灰，可随时从菜单重新进入引导

## 降级路径（运行中权限被撤销）

- 立即取消所有停靠（尽力恢复窗口原位置；恢复失败的窗口进「待恢复」队列，可从菜单栏重试）
- 停止指针轮询（能耗归零）
- 菜单项置灰 + 状态行显示「权限已被撤销」
- **只提示一次**，不循环弹窗
- 权限恢复后自动重新可用（轮询仍保留低频检查，如 5 秒一次）

## 文案表

| 位置 | 中文 | English |
|---|---|---|
| 菜单栏入口（未授权） | 授予辅助功能权限… | Grant Accessibility Permission… |
| 菜单栏状态（已授权） | 辅助功能权限：已授权 | Accessibility: Granted |
| 设置页状态 | 辅助功能权限：未授权 / 已授权 | Accessibility: Not Granted / Granted |
| 授权成功 | 权限已生效，请重启应用 | Permission granted. Please restart the app. |
| 权限被撤销 | 辅助功能权限已失效，停靠功能已暂停 | Accessibility permission was revoked. Docking is paused. |

> 系统授权弹窗的文案由 macOS 提供；应用自己的说明只出现在菜单栏与设置页，
> 不做自定义「首次说明」弹窗（唯一例外是每个版本最多一次的系统 prompt）。

## 设置页展示

- 当前权限状态（已授权 / 未授权）
- 「打开系统设置」按钮
- 重启提示（仅当本次会话内检测到权限从无到有）
- bundle id 与版本号（便于报障）

## 从旧版本迁移（一次性）

旧产物的 DR 是 cdhash（`codesign -d -r-` 显示 `# designated => cdhash H"..."`），
换成稳定 DR 后需要**一次性**清掉旧记录再授权：

```bash
tccutil reset Accessibility com.kevin.hidewindow
```

1. 打开新构建的应用 → 允许系统授权提示 → 在系统设置里勾选
2. **退出并重启应用**（TCC 对已运行进程不生效）
3. 此后重建 / 覆盖安装都不需要再授权；`./Scripts/smoke-signing.sh` 可验证 DR 稳定

> 不要把它当日常命令反复执行：`tccutil reset` 会清掉本应用的辅助功能与屏幕录制授权。

## 开发注意

- 固定 bundle id，不要在开发期来回改
- 不要用 `swift run`（裸可执行文件没有稳定签名，授权必然反复失效）
- 构建用 `./Scripts/build-app.sh`：默认稳定 ad-hoc（嵌入 `identifier` 级 DR），有证书时自动用证书
- 用 Xcode 直接 Run 可以调试，但产物 DR 仍是 cdhash；需要稳定授权时补签：
  `./Scripts/sign-stable.sh <DerivedData 里的 HideWindow.app>`
- 排查「为什么又弹授权」：`codesign -d -r- <app>` 看 DR 是 `identifier` 还是 `cdhash`；
  `./Scripts/smoke-signing.sh` 做回归
- 残留条目清理：`tccutil reset Accessibility com.kevin.hidewindow`
- 测试三种路径：全新安装、先拒绝后授权、运行中撤销
