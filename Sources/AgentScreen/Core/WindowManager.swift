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

    var icon: NSImage? {
        NSRunningApplication(processIdentifier: pid)?.icon
    }
}

@MainActor
final class WindowManager: ObservableObject {
    @Published private(set) var windows: [ManagedWindow] = []
    @Published private(set) var hasAccessibilityPermission: Bool = AXIsProcessTrusted()
    @Published private(set) var lastError: String?

    private var savedOriginalFrames: [CGWindowID: CGRect] = [:]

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
        let myPID = ProcessInfo.processInfo.processIdentifier
        let ignoredOwners: Set<String> = [
            "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center", "Spotlight"
        ]

        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            windows = []
            return
        }

        var result: [ManagedWindow] = []
        for entry in infoList {
            guard
                let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                let wid = entry[kCGWindowNumber as String] as? CGWindowID,
                let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != myPID,
                let owner = entry[kCGWindowOwnerName as String] as? String, !ignoredOwners.contains(owner),
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: boundsDict),
                frame.width >= 120, frame.height >= 80
            else {
                continue
            }

            let title = (entry[kCGWindowName as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let onVirtual = virtualBounds.map { !$0.isEmpty && $0.contains(center) } ?? false

            result.append(ManagedWindow(
                id: wid,
                pid: pid,
                appName: owner,
                title: title.isEmpty ? owner : title,
                frame: frame,
                isOnVirtualScreen: onVirtual
            ))
        }
        windows = result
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

    func moveToVirtualScreen(_ window: ManagedWindow, virtualBounds: CGRect, customRect: CGRect? = nil) {
        guard !virtualBounds.isEmpty else { return }
        lastError = nil

        guard let axWindow = findAXWindow(pid: window.pid, windowID: window.id) else {
            lastError = "无法定位「\(window.appName)」的窗口（请确认已授予辅助功能权限）"
            return
        }

        if savedOriginalFrames[window.id] == nil {
            savedOriginalFrames[window.id] = window.frame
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
            let margin: CGFloat = 40
            let targetWidth = min(window.frame.width, virtualBounds.width - margin * 2)
            let targetHeight = min(window.frame.height, virtualBounds.height - margin * 2)
            targetOrigin = CGPoint(
                x: virtualBounds.minX + max(margin, (virtualBounds.width - targetWidth) / 2),
                y: virtualBounds.minY + max(margin, (virtualBounds.height - targetHeight) / 2)
            )
            targetSize = CGSize(width: targetWidth, height: targetHeight)
        }

        setAXFrame(axWindow, origin: targetOrigin, size: targetSize)
        refreshWindows(virtualBounds: virtualBounds)
    }

    func restoreFromVirtualScreen(_ window: ManagedWindow, virtualBounds: CGRect?) {
        lastError = nil
        guard let axWindow = findAXWindow(pid: window.pid, windowID: window.id) else {
            lastError = "无法定位「\(window.appName)」的窗口"
            return
        }

        let targetFrame: CGRect
        if let saved = savedOriginalFrames.removeValue(forKey: window.id) {
            targetFrame = saved
        } else {
            let mainBounds = CGDisplayBounds(CGMainDisplayID())
            let w = min(window.frame.width, mainBounds.width - 80)
            let h = min(window.frame.height, mainBounds.height - 100)
            targetFrame = CGRect(
                x: mainBounds.minX + (mainBounds.width - w) / 2,
                y: mainBounds.minY + (mainBounds.height - h) / 2,
                width: w,
                height: h
            )
        }

        setAXFrame(axWindow, origin: targetFrame.origin, size: targetFrame.size)
        refreshWindows(virtualBounds: virtualBounds)
    }

    func restoreAllOnVirtualScreen(virtualBounds: CGRect) {
        refreshWindows(virtualBounds: virtualBounds)
        for win in windows where win.isOnVirtualScreen {
            restoreFromVirtualScreen(win, virtualBounds: virtualBounds)
        }
        savedOriginalFrames.removeAll()
    }

    private func findAXWindow(pid: pid_t, windowID: CGWindowID) -> AXUIElement? {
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
        return axWindows.first
    }

    private func setAXFrame(_ axWindow: AXUIElement, origin: CGPoint, size: CGSize) {
        var pos = origin
        var sz = size
        if let posVal = AXValueCreate(.cgPoint, &pos) {
            AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, posVal)
        }
        if let sizeVal = AXValueCreate(.cgSize, &sz) {
            AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, sizeVal)
        }
    }
}
