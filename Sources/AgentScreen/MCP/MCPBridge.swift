import Darwin
import Foundation

enum MCPBridge {
    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)

        while true {
            let n = read(STDIN_FILENO, &chunk, chunk.count)
            if n <= 0 {
                break
            }
            buffer.append(contentsOf: chunk[0..<n])

            while let nlIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<nlIndex)
                buffer.removeSubrange(buffer.startIndex...nlIndex)
                if lineData.isEmpty { continue }

                if let responseData = handleJSONRPC(lineData) {
                    writeStdout(responseData)
                }
            }
        }
        exit(0)
    }

    private static func writeStdout(_ data: Data) {
        var out = data
        out.append(0x0A)
        out.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset < out.count {
                let written = Darwin.write(STDOUT_FILENO, base.advanced(by: offset), out.count - offset)
                if written <= 0 { break }
                offset += written
            }
        }
    }

    private static func handleJSONRPC(_ data: Data) -> Data? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = obj["method"] as? String else {
            return makeErrorResponse(id: NSNull(), code: -32700, message: "Parse error")
        }

        let id = obj["id"]
        // Notifications have no id -> do not reply
        if id == nil {
            return nil
        }
        let reqID = id!

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": "2024-11-05",
                "capabilities": [
                    "tools": [String: Any]()
                ],
                "serverInfo": [
                    "name": AppInfo.name,
                    "version": AppInfo.version
                ]
            ]
            return makeResultResponse(id: reqID, result: result)

        case "ping":
            return makeResultResponse(id: reqID, result: [String: Any]())

        case "tools/list":
            return makeResultResponse(id: reqID, result: ["tools": toolDefinitions()])

        case "tools/call":
            guard let params = obj["params"] as? [String: Any],
                  let toolName = params["name"] as? String else {
                return makeErrorResponse(id: reqID, code: -32602, message: "Missing tool name")
            }
            let args = (params["arguments"] as? [String: Any]) ?? [:]
            let result = callTool(name: toolName, arguments: args)
            return makeResultResponse(id: reqID, result: result)

        default:
            return makeErrorResponse(id: reqID, code: -32601, message: "Method not found: \(method)")
        }
    }

    private static func callTool(name: String, arguments: [String: Any]) -> [String: Any] {
        do {
            let ipcResult = try IPCClient.call(method: name, params: arguments)

            if name == "screen_capture",
               let dict = ipcResult as? [String: Any],
               let base64 = dict["data"] as? String,
               let mimeType = dict["mimeType"] as? String {
                var meta = dict
                meta.removeValue(forKey: "data")
                let metaJSON = prettyJSON(meta)
                return [
                    "content": [
                        [
                            "type": "image",
                            "data": base64,
                            "mimeType": mimeType
                        ],
                        [
                            "type": "text",
                            "text": metaJSON
                        ]
                    ],
                    "isError": false
                ]
            }

            return [
                "content": [
                    [
                        "type": "text",
                        "text": prettyJSON(ipcResult)
                    ]
                ],
                "isError": false
            ]
        } catch {
            return [
                "content": [
                    [
                        "type": "text",
                        "text": "Error: \(error.localizedDescription)"
                    ]
                ],
                "isError": true
            ]
        }
    }

    private static func prettyJSON(_ value: Any) -> String {
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: value)
    }

    private static func makeResultResponse(id: Any, result: Any) -> Data? {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ]
        return try? JSONSerialization.data(withJSONObject: payload)
    }

    private static func makeErrorResponse(id: Any, code: Int, message: String) -> Data? {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
        return try? JSONSerialization.data(withJSONObject: payload)
    }

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "screen_status",
                "description": "Get the current AgentScreen virtual display status, displayID, bounds, and Dock orientation.",
                "inputSchema": [
                    "type": "object",
                    "properties": [String: Any]()
                ]
            ],
            [
                "name": "screen_create",
                "description": "Create the Dock-aware virtual display (placed safely opposite the user's Dock, e.g. at (-1920, 0) for right-pinned Dock). No-op if already running.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "width": ["type": "integer", "description": "Logical width (default 1920)"],
                        "height": ["type": "integer", "description": "Logical height (default 1080)"],
                        "hiDPI": ["type": "boolean", "description": "Enable HiDPI/Retina mode (default true)"]
                    ]
                ]
            ],
            [
                "name": "screen_destroy",
                "description": "Destroy the virtual display, optionally restoring all windows back to the physical screen and cleaning up cloned Chrome instances.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "restoreWindows": ["type": "boolean", "description": "Restore windows on the virtual screen back to physical screen (default true)"]
                    ]
                ]
            ],
            [
                "name": "window_list",
                "description": "List on-screen application windows with windowID, pid, appName, title, frame, and whether they are currently on the virtual screen.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "onlyOnVirtualScreen": ["type": "boolean", "description": "Only return windows currently on the virtual screen (default false)"]
                    ]
                ]
            ],
            [
                "name": "window_move",
                "description": "Move a window to the virtual screen (target='virtual') or restore it back to the physical screen (target='physical'). Identify the window by windowID or appName/titleContains.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "windowID": ["type": "integer", "description": "CGWindowID of the window"],
                        "appName": ["type": "string", "description": "Substring match on application name"],
                        "titleContains": ["type": "string", "description": "Substring match on window title"],
                        "target": ["type": "string", "enum": ["virtual", "physical"], "description": "Destination screen (default 'virtual')"],
                        "x": ["type": "number", "description": "Optional virtual-screen-relative X coordinate"],
                        "y": ["type": "number", "description": "Optional virtual-screen-relative Y coordinate"],
                        "width": ["type": "number", "description": "Optional target width"],
                        "height": ["type": "number", "description": "Optional target height"]
                    ]
                ]
            ],
            [
                "name": "floating_preview",
                "description": "Open, close or toggle the always-on-top desktop preview window (PiP) that live-mirrors the virtual display on the physical screen. Creates the virtual display first if needed.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["open", "close", "toggle"], "description": "Preview window action (default 'toggle')"]
                    ]
                ]
            ],
            [
                "name": "screen_capture",
                "description": "Capture a screenshot of the virtual display (or a specific windowID) using ScreenCaptureKit and return it as an image plus virtualBounds metadata.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "windowID": ["type": "integer", "description": "Optional CGWindowID to capture a single window instead of the full virtual display"],
                        "maxWidth": ["type": "integer", "description": "Max image width in pixels (default 1920)"],
                        "maxHeight": ["type": "integer", "description": "Max image height in pixels (default 1080)"],
                        "format": ["type": "string", "enum": ["jpeg", "png"], "description": "Image format (default 'jpeg')"]
                    ]
                ]
            ],
            [
                "name": "ax_read",
                "description": "Read the Accessibility (AX) UI element tree of a window on the virtual screen, returning roles, titles, values, identifiers, and virtual-screen-relative frames.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "pid": ["type": "integer", "description": "Target process ID"],
                        "windowID": ["type": "integer", "description": "Target CGWindowID"],
                        "appName": ["type": "string", "description": "Target application name"],
                        "maxDepth": ["type": "integer", "description": "Max AX tree depth (default 4, max 10)"],
                        "maxElements": ["type": "integer", "description": "Max elements to return (default 150, max 500)"]
                    ]
                ]
            ],
            [
                "name": "input_send",
                "description": "Send background input to an app/window on the virtual screen via CGEventPostToPid or Accessibility actions without stealing main-screen focus or moving the physical cursor. Coordinates (x, y) are relative to the virtual screen top-left (0..width, 0..height).",
                "inputSchema": [
                    "type": "object",
                    "required": ["action"],
                    "properties": [
                        "action": [
                            "type": "string",
                            "enum": ["click", "double_click", "right_click", "move", "scroll", "type", "key", "ax_press", "ax_set_value"],
                            "description": "Input action type"
                        ],
                        "pid": ["type": "integer", "description": "Target PID (auto-resolved from virtual screen if omitted)"],
                        "windowID": ["type": "integer", "description": "Target CGWindowID"],
                        "appName": ["type": "string", "description": "Target application name"],
                        "x": ["type": "number", "description": "Virtual-screen-relative X coordinate"],
                        "y": ["type": "number", "description": "Virtual-screen-relative Y coordinate"],
                        "deltaX": ["type": "number", "description": "Horizontal scroll delta in lines"],
                        "deltaY": ["type": "number", "description": "Vertical scroll delta in lines (negative scrolls down)"],
                        "text": ["type": "string", "description": "Text to type or set via ax_set_value"],
                        "key": ["type": "string", "description": "Key name for 'key' action (e.g. return, tab, escape, backspace, space, up, down, left, right, a-z, 0-9)"],
                        "modifiers": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "Modifier keys: cmd, ctrl, alt, shift"
                        ],
                        "elementPath": ["type": "string", "description": "AX path from ax_read (e.g. '0.2.1') for ax_press / ax_set_value"],
                        "elementIdentifier": ["type": "string", "description": "AX identifier for ax_press / ax_set_value"]
                    ]
                ]
            ],
            [
                "name": "chrome_profiles",
                "description": "List available Google Chrome profiles (directory, display name, email) from the user's Chrome Local State for snapshot cloning.",
                "inputSchema": [
                    "type": "object",
                    "properties": [String: Any]()
                ]
            ],
            [
                "name": "chrome_launch",
                "description": "Clone a Chrome profile's login state (cookies/storage/preferences, excluding heavy caches) into an isolated temporary --user-data-dir and launch it directly on the virtual screen without disturbing the user's main Chrome windows.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "profile": ["type": "string", "description": "Chrome profile directory name (e.g. 'Default', 'Profile 1'). Default: 'Default'"],
                        "url": ["type": "string", "description": "Optional initial URL to open"]
                    ]
                ]
            ]
        ]
    }
}

