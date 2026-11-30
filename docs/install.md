# AgentScreen CLI 安装与更新

安装会把应用与 CLI 写入用户目录，不安装到 `/Applications`，不启动菜单栏，也不授予系统权限。需要 Apple Silicon、macOS 14+ 与 Xcode Command Line Tools。

## 安装或更新

在 AgentScreen 源码仓库内直接运行：

```bash
bash scripts/install_app.sh
```

否则先克隆仓库再运行安装器：

```bash
SOURCE_DIR="$(mktemp -d /tmp/agent-screen-source.XXXXXX)"
trap 'rm -rf "$SOURCE_DIR"' EXIT
git clone --depth 1 https://github.com/carleft/AgentScreen.git "$SOURCE_DIR/AgentScreen"
bash "$SOURCE_DIR/AgentScreen/scripts/install_app.sh"
```

安装器会编译并安装 `~/.local/share/agent-screen/AgentScreen.app`，并创建 `~/.local/bin/agent-screen`。若 `~/.local/bin` 不在 `PATH`，提示用户加入 shell 配置并打开新终端。

## 安装后

运行 `agent-screen status` 验证。窗口迁移需要用户在“系统设置 → 隐私与安全性 → 辅助功能”中授权，预览另需屏幕录制权限；权限只能由用户授予。

安装器不安装 Skill。Skill 通过 Agent 的 Skill 安装器单独安装，例如 `npx skills add carleft/AgentScreen --skill agent-screen -g -a codex -y`（需要 Node.js 22.20+）。

## 卸载

`agent-screen uninstall` 会退出后台服务、将应用移入废纸篓、删除 CLI 软链，并重置 AgentScreen 的辅助功能与屏幕录制授权。只在用户明确要求时运行。
