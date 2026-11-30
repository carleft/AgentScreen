import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

struct ManagedWindow: Identifiable, Equatable {
    let id: CGWindowID
    let pid: pid_t
    let appName: String
    let title: String
    let frame: CGRect
    let isOnVirtualScreen: Bool
    let screenName: String

    var icon: NSImage? {
        NSRunningApplication(processIdentifier: pid)?.icon
    }
}

/// Tunable layout and timing values used when placing and polling windows.
private enum WindowTuning {
    /// Gap kept between a window and the virtual display edge.
    static let virtualScreenMargin: CGFloat = 40
    /// Horizontal / vertical space left around a window restored onto the main display.
    static let restoreHorizontalInset: CGFloat = 80
    static let restoreVerticalInset: CGFloat = 100
    /// Post-move refresh polling: attempts x interval.
    static let postMovePollAttempts = 15
    static let postMovePollIntervalNanos: UInt64 = 60_000_000
    /// `waitForPlacement` polling interval.
    static let placementPollIntervalNanos: UInt64 = 50_000_000
    static let placementTimeout: TimeInterval = 3.0
}

@MainActor
final class WindowManager: ObservableObject {
    @Published private(set) var windows: [ManagedWindow] = []
    @Published private(set) var hasAccessibilityPermission: Bool = AXIsProcessTrusted()
    @Published private(set) var lastError: String?

    private var savedOriginalFrames: [CGWindowID: CGRect] = [:]
    private var pollTask: Task<Void, Never>?

    func checkAccessibilityPermission(prompt: Bool = false) {
        if prompt {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            hasAccessibilityPermission = AXIsProcessTrustedWithOptions(opts)
        } else {
            hasAccessibilityPermission = AXIsProcessTrusted()
        }
    }

    func refreshWindows(virtualBounds: CGRect?) {
        hasAccessibilityPermission = AXIsProcessTrusted()
        guard hasAccessibilityPermission else {
            windows = []
            return
        }
        windows = Self.enumerateWindows(virtualBounds: virtualBounds)
    }

    nonisolated private static func enumerateWindows(virtualBounds: CGRect?) -> [ManagedWindow] {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let ignoredOwners: Set<String> = [
            "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center", "Spotlight"
        ]

        return enumerateAXWindows(
            myPID: myPID,
            ignoredOwners: ignoredOwners,
            virtualBounds: virtualBounds
        )
    }

