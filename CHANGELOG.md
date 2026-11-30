# 变更日志（Changelog）

本文件记录 **AgentScreen** 的所有重要变更。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/)。

## [Unreleased]
- Agent Skill 在源码仓库内安装时直接运行本地 `install_app.sh`，避免装到与当前提交不一致的远端版本。
- Agent Skill 禁止用临时目录构建或 `AGENTSCREEN_SOCKET` 伪造安装；安装指南同步给出仓库内安装方式。
- Agent Skill 要求停屏前按边界关闭虚拟屏上新建的窗口，并给出可复用的 AppleScript，避免 `screen stop` 把它还原到主屏。
- Agent Skill 明确必须通过 `install_app.sh` 安装，禁止临时目录构建绕过；补充预览验证方式和新建窗口的前台/关闭注意事项。
- Agent Skill 补充在虚拟屏内创建新窗口的 AppleScript 流程，并说明新窗口默认落在菜单栏所在屏幕。
- 修复启动虚拟屏后桌面浮窗不显示的问题；浮窗现在随虚拟屏一起打开。
- 修复窗口移动在 AX 定位失败时静默移动错误窗口、随后报“超时”的问题，改为返回明确错误；缺少辅助功能权限时直接提示授权。
- Agent Skill 优先使用安装 CLI 的绝对路径，并在后台服务启动失败时停止后续 GUI 操作、报告诊断信息。
- 默认启动虚拟屏时同时打开桌面浮窗；关闭浮窗与 CLI 停止虚拟屏互相联动。
- Agent Skill 在 CLI 缺失时直接安装，不再二次询问；安装脚本取消交互确认。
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
