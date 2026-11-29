# AGENTS.md

AI coding agents must read this before changing the repository.

在 **AgentScreen** 仓库中工作的 AI 编程 Agent 必须遵循的开发指南与硬性约束。

## 1. 项目心智模型

**AgentScreen** 是一个原生 macOS 14+（Apple Silicon）菜单栏应用兼 MCP 服务器，通过创建独立的虚拟显示器（`CGVirtualDisplay`），让 AI Agent 在不干扰用户物理屏幕的前提下操作 GUI 应用。

单个可执行文件支持两种运行模式（见 `Sources/AgentScreen/App/EntryPoint.swift`）：
1. **GUI 菜单栏应用（默认）**：负责管理虚拟屏生命周期、窗口迁移、`ScreenCaptureKit` 实时预览、桌面浮窗（PiP）、辅助功能/CGEvent 自动化、Chrome Profile 克隆，并在本地 Unix Domain Socket（`/tmp/agentscreen.sock`，可通过 `AGENTSCREEN_SOCKET` 覆盖）启动 IPC 服务。
2. **MCP Stdio 桥接（`--mcp`）**：执行 `MCPBridge.run()`，将标准输入/输出上的换行分隔 JSON-RPC 2.0 MCP 请求转发给运行中的 GUI 应用 IPC 服务。

详细的架构图与数据流请阅读 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 2. 目录结构与分层边界

```text
Sources/AgentScreen/
├── App/          # EntryPoint、AppInfo、AgentScreenApp、AppCoordinator
├── UI/           # MenuBarPopoverView、FloatingPreviewWindow（SwiftUI / AppKit 视图）
├── Core/         # DisplayManager、WindowManager、ScreenThumbnailCapture
├── Automation/   # AXInputController、ChromeCloner
├── IPC/          # IPCProtocol、IPCServer（Unix Socket 服务端与 DTO）
└── MCP/          # MCPBridge（stdio JSON-RPC <-> IPCClient）
```

**严格依赖边界：**
- `MCP` 层只能依赖 `IPC`（`IPCProtocol` / `IPCConfig`）与 `AppInfo` —— 严禁导入 SwiftUI 或直接调用 `AppCoordinator`（它运行在独立的 `--mcp` 进程中）。
- `UI` 层只负责观察 `AppCoordinator` 与 `Core` 管理器；不要在 SwiftUI 视图中编写业务逻辑、系统 API 调用或 IPC 处理。
- `Core` 与 `Automation` 层不得反向依赖 `UI` 或 `MCP`。
- `IPC/IPCServer` 负责通过 `AppCoordinator`（按需切回 `@MainActor`）与 `Automation` 协调执行外部请求。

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
  > **警告：** `./scripts/build_app.sh` 与 `./scripts/install_app.sh` 会覆盖 `dist/AgentScreen.app`（该二进制可能正作为 MCP 服务运行），且在 ad-hoc 签名（`CODESIGN_IDENTITY="-"`）下重编译后系统可能要求重新授予辅助功能与屏幕录制权限；仅当显式传入 `--reset-tcc` 时才会执行 `tccutil reset`。除非用户明确要求，否则不要在活跃会话期间静默执行完整打包或安装。

## 4. 编码风格与不变量

- **平台与语言：** Swift 5.10+，目标平台 `arm64-apple-macosx14.0`，零第三方依赖（仅使用 Apple 系统框架）。
- **并发安全：** UI 状态、`AppCoordinator`、`DisplayManager`、`WindowManager`、`ScreenThumbnailCapture` 与 `ChromeCloner` 均为 `@MainActor` 隔离。`IPCServer` 跨线程调用时必须显式切到 `@MainActor`，禁止不安全的共享可变状态。
- **私有 API 安全：** `DisplayManager` 通过运行时反射（`NSClassFromString` + IMP 强转）调用 `CGVirtualDisplay`。所有类与 Selector 查找失败必须优雅降级，并通过 `lastError` 暴露可操作的错误信息。
- **错误处理：** 严禁对不可信的 IPC/MCP JSON 载荷或辅助功能属性使用强制解包（`!`）。统一返回结构化的 `IPCErrorPayload` 错误而不是崩溃。
- **语言约定：**
  - 面向用户的 macOS 界面文案、项目文档与 `Info.plist` 权限说明：**简体中文**。
  - 代码标识符、日志、IPC 方法名与 MCP 工具 Schema/描述：**英文**。
- **文件卫生：** 保持单一职责。单文件超过约 500 行或混杂多层职责（例如 View + Coordinator）时，应按层边界拆分。
- **MCP 兼容性：** 修改、重命名或移除 `MCPBridge.swift` 中已有的 MCP 工具名或必填参数属于破坏性变更，必须同步记录在 `CHANGELOG.md` 并按 [docs/VERSIONING.md](docs/VERSIONING.md) 升级版本号。

## 5. Git 与版本迭代规则

严格遵循 [docs/VERSIONING.md](docs/VERSIONING.md)：
- **约定式提交（Conventional Commits）：** `<type>(<scope>): <简明摘要>`（例如 `feat(mcp): add window_resize tool`、`fix(core): prevent stale display bounds on destroy`）。
- **原子提交：** 每次提交只包含一个逻辑变更；严禁提交 `dist/`、`.build/` 或临时文件。
- **版本三处同步：** 升级版本号时，必须在同一次提交中同步更新以下三处：
  1. `VERSION`
  2. `Sources/AgentScreen/App/AppInfo.swift`（`AppInfo.version`）
  3. `CHANGELOG.md`
- **变更日志：** 开发过程中随时将用户可见或 MCP 可见的改动记录到 `CHANGELOG.md` 的 `[Unreleased]` 段落。

## 6. Agent 交付前自检清单

在向用户汇报任务完成之前，必须确认：
1. 已运行 `./scripts/build_app.sh --check` 且零编译错误。
2. 已检查 `git status` 与 `git diff --stat`，无多余文件或构建产物混入。
3. 若改动影响功能行为、UI、IPC 或 MCP 工具，已更新 `CHANGELOG.md`（`[Unreleased]`）。
4. 若新增/移动模块或变更 IPC/MCP 接口，已同步更新 `docs/ARCHITECTURE.md`。
