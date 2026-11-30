# 变更日志（Changelog）

本文件记录 **AgentScreen** 的所有重要变更。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/)。

## [Unreleased]
- 新增 `agent-screen` CLI，可管理虚拟屏、迁移窗口、读取状态与控制预览；移除 MCP 接口。
- 默认将配套应用安装到用户数据目录，并由 CLI 按需启动无菜单栏后台服务，不再要求安装到 `/Applications`。
- 修复裸运行 `agent-screen` 未显示帮助，以及后台服务启动参数未生效的问题。
- 新增 `agent-screen uninstall`，可卸载用户目录应用并重置其辅助功能与屏幕录制授权。
- 新增 Agent 安装指南与源码下载安装器；Skill 仅在用户确认后引导安装，不自动授予系统权限。
- 移除 MCP/IPC `window_open` 工具；新窗口应通过 AppleScript 在创建时指定虚拟屏坐标，流程已记录在 Agent skill。

## [0.1.0] - 未发布

首个版本。

### 功能
- 菜单栏应用与虚拟显示器（`CGVirtualDisplay`）：一键创建/销毁，自动避开 Dock 方向，且不扰动物理屏排布。
- 窗口迁移：将窗口移入虚拟屏并记住原位置，移回或关闭虚拟屏时还原。
- 实时预览：菜单栏缩略图与桌面置顶浮窗（PiP），基于 `ScreenCaptureKit`。
- 本地 Unix Domain Socket IPC 与 `agent-screen` CLI。
- Agent Skill（`skills/agent-screen/SKILL.md`），配合 computer-use 管理窗口放入和还原。
- 构建与安装脚本（`scripts/`），含 `--check` 编译校验与本地签名证书初始化。
