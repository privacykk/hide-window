# Changelog

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，
版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

## [Unreleased]

### Added

- 工程文档：开发环境（`ENVIRONMENT.md`）、代码规范（`CONVENTIONS.md`）、贡献流程（`CONTRIBUTING.md`）
- 设置项数据结构定义（`docs/05-preferences-schema.md`）
- 辅助功能权限引导流程（`docs/06-permission-onboarding.md`）
- Xcode 工程与菜单栏应用骨架（`Sources/HideWindowApp`，仅骨架，无停靠逻辑）
- CI：Domain 单测、App 构建、私有 API 静态检查

## [0.1.0] - 2026-12-05

### Added

- Domain 层：`Edge`、`ScreenSpace`、`PlacementSolver`、`TriggerSolver`、`ScreenPicker`、`CoordinateConverter`
- 33 条单元测试：四边几何、触发区裁剪与退化、多屏（含负坐标）、坐标互逆换算
- clean-room 规格包：行为规格、架构设计、公开 API 对照、路线图与测试计划
- MIT 许可、`THIRD-PARTY.md`、`TODO.md`
