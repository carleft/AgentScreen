import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var displayManager: DisplayManager
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var thumbnailCapture: ScreenThumbnailCapture
    @ObservedObject var floatingPreview: FloatingPreviewController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if !windowManager.hasAccessibilityPermission {
                accessibilityPermissionBanner
            }

            if !thumbnailCapture.hasScreenCapturePermission {
                screenCapturePermissionBanner
            }

            if let err = displayManager.lastError ?? windowManager.lastError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            thumbnailSection

            Divider()

            windowsSection
        }
        .padding(14)
        .frame(width: 350)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(displayManager.isRunning ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 1) {
                Text(AppInfo.name)
                    .font(.headline)
                Text(displayManager.isRunning ? "虚拟屏运行中 · 1920×1080" : "虚拟屏未开启")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if displayManager.isRunning {
                Button("一键关闭") {
                    coordinator.stopVirtualScreen()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
            } else {
                Button("开启虚拟屏") {
                    coordinator.startVirtualScreen()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Button {
                coordinator.stopVirtualScreen()
                coordinator.ipcServer?.stop()
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("退出 AgentScreen")
        }
    }

    private var accessibilityPermissionBanner: some View {
        HStack {
            Text("需要辅助功能权限才能移动窗口与读 UI")
                .font(.caption)
            Spacer()
            Button("去授权") {
                coordinator.openAccessibilitySettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(8)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var screenCapturePermissionBanner: some View {
        HStack(spacing: 6) {
            Text("需要屏幕录制权限（授权后需重启）")
                .font(.caption)
            Spacer()
            Button("去授权") {
                thumbnailCapture.requestPermission()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Button("重启") {
                coordinator.relaunchApp()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(8)
        .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var thumbnailSection: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(0.08))
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)

                if let image = thumbnailCapture.thumbnail {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else if displayManager.isRunning {
                    VStack(spacing: 4) {
                        ProgressView().controlSize(.small)
                        Text(thumbnailCapture.captureError ?? "正在获取虚拟屏画面…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: "display")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("开启虚拟屏后在此查看实时缩略图")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if displayManager.isRunning && !floatingPreview.isVisible {
                    coordinator.toggleFloatingPreview()
                }
            }

            if displayManager.isRunning {
                Button {
                    coordinator.toggleFloatingPreview()
                } label: {
                    Label(
                        floatingPreview.isVisible ? "关闭浮窗" : "桌面浮窗",
                        systemImage: floatingPreview.isVisible ? "pip.exit" : "pip.enter"
                    )
                    .font(.caption2.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .padding(8)
            }
        }
    }

    private var windowsSection: some View {
        let virtualWins = windowManager.windows.filter(\.isOnVirtualScreen)
        let physicalWins = windowManager.windows.filter { !$0.isOnVirtualScreen }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("窗口管理")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    coordinator.refreshAll()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("刷新窗口列表")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if !virtualWins.isEmpty {
                        Text("虚拟屏中 (\(virtualWins.count))")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)

                        ForEach(virtualWins) { win in
                            windowRow(win, buttonTitle: "拿回", isProminent: true) {
                                coordinator.takeBackFromVirtualScreen(win)
                            }
                        }
                    }

                    Text("物理屏 (\(physicalWins.count))")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.top, virtualWins.isEmpty ? 0 : 4)

                    if physicalWins.isEmpty {
                        Text("暂无可移动的窗口")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(physicalWins) { win in
                            windowRow(win, buttonTitle: "移入", isProminent: false) {
                                coordinator.moveIntoVirtualScreen(win)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 240)
        }
    }

    private func windowRow(
        _ win: ManagedWindow,
        buttonTitle: String,
        isProminent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            if let icon = win.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "macwindow")
                    .frame(width: 18, height: 18)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(win.appName)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text(win.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if isProminent {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            } else {
                Button(buttonTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
        .padding(.vertical, 3)
    }
}
