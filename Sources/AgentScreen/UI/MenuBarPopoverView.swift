import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var displayManager: DisplayManager
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var thumbnailCapture: ScreenThumbnailCapture
    @ObservedObject var floatingPreview: FloatingPreviewController

    @State private var hostScreenName: String?
    @State private var collapsedGroups: Set<String> = []
    @State private var listContentHeight: CGFloat = 0

    private static let virtualGroupKey = "__virtual__"

    private let popoverWidth: CGFloat = 360
    private let horizontalPadding: CGFloat = 14
    private var contentWidth: CGFloat { popoverWidth - horizontalPadding * 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if !windowManager.hasAccessibilityPermission || !thumbnailCapture.hasScreenCapturePermission {
                permissionsSection
            }

            if let err = displayManager.lastError ?? windowManager.lastError {
                errorBanner(err)
            }

            previewSection

            if displayManager.isRunning && windowManager.hasAccessibilityPermission {
                windowsSection
            }

            footerBar
        }
        .padding(horizontalPadding)
        .frame(width: popoverWidth)
        .background(
            PopoverWindowObserver(
                onOpen: { screenName in
                    hostScreenName = screenName
                    coordinator.onPopoverAppear()
                },
                onClose: { coordinator.onPopoverDisappear() },
                onWindowChange: { window in
                    coordinator.setPopoverWindow(window)
                }
            )
        )
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(displayManager.isRunning ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                    .frame(width: 34, height: 34)

                Image(systemName: displayManager.isRunning ? "rectangle.on.rectangle.fill" : "rectangle.on.rectangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(displayManager.isRunning ? Color.accentColor : .secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(AppInfo.name)
                        .font(.system(size: 13.5, weight: .semibold))

                    statusPill
                }

                Text(displayManager.isRunning ? "虚拟显示器 · 1920×1080" : "在后台创建独立虚拟桌面")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            Button {
                if displayManager.isRunning {
                    coordinator.stopVirtualScreen()
                } else {
                    coordinator.startVirtualScreen()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: displayManager.isRunning ? "stop.fill" : "play.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(displayManager.isRunning ? "关闭" : "开启")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .buttonStyle(.borderedProminent)
            .tint(displayManager.isRunning ? .red : .accentColor)
            .controlSize(.small)

            IconHoverButton(systemName: "power", helpText: "退出 AgentScreen") {
                coordinator.stopVirtualScreen()
                coordinator.ipcServer?.stop()
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private var statusPill: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(displayManager.isRunning ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 6, height: 6)
            Text(displayManager.isRunning ? "运行中" : "未开启")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(displayManager.isRunning ? .primary : .secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule(style: .continuous)
                .fill(displayManager.isRunning ? Color.green.opacity(0.14) : Color.primary.opacity(0.06))
        )
    }

    // MARK: - Permissions & Errors

    private var permissionsSection: some View {
        VStack(spacing: 6) {
            if !windowManager.hasAccessibilityPermission {
                PermissionRow(
                    icon: "hand.raised.fill",
                    tint: .orange,
                    title: "需要辅助功能权限",
                    subtitle: "用于移动窗口位置与读取界面元素"
                ) {
                    Button("去授权") {
                        coordinator.openAccessibilitySettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if !thumbnailCapture.hasScreenCapturePermission {
                PermissionRow(
                    icon: "video.fill",
                    tint: .blue,
                    title: "需要屏幕录制权限",
                    subtitle: "用于实时预览虚拟屏，授权后需手动重启"
                ) {
                    Button("去授权") {
                        thumbnailCapture.requestPermission()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.red.opacity(0.22), lineWidth: 1)
        )
    }

    // MARK: - Preview

    private var previewSection: some View {
        let previewHeight: CGFloat = displayManager.isRunning ? round(contentWidth * 9.0 / 16.0) : 104

        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.045))

            if displayManager.isRunning {
                if let image = thumbnailCapture.thumbnail {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: contentWidth, height: previewHeight)
                        .clipped()
                } else {
                    VStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(thumbnailCapture.captureError ?? "正在获取虚拟屏画面…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "display")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.secondary.opacity(0.85))
                    Text("开启虚拟屏后在此查看实时画面")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: contentWidth, height: previewHeight)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    displayManager.isRunning ? Color.primary.opacity(0.12) : Color.primary.opacity(0.08),
                    style: displayManager.isRunning
                        ? StrokeStyle(lineWidth: 1)
                        : StrokeStyle(lineWidth: 1, dash: [4, 4])
                )
        )
        .overlay(alignment: .topLeading) {
            if displayManager.isRunning {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5, height: 5)
                    Text("LIVE · 1080p")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                .padding(8)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if displayManager.isRunning {
                Button {
                    coordinator.toggleFloatingPreview()
                } label: {
                    Label(
                        floatingPreview.isVisible ? "关闭浮窗" : "桌面浮窗",
                        systemImage: floatingPreview.isVisible ? "pip.exit" : "pip.enter"
                    )
                    .font(.system(size: 10.5, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .padding(8)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture {
            if displayManager.isRunning && !floatingPreview.isVisible {
                coordinator.toggleFloatingPreview()
            }
        }
    }

    // MARK: - Windows List

    private var windowsSection: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(screenGroups) { group in
                    windowGroup(for: group)
                }
            }
            .frame(width: contentWidth, alignment: .leading)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ListContentHeightKey.self,
                        value: proxy.size.height
                    )
                }
            )
        }
        .frame(width: contentWidth, alignment: .leading)
        .frame(height: min(max(listContentHeight, 1), maxWindowsHeight))
        .onPreferenceChange(ListContentHeightKey.self) { listContentHeight = $0 }
        .overlay {
            if coordinator.isHandlingCardAction {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.ultraThinMaterial)
                    HStack(spacing: 7) {
                        ProgressView()
                            .controlSize(.small)
                        Text("处理中…")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: coordinator.isHandlingCardAction)
    }

    /// Scroll only once the list would push the popover past the screen edge.
    private var maxWindowsHeight: CGFloat {
        let screen = hostScreenName.flatMap { name in
            NSScreen.screens.first { $0.localizedName == name }
        } ?? NSScreen.main
        let available = screen?.visibleFrame.height ?? 900
        return max(180, available - 340)
    }

    /// Every display gets a group, in this order: virtual screen, the screen
    /// hosting the popover, then the rest as reported by AppKit.
    private var screenGroups: [ScreenWindowGroup] {
        let virtualName = displayManager.isRunning ? displayManager.virtualDisplayName : nil
        let windows = windowManager.windows

        var screens = NSScreen.screens
        if let virtualName, let index = screens.firstIndex(where: { $0.localizedName == virtualName }) {
            screens.remove(at: index)
        }
        if let hostScreenName,
           let index = screens.firstIndex(where: { $0.localizedName == hostScreenName }),
           index != 0 {
            screens.insert(screens.remove(at: index), at: 0)
        }

        var groups = [
            ScreenWindowGroup(
                id: Self.virtualGroupKey,
                title: virtualName ?? "虚拟屏",
                windows: windows.filter(\.isOnVirtualScreen),
                isVirtual: true
            )
        ]
        for screen in screens {
            let name = screen.localizedName
            groups.append(
                ScreenWindowGroup(
                    id: "screen:\(name)",
                    title: name == hostScreenName ? "\(name)（当前屏幕）" : name,
                    windows: windows.filter { !$0.isOnVirtualScreen && $0.screenName == name },
                    isVirtual: false
                )
            )
        }
        return groups
    }

    private func windowGroup(for group: ScreenWindowGroup) -> some View {
        let isCollapsed = !group.windows.isEmpty && collapsedGroups.contains(group.id)
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    if isCollapsed {
                        collapsedGroups.remove(group.id)
                    } else {
                        collapsedGroups.insert(group.id)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("\(group.title) (\(group.windows.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    if !group.windows.isEmpty {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                            .frame(width: 16, height: 16)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(group.windows.isEmpty)
            .help(group.windows.isEmpty ? "" : (isCollapsed ? "展开" : "收起"))

            if group.windows.isEmpty {
                Text("暂无窗口")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color.primary.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
            } else if !isCollapsed {
                VStack(spacing: 0) {
                    ForEach(Array(group.windows.enumerated()), id: \.element.id) { index, win in
                        WindowRowView(
                            window: win,
                            buttonTitle: group.isVirtual ? "拿回" : "移入",
                            buttonIcon: group.isVirtual ? "arrow.uturn.backward" : "arrow.right.to.line",
                            isProminent: group.isVirtual,
                            onSelect: { clickAt in
                                coordinator.bringWindowToFront(win, clickAt: clickAt)
                            }
                        ) { clickAt in
                            if group.isVirtual {
                                coordinator.takeBackFromVirtualScreen(win, clickAt: clickAt)
                            } else {
                                coordinator.moveIntoVirtualScreen(win, clickAt: clickAt)
                            }
                        }

                        if index < group.windows.count - 1 {
                            Divider()
                                .padding(.leading, 38)
                                .opacity(0.5)
                        }
                    }
                }
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
            }
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.green.opacity(0.85))
                    .frame(width: 5, height: 5)
                Text("MCP / IPC 服务已就绪")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Text("v\(AppInfo.version)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 2)
    }
}

// MARK: - Subviews

private struct ScreenWindowGroup: Identifiable {
    let id: String
    let title: String
    let windows: [ManagedWindow]
    let isVirtual: Bool
}

private struct ListContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct PermissionRow<Actions: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.16))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            actions
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 0.75)
        )
    }
}

