import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindowRef(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

struct AXElementDTO: Codable {
    let path: String
    let role: String
    let subrole: String?
    let title: String?
    let value: String?
    let description: String?
    let identifier: String?
    let enabled: Bool?
    let focused: Bool?
    let frame: RectDTO?
    let virtualFrame: RectDTO?
}

enum AXInputController {
    @MainActor
    static func readAXTree(
        pid: pid_t?,
        windowID: CGWindowID?,
        appName: String?,
        windows: [ManagedWindow],
        virtualBounds: CGRect?,
        maxDepth: Int = 4,
        maxElements: Int = 150
    ) throws -> (pid: pid_t, windowID: CGWindowID?, appName: String, elements: [AXElementDTO]) {
        guard AXIsProcessTrusted() else {
            throw NSError(domain: "AgentScreen.AX", code: 1, userInfo: [NSLocalizedDescriptionKey: "Accessibility permission not granted"])
        }

        let targetWin: ManagedWindow? = {
            if let windowID {
                return windows.first(where: { $0.id == windowID })
            }
            if let pid {
                return windows.first(where: { $0.pid == pid && $0.isOnVirtualScreen }) ?? windows.first(where: { $0.pid == pid })
            }
            if let appName {
                return windows.first(where: { $0.appName.localizedCaseInsensitiveContains(appName) && $0.isOnVirtualScreen })
                    ?? windows.first(where: { $0.appName.localizedCaseInsensitiveContains(appName) })
            }
            return windows.first(where: { $0.isOnVirtualScreen })
        }()

        let resolvedPID = pid ?? targetWin?.pid
        guard let resolvedPID else {
            throw NSError(domain: "AgentScreen.AX", code: 2, userInfo: [NSLocalizedDescriptionKey: "No target window found on virtual screen"])
        }

        let resolvedAppName = targetWin?.appName
            ?? NSRunningApplication(processIdentifier: resolvedPID)?.localizedName
            ?? "PID \(resolvedPID)"

        let rootElement = findRootElement(pid: resolvedPID, windowID: windowID ?? targetWin?.id)
        var collected: [AXElementDTO] = []
        traverse(
            element: rootElement,
            path: "0",
            depth: 0,
            maxDepth: max(1, min(maxDepth, 10)),
            maxElements: max(10, min(maxElements, 500)),
            virtualBounds: virtualBounds,
            into: &collected
        )

        return (resolvedPID, windowID ?? targetWin?.id, resolvedAppName, collected)
    }

    @MainActor
    static func sendInput(
        action: String,
        pid: pid_t?,
        windowID: CGWindowID?,
        appName: String?,
        windows: [ManagedWindow],
        virtualBounds: CGRect?,
        x: Double?,
        y: Double?,
        deltaX: Double?,
        deltaY: Double?,
        text: String?,
        key: String?,
        modifiers: [String]?,
        elementPath: String?,
        elementIdentifier: String?
    ) throws -> String {
        let resolvedPID = resolveTargetPID(
            pid: pid,
            windowID: windowID,
            appName: appName,
            windows: windows,
            virtualBounds: virtualBounds,
            x: x,
            y: y
        )

        guard let resolvedPID else {
            throw NSError(domain: "AgentScreen.Input", code: 1, userInfo: [NSLocalizedDescriptionKey: "No target process/window found"])
        }

        let globalPoint: CGPoint? = {
            guard let x, let y else { return nil }
            if let vb = virtualBounds, !vb.isEmpty {
                return CGPoint(x: vb.minX + x, y: vb.minY + y)
            }
            return CGPoint(x: x, y: y)
        }()

        switch action.lowercased() {
        case "click":
            guard let pt = globalPoint else {
                throw NSError(domain: "AgentScreen.Input", code: 2, userInfo: [NSLocalizedDescriptionKey: "x and y are required for click"])
            }
            postMouseClick(pid: resolvedPID, point: pt, button: .left, clickCount: 1)
            return "Clicked at virtual (\(Int(x ?? 0)), \(Int(y ?? 0))) on pid \(resolvedPID)"

        case "double_click":
            guard let pt = globalPoint else {
                throw NSError(domain: "AgentScreen.Input", code: 2, userInfo: [NSLocalizedDescriptionKey: "x and y are required for double_click"])
            }
            postMouseClick(pid: resolvedPID, point: pt, button: .left, clickCount: 2)
            return "Double-clicked at virtual (\(Int(x ?? 0)), \(Int(y ?? 0))) on pid \(resolvedPID)"

        case "right_click":
            guard let pt = globalPoint else {
                throw NSError(domain: "AgentScreen.Input", code: 2, userInfo: [NSLocalizedDescriptionKey: "x and y are required for right_click"])
            }
            postMouseClick(pid: resolvedPID, point: pt, button: .right, clickCount: 1)
            return "Right-clicked at virtual (\(Int(x ?? 0)), \(Int(y ?? 0))) on pid \(resolvedPID)"

        case "move":
            guard let pt = globalPoint else {
                throw NSError(domain: "AgentScreen.Input", code: 2, userInfo: [NSLocalizedDescriptionKey: "x and y are required for move"])
            }
            if let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
                ev.postToPid(resolvedPID)
            }
            return "Moved pointer to virtual (\(Int(x ?? 0)), \(Int(y ?? 0))) on pid \(resolvedPID)"

        case "scroll":
            let dx = Int32(deltaX ?? 0)
            let dy = Int32(deltaY ?? -5)
            if let ev = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .line,
                wheelCount: 2,
                wheel1: dy,
                wheel2: dx,
                wheel3: 0
            ) {
                if let pt = globalPoint {
                    ev.location = pt
                }
                ev.postToPid(resolvedPID)
            }
            return "Scrolled (dx: \(dx), dy: \(dy)) on pid \(resolvedPID)"

        case "type":
            guard let text, !text.isEmpty else {
                throw NSError(domain: "AgentScreen.Input", code: 3, userInfo: [NSLocalizedDescriptionKey: "text is required for type"])
            }
            postUnicodeText(pid: resolvedPID, text: text)
            return "Typed \(text.count) characters to pid \(resolvedPID)"

        case "key":
            guard let key, !key.isEmpty else {
                throw NSError(domain: "AgentScreen.Input", code: 4, userInfo: [NSLocalizedDescriptionKey: "key is required for key action"])
            }
            try postKey(pid: resolvedPID, key: key, modifiers: modifiers ?? [])
            return "Sent key '\(key)' to pid \(resolvedPID)"

        case "ax_press":
            guard let el = findAXTarget(
                pid: resolvedPID,
                windowID: windowID,
                path: elementPath,
                identifier: elementIdentifier,
                globalPoint: globalPoint
            ) else {
                throw NSError(domain: "AgentScreen.Input", code: 5, userInfo: [NSLocalizedDescriptionKey: "Target AX element not found"])
            }
            let err = AXUIElementPerformAction(el, kAXPressAction as CFString)
            guard err == .success else {
                throw NSError(domain: "AgentScreen.Input", code: 6, userInfo: [NSLocalizedDescriptionKey: "AXPress failed with error \(err.rawValue)"])
            }
            return "Performed AXPress on element for pid \(resolvedPID)"

        case "ax_set_value":
            guard let text else {
                throw NSError(domain: "AgentScreen.Input", code: 3, userInfo: [NSLocalizedDescriptionKey: "text is required for ax_set_value"])
            }
            guard let el = findAXTarget(
                pid: resolvedPID,
                windowID: windowID,
                path: elementPath,
                identifier: elementIdentifier,
                globalPoint: globalPoint
            ) else {
                throw NSError(domain: "AgentScreen.Input", code: 5, userInfo: [NSLocalizedDescriptionKey: "Target AX element not found"])
            }
            let err = AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, text as CFTypeRef)
            guard err == .success else {
                throw NSError(domain: "AgentScreen.Input", code: 7, userInfo: [NSLocalizedDescriptionKey: "AXSetValue failed with error \(err.rawValue)"])
            }
            return "Set AXValue on element for pid \(resolvedPID)"

        default:
            throw NSError(domain: "AgentScreen.Input", code: 8, userInfo: [NSLocalizedDescriptionKey: "Unsupported action: \(action)"])
        }
    }

    // MARK: - Private Helpers

    @MainActor
    private static func resolveTargetPID(
        pid: pid_t?,
        windowID: CGWindowID?,
        appName: String?,
        windows: [ManagedWindow],
        virtualBounds: CGRect?,
        x: Double?,
        y: Double?
    ) -> pid_t? {
        if let pid { return pid }
        if let windowID, let win = windows.first(where: { $0.id == windowID }) {
            return win.pid
        }
        if let appName,
           let win = windows.first(where: { $0.appName.localizedCaseInsensitiveContains(appName) && $0.isOnVirtualScreen })
           ?? windows.first(where: { $0.appName.localizedCaseInsensitiveContains(appName) }) {
            return win.pid
        }
        if let x, let y, let vb = virtualBounds, !vb.isEmpty {
            let pt = CGPoint(x: vb.minX + x, y: vb.minY + y)
            if let hit = windows.first(where: { $0.isOnVirtualScreen && $0.frame.contains(pt) }) {
                return hit.pid
            }
        }
        return windows.first(where: { $0.isOnVirtualScreen })?.pid
    }

    private static func findRootElement(pid: pid_t, windowID: CGWindowID?) -> AXUIElement {
        let appEl = AXUIElementCreateApplication(pid)
        guard let windowID else { return appEl }
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &value) == .success,
           let axWindows = value as? [AXUIElement] {
            for w in axWindows {
                var wid: CGWindowID = 0
                if _AXUIElementGetWindowRef(w, &wid) == .success, wid == windowID {
                    return w
                }
            }
            return axWindows.first ?? appEl
        }
        return appEl
    }

    private static func traverse(
        element: AXUIElement,
        path: String,
        depth: Int,
        maxDepth: Int,
        maxElements: Int,
        virtualBounds: CGRect?,
        into out: inout [AXElementDTO]
    ) {
        if out.count >= maxElements { return }

        let role = axString(element, kAXRoleAttribute) ?? "Unknown"
        let subrole = axString(element, kAXSubroleAttribute)
        let title = axString(element, kAXTitleAttribute)
        let value = axValueString(element)
        let desc = axString(element, kAXDescriptionAttribute)
        let identifier = axString(element, kAXIdentifierAttribute)
        let enabled = axBool(element, kAXEnabledAttribute)
        let focused = axBool(element, kAXFocusedAttribute)
        let rect = axFrame(element)

        let vRect: RectDTO? = {
            guard let rect, let vb = virtualBounds, !vb.isEmpty else { return nil }
            let shifted = CGRect(
                x: rect.origin.x - vb.minX,
                y: rect.origin.y - vb.minY,
                width: rect.width,
                height: rect.height
            )
            return RectDTO(rect: shifted)
        }()

        let hasContent = title != nil || value != nil || desc != nil || identifier != nil || role == "AXButton" || role == "AXTextField" || role == "AXTextArea" || role == "AXLink" || role == "AXMenuItem"
        if depth == 0 || hasContent {
            out.append(AXElementDTO(
                path: path,
                role: role,
                subrole: subrole,
                title: title,
                value: value,
                description: desc,
                identifier: identifier,
                enabled: enabled,
                focused: focused,
                frame: rect.map(RectDTO.init(rect:)),
                virtualFrame: vRect
            ))
        }

        if depth >= maxDepth || out.count >= maxElements { return }

        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for (idx, child) in children.enumerated() {
                if out.count >= maxElements { break }
                traverse(
                    element: child,
                    path: "\(path).\(idx)",
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    maxElements: maxElements,
                    virtualBounds: virtualBounds,
                    into: &out
                )
            }
        }
    }

    private static func findAXTarget(
        pid: pid_t,
        windowID: CGWindowID?,
        path: String?,
        identifier: String?,
        globalPoint: CGPoint?
    ) -> AXUIElement? {
        let root = findRootElement(pid: pid, windowID: windowID)

        if let path {
            let parts = path.split(separator: ".").compactMap { Int($0) }
            if parts.first == 0 {
                var current: AXUIElement? = root
                for idx in parts.dropFirst() {
                    var childrenRef: CFTypeRef?
                    guard let cur = current,
                          AXUIElementCopyAttributeValue(cur, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                          let children = childrenRef as? [AXUIElement],
                          idx >= 0, idx < children.count else {
                        current = nil
                        break
                    }
                    current = children[idx]
                }
                if let current { return current }
            }
        }

        if let identifier {
            if let found = findByIdentifier(root, identifier: identifier, depth: 0, maxDepth: 6) {
                return found
            }
        }

        if let pt = globalPoint {
            let appEl = AXUIElementCreateApplication(pid)
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(appEl, Float(pt.x), Float(pt.y), &hit) == .success, let hit {
                return hit
            }
        }

        return nil
    }

    private static func findByIdentifier(_ element: AXUIElement, identifier: String, depth: Int, maxDepth: Int) -> AXUIElement? {
        if axString(element, kAXIdentifierAttribute) == identifier {
            return element
        }
        guard depth < maxDepth else { return nil }
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                if let found = findByIdentifier(child, identifier: identifier, depth: depth + 1, maxDepth: maxDepth) {
                    return found
                }
            }
        }
        return nil
    }

    private static func postMouseClick(pid: pid_t, point: CGPoint, button: CGMouseButton, clickCount: Int64) {
        let downType: CGEventType = (button == .right) ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = (button == .right) ? .rightMouseUp : .leftMouseUp

        for i in 1...clickCount {
            if let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: point, mouseButton: button) {
                down.setIntegerValueField(.mouseEventClickState, value: i)
                down.postToPid(pid)
            }
            if let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: point, mouseButton: button) {
                up.setIntegerValueField(.mouseEventClickState, value: i)
                up.postToPid(pid)
            }
        }
    }

    private static func postUnicodeText(pid: pid_t, text: String) {
        let utf16 = Array(text.utf16)
        let chunkSize = 16
        var offset = 0
        while offset < utf16.count {
            let end = min(offset + chunkSize, utf16.count)
            var slice = Array(utf16[offset..<end])
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                down.postToPid(pid)
            }
            if let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                up.postToPid(pid)
            }
            offset = end
        }
    }

    private static func postKey(pid: pid_t, key: String, modifiers: [String]) throws {
        guard let keyCode = virtualKeyCode(for: key) else {
            throw NSError(domain: "AgentScreen.Input", code: 9, userInfo: [NSLocalizedDescriptionKey: "Unknown key: \(key)"])
        }
        var flags: CGEventFlags = []
        for mod in modifiers {
            switch mod.lowercased() {
            case "cmd", "command": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "alt", "option": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            default: break
            }
        }
        if let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true) {
            down.flags = flags
            down.postToPid(pid)
        }
        if let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) {
            up.flags = flags
            up.postToPid(pid)
        }
    }

    private static func virtualKeyCode(for key: String) -> CGKeyCode? {
        switch key.lowercased() {
        case "return", "enter": return CGKeyCode(kVK_Return)
        case "tab": return CGKeyCode(kVK_Tab)
        case "space": return CGKeyCode(kVK_Space)
        case "backspace", "delete": return CGKeyCode(kVK_Delete)
        case "forwarddelete": return CGKeyCode(kVK_ForwardDelete)
        case "escape", "esc": return CGKeyCode(kVK_Escape)
        case "left": return CGKeyCode(kVK_LeftArrow)
        case "right": return CGKeyCode(kVK_RightArrow)
        case "up": return CGKeyCode(kVK_UpArrow)
        case "down": return CGKeyCode(kVK_DownArrow)
        case "home": return CGKeyCode(kVK_Home)
        case "end": return CGKeyCode(kVK_End)
        case "pageup": return CGKeyCode(kVK_PageUp)
        case "pagedown": return CGKeyCode(kVK_PageDown)
        case "a": return CGKeyCode(kVK_ANSI_A)
        case "b": return CGKeyCode(kVK_ANSI_B)
        case "c": return CGKeyCode(kVK_ANSI_C)
        case "d": return CGKeyCode(kVK_ANSI_D)
        case "e": return CGKeyCode(kVK_ANSI_E)
        case "f": return CGKeyCode(kVK_ANSI_F)
        case "g": return CGKeyCode(kVK_ANSI_G)
        case "h": return CGKeyCode(kVK_ANSI_H)
        case "i": return CGKeyCode(kVK_ANSI_I)
        case "j": return CGKeyCode(kVK_ANSI_J)
        case "k": return CGKeyCode(kVK_ANSI_K)
        case "l": return CGKeyCode(kVK_ANSI_L)
        case "m": return CGKeyCode(kVK_ANSI_M)
        case "n": return CGKeyCode(kVK_ANSI_N)
        case "o": return CGKeyCode(kVK_ANSI_O)
        case "p": return CGKeyCode(kVK_ANSI_P)
        case "q": return CGKeyCode(kVK_ANSI_Q)
        case "r": return CGKeyCode(kVK_ANSI_R)
        case "s": return CGKeyCode(kVK_ANSI_S)
        case "t": return CGKeyCode(kVK_ANSI_T)
        case "u": return CGKeyCode(kVK_ANSI_U)
        case "v": return CGKeyCode(kVK_ANSI_V)
        case "w": return CGKeyCode(kVK_ANSI_W)
        case "x": return CGKeyCode(kVK_ANSI_X)
        case "y": return CGKeyCode(kVK_ANSI_Y)
        case "z": return CGKeyCode(kVK_ANSI_Z)
        case "0": return CGKeyCode(kVK_ANSI_0)
        case "1": return CGKeyCode(kVK_ANSI_1)
        case "2": return CGKeyCode(kVK_ANSI_2)
        case "3": return CGKeyCode(kVK_ANSI_3)
        case "4": return CGKeyCode(kVK_ANSI_4)
        case "5": return CGKeyCode(kVK_ANSI_5)
        case "6": return CGKeyCode(kVK_ANSI_6)
        case "7": return CGKeyCode(kVK_ANSI_7)
        case "8": return CGKeyCode(kVK_ANSI_8)
        case "9": return CGKeyCode(kVK_ANSI_9)
        default: return nil
        }
    }

    private static func axString(_ element: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success,
              let str = ref as? String, !str.isEmpty else { return nil }
        return str
    }

    private static func axValueString(_ element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &ref) == .success,
              let ref else { return nil }
        if let str = ref as? String {
            return str.isEmpty ? nil : String(str.prefix(200))
        }
        if let num = ref as? NSNumber {
            return num.stringValue
        }
        return nil
    }

    private static func axBool(_ element: AXUIElement, _ attr: String) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success,
              let num = ref as? NSNumber else { return nil }
        return num.boolValue
    }

    private static func axFrame(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz) else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }
}
