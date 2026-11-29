---
name: agentscreen
description: Use when you need to operate a GUI app window with computer-use and should not disturb the user's physical screen, focus or cursor. Parks the window on AgentScreen's virtual display and hands it back when the user must act.
---

# AgentScreen：在虚拟屏里操作窗口

当你要用 computer-use 操作某个应用窗口，并且不想打扰用户正在使用的屏幕时，先用 AgentScreen 把窗口放到虚拟屏，再操作。

## 流程

1. **打开预览（默认必做）：** 调用 `preview`，`action=open`，让用户能在浮窗里实时看到你的操作。
2. **放入窗口：**
   - 窗口已存在：`window_move`，`target=virtual`，用 `appName`、`titleContains` 或 `windowID` 指定。
   - 窗口还没有：`window_open`，传 `app`、`bundleID` 或 `url`，窗口会直接出现在虚拟屏。
   - 找不到窗口时，错误信息会列出可用窗口。也可以调 `status`，`includeAll=true` 查看全部窗口。
3. **用 computer-use 操作：** 虚拟屏是一块普通显示器，用截图和点击操作窗口。窗口的 `frame` 是全局坐标。
4. **需要用户介入时取出：** 遇到登录、验证码、支付确认等情况，调用 `window_move`，`target=physical`。窗口会回到原位置。告诉用户需要做什么，等用户确认后再 `target=virtual` 放回。
5. **收尾：** 任务完成后，把用户还要使用的窗口 `target=physical` 取回，然后调用 `screen`，`action=stop`。`stop` 会把所有停放的窗口还原。

## 注意

- `appName` 匹配应用的显示名，中文系统上可能是中文名，例如「文本编辑」。不确定时用 `window_open` 的 `bundleID`，或先 `status` 查看。
- 不要把用户正在使用的窗口移走，除非用户要求。
- 不要在用户未同意时关闭预览。
- 如果 computer-use 看不到虚拟屏上的窗口，先调用 `status` 确认虚拟屏在运行、窗口在 `parkedWindows` 里。

## 工具速查

| 工具 | 用途 |
|---|---|
| `screen` | `start` / `stop` 虚拟屏 |
| `window_move` | 窗口移入或移出虚拟屏 |
| `window_open` | 直接在虚拟屏里打开应用或网址 |
| `status` | 虚拟屏状态、停放的窗口 |
| `preview` | 开关悬浮预览 |
