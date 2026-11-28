# AGENTS.md

Guidelines for AI coding agents working in the **AgentScreen** repository.

## 1. Project Mental Model

**AgentScreen** is a native macOS 14+ (Apple Silicon) menu bar app and MCP server that creates an isolated virtual display (`CGVirtualDisplay`) for AI agents to operate GUI applications without interfering with the user's physical screens.

A single binary runs in two modes (see `Sources/AgentScreen/App/EntryPoint.swift`):
1. **GUI Menu Bar App (default)**: Manages the virtual display, window movement, ScreenCaptureKit previews, floating PiP window, Accessibility/CGEvent automation, Chrome profile cloning, and hosts a local Unix domain socket IPC server (`/tmp/agentscreen.sock`, overridable via `AGENTSCREEN_SOCKET`).
2. **MCP Stdio Bridge (`--mcp`)**: Runs `MCPBridge.run()`, translating newline-delimited JSON-RPC 2.0 MCP requests on stdin/stdout into IPC calls to the running GUI app.

For detailed diagrams and data flow, read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## 2. Directory Layout & Layer Rules

```text
Sources/AgentScreen/
├── App/          # EntryPoint, AppInfo, AgentScreenApp, AppCoordinator
├── UI/           # MenuBarPopoverView, FloatingPreviewWindow (SwiftUI / AppKit views)
├── Core/         # DisplayManager, WindowManager, ScreenThumbnailCapture
├── Automation/   # AXInputController, ChromeCloner
├── IPC/          # IPCProtocol, IPCServer (Unix socket server & DTOs)
└── MCP/          # MCPBridge (stdio JSON-RPC <-> IPCClient)
```

**Dependency boundaries (strict):**
- `MCP` may only depend on `IPC` (`IPCProtocol` / `IPCConfig`) and `AppInfo` — never import SwiftUI or call `AppCoordinator` directly (it runs in a separate `--mcp` process).
- `UI` observes `AppCoordinator` and `Core` managers; keep business logic, system API calls, and IPC handling out of SwiftUI views.
- `Core` and `Automation` must not depend on `UI` or `MCP`.
- `IPC/IPCServer` coordinates actions through `AppCoordinator` (on `@MainActor` where required) and `Automation`.

## 3. Build & Verification Commands

- **Safe compile check (preferred during development & refactors):**
  ```bash
  ./build_app.sh --check
  ```
  Compiles all Swift files into a temporary binary without overwriting `dist/AgentScreen.app` or touching macOS TCC permissions.
- **Full `.app` bundle build (only when packaging a new app binary):**
  ```bash
  ./build_app.sh
  ```
  > **Warning:** `./build_app.sh` overwrites `dist/AgentScreen.app` (which may be actively running as an MCP server) and, when ad-hoc signed (`CODESIGN_IDENTITY="-"`), runs `tccutil reset` for Accessibility and ScreenCapture. Never run a full rebuild silently while the user has an active session unless explicitly requested.

## 4. Coding Style & Invariants

- **Platform & Language:** Swift 5.10+ targeting `arm64-apple-macosx14.0`, zero third-party dependencies (Apple system frameworks only).
- **Concurrency:** UI state, `AppCoordinator`, `DisplayManager`, `WindowManager`, `ScreenThumbnailCapture`, and `ChromeCloner` are `@MainActor`-isolated. Cross-actor hops from `IPCServer` must explicitly hop to `@MainActor` rather than using unsafe shared mutable state.
- **Private API Safety:** `DisplayManager` uses runtime `CGVirtualDisplay` reflection (`NSClassFromString` + IMP casting). Always guard class/selector lookup failures gracefully and surface actionable errors via `lastError`.
- **Error Handling:** Never force-unwrap (`!`) untrusted IPC/MCP JSON payloads or Accessibility attributes. Return structured `IPCErrorPayload` errors instead of crashing.
- **Language Convention:**
  - User-facing macOS UI copy and `Info.plist` usage descriptions: **Simplified Chinese**.
  - Code identifiers, comments, logs, IPC methods, and MCP tool schemas/descriptions: **English**.
- **File Hygiene:** Keep files focused on a single responsibility. If a file grows past ~500 lines or mixes layers (e.g., View + Coordinator), split it along layer boundaries.
- **MCP Compatibility:** Do not rename or remove existing MCP tool names or required parameters in `MCPBridge.swift` without documenting a breaking change in `CHANGELOG.md` and bumping the version per [docs/VERSIONING.md](docs/VERSIONING.md).

## 5. Git & Version Iteration Rules

Follow [docs/VERSIONING.md](docs/VERSIONING.md) strictly:
- **Conventional Commits:** `<type>(<scope>): <summary>` (e.g., `feat(mcp): add window_resize tool`, `fix(core): prevent stale display bounds on destroy`, `refactor(ui): extract popover window row`).
- **Atomic Commits:** Keep each commit focused on one logical change; never commit `dist/`, `.build/`, or temporary files.
- **Version Sync:** Whenever bumping versions, update **all three** in the same commit:
  1. `VERSION`
  2. `Sources/AgentScreen/App/AppInfo.swift` (`AppInfo.version`)
  3. `CHANGELOG.md`
- **Changelog:** Record user-visible or MCP-visible changes under `[Unreleased]` in `CHANGELOG.md` as you work.

## 6. Agent Done Checklist

Before reporting a task complete:
1. Run `./build_app.sh --check` and confirm zero compile errors.
2. Check `git status` and `git diff --stat` to ensure no unintended files or build artifacts are modified.
3. Update `CHANGELOG.md` (under `[Unreleased]`) if behavior, UI, IPC, or MCP tools changed.
4. Update `docs/ARCHITECTURE.md` if you added/moved modules or changed IPC/MCP interfaces.
