import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import IOSurface
import QuartzCore
import ScreenCaptureKit

private let floatingPreviewCornerRadius: CGFloat = 11

@MainActor
final class FloatingPreviewController: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var isVisible: Bool = false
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
        overlay.onClose = { [weak self] in self?.hide() }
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

private final class VirtualDisplayStreamController: NSObject, SCStreamOutput, SCStreamDelegate {
    private let onFrame: (IOSurface) -> Void
    private let onError: (String) -> Void
    private let sampleQueue = DispatchQueue(label: "local.antigravity.AgentScreen.stream", qos: .userInteractive)
    private var stream: SCStream?

    init(onFrame: @escaping (IOSurface) -> Void, onError: @escaping (String) -> Void) {
        self.onFrame = onFrame
        self.onError = onError
    }

    func start(displayID: CGDirectDisplayID) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                onError("等待虚拟屏注册…")
                return
            }

            let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = scDisplay.width
            config.height = scDisplay.height
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = true
            config.queueDepth = 3

            let scStream = SCStream(filter: filter, configuration: config, delegate: self)
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            try await scStream.startCapture()
            self.stream = scStream
        } catch {
            onError("画面连接失败")
        }
    }

    func stop() async {
        guard let scStream = stream else { return }
        stream = nil
        try? await scStream.stopCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let ioSurfaceRef = CVPixelBufferGetIOSurface(imageBuffer)?.takeUnretainedValue() else {
            return
        }
        let surface = unsafeBitCast(ioSurfaceRef, to: IOSurface.self)
        DispatchQueue.main.async { [onFrame] in
            onFrame(surface)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError("画面已断开")
    }
}

// MARK: - Interactive Video View

private final class InteractiveVideoView: NSView {
    var virtualBounds: CGRect = .zero
    var isInteractive: Bool = true
    var onDoubleClick: (() -> Void)?

    private let videoLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private var lastTargetPID: pid_t?
    private var dragStartWindowOrigin: NSPoint?
    private var dragStartMouseLocation: NSPoint?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = floatingPreviewCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        videoLayer.contentsGravity = .resizeAspect
        videoLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(videoLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeInActiveApp, .activeAlways, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        if !isInteractive {
            dragStartWindowOrigin = window?.frame.origin
            dragStartMouseLocation = NSEvent.mouseLocation
        } else {
            window?.makeFirstResponder(self)
            guard let pt = mapToVirtualGlobal(event), let pid = hitTestPID(at: pt) else { return }
            lastTargetPID = pid
            if let cg = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left) {
                cg.setIntegerValueField(.mouseEventClickState, value: Int64(max(1, event.clickCount)))
                cg.flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                cg.postToPid(pid)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if !isInteractive {
            guard let window, let origin = dragStartWindowOrigin, let start = dragStartMouseLocation else { return }
            let current = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(
                x: origin.x + current.x - start.x,
                y: origin.y + current.y - start.y
            ))
            return
        }
        guard isInteractive, let pt = mapToVirtualGlobal(event), let pid = lastTargetPID ?? hitTestPID(at: pt) else { return }
        if let cg = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left) {
            cg.postToPid(pid)
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragStartWindowOrigin = nil
        dragStartMouseLocation = nil
        guard isInteractive, let pt = mapToVirtualGlobal(event), let pid = lastTargetPID ?? hitTestPID(at: pt) else { return }
        if let cg = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left) {
            cg.setIntegerValueField(.mouseEventClickState, value: Int64(max(1, event.clickCount)))
            cg.flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
            cg.postToPid(pid)
        }
    }

    func updateFrame(surface: IOSurface) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.contents = surface
        CATransaction.commit()
    }

    func clearFrame() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.contents = nil
        CATransaction.commit()
    }

    // MARK: - Mouse & Keyboard Forwarding (CGEventPostToPid)

    private func mapToVirtualGlobal(_ event: NSEvent) -> CGPoint? {
        guard !virtualBounds.isEmpty, bounds.width > 0, bounds.height > 0 else { return nil }
        let local = convert(event.locationInWindow, from: nil)
        let nx = max(0, min(1, local.x / bounds.width))
        let ny = max(0, min(1, local.y / bounds.height))
        return CGPoint(
            x: virtualBounds.minX + nx * virtualBounds.width,
            y: virtualBounds.minY + ny * virtualBounds.height
        )
    }

    private func hitTestPID(at globalPoint: CGPoint) -> pid_t? {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let ignoredOwners: Set<String> = [
            "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center", "Spotlight"
        ]
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return lastTargetPID
        }

        var fallbackPID: pid_t?
        for entry in infoList {
            guard
                let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != myPID,
                let owner = entry[kCGWindowOwnerName as String] as? String, !ignoredOwners.contains(owner),
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: boundsDict),
                frame.width >= 80, frame.height >= 60
            else {
                continue
            }
            if frame.contains(globalPoint) {
                return pid
            }
            if fallbackPID == nil && virtualBounds.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                fallbackPID = pid
            }
        }
        return fallbackPID ?? lastTargetPID
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard isInteractive, let pt = mapToVirtualGlobal(event), let pid = hitTestPID(at: pt) else { return }
        lastTargetPID = pid
        if let cg = CGEvent(mouseEventSource: nil, mouseType: .rightMouseDown, mouseCursorPosition: pt, mouseButton: .right) {
            cg.postToPid(pid)
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        guard isInteractive, let pt = mapToVirtualGlobal(event), let pid = lastTargetPID ?? hitTestPID(at: pt) else { return }
        if let cg = CGEvent(mouseEventSource: nil, mouseType: .rightMouseUp, mouseCursorPosition: pt, mouseButton: .right) {
            cg.postToPid(pid)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard isInteractive, let pt = mapToVirtualGlobal(event), let pid = hitTestPID(at: pt) else { return }
        if let cg = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
            cg.postToPid(pid)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard isInteractive, let pt = mapToVirtualGlobal(event), let pid = hitTestPID(at: pt) else { return }
        lastTargetPID = pid
        let units: CGScrollEventUnit = event.hasPreciseScrollingDeltas ? .pixel : .line
        let dy = Int32(event.scrollingDeltaY.rounded())
        let dx = Int32(event.scrollingDeltaX.rounded())
        if let cg = CGEvent(
            scrollWheelEvent2Source: nil,
            units: units,
            wheelCount: 2,
            wheel1: dy,
            wheel2: dx,
            wheel3: 0
        ) {
            cg.location = pt
            cg.postToPid(pid)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isInteractive, let pid = lastTargetPID ?? hitTestPID(at: CGPoint(x: virtualBounds.midX, y: virtualBounds.midY)) else {
            super.keyDown(with: event)
            return
        }
        lastTargetPID = pid
        if let cg = event.cgEvent?.copy() {
            cg.postToPid(pid)
        }
    }

    override func keyUp(with event: NSEvent) {
        guard isInteractive, let pid = lastTargetPID else {
            super.keyUp(with: event)
            return
        }
        if let cg = event.cgEvent?.copy() {
            cg.postToPid(pid)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard isInteractive, let pid = lastTargetPID else {
            super.flagsChanged(with: event)
            return
        }
        if let cg = event.cgEvent?.copy() {
            cg.postToPid(pid)
        }
    }
}
