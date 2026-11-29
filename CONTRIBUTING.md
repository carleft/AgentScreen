# 贡献指南

感谢你关注 **AgentScreen**。

> **使用 AI 编程 Agent 的贡献者必须先阅读 [AGENTS.md](AGENTS.md)**，其中的分层边界与编码不变量同样适用于人工贡献。

## 环境

- macOS 14+，Apple Silicon（arm64）
- Xcode Command Line Tools（`xcode-select --install`）
- 零第三方依赖，仅使用 Apple 系统框架

## 构建与校验

```bash
# 日常开发首选：仅编译校验，无副作用，不触碰 TCC 权限
./scripts/build_app.sh --check

# 打包 .app（输出到 dist/，不要提交 dist/）
./scripts/build_app.sh

# 一键安装到 /Applications 并启动（会退出旧实例、覆盖已安装版本）
./scripts/install_app.sh
```

默认不会重置辅助功能 / 屏幕录制授权；仅在需要时给 `build_app.sh` 加 `--reset-tcc`。
如需在重装后保留授权，可运行一次 `./scripts/setup_signing.sh` 创建本地开发证书。
`swift build` 不是受支持的构建方式，请使用 `scripts/build_app.sh`。

## 目录分层

```text
Sources/AgentScreen/
├── App/          # 入口、AppInfo、AppCoordinator
├── UI/           # SwiftUI / AppKit 视图（不写业务逻辑）
├── Core/         # DisplayManager、WindowManager、截图
├── Automation/   # 辅助功能输入、Chrome 克隆
├── IPC/          # Unix Socket 服务端与 DTO
└── MCP/          # stdio JSON-RPC 桥接
```

- `MCP` 只能依赖 `IPC` 与 `AppInfo`，不得导入 SwiftUI。
- `Core` / `Automation` 不得反向依赖 `UI` 或 `MCP`。
- 单文件超过约 500 行时按层边界拆分。
- 详见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 提交规范

遵循 Conventional Commits，与 [docs/VERSIONING.md](docs/VERSIONING.md) 一致：

```text
<type>(<scope>): <简明摘要>
例：feat(mcp): add window_resize tool
    fix(core): prevent stale display bounds on destroy
```

- 每次提交只包含一个逻辑变更，且都能通过 `--check`。
- 严禁提交 `dist/`、`.build/`、`*.sock`、`*.log`、`.DS_Store`。
- 修改或移除已有 MCP 工具名 / 必填参数属于破坏性变更，需记录 CHANGELOG 并升版本。

## 本地验证 MCP

先启动菜单栏应用（保持 `/tmp/agentscreen.sock` 监听），再用 `--mcp` 发送一条 `tools/list`：

```bash
/Applications/AgentScreen.app/Contents/MacOS/AgentScreen --mcp <<'JSON'
{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}
JSON
```

应返回包含 11 个工具的 JSON-RPC 响应。可通过 `AGENTSCREEN_SOCKET` 覆盖 socket 路径。

## 提交前自检清单

1. `./scripts/build_app.sh --check` 零错误、零警告。
2. `git status` / `git diff --stat` 无多余文件或构建产物。
3. 用户可见或 MCP 可见的改动已记入 `CHANGELOG.md` 的 `[Unreleased]`。
4. 变更模块或 IPC / MCP 接口时已同步更新 `docs/ARCHITECTURE.md`。
5. 未擅自修改 `VERSION` 与 `AppInfo.version`。
