import AppKit
import SwiftUI

struct ScreenWindowGroup: Identifiable {
    let id: String
    let title: String
    let windows: [ManagedWindow]
    let isVirtual: Bool
}

struct ListContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct PermissionRow<Actions: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.16))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            actions
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 0.75)
        )
    }
}

struct WindowRowView: View {
    let window: ManagedWindow
    let buttonTitle: String
    let buttonIcon: String
    let isProminent: Bool
    let onSelect: (TimeInterval) -> Void
    let action: (TimeInterval) -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if let icon = window.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                } else {
                    Image(systemName: "macwindow")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(window.appName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(window.title.isEmpty ? "无标题窗口" : window.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Group {
                if isProminent {
                    Button {
                        action(NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
                    } label: {
                        Label(buttonTitle, systemImage: buttonIcon)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                } else {
                    Button {
                        action(NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
                    } label: {
                        Label(buttonTitle, systemImage: buttonIcon)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isHovering ? Color.primary.opacity(0.05) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        .onTapGesture {
            onSelect(NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
        }
    }
}

struct IconHoverButton: View {
    let systemName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovering ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(isHovering ? Color.primary.opacity(0.09) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

struct PopoverWindowObserver: NSViewRepresentable {
    let onOpen: (String?) -> Void
    let onClose: () -> Void
    let onWindowChange: (NSWindow?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onOpen: onOpen, onClose: onClose, onWindowChange: onWindowChange)
    }

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        context.coordinator.onOpen = onOpen
        context.coordinator.onClose = onClose
        context.coordinator.onWindowChange = onWindowChange
        context.coordinator.attach(to: nsView.window)
    }

    final class ObserverNSView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    final class Coordinator {
        var onOpen: (String?) -> Void
        var onClose: () -> Void
        var onWindowChange: (NSWindow?) -> Void
        private weak var observedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []

        init(
            onOpen: @escaping (String?) -> Void,
            onClose: @escaping () -> Void,
            onWindowChange: @escaping (NSWindow?) -> Void
        ) {
            self.onOpen = onOpen
            self.onClose = onClose
            self.onWindowChange = onWindowChange
        }

        deinit {
            removeObservers()
        }

        func attach(to window: NSWindow?) {
            guard window !== observedWindow else { return }
            removeObservers()
            observedWindow = window
            onWindowChange(window)
            guard let window else { return }

            let center = NotificationCenter.default
            let becomeKey = center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                self?.onOpen(window?.screen?.localizedName)
            }
            let resignKey = center.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.onClose()
            }
            let deminiaturize = center.addObserver(
                forName: NSWindow.didMiniaturizeNotification,
                object: window,
                queue: .main
            ) { _ in
            }
            let orderOff = center.addObserver(
                forName: Notification.Name("NSWindowDidOrderOffScreenNotification"),
                object: window,
                queue: .main
            ) { _ in
            }
            let willClose = center.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { _ in
            }
            observers = [becomeKey, resignKey, deminiaturize, orderOff, willClose]

            if window.isVisible && window.isKeyWindow {
                onOpen(window.screen?.localizedName)
            }
        }

        private func removeObservers() {
            for token in observers {
                NotificationCenter.default.removeObserver(token)
            }
            observers.removeAll()
        }
    }
}
