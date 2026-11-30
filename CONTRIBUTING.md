# 贡献指南

使用 AI 编程 Agent 的贡献者必须先阅读 [AGENTS.md](AGENTS.md)。

## 环境与构建

- macOS 14+，Apple Silicon（arm64）
- Xcode Command Line Tools
- 零第三方依赖，仅使用 Apple 系统框架

```bash
./scripts/build_app.sh --check
./scripts/build_app.sh
./scripts/install_app.sh
```

`--check` 不覆盖 `.app` 产物，也不更改 TCC 权限。`install_app.sh` 将 CLI 和 accessory 服务安装到用户目录，不启动菜单栏 UI。

## 目录分层

```text
Sources/AgentScreen/
├── App/          # 入口、后台服务与 AppCoordinator
├── UI/           # SwiftUI / AppKit 视图
├── Core/         # 虚拟显示器、窗口管理、截图
├── IPC/          # Unix Socket 服务端、客户端与协议 DTO
└── CLI/          # agent-screen 命令解析和输出
```

- CLI 通过 IPC 与服务通信，不直接依赖 AppCoordinator。
- Core 不得反向依赖 UI 或 CLI。
- 单文件超过约 500 行时按职责拆分。

## 提交与验证

遵循 Conventional Commits，例如 `feat(cli): add display profile command`、`fix(core): prevent stale display bounds`。

- 每次提交只包含一个逻辑变更。
- 不提交 `dist/`、`.build/`、`*.sock`、`*.log` 或临时文件。
- 用户可见的改动记录到 `CHANGELOG.md` 的 `[Unreleased]`。
- CLI/IPC 接口变化同步更新 `docs/ARCHITECTURE.md`。
- 提交前运行 `./scripts/build_app.sh --check` 并检查 `git status`。
