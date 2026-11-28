# Versioning & Iteration Guide

This document defines how **AgentScreen** evolves across commits, branches, and releases so both humans and AI agents follow a consistent, predictable workflow.

## 1. Semantic Versioning (SemVer)

Version format: `MAJOR.MINOR.PATCH` (currently tracked in the root `VERSION` file).

- **MAJOR (`X.0.0`)**: Breaking changes to MCP tool names/schemas, IPC protocol envelopes, or minimum macOS requirements.
- **MINOR (`0.X.0`)**: Backwards-compatible new features (new MCP tools, new UI controls, new automation capabilities).
- **PATCH (`0.1.X`)**: Bug fixes, stability improvements, internal refactors, and documentation updates.

While on `0.x.y`, minor versions may evolve rapidly, but breaking MCP schema changes must still be explicitly documented in `CHANGELOG.md`.

## 2. Commit Message Convention

Use **Conventional Commits**:

```text
<type>(<scope>): <short imperative summary>
```

### Allowed Types

| Type | When to use |
| :--- | :--- |
| `feat` | New user-facing feature or MCP tool |
| `fix` | Bug fix |
| `refactor` | Code restructuring without behavior change |
| `perf` | Performance improvement |
| `docs` | Documentation only (`README.md`, `AGENTS.md`, `docs/`, `CHANGELOG.md`) |
| `build` | Build scripts, `Package.swift`, signing/packaging changes |
| `chore` | Tooling, `.gitignore`, release version bumps |
| `test` | Adding or updating tests |

### Recommended Scopes

`app`, `ui`, `core`, `display`, `window`, `capture`, `ax`, `chrome`, `ipc`, `mcp`, `build`, `docs`, `release`

### Examples

```text
feat(mcp): add window_resize tool for virtual screen layout
fix(display): guard against empty bounds after virtual display creation
refactor(ui): extract MenuBarPopoverView from AgentScreenApp
docs(agents): document safe --check build workflow
chore(release): bump version to 0.2.0
```

## 3. Branching & Iteration Workflow

- `main`: Always releasable and passes `./build_app.sh --check`.
- Feature / fix branches: `feat/<short-name>`, `fix/<short-name>`, `refactor/<short-name>`.
- Keep commits atomic and logical: avoid mixing unrelated refactors with feature work in the same commit.
- Update `CHANGELOG.md` under `## [Unreleased]` as part of the same PR/commit that introduces a notable change.

## 4. Release Checklist

When cutting a new release `vX.Y.Z`:

1. Update `VERSION` to `X.Y.Z`.
2. Update `AppInfo.version` in `Sources/AgentScreen/App/AppInfo.swift` to `"X.Y.Z"`.
3. Move items in `CHANGELOG.md` from `## [Unreleased]` to `## [X.Y.Z] - YYYY-MM-DD`.
4. Run `./build_app.sh --check` (and `./build_app.sh` when ready to package `dist/AgentScreen.app`).
5. Commit with `chore(release): bump version to X.Y.Z`.
6. Tag the commit: `git tag -a vX.Y.Z -m "Release vX.Y.Z"`.
