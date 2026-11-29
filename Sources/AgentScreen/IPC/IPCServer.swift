import AppKit
import CoreGraphics
import Darwin
import Foundation

final class IPCServer {
    private let coordinator: AppCoordinator
    private let queue = DispatchQueue(label: "local.antigravity.AgentScreen.ipc", qos: .userInitiated)
    private var serverFD: Int32 = -1
    private var isRunning = false

    @MainActor
    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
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
        case "screen":
            let action = (params.string("action") ?? "").lowercased()
            switch action {
            case "start":
                if !coordinator.displayManager.isRunning {
                    coordinator.startVirtualScreen()
                }
                guard coordinator.displayManager.isRunning else {
                    throw ipcError("AgentScreen.Display", 1, coordinator.displayManager.lastError ?? "Failed to start virtual screen")
                }
                return fullStatusDict(includeAll: false)
            case "stop":
                var restoredCount = 0
                if coordinator.displayManager.isRunning {
                    coordinator.refreshAll()
                    restoredCount = coordinator.windowManager.windows.filter(\.isOnVirtualScreen).count
                    coordinator.stopVirtualScreen()
                }
                var result = fullStatusDict(includeAll: false)
                result["restoredCount"] = restoredCount
                return result
            default:
                throw ipcError("AgentScreen.Display", 2, "Unknown action: \(action) (expected start or stop)")
            }

        case "status":
            return fullStatusDict(includeAll: params.bool("includeAll") ?? false)

        case "window_move":
            coordinator.refreshAll()
            let wid = params.int("windowID").map { CGWindowID($0) }
            let appName = params.string("appName")
            let titleContains = params.string("titleContains")
            let target = (params.string("target") ?? "virtual").lowercased()
            guard target == "virtual" || target == "physical" else {
                throw ipcError("AgentScreen.Window", 4, "Unknown target: \(target) (expected virtual or physical)")
            }

            guard let win = coordinator.windowManager.findWindow(
                windowID: wid,
                appName: appName,
                titleContains: titleContains
            ) else {
                throw windowNotFoundError()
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
                    throw ipcError("AgentScreen.Window", 3, "Timed out waiting for window to return to the physical screen")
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
                    throw ipcError("AgentScreen.Window", 3, "Timed out waiting for window to move onto the virtual screen")
                }
            }

            if let err = coordinator.windowManager.lastError {
                throw ipcError("AgentScreen.Window", 2, err)
            }
            coordinator.refreshAll()
            let updated = coordinator.windowManager.windows.first(where: { $0.id == win.id }) ?? win
            return ["window": windowDict(updated)]

        case "window_open":
            let bundleID = params.string("bundleID")
            let app = params.string("app")
            let urlString = params.string("url")
            guard bundleID != nil || app != nil || urlString != nil else {
                throw ipcError("AgentScreen.Window", 5, "Provide at least one of app, bundleID or url")
            }
            if !coordinator.displayManager.isRunning {
                coordinator.startVirtualScreen()
            }
            guard coordinator.displayManager.isRunning else {
                throw ipcError("AgentScreen.Window", 6, coordinator.displayManager.lastError ?? "Failed to start virtual screen")
            }

            coordinator.refreshAll()
            let before = Set(coordinator.windowManager.windows.map(\.id))
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            let appURL = resolveAppURL(bundleID: bundleID, app: app)
            var launchedPID: pid_t?

            if let urlString {
                guard let url = URL(string: urlString), url.scheme != nil else {
                    throw ipcError("AgentScreen.Window", 7, "Invalid url: \(urlString)")
                }
                let running: NSRunningApplication
                if let appURL {
                    running = try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config)
                } else {
                    running = try await NSWorkspace.shared.open(url, configuration: config)
                }
                launchedPID = running.processIdentifier
            } else if let appURL {
                let running = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
                launchedPID = running.processIdentifier
            } else {
                throw ipcError("AgentScreen.Window", 8, "Application not found: \(app ?? bundleID ?? "")")
            }

            var newWindow: ManagedWindow?
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                try await Task.sleep(nanoseconds: 300_000_000)
                coordinator.refreshAll()
                newWindow = coordinator.windowManager.windows.first {
                    !before.contains($0.id) && (launchedPID == nil || $0.pid == launchedPID)
                }
                if newWindow != nil { break }
            }
            if newWindow == nil, let pid = launchedPID {
                newWindow = coordinator.windowManager.windows.first { $0.pid == pid && !$0.isOnVirtualScreen }
            }
            guard let win = newWindow else {
                throw ipcError("AgentScreen.Window", 9, "Opened, but no window appeared within 8s. Check Accessibility permission, or find the window with status(includeAll) and use window_move.")
            }

            if !win.isOnVirtualScreen {
                coordinator.moveIntoVirtualScreen(win)
                let placed = await coordinator.windowManager.waitForPlacement(
                    windowID: win.id,
                    onVirtual: true,
                    virtualBounds: coordinator.displayManager.virtualDisplayBounds
                )
                if !placed {
                    throw ipcError("AgentScreen.Window", 3, "Window opened but did not reach the virtual screen in time")
                }
            }
            coordinator.refreshAll()
            let updated = coordinator.windowManager.windows.first(where: { $0.id == win.id }) ?? win
            return ["window": windowDict(updated)]

        case "preview":
            let action = (params.string("action") ?? "toggle").lowercased()
            if !coordinator.displayManager.isRunning {
                coordinator.startVirtualScreen()
            }
            guard coordinator.displayManager.isRunning else {
                throw ipcError("AgentScreen.FloatingPreview", 1, coordinator.displayManager.lastError ?? "Failed to start virtual screen")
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
                throw ipcError("AgentScreen.FloatingPreview", 2, "Unknown action: \(action) (expected open, close or toggle)")
            }
            return [
                "visible": preview.isVisible,
                "alwaysOnTop": preview.isAlwaysOnTop,
                "virtualDisplay": displayStatusDict()
            ]

        default:
            throw NSError(domain: "AgentScreen.IPC", code: -32601, userInfo: [NSLocalizedDescriptionKey: "Unknown method: \(method)"])
        }
    }

    @MainActor
    private func fullStatusDict(includeAll: Bool) -> [String: Any] {
        var dict = displayStatusDict()
        let running = coordinator.displayManager.isRunning
        if running || includeAll {
            coordinator.refreshAll()
        }
        let windows = coordinator.windowManager.windows
        dict["previewVisible"] = coordinator.floatingPreview.isVisible
        dict["parkedWindows"] = running ? windows.filter(\.isOnVirtualScreen).map(windowDict) : [[String: Any]]()
        if includeAll {
            dict["allWindows"] = windows.map(windowDict)
        }
        return dict
    }

    @MainActor
    private func windowNotFoundError() -> NSError {
        let list = coordinator.windowManager.windows.prefix(15)
            .map { "\($0.appName) | \($0.title) (windowID \($0.id))" }
            .joined(separator: "; ")
        return ipcError("AgentScreen.Window", 1, "Matching window not found. Available windows: \(list)")
    }

    private func ipcError(_ domain: String, _ code: Int, _ message: String) -> NSError {
        NSError(domain: domain, code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func resolveAppURL(bundleID: String?, app: String?) -> URL? {
        if let bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url
        }
        guard let app else { return nil }
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName?.localizedCaseInsensitiveCompare(app) == .orderedSame
        }), let url = running.bundleURL {
            return url
        }
        for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities"] {
            let path = "\(dir)/\(app).app"
            if FileManager.default.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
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
