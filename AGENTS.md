# AGENTS.md

AI coding agents must read this before changing the repository.

在 **AgentScreen** 仓库中工作的 AI 编程 Agent 必须遵循的开发指南与硬性约束。

## 1. 项目心智模型

**AgentScreen** 是一个原生 macOS 14+（Apple Silicon）虚拟显示器工具，提供 `agent-screen` CLI 与 Agent Skill，通过创建独立虚拟显示器让 AI Agent 在不干扰用户物理屏幕的前提下操作 GUI 应用。

单个可执行文件提供 CLI、无界面 accessory 服务与可选菜单栏 UI（见 `Sources/AgentScreen/App/EntryPoint.swift`）。CLI 通过本地 Unix Domain Socket（`/tmp/agentscreen.sock`，可通过 `AGENTSCREEN_SOCKET` 覆盖）调用按需启动的服务。项目不提供 MCP 接口。

详细的架构图与数据流请阅读 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 2. 目录结构与分层边界

```text
Sources/AgentScreen/
├── App/          # EntryPoint、AppInfo、AgentScreenApp、AppCoordinator
├── UI/           # MenuBarPopoverView、FloatingPreviewWindow（SwiftUI / AppKit 视图）
├── Core/         # DisplayManager、WindowManager、ScreenThumbnailCapture
├── CLI/          # agent-screen 命令解析与输出
└── IPC/          # Unix Socket 服务端、客户端与 DTO
```

**严格依赖边界：**
- `CLI` 层通过 `IPCClient` 与服务通信，严禁直接依赖 `AppCoordinator`。
- `UI` 层只负责观察 `AppCoordinator` 与 `Core` 管理器；不要在 SwiftUI 视图中编写业务逻辑、系统 API 调用或 IPC 处理。
- `Core` 层不得反向依赖 `UI` 或 `CLI`。
- `IPC/IPCServer` 负责通过 `AppCoordinator`（按需切回 `@MainActor`）协调执行外部请求。

## 3. 构建与校验命令

- **安全编译校验（日常开发与重构首选）：**
  ```bash
  ./scripts/build_app.sh --check
  ```
  将全部 Swift 源码编译到临时二进制文件，不会覆盖 `dist/AgentScreen.app`，也不会触碰 macOS TCC 权限。
- **完整 `.app` 打包构建 / 一键安装（仅在需要产出新安装包或本地测试时执行）：**
  ```bash
  ./scripts/build_app.sh
  ./scripts/install_app.sh
  ```
  > **说明：** 用户要求安装或使用 AgentScreen 即视为已授权执行 `install_app.sh`，无需二次确认；脚本会替换用户目录中的 `AgentScreen.app` 并停止其 accessory 服务。不要静默重置 TCC 权限。

## 4. 编码风格与不变量

- **平台与语言：** Swift 5.10+，目标平台 `arm64-apple-macosx14.0`，零第三方依赖（仅使用 Apple 系统框架）。
- **并发安全：** UI 状态、`AppCoordinator`、`DisplayManager`、`WindowManager` 与 `ScreenThumbnailCapture` 均为 `@MainActor` 隔离。`IPCServer` 跨线程调用时必须显式切到 `@MainActor`，禁止不安全的共享可变状态。
- **私有 API 安全：** `DisplayManager` 通过运行时反射（`NSClassFromString` + IMP 强转）调用 `CGVirtualDisplay`。所有类与 Selector 查找失败必须优雅降级，并通过 `lastError` 暴露可操作的错误信息。
- **错误处理：** 严禁对不可信的 IPC JSON 载荷或辅助功能属性使用强制解包（`!`）。统一返回结构化的 `IPCErrorPayload` 错误而不是崩溃。
- **语言约定：**
  - 面向用户的 macOS 界面文案、项目文档与 `Info.plist` 权限说明：**简体中文**。
  - 代码标识符、日志与 IPC 方法名：**英文**。
- **文件卫生：** 保持单一职责。单文件超过约 500 行或混杂多层职责（例如 View + Coordinator）时，应按层边界拆分。
- **CLI 兼容性：** 修改 CLI 子命令或必填参数属于用户可见变更，记录在 `CHANGELOG.md`。

## 5. Git 与版本迭代规则

严格遵循 [docs/VERSIONING.md](docs/VERSIONING.md)：
- **约定式提交（Conventional Commits）：** `<type>(<scope>): <简明摘要>`（例如 `feat(cli): add display profile command`、`fix(core): prevent stale display bounds on destroy`）。
- **原子提交：** 每次提交只包含一个逻辑变更；严禁提交 `dist/`、`.build/` 或临时文件。
- **版本三处同步：** 升级版本号时，必须在同一次提交中同步更新以下三处：
  1. `VERSION`
  2. `Sources/AgentScreen/App/AppInfo.swift`（`AppInfo.version`）
  3. `CHANGELOG.md`
- **变更日志：** 开发过程中将用户可见的改动记录到 `CHANGELOG.md` 的 `[Unreleased]` 段落。

## 6. Agent 交付前自检清单

在向用户汇报任务完成之前，必须确认：
1. 已运行 `./scripts/build_app.sh --check` 且零编译错误。
2. 已检查 `git status` 与 `git diff --stat`，无多余文件或构建产物混入。
3. 若改动影响功能行为、UI、IPC 或 CLI，已更新 `CHANGELOG.md`（`[Unreleased]`）。
4. 若新增/移动模块或变更 IPC/CLI 接口，已同步更新 `docs/ARCHITECTURE.md`。
