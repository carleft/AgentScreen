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
                "name": "screen",
                "description": "Start or stop the AgentScreen virtual display. 'stop' first moves every parked window back to its original position on the physical screen.",
                "inputSchema": [
                    "type": "object",
                    "required": ["action"],
                    "properties": [
                        "action": ["type": "string", "enum": ["start", "stop"], "description": "start or stop the virtual display"]
                    ]
                ]
            ],
            [
                "name": "window_move",
                "description": "Move an existing window into the virtual screen (target='virtual', starts the screen if needed and remembers the original position) or back out to its original physical-screen position (target='physical'). Identify the window by windowID, or appName and/or titleContains (substring match). On no match the error lists available windows.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "target": ["type": "string", "enum": ["virtual", "physical"], "description": "Destination (default 'virtual')"],
                        "windowID": ["type": "integer", "description": "CGWindowID of the window"],
                        "appName": ["type": "string", "description": "Substring match on the application's display name (may be localized)"],
                        "titleContains": ["type": "string", "description": "Substring match on window title"],
                        "x": ["type": "number", "description": "Optional global X of the window when moving to virtual (needs y, width, height)"],
                        "y": ["type": "number", "description": "Optional global Y"],
                        "width": ["type": "number", "description": "Optional width"],
                        "height": ["type": "number", "description": "Optional height"]
                    ]
                ]
            ],
            [
                "name": "window_open",
                "description": "Open an app or URL without activating it and place its new window directly on the virtual screen (starts the screen if needed). Provide app (name), bundleID, or url; a url may be combined with app/bundleID to choose the browser. Returns the window including windowID.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "app": ["type": "string", "description": "Application name, e.g. 'TextEdit' or its localized name"],
                        "bundleID": ["type": "string", "description": "Bundle identifier, e.g. 'com.apple.TextEdit'"],
                        "url": ["type": "string", "description": "URL to open (opens in the default browser unless app/bundleID is given)"]
                    ]
                ]
            ],
            [
                "name": "status",
                "description": "Report whether the virtual screen is running (displayID, bounds), whether the preview is visible, and which windows are parked on the virtual screen. Set includeAll to also list every window (to find windowIDs).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "includeAll": ["type": "boolean", "description": "Also return allWindows (default false)"]
                    ]
                ]
            ],
            [
                "name": "preview",
                "description": "Open, close or toggle the always-on-top floating preview (PiP) that live-mirrors the virtual screen, so the user can watch the agent work. Starts the virtual screen if needed.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["open", "close", "toggle"], "description": "Default 'toggle'"]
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
