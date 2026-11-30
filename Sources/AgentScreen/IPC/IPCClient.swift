import Darwin
import Foundation

enum IPCClient {
    static func call(method: String, params: [String: Any]) throws -> Any {
        let fd = try connectOrLaunch()
        defer { close(fd) }

        let request: [String: Any] = [
            "id": UUID().uuidString,
            "method": method,
            "params": params
        ]
        var data = try JSONSerialization.data(withJSONObject: request)
        data.append(0x0A)
        try writeAll(fd: fd, data: data)

        let responseData = try readLine(fd: fd)
        guard let response = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
            throw clientError(1, "Invalid IPC response")
        }
        if let error = response["error"] as? [String: Any], let message = error["message"] as? String {
            throw clientError(2, message)
        }
        return response["result"] ?? [String: Any]()
    }

    private static func connectOrLaunch() throws -> Int32 {
        if let fd = tryConnect() { return fd }
        try launchService()

        for _ in 0..<40 {
            usleep(100_000)
            if let fd = tryConnect() { return fd }
        }
        throw clientError(3, "Could not connect to AgentScreen background service at \(IPCConfig.socketPath)")
    }

    private static func tryConnect() -> Int32? {
        let path = IPCConfig.socketPath
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= capacity else {
            close(fd)
            return nil
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { destination in
                for (index, byte) in bytes.enumerated() { destination[index] = byte }
            }
        }

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.connect(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    private static func launchService() throws {
        let executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["--service"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw clientError(7, "Could not launch AgentScreen background service: \(error.localizedDescription)")
        }
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let written = Darwin.write(fd, baseAddress.advanced(by: offset), data.count - offset)
                guard written > 0 else { throw clientError(4, "Socket write failed") }
                offset += written
            }
        }
    }

    private static func readLine(fd: Int32) throws -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(fd, &chunk, chunk.count)
            if count < 0 { throw clientError(5, "Socket read failed") }
            if count == 0 {
                if !buffer.isEmpty { return buffer }
                throw clientError(6, "Unexpected EOF from AgentScreen service")
            }
            buffer.append(contentsOf: chunk[0..<count])
            if let newline = buffer.firstIndex(of: 0x0A) {
                return buffer.subdata(in: buffer.startIndex..<newline)
            }
        }
    }

    private static func clientError(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "AgentScreen.IPCClient", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
