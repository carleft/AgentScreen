import AppKit
import Foundation

@MainActor
final class AppCoordinator: ObservableObject {
    let displayManager = DisplayManager()
    let windowManager = WindowManager()
    let thumbnailCapture = ScreenThumbnailCapture()
    let floatingPreview = FloatingPreviewController()
    private(set) var ipcServer: IPCServer?

    /// True while a card action is running its synchronous AX work, so the
    /// window list can show that further clicks are not being accepted.
    @Published private(set) var isHandlingCardAction = false

    private var permissionTimer: Timer?
    private weak var popoverWindow: NSWindow?
    private var activationObserver: NSObjectProtocol?
    private var appStateObservers: [NSObjectProtocol] = []
    /// Window whose raise is waiting for its app to become frontmost.
    private var pendingRaise: ManagedWindow?
    /// When the last raise was requested, used to detect late activations.
    private var raiseRequestedAt: Date?

    /// Wall-clock window during which the main thread was blocked in
    /// synchronous AX work, as `[start, end)`.
    ///
    /// While a click is being handled the main thread sits inside an AX call,
    /// so further clicks are not delivered at all — they queue in the event
    /// stream. Once the main thread frees up those backlogged clicks drain one
    /// by one and each would start another expensive activation/move. Their
    /// event timestamps fall inside this window, so they can be dropped
    /// exactly, with no timer and no threshold, while clicks made afterwards
    /// are kept.
    private var blockingWindow: (start: TimeInterval, end: TimeInterval)?
    private var blockingStartedAt: TimeInterval?

