import AppKit
import CoreGraphics
import Darwin
import Foundation

final class IPCServer {
    private let coordinator: AppCoordinator
    private let chromeCloner: ChromeCloner
    private let queue = DispatchQueue(label: "local.antigravity.AgentScreen.ipc", qos: .userInitiated)
    private var serverFD: Int32 = -1
    private var isRunning = false

    @MainActor
    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.chromeCloner = ChromeCloner()
    }

    func start() {
        guard !isRunning else { return }
        signal(SIGPIPE, SIG_IGN)

        let path = IPCConfig.socketPath
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            NSLog("AgentScreen IPC: failed to create socket: %d", errno)
            return
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(path.utf8CString)
        guard pathBytes.count <= maxLen else {
            NSLog("AgentScreen IPC: socket path too long: %@", path)
            close(fd)
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for (i, byte) in pathBytes.enumerated() {
                    dst[i] = byte
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, addrLen)
            }
        }
        guard bindResult == 0 else {
            NSLog("AgentScreen IPC: bind failed: %d", errno)
            close(fd)
            return
        }

        chmod(path, 0o600)

        guard listen(fd, 16) == 0 else {
            NSLog("AgentScreen IPC: listen failed: %d", errno)
            close(fd)
            return
        }

        serverFD = fd
        isRunning = true

        queue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    func stop() {
        isRunning = false
        if serverFD >= 0 {
            close(serverFD)
            serverFD = -1
        }
        unlink(IPCConfig.socketPath)
        Task { @MainActor in
            chromeCloner.cleanupAll()
        }
    }

    private func acceptLoop() {
        while isRunning && serverFD >= 0 {
            let clientFD = accept(serverFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(fd: clientFD)
            }
        }
    }

    private func handleClient(fd: Int32) {
        defer { close(fd) }

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)

        while true {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(contentsOf: chunk[0..<n])

            while let nlIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<nlIndex)
                buffer.removeSubrange(buffer.startIndex...nlIndex)
                if lineData.isEmpty { continue }

                let response = processLine(lineData)
                if var outData = try? JSONEncoder().encode(response) {
                    outData.append(0x0A)
                    writeAll(fd: fd, data: outData)
                }
            }
        }
    }

    private func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let written = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
                if written <= 0 { break }
                offset += written
            }
        }
    }

    private func processLine(_ data: Data) -> IPCResponse {
        let req: IPCRequest
        do {
            req = try JSONDecoder().decode(IPCRequest.self, from: data)
        } catch {
            return IPCResponse(
                id: "unknown",
                result: nil,
                error: IPCErrorPayload(code: -32700, message: "Invalid IPC JSON: \(error.localizedDescription)")
            )
        }

        let sem = DispatchSemaphore(value: 0)
        var outResponse = IPCResponse(
            id: req.id,
            result: nil,
            error: IPCErrorPayload(code: -32603, message: "Internal error")
        )

        Task { @MainActor in
            outResponse = await self.dispatch(req)
            sem.signal()
        }
        sem.wait()
        return outResponse
    }

    @MainActor
    private func dispatch(_ req: IPCRequest) async -> IPCResponse {
        let params = req.params ?? [:]
        do {
            let payload = try await execute(method: req.method, params: params)
            return IPCResponse(id: req.id, result: AnyCodable(payload), error: nil)
        } catch {
            return IPCResponse(
                id: req.id,
                result: nil,
                error: IPCErrorPayload(code: -32000, message: error.localizedDescription)
            )
        }
    }

    @MainActor
    private func execute(method: String, params: [String: AnyCodable]) async throws -> [String: Any] {
        switch method {
        case "screen_status":
            return displayStatusDict()

        case "screen_create":
            let width = Int32(params.int("width") ?? 1920)
            let height = Int32(params.int("height") ?? 1080)
            let hiDPI = params.bool("hiDPI") ?? true
            if !coordinator.displayManager.isRunning {
                coordinator.displayManager.createVirtualDisplay(width: width, height: height, hiDPI: hiDPI)
                coordinator.refreshAll()
            }
            if let err = coordinator.displayManager.lastError {
                throw NSError(domain: "AgentScreen.Display", code: 1, userInfo: [NSLocalizedDescriptionKey: err])
            }
            return displayStatusDict()

        case "screen_destroy":
            let restore = params.bool("restoreWindows") ?? true
            var restoredCount = 0
            if coordinator.displayManager.isRunning {
                coordinator.refreshAll()
                let onVirtual = coordinator.windowManager.windows.filter(\.isOnVirtualScreen)
                if restore {
                    restoredCount = onVirtual.count
                    coordinator.stopVirtualScreen()
                } else {
                    coordinator.thumbnailCapture.stopPolling()
                    coordinator.thumbnailCapture.clearThumbnail()
                    coordinator.displayManager.destroyVirtualDisplay()
                    coordinator.refreshAll()
                }
            }
            chromeCloner.cleanupAll()
            return [
                "running": false,
                "restoredCount": restoredCount
            ]

        case "window_list":
            let onlyVirtual = params.bool("onlyOnVirtualScreen") ?? false
            coordinator.refreshAll()
            let wins = coordinator.windowManager.windows.filter { !onlyVirtual || $0.isOnVirtualScreen }
            return [
                "windows": wins.map(windowDict),
                "virtualDisplay": displayStatusDict()
            ]

        case "window_move":
            coordinator.refreshAll()
            let wid = params.int("windowID").map { CGWindowID($0) }
            let appName = params.string("appName")
            let titleContains = params.string("titleContains")
            let target = (params.string("target") ?? "virtual").lowercased()

            guard let win = coordinator.windowManager.findWindow(
                windowID: wid,
                appName: appName,
                titleContains: titleContains
            ) else {
                throw NSError(domain: "AgentScreen.Window", code: 1, userInfo: [NSLocalizedDescriptionKey: "Matching window not found"])
            }

            if target == "physical" {
                coordinator.takeBackFromVirtualScreen(win)
                let placed = await coordinator.windowManager.waitForPlacement(
                    windowID: win.id,
                    onVirtual: false,
                    virtualBounds: coordinator.displayManager.isRunning
                        ? coordinator.displayManager.virtualDisplayBounds
                        : nil
                )
                if !placed {
                    throw NSError(domain: "AgentScreen.Window", code: 3, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for window to return to the physical screen"])
                }
            } else {
                if !coordinator.displayManager.isRunning {
                    coordinator.startVirtualScreen()
                }
                let customRect: CGRect? = {
                    if let x = params.double("x"),
                       let y = params.double("y"),
                       let w = params.double("width"),
                       let h = params.double("height") {
                        return CGRect(x: x, y: y, width: w, height: h)
                    }
                    return nil
                }()
                coordinator.moveIntoVirtualScreen(win, customRect: customRect)
                let placed = await coordinator.windowManager.waitForPlacement(
                    windowID: win.id,
                    onVirtual: true,
                    virtualBounds: coordinator.displayManager.virtualDisplayBounds
                )
                if !placed {
                    throw NSError(domain: "AgentScreen.Window", code: 3, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for window to move onto the virtual screen"])
                }
            }

            if let err = coordinator.windowManager.lastError {
                throw NSError(domain: "AgentScreen.Window", code: 2, userInfo: [NSLocalizedDescriptionKey: err])
            }
            coordinator.refreshAll()
            let updated = coordinator.windowManager.windows.first(where: { $0.id == win.id }) ?? win
            return ["window": windowDict(updated)]

        case "floating_preview":
            let action = (params.string("action") ?? "toggle").lowercased()
            if !coordinator.displayManager.isRunning {
                coordinator.startVirtualScreen()
            }
            guard coordinator.displayManager.isRunning else {
                throw NSError(domain: "AgentScreen.FloatingPreview", code: 1, userInfo: [NSLocalizedDescriptionKey: coordinator.displayManager.lastError ?? "Failed to start virtual screen"])
            }
            let preview = coordinator.floatingPreview
            switch action {
            case "open":
                if !preview.isVisible { coordinator.toggleFloatingPreview() }
            case "close":
                if preview.isVisible { coordinator.toggleFloatingPreview() }
            case "toggle":
                coordinator.toggleFloatingPreview()
            default:
                throw NSError(domain: "AgentScreen.FloatingPreview", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unknown action: \(action) (expected open, close or toggle)"])
            }
            return [
                "visible": preview.isVisible,
                "alwaysOnTop": preview.isAlwaysOnTop,
                "virtualDisplay": displayStatusDict()
            ]

        case "screen_capture":
            guard let displayID = coordinator.displayManager.virtualDisplayID else {
                throw NSError(domain: "AgentScreen.Capture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Virtual screen is not running. Call screen_create first."])
            }
            let wid = params.int("windowID").map { CGWindowID($0) }
            let maxW = params.int("maxWidth") ?? 1920
            let maxH = params.int("maxHeight") ?? 1080
            let format = params.string("format") ?? "jpeg"

            let captured = try await coordinator.thumbnailCapture.captureImageData(
                displayID: displayID,
                windowID: wid,
                maxWidth: maxW,
                maxHeight: maxH,
                format: format
            )
            let b = coordinator.displayManager.virtualDisplayBounds
            return [
                "data": captured.data.base64EncodedString(),
                "mimeType": captured.mimeType,
                "imageWidth": captured.width,
                "imageHeight": captured.height,
                "virtualBounds": [
                    "x": Double(b.minX),
                    "y": Double(b.minY),
                    "width": Double(b.width),
                    "height": Double(b.height)
                ]
            ]

        case "ax_read":
            coordinator.refreshAll()
            let pid = params.int("pid").map { pid_t($0) }
            let wid = params.int("windowID").map { CGWindowID($0) }
            let appName = params.string("appName")
            let maxDepth = params.int("maxDepth") ?? 4
            let maxElements = params.int("maxElements") ?? 150

            let res = try AXInputController.readAXTree(
                pid: pid,
                windowID: wid,
                appName: appName,
                windows: coordinator.windowManager.windows,
                virtualBounds: coordinator.displayManager.isRunning ? coordinator.displayManager.virtualDisplayBounds : nil,
                maxDepth: maxDepth,
                maxElements: maxElements
            )
            let encoded = try JSONEncoder().encode(res.elements)
            let elementsArray = (try? JSONSerialization.jsonObject(with: encoded) as? [Any]) ?? []
            return [
                "pid": Int(res.pid),
                "windowID": res.windowID.map { Int($0) } as Any,
                "appName": res.appName,
                "count": res.elements.count,
                "elements": elementsArray
            ]

        case "input_send":
            coordinator.refreshAll()
            guard let action = params.string("action") else {
                throw NSError(domain: "AgentScreen.Input", code: 1, userInfo: [NSLocalizedDescriptionKey: "action is required"])
            }
            let message = try AXInputController.sendInput(
                action: action,
                pid: params.int("pid").map { pid_t($0) },
                windowID: params.int("windowID").map { CGWindowID($0) },
                appName: params.string("appName"),
                windows: coordinator.windowManager.windows,
                virtualBounds: coordinator.displayManager.isRunning ? coordinator.displayManager.virtualDisplayBounds : nil,
                x: params.double("x"),
                y: params.double("y"),
                deltaX: params.double("deltaX"),
                deltaY: params.double("deltaY"),
                text: params.string("text"),
                key: params.string("key"),
                modifiers: params.stringArray("modifiers"),
                elementPath: params.string("elementPath"),
                elementIdentifier: params.string("elementIdentifier")
            )
            return ["ok": true, "message": message]

        case "chrome_profiles":
            let profiles = chromeCloner.listProfiles()
            return [
                "profiles": profiles.map { p in
                    [
                        "directory": p.directory,
                        "name": p.name,
                        "email": p.email as Any
                    ]
                }
            ]

        case "chrome_launch":
            if !coordinator.displayManager.isRunning {
                coordinator.startVirtualScreen()
            }
            guard coordinator.displayManager.isRunning else {
                throw NSError(domain: "AgentScreen.Chrome", code: 1, userInfo: [NSLocalizedDescriptionKey: coordinator.displayManager.lastError ?? "Failed to start virtual screen"])
            }
            let profile = params.string("profile") ?? "Default"
            let url = params.string("url")
            let launched = try await chromeCloner.launchClonedChrome(
                profile: profile,
                url: url,
                virtualBounds: coordinator.displayManager.virtualDisplayBounds,
                windowManager: coordinator.windowManager
            )
            var window = launched.window
            if let win = window, !win.isOnVirtualScreen {
                coordinator.moveIntoVirtualScreen(win, customRect: launched.targetRect)
                let placed = await coordinator.windowManager.waitForPlacement(
                    windowID: win.id,
                    onVirtual: true,
                    virtualBounds: coordinator.displayManager.virtualDisplayBounds
                )
                if !placed {
                    throw NSError(domain: "AgentScreen.Chrome", code: 2, userInfo: [NSLocalizedDescriptionKey: "Chrome launched but its window did not reach the virtual screen in time"])
                }
                coordinator.refreshAll()
                window = coordinator.windowManager.windows.first(where: { $0.id == win.id }) ?? win
            }
            return [
                "pid": Int(launched.pid),
                "profile": profile,
                "userDataDir": launched.userDataDir,
                "window": window.map(windowDict) as Any
            ]

        default:
            throw NSError(domain: "AgentScreen.IPC", code: -32601, userInfo: [NSLocalizedDescriptionKey: "Unknown method: \(method)"])
        }
    }

    @MainActor
    private func displayStatusDict() -> [String: Any] {
        let running = coordinator.displayManager.isRunning
        let b = coordinator.displayManager.virtualDisplayBounds
        return [
            "running": running,
            "displayID": coordinator.displayManager.virtualDisplayID.map { Int($0) } as Any,
            "bounds": running ? [
                "x": Double(b.minX),
                "y": Double(b.minY),
                "width": Double(b.width),
                "height": Double(b.height)
            ] : NSNull(),
            "dockOrientation": DockOrientation.current().rawValue
        ]
    }

    private func windowDict(_ win: ManagedWindow) -> [String: Any] {
        [
            "windowID": Int(win.id),
            "pid": Int(win.pid),
            "appName": win.appName,
            "title": win.title,
            "frame": [
                "x": Double(win.frame.minX),
                "y": Double(win.frame.minY),
                "width": Double(win.frame.width),
                "height": Double(win.frame.height)
            ],
            "isOnVirtualScreen": win.isOnVirtualScreen
        ]
    }
}