    nonisolated private static func enumerateAXWindows(
        myPID: pid_t,
        ignoredOwners: Set<String>,
        virtualBounds: CGRect?
    ) -> [ManagedWindow] {
        var result: [ManagedWindow] = []
        let screens: [(name: String, bounds: CGRect)] = NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                return nil
            }
            return (screen.localizedName, CGDisplayBounds(id))
        }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != myPID
        }

        for app in apps {
            let pid = app.processIdentifier
            let appName = app.localizedName ?? "Unknown"
            if ignoredOwners.contains(appName) { continue }

            let appElement = AXUIElementCreateApplication(pid)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
                  let axWindows = value as? [AXUIElement]
            else {
                continue
            }

            for axWin in axWindows {
                var wid: CGWindowID = 0
                guard _AXUIElementGetWindow(axWin, &wid) == .success, wid != 0 else { continue }

                if let subrole = copyAXString(axWin, attribute: kAXSubroleAttribute),
                   subrole != kAXStandardWindowSubrole {
                    continue
                }

                guard let frame = copyAXFrame(axWin), !frame.isEmpty else { continue }
                let title = copyAXString(axWin, attribute: kAXTitleAttribute)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let center = CGPoint(x: frame.midX, y: frame.midY)
                let onVirtual = virtualBounds.map { !$0.isEmpty && $0.contains(center) } ?? false
                let screenName = screens.first(where: { $0.bounds.contains(center) })?.name
                    ?? (onVirtual ? "AgentScreen" : (screens.first?.name ?? "主显示器"))

                result.append(ManagedWindow(
                    id: wid,
                    pid: pid,
                    appName: appName,
                    title: title.isEmpty ? appName : title,
                    frame: frame,
                    isOnVirtualScreen: onVirtual,
                    screenName: screenName
                ))
            }
        }
        return result
    }

    func findWindow(windowID: CGWindowID?, appName: String?, titleContains: String?) -> ManagedWindow? {
        if let windowID {
            return windows.first(where: { $0.id == windowID })
        }
        return windows.first { win in
            let appMatches = appName.map { win.appName.localizedCaseInsensitiveContains($0) } ?? true
            let titleMatches = titleContains.map { win.title.localizedCaseInsensitiveContains($0) } ?? true
            return appMatches && titleMatches
        }
    }

    /// Polls until `windowID` is reported on the expected screen, or the
    /// timeout elapses. Used to report an accurate result to IPC callers.
    @discardableResult
    func waitForPlacement(
        windowID: CGWindowID,
        onVirtual: Bool,
        virtualBounds: CGRect?,
        timeout: TimeInterval = WindowTuning.placementTimeout
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let enumerated = Self.enumerateWindows(virtualBounds: virtualBounds)
            windows = enumerated
            if enumerated.first(where: { $0.id == windowID })?.isOnVirtualScreen == onVirtual {
                return true
            }
            try? await Task.sleep(nanoseconds: WindowTuning.placementPollIntervalNanos)
        }
        let enumerated = Self.enumerateWindows(virtualBounds: virtualBounds)
        windows = enumerated
        return enumerated.first(where: { $0.id == windowID })?.isOnVirtualScreen == onVirtual
    }

    func moveToVirtualScreen(
        _ window: ManagedWindow,
        virtualBounds: CGRect,
        customRect: CGRect? = nil,
        onSettled: (() -> Void)? = nil
    ) {
        guard !virtualBounds.isEmpty else { return }
        lastError = nil


        guard let axWindow = Self.findAXWindow(pid: window.pid, windowID: window.id) else {
            lastError = "无法定位「\(window.appName)」的窗口（请确认已授予辅助功能权限）"
            return
        }

        // Only remember a physical-screen position. Re-moving a window that is
        // already on the virtual screen would otherwise record virtual
        // coordinates and make a later restore put it straight back there.
        if !window.isOnVirtualScreen, savedOriginalFrames[window.id] == nil {
            savedOriginalFrames[window.id] = window.frame
        }

        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           (minimizedRef as? Bool) == true {
            AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        let targetOrigin: CGPoint
        let targetSize: CGSize
        if let customRect {
            targetOrigin = CGPoint(
                x: virtualBounds.minX + customRect.origin.x,
                y: virtualBounds.minY + customRect.origin.y
            )
            targetSize = customRect.size
        } else {
            // Fit window inside virtual display with a small margin if larger
            let margin = WindowTuning.virtualScreenMargin
            let targetWidth = min(window.frame.width, virtualBounds.width - margin * 2)
            let targetHeight = min(window.frame.height, virtualBounds.height - margin * 2)
            targetOrigin = CGPoint(
                x: virtualBounds.minX + max(margin, (virtualBounds.width - targetWidth) / 2),
                y: virtualBounds.minY + max(margin, (virtualBounds.height - targetHeight) / 2)
            )
            targetSize = CGSize(width: targetWidth, height: targetHeight)
        }

        let result = Self.setAXFrame(axWindow, origin: targetOrigin, size: targetSize)
        if result.position != .success {
            lastError = "无法移动「\(window.appName)」的窗口（AX 位置设置失败：\(result.position.rawValue)，请确认已授予辅助功能权限）"
        }
        refreshWindows(virtualBounds: virtualBounds)
        schedulePostMovePolling(
            windowID: window.id,
            expectedOnVirtual: true,
            virtualBounds: virtualBounds,
            onSettled: onSettled
        )
    }

    func restoreFromVirtualScreen(
        _ window: ManagedWindow,
        virtualBounds: CGRect?,
        poll: Bool = true,
        onSettled: (() -> Void)? = nil
    ) {
        lastError = nil
        guard let axWindow = Self.findAXWindow(pid: window.pid, windowID: window.id) else {
            lastError = "无法定位「\(window.appName)」的窗口"
            return
        }

        let savedFrame = savedOriginalFrames.removeValue(forKey: window.id)
        let savedIsUsable = savedFrame.map { saved in
            virtualBounds.map { !$0.intersects(saved) } ?? true
        } ?? false
        let targetFrame: CGRect
        if let savedFrame, savedIsUsable {
            targetFrame = savedFrame
        } else {
            let mainBounds = CGDisplayBounds(CGMainDisplayID())
            let w = min(window.frame.width, mainBounds.width - WindowTuning.restoreHorizontalInset)
            let h = min(window.frame.height, mainBounds.height - WindowTuning.restoreVerticalInset)
            targetFrame = CGRect(
                x: mainBounds.minX + (mainBounds.width - w) / 2,
                y: mainBounds.minY + (mainBounds.height - h) / 2,
                width: w,
                height: h
            )
        }

        _ = Self.setAXFrame(axWindow, origin: targetFrame.origin, size: targetFrame.size)
        refreshWindows(virtualBounds: virtualBounds)
        if poll {
            schedulePostMovePolling(
                windowID: window.id,
                expectedOnVirtual: false,
                virtualBounds: virtualBounds,
                onSettled: onSettled
            )
        }
    }

    func restoreAllOnVirtualScreen(virtualBounds: CGRect) {
        pollTask?.cancel()
        pollTask = nil
        refreshWindows(virtualBounds: virtualBounds)
        for win in windows where win.isOnVirtualScreen {
            restoreFromVirtualScreen(win, virtualBounds: virtualBounds, poll: false)
        }
        savedOriginalFrames.removeAll()
    }

    /// Activates the window's owning app. macOS only reorders windows across
    /// applications for the frontmost app, so raising starts here.
    @discardableResult
    func activateOwningApp(of window: ManagedWindow) -> Bool {
        NSRunningApplication(processIdentifier: window.pid)?.activate() ?? false
    }

    /// Raises the specific window so multi-window apps surface the one the
    /// user picked. Only effective while its app is frontmost.
    @discardableResult
    func raiseWindow(_ window: ManagedWindow) -> AXError {
        lastError = nil
        guard let axWindow = Self.findAXWindow(pid: window.pid, windowID: window.id) else {
            lastError = "无法定位「\(window.appName)」的窗口"
            return .failure
        }

        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           (minimizedRef as? Bool) == true {
            AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        return Self.raiseAXWindow(axWindow)
    }

    @discardableResult
    nonisolated private static func raiseAXWindow(_ axWindow: AXUIElement) -> AXError {
        AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
        return AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
    }

    private func schedulePostMovePolling(
        windowID: CGWindowID,
        expectedOnVirtual: Bool,
        virtualBounds: CGRect?,
        onSettled: (() -> Void)?
    ) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            for _ in 0..<WindowTuning.postMovePollAttempts {
                guard !Task.isCancelled else { return }
                self?.refreshWindows(virtualBounds: virtualBounds)
                try? await Task.sleep(nanoseconds: WindowTuning.postMovePollIntervalNanos)
                guard !Task.isCancelled, let self else { return }
                let settled = self.windows
                    .first(where: { $0.id == windowID })
                    .map { $0.isOnVirtualScreen == expectedOnVirtual } ?? false
                if settled {
                    onSettled?()
                    return
                }
            }
        }
    }

    nonisolated private static func copyAXString(_ element: AXUIElement, attribute: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else {
            return nil
        }
        return ref as? String
    }

    nonisolated private static func copyAXFrame(_ axWin: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXUIElementCopyAttributeValue(axWin, kAXPositionAttribute as CFString, &posRef) == .success,
              let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
              AXValueGetValue(unsafeBitCast(posVal, to: AXValue.self), .cgPoint, &pos),
              AXUIElementCopyAttributeValue(axWin, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID(),
              AXValueGetValue(unsafeBitCast(sizeVal, to: AXValue.self), .cgSize, &size)
        else {
            return nil
        }
        return CGRect(origin: pos, size: size)
    }

    nonisolated private static func findAXWindow(pid: pid_t, windowID: CGWindowID) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let axWindows = value as? [AXUIElement]
        else {
            return nil
        }

        for axWin in axWindows {
            var wid: CGWindowID = 0
            if _AXUIElementGetWindow(axWin, &wid) == .success, wid == windowID {
                return axWin
            }
        }
        // Never fall back to an arbitrary window: moving a different window
        // reports success while the requested one stays put, which surfaces
        // later as an unexplained placement timeout.
        return nil
    }

    @discardableResult
    nonisolated private static func setAXFrame(
        _ axWindow: AXUIElement,
        origin: CGPoint,
        size: CGSize
    ) -> (position: AXError, size: AXError) {
        var pos = origin
        var sz = size
        var positionResult = AXError.failure
        var sizeResult = AXError.failure
        if let posVal = AXValueCreate(.cgPoint, &pos) {
            positionResult = AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, posVal)
        }
        if let sizeVal = AXValueCreate(.cgSize, &sz) {
            sizeResult = AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, sizeVal)
        }
        return (positionResult, sizeResult)
    }
}
