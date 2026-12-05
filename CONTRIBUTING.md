# 贡献与提交规范

单人开发也建议遵守：历史可读，后期能自动生成 changelog。

## 分支

| 分支 | 用途 |
|---|---|
| `main` | 始终可构建、测试全绿 |
| `feat/<slug>` | 新功能，如 `feat/top-edge` |
| `fix/<slug>` | 缺陷修复 |
| `docs/<slug>` | 纯文档 |
| `chore/<slug>` | 构建、CI、依赖 |

合并方式：`squash merge` 到 `main`，保持一条提交一个完整变更。

## 提交信息

采用 Conventional Commits：

```
<type>(<scope>): <一句话说明>

<可选正文：动机、影响、取舍>

<可选脚注：Closes #12>
```

| type | 用途 |
|---|---|
| `feat` | 新功能 |
| `fix` | 修 bug |
| `refactor` | 不改行为的重构 |
| `perf` | 性能 |
| `test` | 测试 |
| `docs` | 文档 |
| `chore` | 构建/CI/依赖 |

scope 用模块名：`core`、`app`、`ax`、`screen`、`settings`、`ci`。

示例：

```
feat(screen): 支持副屏负坐标下的右边停靠

NSScreen 的坐标系允许屏幕位于主屏左侧（负 X），
之前的位置计算假定 X ≥ 0，导致收紧位置偏移。

Closes #7
```

## 提交前检查

- [ ] `swift test` 全绿
- [ ] `grep -rn "_silgen_name\|CGSMainConnectionID\|SkyLight" Sources/` 无输出
- [ ] 在 `CHANGELOG.md` 的 `[Unreleased]` 补一行
- [ ] 涉及行为变更时同步更新 `docs/01-behavior-spec.md`

## 发布

1. `CHANGELOG.md`：把 `[Unreleased]` 提升为 `[x.y.z] - YYYY-MM-DD`
2. 打 tag：`git tag -a v0.1.0 -m "v0.1.0"` 并推送
3. 构建通用二进制（arm64 + x86_64）
4. Developer ID 签名 → `notarytool` 公证 → `stapler` 装订
5. 核对 `THIRD-PARTY.md` 与 `PRIVACY.md` 已随包更新
