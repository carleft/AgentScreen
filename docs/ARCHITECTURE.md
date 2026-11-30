# 系统架构说明

## 总体架构

AgentScreen 编译为单一 macOS 可执行文件（`AgentScreen`），提供 CLI、按需启动的 accessory 服务，以及可选菜单栏 UI。

```mermaid
flowchart LR
    CLI["agent-screen CLI"] <-->|"Unix Socket IPC"| Server["Accessory Service（按需启动）"]
    Server --> Coord["AppCoordinator (@MainActor)"]
    UI["可选菜单栏 UI / Floating Preview"] --> Coord
    Coord --> Core["DisplayManager / WindowManager / ScreenThumbnailCapture"]
```

## 模块分层

| 层级 | 路径 | 文件 | 职责说明 |
| :--- | :--- | :--- | :--- |
| **App / Service** | `Sources/AgentScreen/App/` | `EntryPoint.swift`、`AgentScreenService.swift`、`AgentScreenApp.swift`、`AppCoordinator.swift` | 进程入口、按需 accessory 服务、可选菜单栏 UI 与核心协调器。 |
| **UI** | `Sources/AgentScreen/UI/` | `MenuBarPopoverView.swift`、`FloatingPreviewWindow.swift` | 菜单栏弹出界面与桌面置顶浮窗预览。 |
| **Core** | `Sources/AgentScreen/Core/` | `DisplayManager.swift`、`WindowManager.swift`、`ScreenThumbnailCapture.swift` | 虚拟显示器生命周期、窗口发现与迁移、实时截屏。 |
| **IPC** | `Sources/AgentScreen/IPC/` | `IPCProtocol.swift`、`IPCServer.swift`、`IPCClient.swift` | 本地 Unix Socket 协议、服务端分发与 CLI 客户端。 |
| **CLI** | `Sources/AgentScreen/CLI/` | `AgentScreenCLI.swift` | CLI 参数解析、JSON 输出与卸载流程。 |

### 依赖规则

1. CLI 仅通过 `IPCClient` 与后台服务通信，不直接依赖 AppCoordinator。
2. UI 依赖 AppCoordinator 与 Core 管理器。
3. Core 不得反向依赖 UI 或 CLI。
4. IPCServer 在主线程协调外部请求和 Core 管理器。

## CLI 命令

| 命令 | 功能说明 |
| :--- | :--- |
| `screen start|stop` | 创建或销毁虚拟屏；销毁前还原托管窗口。 |
| `window move` | 在虚拟屏和物理屏之间迁移窗口。 |
| `status [--all]` | 查询虚拟屏状态及窗口列表。 |
| `preview open|close|toggle` | 控制桌面置顶浮窗预览。 |
| `uninstall` | 移除用户级应用、CLI 链接并重置应用授权。 |

Agent Skill 位于 `skills/agent-screen/SKILL.md`，指导 CLI 使用，并在 CLI 缺失时直接安装；安装指南为 `docs/install.md`。

虚拟屏启动时同步显示桌面浮窗；关闭浮窗会停止虚拟屏，停止虚拟屏也会关闭浮窗。预览是虚拟屏状态的可见开关，不是独立生命周期。

## macOS 底层约束

- **私有 API（`CGVirtualDisplay`）**：仅在 `DisplayManager` 中通过运行时反射调用；错误需可读并可操作。
- **TCC 权限与代码签名**：辅助功能和屏幕录制权限由用户手动授予；安装器不得静默重置权限。
- **Socket 安全**：Unix Socket 权限为 `0600`，仅当前用户可访问。
