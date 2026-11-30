import Darwin
import Foundation

enum AgentScreenCLI {
    static func run(arguments: [String]) -> Never {
        if arguments.isEmpty {
            printUsage()
            exit(0)
        }
        if arguments == ["uninstall"] {
            uninstall()
        }
        do {
            let (method, params) = try parse(arguments)
            let result = try IPCClient.call(method: method, params: params)
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data([0x0A]))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("agent-screen: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func uninstall() -> Never {
        guard confirmUninstall() else {
            print("Uninstall cancelled.")
            exit(0)
        }
        let invokedURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let resolvedURL = invokedURL.resolvingSymlinksInPath()
        let appURL = resolvedURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let binPath = ProcessInfo.processInfo.environment["AGENT_SCREEN_BIN"] ?? "\(NSHomeDirectory())/.local/bin/agent-screen"
        let binURL = invokedURL.path == resolvedURL.path ? URL(fileURLWithPath: binPath).standardizedFileURL : invokedURL
        guard appURL.pathExtension == "app",
              appURL.lastPathComponent == "AgentScreen.app",
              appURL.path == "\(NSHomeDirectory())/.local/share/agent-screen/AgentScreen.app" else {
            FileHandle.standardError.write(Data("agent-screen: refusing to uninstall from unexpected path \(appURL.path)\n".utf8))
            exit(1)
        }

        let script = """
        #!/bin/sh
        parent_pid="$1"
        app_path="$2"
        cli_path="$3"
        while kill -0 "$parent_pid" 2>/dev/null; do sleep 0.2; done
        /usr/bin/osascript -e 'tell application id "local.antigravity.AgentScreen" to quit' >/dev/null 2>&1 || true
        for attempt in 1 2 3 4 5 6 7 8 9 10; do
            /usr/bin/pgrep -f "$app_path/Contents/MacOS/AgentScreen" >/dev/null 2>&1 || break
            sleep 0.2
        done
        if [ -e "$app_path" ]; then
            trash="$HOME/.Trash/AgentScreen-$(/bin/date +%Y%m%d-%H%M%S).app"
            /bin/mv "$app_path" "$trash" || exit 1
        fi
        if [ -L "$cli_path" ] && [ "$(/usr/bin/readlink "$cli_path")" = "$app_path/Contents/MacOS/AgentScreen" ]; then
            /usr/bin/unlink "$cli_path"
        fi
        /usr/bin/tccutil reset Accessibility local.antigravity.AgentScreen >/dev/null 2>&1 || true
        /usr/bin/tccutil reset ScreenCapture local.antigravity.AgentScreen >/dev/null 2>&1 || true
        /bin/rm -f /tmp/agentscreen.sock
        /usr/bin/rmdir "$(/usr/bin/dirname "$app_path")" 2>/dev/null || true
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "agent-screen-uninstall", String(ProcessInfo.processInfo.processIdentifier), appURL.path, binURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            print("Uninstall started. AgentScreen will be moved to Trash and its Accessibility and Screen Recording permissions reset.")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("agent-screen: could not start uninstall: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func confirmUninstall() -> Bool {
        guard isatty(STDIN_FILENO) == 1 else {
            FileHandle.standardError.write(Data("agent-screen: uninstall requires an interactive confirmation. Run it in a terminal.\n".utf8))
            exit(1)
        }
        fputs("This will stop AgentScreen, move its app to Trash, remove the CLI link, and reset its Accessibility and Screen Recording permissions. Continue? [y/N] ", stdout)
        guard let answer = readLine()?.lowercased() else { return false }
        return ["y", "yes"].contains(answer)
    }

    private static func parse(_ arguments: [String]) throws -> (String, [String: Any]) {
        guard let command = arguments.first else {
            throw usageError
        }
        let values = Array(arguments.dropFirst())
        switch command {
        case "help", "--help", "-h":
            printUsage()
            exit(0)
        case "status":
            var params: [String: Any] = [:]
            if values.contains("--all") { params["includeAll"] = true }
            try rejectUnknown(values.filter { $0 != "--all" })
            return ("status", params)
        case "screen":
            guard let action = values.first, ["start", "stop"].contains(action) else { throw usageError }
            try rejectUnknown(Array(values.dropFirst()))
            return ("screen", ["action": action])
        case "preview":
            guard let action = values.first, ["open", "close", "toggle"].contains(action) else { throw usageError }
            try rejectUnknown(Array(values.dropFirst()))
            return ("preview", ["action": action])
        case "window":
            guard values.first == "move" else { throw usageError }
            return ("window_move", try parseWindowMove(Array(values.dropFirst())))
        default:
            throw usageError
        }
    }

    private static func parseWindowMove(_ arguments: [String]) throws -> [String: Any] {
        var params: [String: Any] = [:]
        var index = 0
        while index < arguments.count {
            let option = arguments[index]
            guard index + 1 < arguments.count else { throw usageError }
            let value = arguments[index + 1]
            switch option {
            case "--target":
                guard ["virtual", "physical"].contains(value) else { throw usageError }
                params["target"] = value
            case "--app": params["appName"] = value
            case "--title": params["titleContains"] = value
            case "--window-id":
                guard let id = UInt32(value) else { throw usageError }
                params["windowID"] = id
            case "--x", "--y", "--width", "--height":
                guard let number = Double(value), number.isFinite else { throw usageError }
                params[String(option.dropFirst(2))] = number
            default: throw usageError
            }
            index += 2
        }
        guard params["windowID"] != nil || params["appName"] != nil || params["titleContains"] != nil else {
            throw usageError
        }
        return params
    }

    private static func rejectUnknown(_ arguments: [String]) throws {
        guard arguments.isEmpty else { throw usageError }
    }

    private static var usageError: NSError {
        NSError(domain: "AgentScreen.CLI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid arguments. Run 'agent-screen --help' for usage."])
    }

    private static func printUsage() {
        let usage = """
        agent-screen — control the AgentScreen virtual display

        Usage:
          agent-screen status [--all]
          agent-screen screen start|stop
          agent-screen window move (--window-id ID | --app NAME | --title TEXT) [--target virtual|physical]
          agent-screen preview open|close|toggle
          agent-screen uninstall

        Results are printed as JSON. Errors go to stderr with a non-zero exit code.
        The background service is launched automatically when the IPC service is unavailable.
        """
        print(usage)
    }
}
