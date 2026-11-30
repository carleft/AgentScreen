import AppKit

@MainActor
enum AgentScreenService {
    private static var coordinator: AppCoordinator?
    private static var delegate: ServiceAppDelegate?

    static func run() -> Never {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let appDelegate = ServiceAppDelegate()
        delegate = appDelegate
        coordinator = AppCoordinator()
        appDelegate.coordinator = coordinator
        application.delegate = appDelegate
        application.run()
        exit(0)
    }
}

@MainActor
private final class ServiceAppDelegate: NSObject, NSApplicationDelegate {
    var coordinator: AppCoordinator?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stopVirtualScreen()
        coordinator?.ipcServer?.stop()
    }
}
