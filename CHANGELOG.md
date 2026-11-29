# 变更日志（Changelog）

本文件记录 **AgentScreen** 的所有重要变更。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/)。

## [Unreleased]

### 修复（Fixed）
- 修复菜单栏图标样式不随虚拟屏开关更新的问题：图标 label 现在直接观察 `DisplayManager`。

## [0.1.0] - 2026-11-29

### 变更（Changed）
- 将 `Sources/AgentScreen/` 按职责重构为六层目录结构（`App`、`UI`、`Core`、`Automation`、`IPC`、`MCP`）。
- 将原 `AgentScreenApp.swift` 拆分为 `App/AgentScreenApp.swift`、`App/AppCoordinator.swift` 与 `UI/MenuBarPopoverView.swift`。
- 统一版本信息至根目录 `VERSION` 文件与 `App/AppInfo.swift`。
- 统一将构建与安装脚本归档至 `scripts/` 目录（`scripts/build_app.sh`、`scripts/install_app.sh`）。
- 升级 `scripts/build_app.sh`，支持递归扫描 Swift 源文件并新增无副作用的 `--check` 编译校验模式。
- 优化打包与安装脚本：`scripts/install_app.sh` 改为通过临时暂存目录构建并自动清理/注销遗留的 `dist/AgentScreen.app`，避免系统中同时存在两份 `AgentScreen.app`；`scripts/build_app.sh` 新增 `--out` 参数与签名身份自动检测（优先使用 `AgentScreen Local Dev` 或 `Apple Development` 证书）。
- 优化 `Core/DisplayManager.swift` 的虚拟屏默认坐标布局：改为将虚拟屏放置在物理屏对角线角落（仅 1px 角点相邻），从显示拓扑上避免物理鼠标误入虚拟屏。
- 桌面浮窗初始位置由左下角改为右上角，距屏幕顶部与右侧边缘各 60pt，并钳制在主屏可见区域内。
- 将桌面浮窗改为无边框、不可交互的虚拟屏实时预览，并支持直接拖动窗口背景移动及调整窗口大小。
- 优化桌面浮窗为画中画风格：提供小、中、大三档尺寸，悬停显示尺寸切换与关闭控件，并增加轻量圆角描边。
- 精简桌面浮窗控件为左上角关闭按钮，改用白色圆角描边与固定初始尺寸，并支持双击放大/还原。
- 窗口卡片点击保持单一行为：激活目标应用 → 置顶指定窗口 → 焦点还回弹窗，不做「是否已置顶」之类的分支判断，保证置前行为可预期。
- 恢复窗口卡片「置前但不抢焦点」的行为：`Core/WindowManager.swift` 拆出 `activateOwningApp` 与 `raiseWindow` 两个动作，`AppCoordinator` 在激活目标应用后监听 `NSWorkspace.didActivateApplicationNotification`，目标应用一成为前台就立即 raise 指定窗口，并无条件 `NSApp.activate` + `popover.makeKey()` 把焦点交还弹窗（不能根据 `NSApp.isActive` 判断，激活过渡期该值仍是旧的，会导致弹窗十几毫秒后再次丢 key）；全程不使用定时器或轮询，与「移入 / 拿回」的纯位置迁移路径相互独立。
- 统一 `window_move` 的 IPC 与菜单栏两条路径：`IPCServer` 之前直接调用 `WindowManager`，绕过了 `AppCoordinator` 的迁移逻辑，导致 MCP 路径仍会把菜单栏拖进虚拟屏。现在两条路径都走 `AppCoordinator.moveIntoVirtualScreen` / `takeBackFromVirtualScreen`。
- 统一 `chrome_launch` 的窗口置放路径：`ChromeCloner` 只负责启动与定位新窗口，把窗口移入虚拟屏的动作交回 `AppCoordinator`，避免新启动的 Chrome 作为前台应用把菜单栏拖到虚拟屏。
- 优化 `window_move` 的返回时机：IPC 在触发迁移后等待窗口真正落到目标屏幕（最多 1.5 秒），返回的窗口坐标不再是移动前的过期快照。
- 优化 `App/AppCoordinator.swift` 与 `Core/WindowManager.swift`：从虚拟屏拿回窗口改为纯位置恢复，不再激活目标应用，避免打断用户当前焦点。
- 重构 `Core/WindowManager.swift` 的窗口枚举逻辑：已授权辅助功能时直接通过 `NSWorkspace.runningApplications`（`.regular`）与 `kAXWindowsAttribute`（`kAXStandardWindowSubrole`）枚举真实应用窗口，移除尺寸阈值与屏幕相交过滤，天然兼容台前调度（Stage Manager）与多空间场景。
- 窗口卡片操作进行中时，窗口列表显示半透明「处理中…」遮罩，让用户看出此时不接受新的点击；遮罩会先完成渲染再进入同步 AX 工作，避免加载状态一闪而过或根本看不到。
- 优化 `UI/MenuBarPopoverView.swift`：窗口管理分组列表中，当前屏幕所在分组固定排在物理屏幕分组最前（虚拟屏分组仍始终置顶）；点击窗口行即可将该窗口提到最前，无需先移入/拿回；每个分组标题右侧新增收起/展开按钮，可单独折叠分组详情。
- 调整 `UI/MenuBarPopoverView.swift` 的窗口列表布局：移除「窗口管理」标题行与刷新按钮，改为直接列出所有显示器分组（无窗口的显示器也显示「暂无窗口」），并去掉滚动容器，让弹窗随内容向下延伸。
- 优化 `UI/MenuBarPopoverView.swift` 的窗口列表交互：列表高度按内容自适应，只有超过宿主屏幕可用高度时才出现滚动；每行的「移入 / 拿回」按钮改为鼠标悬停在该行时才显示，未悬停时不占位也不可点击。
- 优化 `UI/MenuBarPopoverView.swift` 与 `Core/WindowManager.swift`：窗口管理按每个窗口实际所在的物理屏幕或虚拟屏幕名称分组展示，并在启动菜单的屏幕后标注「（当前屏幕）」。
- 优化 `UI/MenuBarPopoverView.swift` 与 `App/AppCoordinator.swift`：未启动虚拟屏幕或未授予辅助功能权限时隐藏窗口管理区域，并在菜单打开时跳过不必要的窗口枚举。
- 优化 `UI/MenuBarPopoverView.swift` 的弹窗布局与视觉样式：修复缩略图与窗口列表在 `MenuBarExtra` 中的尺寸塌陷问题，新增状态徽章、分组卡片列表、悬停反馈与底部状态栏。
- 将 `Core/WindowManager.swift` 与 `Automation/ChromeCloner.swift` 中散落的边距、轮询次数与间隔、Chrome 窗口尺寸区间等魔法数字收敛为具名常量（`WindowTuning`、`ChromeTuning`），数值与行为保持不变，便于集中调整。
- 将 `UI/MenuBarPopoverView.swift` 中的窗口分组、权限行、窗口行、悬停按钮与弹窗宿主窗口观察器等辅助视图拆到 `UI/MenuBarPopoverComponents.swift`，主视图文件降到 500 行以内以符合 AGENTS.md 的单文件约束；仅移动代码并放宽 `private` 访问级别，行为不变。
- 将 `Automation/AXInputController.swift` 中的鼠标点击、Unicode 文本与按键事件投递逻辑拆到 `Automation/AXInputEvents.swift`（`AXInputController` 的扩展），使 AX 树读取与事件注入分属两个文件，并让单文件回到 500 行以内；仅移动代码，行为不变。
- 将 `UI/FloatingPreviewWindow.swift` 中的 `ScreenCaptureKit` 流控制器与可交互视频视图（鼠标/键盘转发）拆到 `UI/FloatingPreviewVideo.swift`，浮窗控制器与视频管线分文件维护，单文件回到 500 行以内；仅移动代码，行为不变。
- `scripts/build_app.sh` 在 ad-hoc 签名下默认不再执行 `tccutil reset`，避免误清用户已授予的权限；仅在显式传入 `--reset-tcc` 时重置，并保留重装后可能需要重新授权的提示。

