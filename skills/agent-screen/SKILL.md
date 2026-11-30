---
name: agent-screen
description: Use AgentScreen CLI to create a virtual display, move windows for computer-use, inspect display state, and restore windows afterward. Also guides installation when the user explicitly asks.
---

# AgentScreen

Use the `agent-screen` CLI to manage a dedicated virtual display for computer-use. The CLI and macOS background service are installed separately from this Skill.

## Installation requests

- Only install or update AgentScreen when the user explicitly asks. A normal screen/window task is not permission to install software.
- If `agent-screen` is unavailable, tell the user that installation is needed and point to `https://raw.githubusercontent.com/carleft/AgentScreen/main/docs/install.md`. Do not fetch-and-run installation commands without the user's approval.
- When the user asks to install, read that guide, explain the files and permissions involved, and obtain consent before running its commands. The installer downloads this repository, builds the app, and writes to `~/.local/share/agent-screen` and `~/.local/bin`; it does not install to `/Applications` or grant macOS permissions.
- macOS Accessibility and Screen Recording permissions must be granted by the user in System Settings. Never try to bypass or silently reset them.
- Install the Skill separately using the Agent's supported Skill installer, for example `npx skills add carleft/AgentScreen --skill agent-screen -g -a codex -y`. Do not overwrite another installation unless the user asks to update it.

## Before computer-use

1. Run `agent-screen status` and inspect the JSON result. If the virtual display is not running, run `agent-screen screen start`.
2. For an existing window, use `agent-screen status --all` if needed to identify it, then move it with `agent-screen window move --app "App Name" --target virtual`, `--title "substring"`, or `--window-id ID`.
3. If opening a new browser window, first read the virtual display bounds from status and use the application's AppleScript support to create/place the window within those global bounds. Do not claim placement succeeded without verifying it.
4. Do not move a window the user is actively using unless the user requested it.
5. If Accessibility permission is missing, stop and ask the user to grant it in System Settings. Do not repeatedly retry.

## After computer-use

- Move the task window back with `agent-screen window move --app "App Name" --target physical` (or its title/window ID) and verify with `agent-screen status`.
- Run `agent-screen screen stop` only if this task started the virtual display and it is no longer needed. Do not stop a display that was already running before the task.
- Use `agent-screen preview open` only when a live user-visible preview is useful; preview also needs Screen Recording permission.

## CLI reference

```bash
agent-screen status [--all]
agent-screen screen start|stop
agent-screen window move --app NAME --target virtual|physical
agent-screen window move --title TEXT --target virtual|physical
agent-screen window move --window-id ID --target virtual|physical
agent-screen preview open|close|toggle
agent-screen uninstall
```

Results are JSON. Errors go to stderr with a non-zero exit code. The CLI starts the bundled accessory-mode service on demand; no menu-bar item or `/Applications` install is required.
