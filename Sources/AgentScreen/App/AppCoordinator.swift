import AppKit
import Foundation

@MainActor
final class AppCoordinator: ObservableObject {
    let displayManager = DisplayManager()
    let windowManager = WindowManager()
    let thumbnailCapture = ScreenThumbnailCapture()
    let floatingPreview = FloatingPreviewController()
    private(set) var ipcServer: IPCServer?

    private var permissionTimer: Timer?

    init() {
        let server = IPCServer(coordinator: self)
        self.ipcServer = server
        server.start()
    }

    func startVirtualScreen() {
        displayManager.createVirtualDisplay(width: 1920, height: 1080, hiDPI: true)
        refreshAll()
        thumbnailCapture.startPolling { [weak self] in
            self?.displayManager.virtualDisplayID
        }
        floatingPreview.updateDisplay(
            displayID: displayManager.virtualDisplayID,
            virtualBounds: displayManager.virtualDisplayBounds
        )
    }

    func stopVirtualScreen() {
        floatingPreview.hide()
        thumbnailCapture.stopPolling()
        thumbnailCapture.clearThumbnail()
        if displayManager.isRunning {
            windowManager.restoreAllOnVirtualScreen(virtualBounds: displayManager.virtualDisplayBounds)
        }
        displayManager.destroyVirtualDisplay()
        refreshAll()
    }

    func toggleFloatingPreview() {
        if !displayManager.isRunning {
            startVirtualScreen()
        }
        floatingPreview.toggle(
            displayID: displayManager.virtualDisplayID,
            virtualBounds: displayManager.virtualDisplayBounds
        )
    }

    func moveIntoVirtualScreen(_ window: ManagedWindow) {
        if !displayManager.isRunning {
            startVirtualScreen()
        }
        guard displayManager.isRunning else { return }
        windowManager.moveToVirtualScreen(window, virtualBounds: displayManager.virtualDisplayBounds)
        Task { await thumbnailCapture.captureOnce(displayID: displayManager.virtualDisplayID) }
    }

    func takeBackFromVirtualScreen(_ window: ManagedWindow) {
        windowManager.restoreFromVirtualScreen(
            window,
            virtualBounds: displayManager.isRunning ? displayManager.virtualDisplayBounds : nil
        )
        Task { await thumbnailCapture.captureOnce(displayID: displayManager.virtualDisplayID) }
    }

    func refreshAll() {
        windowManager.refreshWindows(
            virtualBounds: displayManager.isRunning ? displayManager.virtualDisplayBounds : nil
        )
    }

    func onPopoverAppear() {
        checkPermissions()
        refreshAll()
        if displayManager.isRunning {
            thumbnailCapture.startPolling { [weak self] in
                self?.displayManager.virtualDisplayID
            }
        }
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPermissions()
            }
        }
    }

    func onPopoverDisappear() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        thumbnailCapture.stopPolling()
    }

    func checkPermissions() {
        windowManager.checkAccessibilityPermission(prompt: false)
        thumbnailCapture.refreshPermission()
    }

    func openAccessibilitySettings() {
        windowManager.checkAccessibilityPermission(prompt: true)
    }

    func relaunchApp() {
        let bundlePath = Bundle.main.bundlePath
        stopVirtualScreen()
        ipcServer?.stop()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "sleep 0.4; open -a \"\(bundlePath)\""]
        try? proc.run()
        NSApplication.shared.terminate(nil)
    }
}
