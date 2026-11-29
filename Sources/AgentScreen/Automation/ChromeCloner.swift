import AppKit
import CoreGraphics
import Foundation

/// Window geometry and wait settings for cloned Chrome instances.
private enum ChromeTuning {
    /// Offset of the Chrome window from the virtual display's top-left corner.
    static let windowOffset: CGFloat = 40
    /// Space reserved around the window inside the virtual display.
    static let screenInset: CGFloat = 80
    static let widthRange: ClosedRange<CGFloat> = 800...1440
    static let heightRange: ClosedRange<CGFloat> = 600...960
    /// Smallest frame still treated as the main browser window.
    static let minMainWindowWidth: CGFloat = 400
    static let minMainWindowHeight: CGFloat = 300
    /// Waiting for the window to appear: attempts x interval (8s total).
    static let windowPollAttempts = 40
    static let windowPollIntervalNanos: UInt64 = 200_000_000
}

@MainActor
final class ChromeCloner {
    struct ClonedInstance {
        let pid: pid_t
        let profile: String
        let userDataDir: URL
        let process: Process
    }

    private(set) var instances: [ClonedInstance] = []

    private static let chromeExecutable = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    private static var chromeSupportDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
    }

    private static let excludedNames: Set<String> = [
        "Cache",
        "Code Cache",
        "GPUCache",
        "DawnCache",
        "GraphiteDawnCache",
        "GrShaderCache",
        "ShaderCache",
        "Crashpad",
        "BrowserMetrics",
        "CacheStorage",
        "SingletonLock",
        "SingletonCookie",
        "SingletonSocket",
        "LOCK"
    ]

    func listProfiles() -> [ChromeProfileDTO] {
        let localStateURL = Self.chromeSupportDir.appendingPathComponent("Local State")
        guard let data = try? Data(contentsOf: localStateURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = json["profile"] as? [String: Any],
              let infoCache = profile["info_cache"] as? [String: [String: Any]] else {
            // Fallback: check if Default exists
            let defaultDir = Self.chromeSupportDir.appendingPathComponent("Default")
            if FileManager.default.fileExists(atPath: defaultDir.path) {
                return [ChromeProfileDTO(directory: "Default", name: "Default", email: nil)]
            }
            return []
        }

        return infoCache.keys.sorted().map { dir in
            let info = infoCache[dir] ?? [:]
            let name = (info["name"] as? String) ?? dir
            let email = info["user_name"] as? String
            return ChromeProfileDTO(directory: dir, name: name, email: email?.isEmpty == true ? nil : email)
        }
    }

    func launchClonedChrome(
        profile: String = "Default",
        url: String? = nil,
        virtualBounds: CGRect,
        windowManager: WindowManager
    ) async throws -> (pid: pid_t, window: ManagedWindow?, userDataDir: String, targetRect: CGRect) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.chromeExecutable) else {
            throw NSError(domain: "AgentScreen.Chrome", code: 1, userInfo: [NSLocalizedDescriptionKey: "Google Chrome not found at \(Self.chromeExecutable)"])
        }

        let sourceProfileDir = Self.chromeSupportDir.appendingPathComponent(profile, isDirectory: true)
        guard fm.fileExists(atPath: sourceProfileDir.path) else {
            throw NSError(domain: "AgentScreen.Chrome", code: 2, userInfo: [NSLocalizedDescriptionKey: "Chrome profile '\(profile)' not found"])
        }

        let tempRoot = fm.temporaryDirectory.appendingPathComponent(
            "agentscreen-chrome-\(UUID().uuidString.prefix(8))",
            isDirectory: true
        )
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        // Copy Local State (contains encryption / profile metadata)
        let srcLocalState = Self.chromeSupportDir.appendingPathComponent("Local State")
        let dstLocalState = tempRoot.appendingPathComponent("Local State")
        if fm.fileExists(atPath: srcLocalState.path) {
            try? fm.copyItem(at: srcLocalState, to: dstLocalState)
        }

        // Copy profile directory excluding heavy caches and lock files
        let dstProfileDir = tempRoot.appendingPathComponent(profile, isDirectory: true)
        try copyProfileDirectory(from: sourceProfileDir, to: dstProfileDir)

        let targetW = Int(min(
            ChromeTuning.widthRange.upperBound,
            max(ChromeTuning.widthRange.lowerBound, virtualBounds.width - ChromeTuning.screenInset)))
        let targetH = Int(min(
            ChromeTuning.heightRange.upperBound,
            max(ChromeTuning.heightRange.lowerBound, virtualBounds.height - ChromeTuning.screenInset)))
        let posX = Int(virtualBounds.minX + ChromeTuning.windowOffset)
        let posY = Int(virtualBounds.minY + ChromeTuning.windowOffset)

        var args = [
            "--user-data-dir=\(tempRoot.path)",
            "--profile-directory=\(profile)",
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-session-crashed-bubble",
            "--window-position=\(posX),\(posY)",
            "--window-size=\(targetW),\(targetH)"
        ]
        if let url, !url.isEmpty {
            args.append(url)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.chromeExecutable)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        let pid = process.processIdentifier
        instances.append(ClonedInstance(pid: pid, profile: profile, userDataDir: tempRoot, process: process))

        // Wait up to 8s for the main Chrome window to appear, then ensure it is positioned on the virtual screen
        var foundWin: ManagedWindow?
        for _ in 0..<ChromeTuning.windowPollAttempts {
            try? await Task.sleep(nanoseconds: ChromeTuning.windowPollIntervalNanos)
            windowManager.refreshWindows(virtualBounds: virtualBounds)
            let pidWins = windowManager.windows.filter { $0.pid == pid }
            if let mainWin = pidWins.first(where: { $0.frame.width >= ChromeTuning.minMainWindowWidth
                && $0.frame.height >= ChromeTuning.minMainWindowHeight }) {
                foundWin = mainWin
                break
            }
            if foundWin == nil {
                foundWin = pidWins.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
            }
        }

        let targetRect = CGRect(x: ChromeTuning.windowOffset, y: ChromeTuning.windowOffset, width: CGFloat(targetW), height: CGFloat(targetH))
        return (pid, foundWin, tempRoot.path, targetRect)
    }

    func cleanupAll() {
        for inst in instances {
            if inst.process.isRunning {
                inst.process.terminate()
            }
            try? FileManager.default.removeItem(at: inst.userDataDir)
        }
        instances.removeAll()
    }

    private func copyProfileDirectory(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let contents = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: [.isDirectoryKey], options: [])

        for item in contents {
            let name = item.lastPathComponent
            if Self.excludedNames.contains(name) {
                continue
            }
            let target = dst.appendingPathComponent(name)
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                try? copyProfileDirectory(from: item, to: target)
            } else {
                // Best-effort copy; skip transient/locked files that Chrome might hold open
                try? fm.copyItem(at: item, to: target)
            }
        }
    }
}
