# AgentScreen

Native macOS 14+ virtual display manager and MCP server for AI agents.

AgentScreen creates an isolated virtual monitor (`CGVirtualDisplay`) where AI agents can launch or move apps, inspect Accessibility UI trees, inject input, and capture screenshots—while you keep your physical screens uninterrupted and monitor progress via a menu bar thumbnail or floating PiP preview.

## Features

- **Virtual Display Management**: Create/destroy a 1920×1080 HiDPI virtual display positioned safely away from the macOS Dock.
- **Window Management**: Move any app window onto the virtual screen and restore it back to its original physical screen position.
- **Live Preview**: Menu bar popover thumbnail and always-on-top floating PiP preview powered by `ScreenCaptureKit`.
- **UI Automation**: Accessibility tree reading (`ax_read`) and mouse/keyboard input injection (`input_send`) scoped to the virtual display.
- **Isolated Chrome Cloning**: Clone existing Chrome profiles (excluding heavy caches/locks) into temporary user-data directories on the virtual screen.
- **Built-in MCP Server**: Run the same binary with `--mcp` to expose 10 tools over stdio JSON-RPC 2.0.

## Requirements

- macOS 14.0+ (Apple Silicon `arm64`)
- Xcode Command Line Tools (`swiftc`)
- Permissions (for the GUI app):
  - **Accessibility**: Required to move windows and read/drive AX UI trees.
  - **Screen Recording**: Required for live thumbnails, floating preview, and `screen_capture`.

## Quick Start

### Compile Check (Safe, No Side Effects)

```bash
./build_app.sh --check
```

### Build `.app` Bundle

```bash
./build_app.sh
open dist/AgentScreen.app
```

> To preserve macOS TCC permissions across rebuilds, sign with a local certificate:
> ```bash
> CODESIGN_IDENTITY="Apple Development: ..." ./build_app.sh
> ```

### MCP Client Configuration

Configure your MCP client (e.g., Antigravity, Claude Desktop, Cursor) to launch the `--mcp` bridge:

```json
{
  "mcpServers": {
    "agentscreen": {
      "command": "/path/to/AgentScreen/dist/AgentScreen.app/Contents/MacOS/AgentScreen",
      "args": ["--mcp"]
    }
  }
}
```

Ensure `AgentScreen.app` is running in the menu bar so the local Unix socket (`/tmp/agentscreen.sock`) is active.

## Documentation

- [AGENTS.md](AGENTS.md) — Rules and workflow for AI coding agents
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — Module layers, IPC/MCP flow, and macOS internals
- [docs/VERSIONING.md](docs/VERSIONING.md) — Commit conventions, SemVer, and release checklist
- [CHANGELOG.md](CHANGELOG.md) — Version history