### 修复（Fixed）
- 修复 `Automation/AXInputController.swift` 读取 AX 元素位置与尺寸时对返回值使用 `as!` 强制转换的问题：先校验 `CFGetTypeID` 再转换，类型不符时返回 `nil` 而不是崩溃，符合 AGENTS.md 对 AX 属性禁止强制解包的约束。
- 修复 `scripts/setup_signing.sh` 创建本地开发证书后未清理此前 ad-hoc 签名残留的 TCC 记录，导致系统设置开关无法匹配新签名的问题。
- 修复 `Core/ScreenThumbnailCapture.swift` 中 `refreshPermission()` 可能将已通过 `ScreenCaptureKit` 验证的屏幕录制权限覆盖回 `false` 的问题。
- 修复 `Core/DisplayManager.swift` 开启虚拟屏后 Dock 跑到虚拟屏上的问题：macOS 会把 Dock 吸附到整个显示器排列中"朝向 Dock 方向的最外侧显示器"（右侧 Dock → 最右屏，左侧 Dock → 最左屏，底部 Dock → 最下屏），而原先固定把虚拟屏放在物理屏右侧，正好抢走了右侧 Dock。改为按 `com.apple.dock` 的 `orientation` 反向放置虚拟屏：右侧 Dock 放到最左侧、左侧 Dock 放到最右侧、底部 Dock 放到上方，并以对角线角点相邻避免鼠标误入。
- 修复 `Core/DisplayManager.swift` 开关虚拟屏时导致物理屏重排的问题：创建前记录物理屏基线快照（Baseline），等待虚拟屏上线后在同一个 `CGBeginDisplayConfiguration` 事务中固定原有物理屏坐标并按 Dock 方向放置虚拟屏，销毁后按基线校验恢复。
- 修复桌面浮窗的实时预览画面以直角覆盖圆角描边的问题：将圆角裁剪应用到承载视频的根图层，画面四角现在会正确裁切。
- 修复桌面浮窗拖动时鼠标指针短暂消失、关闭按钮无法点击及白色描边过粗的问题；拖动改为手动跟随指针，关闭按钮接受首次点击，边框调整为 1pt 白色圆角。
- 修复桌面浮窗收起菜单后位置异常、关闭按钮点击未命中及双击放大被尺寸上限阻止的问题；现在可正常拖动、关闭并放大到更大尺寸。
- 修复打开桌面浮窗时激活应用导致菜单栏弹窗失焦收起的问题；预览面板改为非激活窗口，不再抢占菜单焦点。
- 修复快速连续点击窗口卡片时偶发「点不过去」：新点击会作废旧的在途请求（`pendingRaise` 先清空），避免迟到的旧激活抢走焦点；同时若收到非当前请求的激活通知且距上次点击不足 1.5 秒，会重新把焦点还给弹窗（`focus.reclaim`）。
- 修复窗口「移入 / 拿回」时菜单栏在三块屏之间来回迁移造成的整屏闪烁与菜单意外关闭：实测 macOS 只在**前台应用的 key window** 换屏时才把活动显示器（连同各屏菜单栏）迁到那块屏幕。现在 `AppCoordinator.leaveFrontRoleIfNeeded` 仅在被移动窗口的应用恰好是前台应用时，先激活 AgentScreen 让它退到后台再迁移；后台应用的窗口迁移完全不触碰焦点。`WindowManager.restoreFromVirtualScreen` 移除 `focus` 参数，只负责把窗口移回物理屏。
- 修复 `Core/WindowManager.swift` 拿回窗口时可能把窗口又放回虚拟屏的问题：`moveToVirtualScreen` 之前会无条件记录当前坐标作为「原始位置」，重复移入或窗口已在虚拟屏时会把虚拟屏坐标存成原始位置。现在只记录物理屏坐标，并在恢复时校验保存的位置不与虚拟屏相交。
- 修复微信等应用窗口偶尔「无法识别」的问题：`Core/WindowManager.swift` 之前给 AX 元素设置了 0.2s / 0.5s 的 `AXUIElementSetMessagingTimeout`，而应用刚被激活时 `kAXWindowsAttribute` 常在 500ms 内来不及返回（错误码 `-25200`），被误判成窗口不存在。移除该超时，恢复系统默认行为。
- 修复重复点击已置顶的窗口卡片会重复激活应用、导致窗口闪烁的问题；目标窗口已是前台应用最前窗口时不再执行置前操作。
- 修复 `Core/WindowManager.swift` 移入/拿回窗口后未自动刷新列表的问题：在 `moveToVirtualScreen` 与 `restoreFromVirtualScreen` 后通过短周期轮询等待 `WindowServer` 坐标同步完成并自动刷新列表与缩略图。
- 修复 `UI/MenuBarPopoverView.swift` 点击窗口卡片「不生效」的问题：实测 macOS 会忽略跨应用的 `kAXRaiseAction`（返回成功但 z-order 不变，台前调度下后台应用窗口甚至不在当前舞台），必须激活目标应用才能真正置顶。
- 修复状态栏菜单在重复打开后权限状态未刷新的问题：在 `UI/MenuBarPopoverView.swift` 中通过宿主窗口 `didBecomeKeyNotification` / `didResignKeyNotification` 可靠触发权限与窗口列表刷新。
- 修复 `window_move` 与 `chrome_launch` 在窗口迁移超时后仍返回成功的问题：`IPCServer` 现在检查 `WindowManager.waitForPlacement` 的返回值，未在 1.5 秒内就位时返回明确错误；`WindowManager.schedulePostMovePolling` 超时后不再调用 `onSettled`，调用方不会把「放弃」当成「已就位」。
- 补齐 `Package.swift` 中缺失的 SwiftUI 链接声明，使其与 `scripts/build_app.sh` 的框架列表一致。注意：`swift build` 在仅安装 Command Line Tools（无完整 Xcode）的环境下会因 manifest 链接失败而无法使用，受支持的构建入口仍是 `scripts/build_app.sh`（见 README「环境要求」）。

