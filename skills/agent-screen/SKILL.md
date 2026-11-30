---
name: agent-screen
description: Use AgentScreen CLI to create a virtual display, move windows for computer-use, inspect display state, and restore windows afterward. Installs the CLI automatically when it is missing.
---

# AgentScreen

Use the `agent-screen` CLI to manage a dedicated virtual display for computer-use. The CLI and macOS background service are installed separately from this Skill.

## Installation

If `agent-screen` is missing or broken, install it directly; do not ask for confirmation. If you are already inside an AgentScreen source checkout, run its installer so you install that exact revision:

```bash
bash scripts/install_app.sh
```

Otherwise clone the repository first, then run the installer from the clone:

```bash
SOURCE_DIR="$(mktemp -d)"
trap 'rm -rf "$SOURCE_DIR"' EXIT
git clone --depth 1 https://github.com/carleft/AgentScreen.git "$SOURCE_DIR/AgentScreen"
bash "$SOURCE_DIR/AgentScreen/scripts/install_app.sh"
```

The installer builds the app into `~/.local/share/agent-screen` and links `~/.local/bin/agent-screen`. It does not install to `/Applications` or grant macOS permissions.

Always install through this script. Never build into a temporary directory and run the binary from there, and never point `AGENTSCREEN_SOCKET` at a temporary service to fake an install: the user's environment must end up with a real `~/.local/bin/agent-screen` and the default `/tmp/agentscreen.sock`, and a temp build leaves no working CLI behind.

Accessibility and Screen Recording must be granted by the user in System Settings. Never bypass or silently reset them.

Install the Skill itself separately, for example `npx skills add carleft/AgentScreen --skill agent-screen -g -a codex -y` (Node.js 22.20+).

## Before computer-use

1. Resolve the CLI before using it. Prefer the installed absolute path `~/.local/bin/agent-screen` rather than relying on a bare command name; in shell commands, use `"$HOME/.local/bin/agent-screen"`. Check that it is executable and that its symlink target exists. If it is absent or broken, install it as described above, then continue.
2. Run `"$HOME/.local/bin/agent-screen" status` and inspect the JSON. If the command is missing from `PATH` but the installed absolute path exists, keep using the absolute path; do not reinstall just to fix `PATH`.
3. If `status` cannot reach the service, do not proceed to GUI control. Check that `"$HOME/.local/bin/agent-screen"` and `"$HOME/.local/share/agent-screen/AgentScreen.app/Contents/MacOS/AgentScreen"` both exist, retry once, then reinstall once as above. If it still fails, report the exact error and stop; never guess another binary path.
4. If the virtual display is not running, run `"$HOME/.local/bin/agent-screen" screen start`; starting the virtual display also opens its floating preview. Verify `status` reports it running before continuing.
5. To put an existing window on the virtual display, run `"$HOME/.local/bin/agent-screen" window move --app "Google Chrome" --target virtual` and verify with `status --all`. Use `--title "substring"` or `--window-id ID` when several windows match.
6. To create a new window directly on the virtual display, read the bounds from `status` and set them in the app's own scripting call, e.g. for Chrome:

   ```bash
   osascript -e 'tell application "Google Chrome" to set bounds of (make new window) to {-1820, -980, -820, -280}'
   ```

   Compute the rectangle from `bounds` (leave a margin), then confirm the window appears in the preview. Do not rely on the app opening on the virtual display by itself; new windows land on the display that owns the menu bar.

   Creating a window activates its app, which can raise that app's existing windows over the user's other windows. Record the frontmost app before creating, and re-activate it afterwards.

   Close the new window before stopping the virtual display. `screen stop` restores every window still on the virtual display onto the physical screen, so leaving it open moves it over the user's windows. Close it by bounds, since Chrome's `id` and `index` are not stable across AppleScript calls:

   ```bash
   osascript <<'EOF'
   tell application "Google Chrome"
     set n to count of windows
     repeat with i from n to 1 by -1
       set b to bounds of window i
       if (item 1 of b) < -1000 then close window i
     end repeat
   end tell
   EOF
   ```

   Then re-run `status --all` and confirm only the original windows remain before calling `screen stop`.
7. Do not move a window the user is actively using unless the user requested it.
8. If Accessibility permission is missing, stop and ask the user to grant it in System Settings. Do not repeatedly retry.

## After computer-use

- Move the task window back with `agent-screen window move --app "App Name" --target physical` (or its title/window ID) and verify with `agent-screen status`.
- Run `agent-screen screen stop` only if this task started the virtual display and it is no longer needed. Do not stop a display that was already running before the task.
- The floating preview is the user-visible indicator for the virtual display and is always opened with it. Closing the preview closes the virtual display; stopping the display closes the preview. Do not close the preview independently while the display remains active.
- The preview needs Screen Recording permission to show live content; the virtual display and CLI can still operate if capture permission is unavailable.
- Verify the preview from `status` (`previewVisible: true`) or a full-screen screenshot of the main display. The preview is a 480×270 panel in the top-right corner; never move or resize it, and never screenshot the preview window alone — that captures the preview inside itself and proves nothing.

## CLI reference

```bash
"$HOME/.local/bin/agent-screen" status [--all]
"$HOME/.local/bin/agent-screen" screen start|stop
"$HOME/.local/bin/agent-screen" window move --app NAME --target virtual|physical
"$HOME/.local/bin/agent-screen" window move --title TEXT --target virtual|physical
"$HOME/.local/bin/agent-screen" window move --window-id ID --target virtual|physical
"$HOME/.local/bin/agent-screen" preview open|close|toggle
"$HOME/.local/bin/agent-screen" uninstall
```

Results are JSON. Errors go to stderr with a non-zero exit code. The CLI starts the bundled accessory-mode service on demand; no menu-bar item or `/Applications` install is required.
