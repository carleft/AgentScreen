# 系统架构说明

## 总体架构

AgentScreen 编译为单一 macOS 可执行文件（`AgentScreen`），根据命令行参数以两种模式运行：

```mermaid
flowchart LR
    Client["MCP 客户端（IDE / Agent）"] <-->|"stdio JSON-RPC 2.0"| Bridge["AgentScreen --mcp\n(MCPBridge + IPCClient)"]
    Bridge <-->|"Unix Socket\n/tmp/agentscreen.sock"| Server["IPCServer\n（运行于 AgentScreen.app 内）"]
    Server --> Coord["AppCoordinator (@MainActor)"]
    UI["MenuBarPopoverView 与\nFloatingPreviewWindow"] --> Coord
    Coord --> Core["Core\nDisplayManager / WindowManager / ScreenThumbnailCapture"]
    Server --> Auto["Automation\nAXInputController / ChromeCloner"]
```

## 模块分层

| 层级 | 路径 | 文件 | 职责说明 |
| :--- | :--- | :--- | :--- |
| **App** | `Sources/AgentScreen/App/` | `EntryPoint.swift`、`AppInfo.swift`、`AgentScreenApp.swift`、`AppCoordinator.swift` | 进程入口路由（`--mcp` 与 SwiftUI 应用）、应用元信息、生命周期管理与 `@MainActor` 核心协调器。 |
| **UI** | `Sources/AgentScreen/UI/` | `MenuBarPopoverView.swift`、`FloatingPreviewWindow.swift` | 菜单栏弹出界面与桌面置顶浮窗（PiP）预览面板。 |
| **Core** | `Sources/AgentScreen/Core/` | `DisplayManager.swift`、`WindowManager.swift`、`ScreenThumbnailCapture.swift` | 虚拟显示器生命周期（`CGVirtualDisplay`）、窗口发现与迁移（`CGWindowList` + `AXUIElement`）、实时截屏与缩略图（`ScreenCaptureKit`）。 |
| **Automation** | `Sources/AgentScreen/Automation/` | `AXInputController.swift`、`ChromeCloner.swift` | 辅助功能 UI 树读取、模拟键鼠事件注入（`CGEvent`）、Chrome Profile 隔离克隆与启动。 |
| **IPC** | `Sources/AgentScreen/IPC/` | `IPCProtocol.swift`、`IPCServer.swift` | 本地 Unix Domain Socket 传输（权限 `0600`）、换行分隔 JSON 请求/响应协议、DTO 定义与方法分发。 |
| **MCP** | `Sources/AgentScreen/MCP/` | `MCPBridge.swift` | MCP `2024-11-05` stdio JSON-RPC 服务端、工具 Schema 定义与 `IPCClient`。 |

### 依赖规则

1. `MCP` 层只依赖 `IPCProtocol` / `IPCConfig` 与 `AppInfo`，不实例化任何 GUI 或 `Core` 对象。
2. `UI` 层依赖 `AppCoordinator`，并观察 `Core` 管理器上的 `@Published` 状态。
3. `Core` 与 `Automation` 层独立于 `UI` 和 `MCP`。
4. `IPCServer` 负责把外部 IPC 请求桥接到 `AppCoordinator`、`Core` 与 `Automation`。

## MCP 工具清单

`--mcp` 桥接进程通过 `tools/list` 与 `tools/call` 暴露 11 个工具：

| 工具名 | 处理层 | 功能说明 |
| :--- | :--- | :--- |
| `screen_status` | `DisplayManager` | 查询虚拟屏运行状态、Display ID、边界坐标与 Dock 方向 |
| `screen_create` | `AppCoordinator` / `DisplayManager` | 创建虚拟显示器（支持 `width`、`height`、`hiDPI`） |
| `screen_destroy` | `AppCoordinator` / `DisplayManager` | 还原虚拟屏上的窗口并销毁虚拟显示器 |
| `window_list` | `WindowManager` | 列出当前可见应用窗口及其是否位于虚拟屏中 |
| `window_move` | `WindowManager` | 将指定窗口移入或拿回虚拟屏（支持自定义位置尺寸） |
| `floating_preview` | `AppCoordinator` / `FloatingPreviewController` | 打开、关闭或切换桌面置顶浮窗预览 |
| `screen_capture` | `ScreenCaptureKit`（经由 `IPCServer`） | 截取虚拟屏画面（以 MCP 图片内容 + 元数据返回） |
| `ax_read` | `AXInputController` | 读取指定窗口或应用的辅助功能 UI 树 |
| `input_send` | `AXInputController` | 注入点击、移动、拖拽、滚动、文本输入或快捷键事件 |
| `chrome_profiles` | `ChromeCloner` | 列出本机 Google Chrome Profile 列表 |
| `chrome_launch` | `ChromeCloner` + `WindowManager` | 克隆指定 Chrome Profile 并在虚拟屏中独立启动 |

## macOS 底层约束

- **私有 API（`CGVirtualDisplay`）**：在 `DisplayManager` 中通过 `NSClassFromString` 与 Objective-C IMP 动态加载调用。所有不安全类型转换必须严格封装在 `DisplayManager` 内部。
- **TCC 权限与代码签名**：ad-hoc 签名（`CODESIGN_IDENTITY="-"`）每次重新编译都会改变 CDHash，导致已授予的辅助功能与屏幕录制权限失效。可运行 `./scripts/setup_signing.sh` 在登录钥匙串创建本地自签名证书 `AgentScreen Local Dev`，`scripts/build_app.sh` 会自动检测并使用该证书（或本机 `Apple Development` 证书）签名以持久保留 TCC 权限；仅在回退为 ad-hoc 签名时才会重置旧 TCC 记录。日常开发验证请使用 `./scripts/build_app.sh --check`，避免影响运行中的应用与权限。
- **Socket 安全**：`IPCServer` 创建的 `/tmp/agentscreen.sock` 权限为 `0600`（仅当前用户可读写），并在优雅退出时自动清理。