private struct WindowRowView: View {
    let window: ManagedWindow
    let buttonTitle: String
    let buttonIcon: String
    let isProminent: Bool
    let onSelect: (TimeInterval) -> Void
    let action: (TimeInterval) -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if let icon = window.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                } else {
                    Image(systemName: "macwindow")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(window.appName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(window.title.isEmpty ? "无标题窗口" : window.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Group {
                if isProminent {
                    Button {
                        action(NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
                    } label: {
                        Label(buttonTitle, systemImage: buttonIcon)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                } else {
                    Button {
                        action(NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
                    } label: {
                        Label(buttonTitle, systemImage: buttonIcon)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isHovering ? Color.primary.opacity(0.05) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        .onTapGesture {
            onSelect(NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
        }
    }
}

private struct IconHoverButton: View {
    let systemName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovering ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(isHovering ? Color.primary.opacity(0.09) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

private struct PopoverWindowObserver: NSViewRepresentable {
    let onOpen: (String?) -> Void
    let onClose: () -> Void
    let onWindowChange: (NSWindow?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onOpen: onOpen, onClose: onClose, onWindowChange: onWindowChange)
    }

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        context.coordinator.onOpen = onOpen
        context.coordinator.onClose = onClose
        context.coordinator.onWindowChange = onWindowChange
        context.coordinator.attach(to: nsView.window)
    }

    final class ObserverNSView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    final class Coordinator {
        var onOpen: (String?) -> Void
        var onClose: () -> Void
        var onWindowChange: (NSWindow?) -> Void
        private weak var observedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []

        init(
            onOpen: @escaping (String?) -> Void,
            onClose: @escaping () -> Void,
            onWindowChange: @escaping (NSWindow?) -> Void
        ) {
            self.onOpen = onOpen
            self.onClose = onClose
            self.onWindowChange = onWindowChange
        }

        deinit {
            removeObservers()
        }

        func attach(to window: NSWindow?) {
            guard window !== observedWindow else { return }
            removeObservers()
            observedWindow = window
            onWindowChange(window)
            guard let window else { return }

            let center = NotificationCenter.default
            let becomeKey = center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                self?.onOpen(window?.screen?.localizedName)
            }
            let resignKey = center.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.onClose()
            }
            let deminiaturize = center.addObserver(
                forName: NSWindow.didMiniaturizeNotification,
                object: window,
                queue: .main
            ) { _ in
            }
            let orderOff = center.addObserver(
                forName: Notification.Name("NSWindowDidOrderOffScreenNotification"),
                object: window,
                queue: .main
            ) { _ in
            }
            let willClose = center.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { _ in
            }
            observers = [becomeKey, resignKey, deminiaturize, orderOff, willClose]

            if window.isVisible && window.isKeyWindow {
                onOpen(window.screen?.localizedName)
            }
        }

        private func removeObservers() {
            for token in observers {
                NotificationCenter.default.removeObserver(token)
            }
            observers.removeAll()
        }
    }
}
