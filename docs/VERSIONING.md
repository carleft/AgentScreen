# 版本迭代与发布规范

本文档定义 **AgentScreen** 在提交记录、分支协作与版本发布中的统一规范，确保人类开发者与 AI Agent 遵循一致、可预期的迭代流程。

## 1. 语义化版本（SemVer）

版本格式为 `MAJOR.MINOR.PATCH`（当前版本记录在根目录 `VERSION` 文件中）：

- **主版本（`X.0.0`）**：包含破坏性变更，例如修改/删除 MCP 工具名或必填参数、调整 IPC 协议结构、提升最低 macOS 版本要求。
- **次版本（`0.X.0`）**：向下兼容的新功能，例如新增 MCP 工具、新增 UI 交互控制、新增自动化能力。
- **修订号（`0.1.X`）**：缺陷修复、稳定性增强、内部重构与文档更新。

在 `0.x.y` 阶段次版本可较快演进，但任何破坏 MCP Schema 兼容性的改动都必须在 `CHANGELOG.md` 中明确标注。

## 2. 提交信息规范（Conventional Commits）

统一使用约定式提交格式：

```text
<type>(<scope>): <简明祈使句摘要>
```

### 允许的 Type

| Type | 使用场景 |
| :--- | :--- |
| `feat` | 新增面向用户的功能或 MCP 工具 |
| `fix` | 修复缺陷或异常 |
| `refactor` | 不改变外部行为的代码结构重构 |
| `perf` | 性能优化 |
| `docs` | 仅文档变更（`README.md`、`AGENTS.md`、`docs/`、`CHANGELOG.md`） |
| `build` | 构建脚本、`Package.swift`、签名与打包调整 |
| `ci` | GitHub Actions workflow 与 CI 配置 |
| `chore` | 工具配置、`.gitignore`、版本号升级 |
| `test` | 新增或修改测试 |

### 推荐的 Scope

`app`、`ui`、`core`、`display`、`window`、`capture`、`ax`、`chrome`、`ipc`、`mcp`、`build`、`docs`、`release`

### 示例

```text
feat(mcp): add window_resize tool for virtual screen layout
fix(display): guard against empty bounds after virtual display creation
refactor(ui): extract MenuBarPopoverView from AgentScreenApp
docs(agents): update safe --check build workflow
chore(release): bump version to 0.2.0
```

## 3. 分支与日常迭代流

- `main`：主干分支，始终保持可构建状态并通过 `./scripts/build_app.sh --check`。
- 功能 / 修复分支：`feat/<简短名称>`、`fix/<简短名称>`、`refactor/<简短名称>`。
- 保持原子提交：避免把无关重构与新功能混在同一次提交里。
- 涉及用户或 MCP 可见改动时，在同一提交/PR 中同步更新 `CHANGELOG.md` 的 `## [Unreleased]`。

## 4. 发版检查清单

发布新版本 `vX.Y.Z` 时按顺序执行：

1. 将根目录 `VERSION` 更新为 `X.Y.Z`。
2. 将 `Sources/AgentScreen/App/AppInfo.swift` 中的 `AppInfo.version` 更新为 `"X.Y.Z"`。
3. 在 `CHANGELOG.md` 中将 `## [Unreleased]` 下的条目整理归档到 `## [X.Y.Z] - YYYY-MM-DD`。
4. 运行 `./scripts/build_app.sh --check` 校验编译（准备正式打包 `dist/AgentScreen.app` 时再运行 `./scripts/build_app.sh`）。
5. 提交版本变更：`chore(release): bump version to X.Y.Z`。
6. 打上附注标签：`git tag -a vX.Y.Z -m "Release vX.Y.Z"`。