    init() {
        let server = IPCServer(coordinator: self)
        self.ipcServer = server
        server.start()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.handleActivation(of: app)
            }
        }

        for (name, _) in [
            (NSApplication.didBecomeActiveNotification, "app.didBecomeActive"),
            (NSApplication.didResignActiveNotification, "app.didResignActive"),
            (NSApplication.didHideNotification, "app.didHide"),
            (NSApplication.didUnhideNotification, "app.didUnhide"),
            (NSApplication.didChangeScreenParametersNotification, "app.screensChanged")
        ] {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: NSApp,
                queue: .main
            ) { _ in
            }
            appStateObservers.append(token)
        }
    }

    deinit {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        for observer in appStateObservers {
            NotificationCenter.default.removeObserver(observer)
        }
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
            windowManager.restoreAllOnVirtualScreen(
                virtualBounds: displayManager.virtualDisplayBounds)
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

    func moveIntoVirtualScreen(
        _ window: ManagedWindow,
        customRect: CGRect? = nil,
        clickAt: TimeInterval? = nil
    ) {
        guard acceptsClick(at: clickAt) else { return }
        if !displayManager.isRunning {
            startVirtualScreen()
        }
        guard displayManager.isRunning else { return }

        leaveFrontRoleIfNeeded(for: window)
        runBlockingCardAction {
            self.windowManager.moveToVirtualScreen(
                window,
                virtualBounds: self.displayManager.virtualDisplayBounds,
                customRect: customRect
            ) { [weak self] in
                guard let self else { return }
                Task { await self.thumbnailCapture.captureOnce(displayID: self.displayManager.virtualDisplayID) }
            }
        }
    }

    func takeBackFromVirtualScreen(_ window: ManagedWindow, clickAt: TimeInterval? = nil) {
        guard acceptsClick(at: clickAt) else { return }
        leaveFrontRoleIfNeeded(for: window)
        runBlockingCardAction {
            self.windowManager.restoreFromVirtualScreen(
                window,
                virtualBounds: self.displayManager.isRunning ? self.displayManager.virtualDisplayBounds : nil
            ) { [weak self] in
                guard let self else { return }
                Task { await self.thumbnailCapture.captureOnce(displayID: self.displayManager.virtualDisplayID) }
            }
        }
    }

    /// Raise a managed window from the window list.
    func bringWindowToFront(_ window: ManagedWindow, clickAt: TimeInterval? = nil) {
        guard acceptsClick(at: clickAt) else { return }
        runBlockingCardAction { self.raiseWithoutFocus(window) }
    }

    /// Returns `false` for clicks generated while the main thread was blocked,
    /// i.e. clicks that were queued behind the work already in flight.
    /// Programmatic callers pass no timestamp and are never dropped.
    private func acceptsClick(at clickAt: TimeInterval?) -> Bool {
        guard let clickAt, let blockingWindow,
              clickAt >= blockingWindow.start, clickAt < blockingWindow.end
        else {
            return true
        }
        return false
    }

    private func beginBlockingWork() {
        guard blockingStartedAt == nil else { return }
        blockingStartedAt = ProcessInfo.processInfo.systemUptime
        isHandlingCardAction = true
    }

    private func endBlockingWork() {
        guard let startedAt = blockingStartedAt else { return }
        blockingStartedAt = nil
        blockingWindow = (startedAt, ProcessInfo.processInfo.systemUptime)
        isHandlingCardAction = false
    }

    /// Runs synchronous AX work after giving SwiftUI a chance to draw the
    /// busy state. Without the hop the whole action completes inside one
    /// runloop turn, so the loading indicator would never be visible.
    private func runBlockingCardAction(_ work: @escaping () -> Void) {
        beginBlockingWork()
        // The work below blocks the main thread, so the busy state must reach
        // the screen first: commit the pending layer transaction, then let one
        // runloop turn pass before starting the synchronous AX calls.
        CATransaction.flush()
        DispatchQueue.main.async {
            work()
            self.endBlockingWork()
        }
    }

    /// Raise a window from the list while keeping keyboard focus in the popover.
    ///
    /// Raising is the one operation a background app cannot perform: macOS
    /// only reorders windows across applications once their owner is
    /// frontmost. So the app is activated first, and the raise happens in
    /// `handleActivation(of:)` the moment that activation lands.
    private func raiseWithoutFocus(_ window: ManagedWindow) {
        guard popoverWindow?.isVisible == true else {
            windowManager.activateOwningApp(of: window)
            windowManager.raiseWindow(window)
            return
        }

        // A newer click supersedes the pending one: without this the older
        // activation can land after the newer one and raise the wrong window.
        pendingRaise = nil

        if NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid {
            windowManager.raiseWindow(window)
            focusPopover()
            return
        }

        pendingRaise = window
        raiseRequestedAt = Date()
        windowManager.activateOwningApp(of: window)
    }

    func setPopoverWindow(_ window: NSWindow?) {
        popoverWindow = window
    }

    /// Runs the deferred raise as soon as the target app is frontmost, then
    /// hands focus straight back to the popover.
    private func handleActivation(of app: NSRunningApplication?) {
        guard let app,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return }

        guard let pending = pendingRaise, app.processIdentifier == pending.pid else {
            // An activation we did not ask for can land after a newer click
            // already finished, leaving the popover non-key and swallowing the
            // next click. Reclaim focus while the raise is still recent.
            if let requestedAt = raiseRequestedAt,
               Date().timeIntervalSince(requestedAt) < 1.5,
               popoverWindow?.isVisible == true {
                focusPopover()
            }
            return
        }

        pendingRaise = nil
        // Raise while the app is still frontmost; taking focus back first
        // would demote it and turn `AXRaise` into a no-op.
        _ = windowManager.raiseWindow(pending)
        focusPopover()
    }

    private func focusPopover() {
        guard let popover = popoverWindow, popover.isVisible else { return }
        // `NSApp.isActive` still reports the pre-activation value at this
        // point, so activate unconditionally; deciding based on it would skip
        // the activation and let the popover lose key a few milliseconds later.
        NSApp.activate(ignoringOtherApps: true)
        popover.makeKey()
    }

    /// Hands the front-app role to AgentScreen when the window about to move
    /// belongs to the current front app.
    ///
    /// macOS moves the active display — and with it every screen's menu bar —
    /// when the key window of the frontmost app changes screens. Moving a
    /// background app's window is free, so the app is pushed to the background
    /// first by activating ourselves.
    private func leaveFrontRoleIfNeeded(for window: ManagedWindow) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid else { return }
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshAll() {
        windowManager.refreshWindows(
            virtualBounds: displayManager.isRunning ? displayManager.virtualDisplayBounds : nil
        )
    }

    func onPopoverAppear() {
        checkPermissions()
        if displayManager.isRunning {
            refreshAll()
            thumbnailCapture.startPolling { [weak self] in
                self?.displayManager.virtualDisplayID
            }
        }
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) {
            [weak self] _ in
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
