# Architecture

## Overview

AgentScreen ships as a single macOS executable (`AgentScreen`) that operates in two runtime modes depending on CLI arguments:

```mermaid
flowchart LR
    Client["MCP Client (IDE / Agent)"] <-->|"stdio JSON-RPC 2.0"| Bridge["AgentScreen --mcp\n(MCPBridge + IPCClient)"]
    Bridge <-->|"Unix Socket\n/tmp/agentscreen.sock"| Server["IPCServer\n(inside AgentScreen.app)"]
    Server --> Coord["AppCoordinator (@MainActor)"]
    UI["MenuBarPopoverView &\nFloatingPreviewWindow"] --> Coord
    Coord --> Core["Core\nDisplayManager / WindowManager / ScreenThumbnailCapture"]
    Server --> Auto["Automation\nAXInputController / ChromeCloner"]
```

## Module Layers

| Layer | Path | Files | Responsibility |
| :--- | :--- | :--- | :--- |
| **App** | `Sources/AgentScreen/App/` | `EntryPoint.swift`, `AppInfo.swift`, `AgentScreenApp.swift`, `AppCoordinator.swift` | Process entry routing (`--mcp` vs SwiftUI app), app metadata, lifecycle, central `@MainActor` orchestration. |
| **UI** | `Sources/AgentScreen/UI/` | `MenuBarPopoverView.swift`, `FloatingPreviewWindow.swift` | Menu bar popover interface and floating PiP preview panel. |
| **Core** | `Sources/AgentScreen/Core/` | `DisplayManager.swift`, `WindowManager.swift`, `ScreenThumbnailCapture.swift` | Virtual display lifecycle (`CGVirtualDisplay`), window enumeration/repositioning (`CGWindowList` + `AXUIElement`), live capture (`ScreenCaptureKit`). |
| **Automation** | `Sources/AgentScreen/Automation/` | `AXInputController.swift`, `ChromeCloner.swift` | Accessibility tree inspection, synthetic mouse/keyboard events (`CGEvent`), isolated Chrome profile cloning. |
| **IPC** | `Sources/AgentScreen/IPC/` | `IPCProtocol.swift`, `IPCServer.swift` | Unix domain socket transport (`0600`), newline-delimited JSON request/response envelopes, DTOs, method dispatch. |
| **MCP** | `Sources/AgentScreen/MCP/` | `MCPBridge.swift` | MCP `2024-11-05` stdio JSON-RPC server, tool schema definitions, and `IPCClient`. |

### Dependency Rules

1. `MCP` depends only on `IPCProtocol` / `IPCConfig` and `AppInfo`. It never instantiates GUI or `Core` objects.
2. `UI` depends on `AppCoordinator` and observes `@Published` properties on `Core` managers.
3. `Core` and `Automation` are independent of `UI` and `MCP`.
4. `IPCServer` bridges external requests onto `AppCoordinator`, `Core`, and `Automation`.

## MCP Tool Surface

The `--mcp` bridge exposes 10 tools over `tools/list` and `tools/call`:

| Tool | Layer Handled By | Purpose |
| :--- | :--- | :--- |
| `screen_status` | `DisplayManager` | Query virtual display running state, ID, bounds, Dock orientation |
| `screen_create` | `AppCoordinator` / `DisplayManager` | Create virtual display (`width`, `height`, `hiDPI`) |
| `screen_destroy` | `AppCoordinator` / `DisplayManager` | Restore windows and destroy virtual display |
| `window_list` | `WindowManager` | List on-screen app windows and whether they are on the virtual screen |
| `window_move` | `WindowManager` | Move a window to/from the virtual screen (with optional custom rect) |
| `screen_capture` | `ScreenCaptureKit` (via `IPCServer`) | Capture virtual display image (returned as MCP image content + metadata) |
| `ax_read` | `AXInputController` | Inspect Accessibility UI element tree for a window or app |
| `input_send` | `AXInputController` | Inject click, move, drag, scroll, type, or key events |
| `chrome_profiles` | `ChromeCloner` | List local Google Chrome profiles |
| `chrome_launch` | `ChromeCloner` + `WindowManager` | Launch a cloned Chrome profile inside the virtual display |

## macOS-Specific Constraints

- **Private API (`CGVirtualDisplay`)**: Loaded dynamically via `NSClassFromString` and Objective-C IMPs in `DisplayManager`. Keep all unsafe casts isolated inside `DisplayManager`.
- **TCC Permissions & Signing**: Ad-hoc builds (`CODESIGN_IDENTITY="-"`) change CDHash on every build, invalidating macOS Accessibility and Screen Recording grants. `build_app.sh` resets stale TCC entries automatically for ad-hoc builds; use `--check` for compile verification without affecting TCC or a running app.
- **Socket Security**: `IPCServer` creates `/tmp/agentscreen.sock` with mode `0600` (owner-only) and removes it on graceful shutdown.
