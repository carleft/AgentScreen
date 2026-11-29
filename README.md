# AgentScreen

> **AgentScreen** is a native macOS menu bar app and MCP server that creates a separate virtual display (`CGVirtualDisplay`)
> so AI agents can operate GUI apps without touching your physical screens.
> Key features: move app windows onto the virtual display, open apps directly on it, and live preview (menu bar thumbnail / floating PiP).
> Clicking, typing and screenshots are left to computer-use.
> It exposes 5 MCP tools over stdio JSON-RPC 2.0 (`--mcp`).
> Requirements: Apple Silicon (arm64) only, macOS 14+. Build with Xcode Command Line Tools: `./scripts/build_app.sh`.

面向 AI Agent 的原生 macOS 14+ 虚拟显示器管理工具与 MCP 服务器。

AgentScreen 通过创建独立的虚拟显示器（`CGVirtualDisplay`），让 AI Agent 可以把应用窗口放进虚拟屏中操作（点击、输入、截图由 computer-use 完成）；同时你的物理屏幕完全不受干扰，还可以通过菜单栏缩略图或桌面置顶浮窗（PiP）实时监看 Agent 的操作。

## 核心能力

- **虚拟屏管理**：一键创建/销毁 1920×1080 HiDPI 虚拟显示器，自动避开 macOS Dock 方向安全排布。
- **窗口迁移与还原**：将任意应用窗口移入虚拟屏，并在需要或关闭虚拟屏时自动还原回原始物理屏位置。
- **实时预览**：基于 `ScreenCaptureKit` 提供菜单栏实时缩略图与桌面置顶浮窗预览。
- **直接开窗**：`window_open` 可直接在虚拟屏里打开应用或网址，不激活应用、不打扰当前焦点。
- **配合 computer-use**：`skills/agentscreen/SKILL.md` 指导 Agent 先把窗口放进虚拟屏、操作，需要你介入时再取回。
- **内置 MCP 服务器**：同一二进制加上 `--mcp` 参数即可通过 stdio JSON-RPC 2.0 暴露 5 个 MCP 工具（`screen`、`window_move`、`window_open`、`status`、`preview`）。

## 环境要求

- macOS 14.0+（Apple Silicon `arm64`）
- Xcode Command Line Tools（`swiftc`）
- 构建入口：以 `scripts/build_app.sh` 为准（直接调用 `swiftc`）。`Package.swift` 仅供 Xcode / SwiftPM 打开项目时参考，`swift build` 是否可用取决于本机工具链，不属于受支持的构建方式。
- 系统权限（授予 GUI 应用）：
  - **辅助功能（Accessibility）**：用于移动窗口、读取 UI 树与发送键鼠事件。
  - **屏幕录制（Screen Recording）**：用于菜单栏缩略图与桌面浮窗。

## 安装

仅支持 **Apple Silicon（arm64）** 与 **macOS 14+**，不支持 Intel Mac。

### 方式 A：源码构建（推荐开发者）

需要先安装 Xcode Command Line Tools（`xcode-select --install`）。

```bash
git clone https://github.com/carleft/AgentScreen.git
cd AgentScreen
./scripts/install_app.sh
```

该脚本会编译并安装到 `/Applications/AgentScreen.app`，随后自动启动应用。

### 方式 B：预编译包

从 GitHub Releases 页面下载 `AgentScreen-*-arm64.zip` 并解压。注意：

- 该 zip 为 ad-hoc 签名，**未使用 Developer ID 签名，也未经 Apple 公证**。
- 首次打开需右键应用 →「打开」，或执行：`xattr -dr com.apple.quarantine /Applications/AgentScreen.app`
- 每次升级后需重新授予辅助功能与屏幕录制权限。
- 可用同一 Release 中的 `SHA256SUMS` 校验下载文件。

## 快速开始

### 仅编译校验（安全、无副作用）

```bash
./scripts/build_app.sh --check
```

### 一键打包并安装（本地测试推荐）

```bash
./scripts/install_app.sh
```

默认会自动退出旧的 GUI 实例、编译打包、安装到 `/Applications/AgentScreen.app` 并启动应用（不会在 `dist/` 保留重复副本）。常用选项：
- `./scripts/install_app.sh --user`：安装到 `~/Applications`
- `./scripts/install_app.sh --no-launch`：仅打包安装，不自动启动

### 保留系统权限（推荐，仅需执行一次）

默认 ad-hoc 签名在每次重编译后 CDHash 会变化，系统可能要求重新授予辅助功能与屏幕录制权限（构建脚本默认不会主动重置授权；如需清除旧授权，可给 `build_app.sh` 加 `--reset-tcc`）。运行一次以下命令创建并信任本地开发证书 `AgentScreen Local Dev`：

```bash
./scripts/setup_signing.sh
```

此后 `build_app.sh` 与 `install_app.sh` 会自动使用该证书签名，重新打包安装后**无需再次授权**。也可通过 `CODESIGN_IDENTITY="..."` 显式指定其他证书。

### 仅打包 `.app` 应用

```bash
./scripts/build_app.sh
open dist/AgentScreen.app
```

### MCP 客户端配置

在 MCP 客户端（如 Antigravity、Claude Desktop、Cursor）中配置 `--mcp` 启动项：

```json
{
  "mcpServers": {
    "agentscreen": {
      "command": "/Applications/AgentScreen.app/Contents/MacOS/AgentScreen",
      "args": ["--mcp"]
    }
  }
}
```

请确保 `AgentScreen.app` 已在菜单栏运行，以保持本地 Unix Socket（`/tmp/agentscreen.sock`）处于监听状态。

## 安装 Agent Skill

`skills/agentscreen/SKILL.md` 告诉 Agent 何时、如何使用 AgentScreen：先打开预览，把窗口放进虚拟屏，需要你介入时取回。

1. 在你的 Agent 中配置 MCP 服务器，命令为 `/Applications/AgentScreen.app/Contents/MacOS/AgentScreen --mcp`。
2. 用 [skills CLI](https://github.com/vercel-labs/skills) 安装 skill（需要 Node.js 22.20+）：

```bash
# 交互式选择要安装到的 Agent（项目级）
npx skills add carleft/AgentScreen

# 全局安装到指定 Agent，不再询问
npx skills add carleft/AgentScreen --skill agentscreen -g -a codex -y
```

   `-a` 可换成 `claude-code`、`cursor` 等；用 `--list` 可只查看仓库里有哪些 skill。

3. 重启 Agent 会话即可生效。

## 相关文档

- [AGENTS.md](AGENTS.md) —— AI 编程 Agent 的开发约束与交付清单
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) —— 模块分层、IPC/MCP 数据流与 macOS 底层说明
- [docs/VERSIONING.md](docs/VERSIONING.md) —— 提交规范、SemVer 版本规则与发版清单
- [CHANGELOG.md](CHANGELOG.md) —— 版本变更日志

## 已知问题

- 部分 IPC 调用在后台线程以信号量等待主线程，存在卡顿/死锁风险。
- 虚拟屏拓扑配置失败时会静默降级。
- 目标窗口解析存在兜底匹配，可能选中非预期窗口。
- `swift build` 在仅安装 Command Line Tools 的环境下会因 manifest 链接失败而不可用，请使用 `scripts/build_app.sh`。

## 许可证

本项目基于 [MIT License](LICENSE) 开源。
