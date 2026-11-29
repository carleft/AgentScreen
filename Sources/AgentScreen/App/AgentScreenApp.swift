import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var coordinator: AppCoordinator?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            coordinator?.stopVirtualScreen()
            coordinator?.ipcServer?.stop()
        }
    }
}

struct AgentScreenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(
                coordinator: coordinator,
                displayManager: coordinator.displayManager,
                windowManager: coordinator.windowManager,
                thumbnailCapture: coordinator.thumbnailCapture,
                floatingPreview: coordinator.floatingPreview
            )
            .onAppear {
                appDelegate.coordinator = coordinator
                coordinator.onPopoverAppear()
            }
            .onDisappear {
                coordinator.onPopoverDisappear()
            }
        } label: {
            MenuBarLabel(displayManager: coordinator.displayManager)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var displayManager: DisplayManager

    var body: some View {
        Image(systemName: displayManager.isRunning ? "rectangle.on.rectangle.fill" : "rectangle.on.rectangle")
    }
}
