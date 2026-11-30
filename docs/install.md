# AgentScreen CLI 安装与更新

本指南供 AI Agent 按用户要求安装或更新 AgentScreen。安装会下载并构建 macOS 应用、写入用户目录并注册 `agent-screen` 命令；不会安装到 `/Applications`，不会启动菜单栏界面，也不会自动授予系统权限。

## 安装前检查

1. 确认设备是 Apple Silicon，系统为 macOS 14 或更高版本。
2. 检查 `agent-screen --help` 是否可运行；若已安装，询问用户是否要更新。
3. 确认本机有 Xcode Command Line Tools（`xcode-select -p`）。缺少时先说明需要安装，再让用户自行确认安装。
4. 在执行安装前说明：安装器会从 GitHub 下载此仓库、编译程序，并写入 `~/.local/share/agent-screen` 与 `~/.local/bin`。取得用户同意后才执行。

## 安装或更新

```bash
SOURCE_DIR="$(mktemp -d /tmp/agent-screen-source.XXXXXX)"
trap 'rm -rf "$SOURCE_DIR"' EXIT
git clone --depth 1 https://github.com/carleft/AgentScreen.git "$SOURCE_DIR/AgentScreen"
AGENT_SCREEN_CONFIRM_INSTALL=yes bash "$SOURCE_DIR/AgentScreen/scripts/install_app.sh"
```

安装器会构建并安装用户级应用及 CLI，然后输出安装结果。若 `~/.local/bin` 不在 `PATH`，告诉用户如何将它加入 shell 配置并打开新终端。

## 安装后

运行 `agent-screen status` 验证 CLI 与后台服务。第一次使用窗口迁移时，macOS 可能要求用户在“系统设置 → 隐私与安全性 → 辅助功能”中手动授权；预览另需屏幕录制权限。权限只能由用户在系统设置中授予。

安装器只安装 CLI 与服务，不安装或修改 Agent Skill。Skill 应通过用户正在使用的 Agent 所支持的 Skill 安装方式单独安装。

## 卸载

告知用户 `agent-screen uninstall` 会退出后台服务、将应用移入废纸篓、删除 CLI 软链，并重置 AgentScreen 的辅助功能和屏幕录制授权。只在用户明确要求且确认后运行。