### 新增（Added）
- 菜单栏应用与虚拟显示器创建/销毁能力（`CGVirtualDisplay`）。
- 窗口枚举、移入/拿回虚拟屏及原始位置还原能力。
- 基于 `ScreenCaptureKit` 的菜单栏实时缩略图与桌面置顶浮窗预览。
- 辅助功能（Accessibility）UI 树读取与 `CGEvent` 键鼠输入控制器。
- Chrome Profile 发现与隔离克隆启动至虚拟屏能力。
- 本地 Unix Domain Socket IPC 服务（`/tmp/agentscreen.sock`）与 `--mcp` stdio JSON-RPC 桥接（暴露 11 个 MCP 工具）。
- 建立面向 AI Agent 的项目文档体系（`AGENTS.md`、`README.md`、`docs/ARCHITECTURE.md`、`docs/VERSIONING.md`、`CHANGELOG.md`）。
- 初始化 Git 仓库配置（`.gitignore`、`.gitattributes`）。
- 新增一键打包安装脚本 `scripts/install_app.sh`（支持自动优雅退出旧 GUI 实例、编译打包、安装到 `/Applications` 或 `~/Applications` 并启动）。
- 新增本地代码签名证书初始化脚本 `scripts/setup_signing.sh`：一键生成并信任 `AgentScreen Local Dev` 自签名证书，使重新打包安装后保留 macOS 辅助功能与屏幕录制权限。
- 新增 MCP 工具 `floating_preview`（`action`: `open` / `close` / `toggle`），可远程打开或关闭虚拟屏的桌面浮窗预览；对应 IPC 方法同名，未启动虚拟屏时会先自动创建。
- 新增窗口卡片点击屏障：主线程处理一次点击期间（同步 AX 调用）产生的后续点击会积压在事件流里，处理完后被逐个投递并各自再触发一次激活/迁移。`AppCoordinator` 记录主线程被阻塞的时间窗口，用点击事件自带的时间戳精确丢弃落在这个窗口内的积压点击，不引入定时器或固定阈值，也不会误伤之后新产生的点击。
