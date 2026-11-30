# AgentScreen

AgentScreen is a macOS virtual display service for AI agents, controlled through the `agent-screen` CLI and an Agent Skill. It creates a separate virtual display so agents can work with app windows without disturbing the user's physical screen. Clicking, typing, and screenshots remain the responsibility of the computer-use tool.

面向 AI Agent 的 macOS 虚拟显示器管理工具，通过 `agent-screen` CLI 与 Agent Skill 操作。

## Features

- Create and destroy a 1920×1080 HiDPI virtual display.
- Move existing app windows to the virtual display and restore them to their original positions.
- Inspect the virtual display and window state as JSON.
- Optionally show a floating live preview.
- Run a lightweight accessory-mode service on demand; no menu-bar item or `/Applications` installation is required.

## Requirements

- macOS 14 or newer on Apple Silicon (`arm64`).
- Xcode Command Line Tools for source installation.
- Accessibility permission for moving windows; Screen Recording permission for live preview. The user grants these in System Settings.

## Install

### Install the Skill

Use the skills CLI to install the instructions into the agent of your choice (Node.js 22.20+ required):

```bash
npx skills add carleft/AgentScreen --skill agent-screen -g -a codex -y
```

The Skill does not install software on its own. Ask your agent to read and follow the [installation guide](docs/install.md); it must explain the changes and obtain your approval before installing the CLI and service.

### Install the CLI and service from source

For developers who have cloned this repository:

```bash
./scripts/install_app.sh
```

For an agent-led install from the repository:

```bash
SOURCE_DIR="$(mktemp -d /tmp/agent-screen-source.XXXXXX)"
trap 'rm -rf "$SOURCE_DIR"' EXIT
git clone --depth 1 https://github.com/carleft/AgentScreen.git "$SOURCE_DIR/AgentScreen"
AGENT_SCREEN_CONFIRM_INSTALL=yes bash "$SOURCE_DIR/AgentScreen/scripts/install_app.sh"
```

The installer clones this repository, builds the app, installs `AgentScreen.app` to `~/.local/share/agent-screen`, and creates the `~/.local/bin/agent-screen` command. It does not install to `/Applications`, start the menu-bar UI, or grant permissions. Add `~/.local/bin` to `PATH` if needed.

## Use

```bash
agent-screen status [--all]
agent-screen screen start|stop
agent-screen window move --app Safari --target virtual
agent-screen window move --window-id 123 --target physical
agent-screen preview open|close|toggle
```

Commands return JSON; errors go to stderr with a non-zero exit code. The CLI starts the accessory-mode service on demand.

On first window movement, macOS may require Accessibility permission. Grant it under **System Settings → Privacy & Security → Accessibility**. Preview requires Screen Recording permission. AgentScreen cannot grant permissions itself.

## Uninstall

```bash
agent-screen uninstall
```

This quits the service, moves the app to Trash, removes its CLI symlink, and resets AgentScreen's Accessibility and Screen Recording permissions. It does not remove the Skill; remove that through the skills CLI or your agent's skill manager.

## Developer checks

```bash
./scripts/build_app.sh --check
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/install.md](docs/install.md), and [CHANGELOG.md](CHANGELOG.md).
