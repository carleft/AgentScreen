# Changelog

All notable changes to **AgentScreen** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- Reorganized `Sources/AgentScreen/` into six clear layers (`App`, `UI`, `Core`, `Automation`, `IPC`, `MCP`).
- Split `AgentScreenApp.swift` into `App/AgentScreenApp.swift`, `App/AppCoordinator.swift`, and `UI/MenuBarPopoverView.swift`.
- Centralized version metadata in `VERSION` and `App/AppInfo.swift`.
- Enhanced `build_app.sh` with recursive Swift file discovery and a non-destructive `--check` compile mode.

### Added
- Agent-friendly project documentation (`AGENTS.md`, `README.md`, `docs/ARCHITECTURE.md`, `docs/VERSIONING.md`, `CHANGELOG.md`).
- Git repository configuration (`.gitignore`, `.gitattributes`).

## [0.1.0] - 2026-11-28

### Added
- Menu bar app with virtual display creation/destruction (`CGVirtualDisplay`).
- Window discovery, movement to/from virtual screen, and original frame restoration.
- Live menu bar thumbnail and floating PiP preview window (`ScreenCaptureKit`).
- Accessibility UI tree reader and `CGEvent` input controller.
- Chrome profile discovery and isolated profile cloning into the virtual display.
- Local Unix domain socket IPC server (`/tmp/agentscreen.sock`) and `--mcp` stdio JSON-RPC bridge exposing 10 MCP tools.
