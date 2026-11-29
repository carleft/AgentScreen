# 变更日志（Changelog）

本文件记录 **AgentScreen** 的所有重要变更。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/)。

## [Unreleased]

## [0.1.0] - 未发布

首个版本。

### 功能
- 菜单栏应用与虚拟显示器（`CGVirtualDisplay`）：一键创建/销毁，自动避开 Dock 方向，且不扰动物理屏排布。
- 窗口迁移：将窗口移入虚拟屏并记住原位置，移回或关闭虚拟屏时还原。
- 实时预览：菜单栏缩略图与桌面置顶浮窗（PiP），基于 `ScreenCaptureKit`。
- 本地 Unix Domain Socket IPC 与 `--mcp` stdio 桥接，暴露 5 个 MCP 工具：`screen`、`window_move`、`window_open`、`status`、`preview`。
- `window_open`：不激活地在虚拟屏中直接打开应用或网址。
- Agent skill（`skills/agentscreen/SKILL.md`），配合 computer-use：先放入窗口、操作，需要用户介入时取回。
- 构建与安装脚本（`scripts/`），含 `--check` 编译校验与本地签名证书初始化。
