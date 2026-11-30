import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import IOSurface
import QuartzCore
import ScreenCaptureKit

let floatingPreviewCornerRadius: CGFloat = 11

@MainActor
final class FloatingPreviewController: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var isVisible: Bool = false
    var onClose: (() -> Void)?
    @Published var isAlwaysOnTop: Bool = true {
        didSet { applyWindowLevel() }
    }
    private let initialSize = NSSize(width: 480, height: 270)
    /// Gap between the preview window and the top/right edges of the screen.
    private let initialMargin: CGFloat = 60
    private var window: NSPanel?
    private var videoView: InteractiveVideoView?
    private var overlayView: FloatingPreviewOverlay?
    private var isExpanded = false
    private var initialFrame: NSRect?
    private var streamController: VirtualDisplayStreamController?
    private var currentDisplayID: CGDirectDisplayID?
    private var currentBounds: CGRect = .zero


    func show(displayID: CGDirectDisplayID, virtualBounds: CGRect) {
        currentDisplayID = displayID
        currentBounds = virtualBounds

        if window == nil {
            createWindow()
        }

        if virtualBounds.width > 0 && virtualBounds.height > 0 {
            window?.contentAspectRatio = NSSize(width: virtualBounds.width, height: virtualBounds.height)
        }
        videoView?.virtualBounds = virtualBounds
        applyWindowLevel()
        configureOverlay()

        window?.orderFrontRegardless()
        isVisible = true

        startStream(displayID: displayID)
    }

    func hide() {
        stopStream()
        window?.orderOut(nil)
        isVisible = false
    }

    func toggle(displayID: CGDirectDisplayID?, virtualBounds: CGRect) {
        if isVisible {
            hide()
        } else if let displayID, !virtualBounds.isEmpty {
            show(displayID: displayID, virtualBounds: virtualBounds)
        }
    }

    func updateDisplay(displayID: CGDirectDisplayID?, virtualBounds: CGRect) {
        currentDisplayID = displayID
        currentBounds = virtualBounds
        videoView?.virtualBounds = virtualBounds

        guard isVisible else { return }
        if let displayID, !virtualBounds.isEmpty {
            window?.contentAspectRatio = NSSize(width: virtualBounds.width, height: virtualBounds.height)
            startStream(displayID: displayID)
        } else {
            hide()
        }
    }

    func windowWillClose(_ notification: Notification) {
        stopStream()
        isVisible = false
    }

    // MARK: - Window Setup

    private func createWindow() {
        let initialRect = makeInitialFrame()
        let panel = NSPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.minSize = initialSize
        panel.maxSize = initialSize
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isMovableByWindowBackground = false
        panel.hasShadow = true

        let view = InteractiveVideoView(frame: NSRect(origin: .zero, size: initialRect.size))
        view.isInteractive = false
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        view.onDoubleClick = { [weak self] in self?.toggleExpanded() }
        self.videoView = view
        self.window = panel
    }

    /// Anchors the preview to the top-right corner of the main screen.
    ///
    /// `NSWindow` frames use a bottom-left origin, so the top margin has to be
    /// converted through the screen height. The result is clamped to the
    /// screen's visible frame so the window stays reachable on small displays.
    private func makeInitialFrame() -> NSRect {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return NSRect(origin: NSPoint(x: initialMargin, y: initialMargin), size: initialSize)
        }
        let limits = screen.visibleFrame
        let x = screen.frame.maxX - initialSize.width - initialMargin
        let y = screen.frame.maxY - initialSize.height - initialMargin
        return NSRect(
            origin: NSPoint(
                x: min(max(x, limits.minX), limits.maxX - initialSize.width),
                y: min(max(y, limits.minY), limits.maxY - initialSize.height)
            ),
            size: initialSize
        )
    }

    private func configureOverlay() {
        guard overlayView == nil, let window, let contentView = window.contentView else { return }
        let overlay = FloatingPreviewOverlay(frame: contentView.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onClose = { [weak self] in self?.onClose?() }
        contentView.addSubview(overlay, positioned: .above, relativeTo: nil)
        overlayView = overlay
    }

    private func toggleExpanded() {
        guard let window else { return }
        if isExpanded {
            window.maxSize = initialSize
            if let initialFrame { window.setFrame(initialFrame, display: true, animate: true) }
        } else {
            initialFrame = window.frame
            let screenFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
            let width = min(initialSize.width * 2.2, screenFrame.width * 0.92)
            let height = width * 9.0 / 16.0
            window.maxSize = NSSize(width: width, height: height)
            let frame = window.frame
            window.setFrame(NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height), display: true, animate: true)
        }
        isExpanded.toggle()
    }

    private func applyWindowLevel() {
        guard let window else { return }
        if isAlwaysOnTop {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        } else {
            window.level = .normal
            window.collectionBehavior = [.managed]
        }
    }

    // MARK: - Live SCStream

    private func startStream(displayID: CGDirectDisplayID) {
        stopStream()
        guard let videoView else { return }

        let controller = VirtualDisplayStreamController { [weak videoView] surface in
            videoView?.updateFrame(surface: surface)
        } onError: { msg in
            Task { @MainActor in
            }
        }
        self.streamController = controller
        Task {
            await controller.start(displayID: displayID)
        }
    }

    private func stopStream() {
        let controller = streamController
        streamController = nil
        if let controller {
            Task {
                await controller.stop()
            }
        }
        videoView?.clearFrame()
    }
}

@MainActor
private final class FloatingPreviewOverlay: NSView {
    var onClose: (() -> Void)?
    private let closeButton = FloatingCloseButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = floatingPreviewCornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.82).cgColor
        layer?.masksToBounds = true
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭浮窗")
        closeButton.target = self
        closeButton.action = #selector(closePreview)
        closeButton.bezelStyle = .circular
        closeButton.controlSize = .small
        closeButton.toolTip = "关闭浮窗"
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    required init?(coder: NSCoder) { nil }

    @objc private func closePreview() { onClose?() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

private final class FloatingCloseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Live ScreenCaptureKit Stream (GPU IOSurface -> CALayer)
