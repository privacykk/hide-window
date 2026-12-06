# 05 · 设置项数据结构

> 与 [01-behavior-spec.md](01-behavior-spec.md) §6 一一对应。实现时以本文件的键名为准，避免随手命名导致后期迁移。

## 存储方式

- 后端：`UserDefaults`（标准域）
- 键前缀：`hw.`
- 结构版本：`hw.schemaVersion`（当前 `1`）
- 读取时统一走 `DockPreferences.load(from:onClamp:)`（Domain 层值类型，构造即夹取）；
  **业务层不直接读 `UserDefaults`**（`PreferenceStore` 抽象见 TODO E12）
- 写 `UserDefaults` 后由 `AppDelegate` 监听 `UserDefaults.didChangeNotification`（150ms 去抖）
  重新加载快照，因此**改完立即生效，无需重启**
- 读取后必须校验范围（越界则夹取并记录一次警告），防止手改 plist 导致异常状态

## 字段

### 通用

| 键 | 类型 | 默认 | 范围 | 说明 |
|---|---|---|---|---|
| `hw.schemaVersion` | Int | 1 | — | 结构版本，用于迁移 |
| `hw.enabled` | Bool | true | — | 总开关 |
| `hw.launchAtLogin` | Bool | false | — | 开机自启（`SMAppService`） |
| `hw.showNotifications` | Bool | true | — | 停靠/取消时的轻提示。实现为**应用内自绘浮层**（`FeedbackHUD`），不申请通知权限 |

### 几何

| 键 | 类型 | 默认 | 范围 | 说明 |
|---|---|---|---|---|
| `hw.exposed.left` | Double | 15 | 0…200 | 左边暴露宽度（点） |
| `hw.exposed.right` | Double | 15 | 0…200 | 右边 |
| `hw.exposed.top` | Double | 8 | 0…200 | 上边（默认更薄，避开菜单栏视觉） |
| `hw.exposed.bottom` | Double | 8 | 0…200 | 下边 |
| `hw.trigger.extend` | Double | 3 | 1…20 | 触发区向屏内延伸（"离开判定"另用 6pt 迟滞带，见 docs/01 §4.4） |
| `hw.topOverlapsMenuBar` | Bool | false | — | 上边缘覆盖菜单栏 |

### 行为

| 键 | 类型 | 默认 | 范围 | 说明 |
|---|---|---|---|---|
| `hw.modifier.expand` | Int | 0 | 位掩码 | 展开修饰键，0 表示无需按键 |
| `hw.modifier.collapse` | Int | 0 | 位掩码 | 收起修饰键，0 表示离开即收起 |
| `hw.animation.duration` | Double | 180 | 0…600 | 动画时长（毫秒），0 为瞬时 |
| `hw.maxExpandedPerScreen` | Int | 1 | 1…3 | 每屏同时展开上限 |
| `hw.respectSpaces` | Bool | true | — | 尊重 Space |
| `hw.allowCrossScreen` | Bool | false | — | 允许跨屏停靠 |
| `hw.autoScaleOversized` | Bool | false | — | 超大窗口自动缩放 |
| `hw.reveal.restoreFocus` | Bool | true | — | 展开时为置顶激活了目标应用后，收起时把键盘焦点还给展开前的前台应用 |
| `hw.strip.overlay` | Int | 1 | 0 / 1 / 2 | 收起条浮层：0 = 关闭；1 = 仅当条带被别的应用盖住时（默认）；2 = 总是显示（兜住"应用把自己边缘渲染成空白"） |
| `hw.reveal.zOrder` | Int | 1 | 0 / 1 / 2 | 展开时如何把窗口带到最前：0 = 只 `AXRaise`（绝不抢焦点）；1 = 被别的应用压住时才激活目标应用（默认）；2 = 总是激活。公开 API 下跨应用置顶只有"激活应用"可靠，所以 0 在跨应用场景可能仍被压住 |

### 高级

| 键 | 类型 | 默认 | 范围 | 说明 |
|---|---|---|---|---|
| `hw.polling.fps` | Int | 60 | 15 / 30 / 60 | 指针轮询帧率；无停靠项时停止 |
| `hw.log.level` | String | "info" | off/error/info/debug | 日志级别 |

### 内部状态（不属于用户设置，不出现在设置页）

| 键 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `hw.permission.lastAutoPromptVersion` | String | `""` | 上次自动弹过系统授权提示的应用版本（`CFBundleShortVersionString (CFBundleVersion)`）。用于「每个版本最多自动弹一次」，见 docs/06 首次启动流程 |

## 快捷键

快捷键不存 `UserDefaults` 标量，而是由 `KeyboardShortcuts` 库自行序列化（若采用自研方案，则用 `hw.shortcut.<action>` = JSON 编码）。

| action | 默认 |
|---|---|
| `dockLeft` | ⌘⇧← |
| `dockRight` | ⌘⇧→ |
| `dockUp` | ⌘⇧↑ |
| `dockDown` | ⌘⇧↓ |
| `undockCurrent` | ⌘⇧H |
| `undockAll` | 未设置 |

## 变更策略

| 情况 | 做法 |
|---|---|
| 新增字段 | 给默认值即可，无需迁移 |
| 重命名字段 | `schemaVersion` +1，启动时执行一次迁移函数 |
| 删除字段 | 保留读取兼容一个版本后再删 |
| 修改取值范围 | 读取时夹取，不写回（避免静默改用户设置） |

## 示例

```json
{
  "hw.schemaVersion": 1,
  "hw.enabled": true,
  "hw.exposed.left": 15,
  "hw.exposed.top": 8,
  "hw.trigger.extend": 3,
  "hw.animation.duration": 180,
  "hw.maxExpandedPerScreen": 1,
  "hw.respectSpaces": true,
  "hw.reveal.zOrder": 1,
  "hw.reveal.restoreFocus": true,
  "hw.strip.overlay": 1,
  "hw.polling.fps": 60,
  "hw.log.level": "info"
}
```
