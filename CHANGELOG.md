# 变更日志（Changelog）

本文件记录 **AgentScreen** 的所有重要变更。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/)。

## [Unreleased]

### 变更（Changed）
- 将 `Sources/AgentScreen/` 按职责重构为六层目录结构（`App`、`UI`、`Core`、`Automation`、`IPC`、`MCP`）。
- 将原 `AgentScreenApp.swift` 拆分为 `App/AgentScreenApp.swift`、`App/AppCoordinator.swift` 与 `UI/MenuBarPopoverView.swift`。
- 统一版本信息至根目录 `VERSION` 文件与 `App/AppInfo.swift`。
- 统一将构建与安装脚本归档至 `scripts/` 目录（`scripts/build_app.sh`、`scripts/install_app.sh`）。
- 升级 `scripts/build_app.sh`，支持递归扫描 Swift 源文件并新增无副作用的 `--check` 编译校验模式。
- 优化打包与安装脚本：`scripts/install_app.sh` 改为通过临时暂存目录构建并自动清理/注销遗留的 `dist/AgentScreen.app`，避免系统中同时存在两份 `AgentScreen.app`；`scripts/build_app.sh` 新增 `--out` 参数与签名身份自动检测（优先使用 `AgentScreen Local Dev` 或 `Apple Development` 证书）。

### 修复（Fixed）
- 修复 `scripts/setup_signing.sh` 创建本地开发证书后未清理此前 ad-hoc 签名残留的 TCC 记录，导致系统设置开关无法匹配新签名的问题。
- 修复 `Core/ScreenThumbnailCapture.swift` 中 `refreshPermission()` 可能将已通过 `ScreenCaptureKit` 验证的屏幕录制权限覆盖回 `false` 的问题。

### 新增（Added）
- 新增一键打包安装脚本 `scripts/install_app.sh`（支持自动优雅退出旧 GUI 实例、编译打包、安装到 `/Applications` 或 `~/Applications` 并启动）。
- 建立面向 AI Agent 的项目文档体系（`AGENTS.md`、`README.md`、`docs/ARCHITECTURE.md`、`docs/VERSIONING.md`、`CHANGELOG.md`）。
- 初始化 Git 仓库配置（`.gitignore`、`.gitattributes`）。
- 新增本地代码签名证书初始化脚本 `scripts/setup_signing.sh`：一键生成并信任 `AgentScreen Local Dev` 自签名证书，使重新打包安装后保留 macOS 辅助功能与屏幕录制权限。

## [0.1.0] - 2026-11-28

### 新增（Added）
- 菜单栏应用与虚拟显示器创建/销毁能力（`CGVirtualDisplay`）。
- 窗口枚举、移入/拿回虚拟屏及原始位置还原能力。
- 基于 `ScreenCaptureKit` 的菜单栏实时缩略图与桌面置顶浮窗预览。
- 辅助功能（Accessibility）UI 树读取与 `CGEvent` 键鼠输入控制器。
- Chrome Profile 发现与隔离克隆启动至虚拟屏能力。
- 本地 Unix Domain Socket IPC 服务（`/tmp/agentscreen.sock`）与 `--mcp` stdio JSON-RPC 桥接（暴露 10 个 MCP 工具）。
