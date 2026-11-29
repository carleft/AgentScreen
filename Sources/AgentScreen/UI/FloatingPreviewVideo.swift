import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import IOSurface
import QuartzCore
import ScreenCaptureKit

final class VirtualDisplayStreamController: NSObject, SCStreamOutput, SCStreamDelegate {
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

final class InteractiveVideoView: NSView {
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