private enum IPCClient {
    static func call(method: String, params: [String: Any]) throws -> Any {
        let fd = try connectOrLaunch()
        defer { close(fd) }

        let reqObj: [String: Any] = [
            "id": UUID().uuidString,
            "method": method,
            "params": params
        ]
        var reqData = try JSONSerialization.data(withJSONObject: reqObj)
        reqData.append(0x0A)

        try writeAll(fd: fd, data: reqData)

        let lineData = try readLine(fd: fd)
        guard let resp = try JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
            throw NSError(domain: "AgentScreen.IPCClient", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid IPC response"])
        }
        if let err = resp["error"] as? [String: Any], let msg = err["message"] as? String {
            throw NSError(domain: "AgentScreen.IPCClient", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return resp["result"] ?? [String: Any]()
    }

    private static func connectOrLaunch() throws -> Int32 {
        if let fd = tryConnect() {
            return fd
        }

        // Auto-launch the GUI app in the background if not running
        launchGUIApp()

        for _ in 0..<40 {
            usleep(100_000) // 100ms
            if let fd = tryConnect() {
                return fd
            }
        }

        throw NSError(
            domain: "AgentScreen.IPCClient",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Could not connect to AgentScreen GUI app at \(IPCConfig.socketPath)"]
        )
    }

    private static func tryConnect() -> Int32? {
        let path = IPCConfig.socketPath
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(path.utf8CString)
        guard pathBytes.count <= maxLen else {
            close(fd)
            return nil
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for (i, byte) in pathBytes.enumerated() {
                    dst[i] = byte
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        if res == 0 {
            return fd
        }
        close(fd)
        return nil
    }

    private static func launchGUIApp() {
        let exePath = CommandLine.arguments[0]
        let exeURL = URL(fileURLWithPath: exePath).resolvingSymlinksInPath()
        // If inside AgentScreen.app/Contents/MacOS/AgentScreen, use `open -g -a <bundle>`
        let bundleURL = exeURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let proc = Process()
        if bundleURL.pathExtension == "app" {
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-g", "-a", bundleURL.path]
        } else {
            proc.executableURL = exeURL
            proc.arguments = []
        }
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let written = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
                if written <= 0 {
                    throw NSError(domain: "AgentScreen.IPCClient", code: 4, userInfo: [NSLocalizedDescriptionKey: "Socket write failed"])
                }
                offset += written
            }
        }
    }

    private static func readLine(fd: Int32) throws -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n < 0 {
                throw NSError(domain: "AgentScreen.IPCClient", code: 5, userInfo: [NSLocalizedDescriptionKey: "Socket read failed"])
            }
            if n == 0 {
                if !buffer.isEmpty { return buffer }
                throw NSError(domain: "AgentScreen.IPCClient", code: 6, userInfo: [NSLocalizedDescriptionKey: "Unexpected EOF from AgentScreen GUI"])
            }
            buffer.append(contentsOf: chunk[0..<n])
            if let nl = buffer.firstIndex(of: 0x0A) {
                return buffer.subdata(in: buffer.startIndex..<nl)
            }
        }
    }
}
