import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

@MainActor
final class ScreenThumbnailCapture: ObservableObject {
    @Published private(set) var thumbnail: NSImage?
    @Published private(set) var captureError: String?
    @Published private(set) var hasScreenCapturePermission: Bool = CGPreflightScreenCaptureAccess()

    private var timer: Timer?
    private var confirmedByCapture = false

    func refreshPermission() {
        if CGPreflightScreenCaptureAccess() {
            hasScreenCapturePermission = true
        } else {
            hasScreenCapturePermission = confirmedByCapture
        }
    }

    func requestPermission() {
        _ = CGRequestScreenCaptureAccess()
        refreshPermission()
    }

    func startPolling(displayIDProvider: @escaping () -> CGDirectDisplayID?) {
        stopPolling()
        Task { await captureOnce(displayID: displayIDProvider()) }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.captureOnce(displayID: displayIDProvider())
            }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func clearThumbnail() {
        thumbnail = nil
        captureError = nil
    }

    func captureOnce(displayID: CGDirectDisplayID?) async {
        guard let displayID else {
            thumbnail = nil
            captureError = nil
            return
        }

        do {
            let cgImage = try await captureCGImage(displayID: displayID, windowID: nil, width: 640, height: 360)
            thumbnail = NSImage(cgImage: cgImage, size: NSSize(width: 640, height: 360))
            confirmedByCapture = true
            hasScreenCapturePermission = true
            captureError = nil
        } catch {
            let nsErr = error as NSError
            if nsErr.code == -3801 {
                confirmedByCapture = false
            }
            refreshPermission()
            if !hasScreenCapturePermission || nsErr.code == -3801 {
                captureError = "需要屏幕录制权限（授权后需重启 AgentScreen）"
            } else {
                captureError = "等待虚拟屏画面… (\(nsErr.localizedDescription))"
            }
        }
    }

    func captureImageData(
        displayID: CGDirectDisplayID,
        windowID: CGWindowID?,
        maxWidth: Int,
        maxHeight: Int,
        format: String
    ) async throws -> (data: Data, width: Int, height: Int, mimeType: String) {
        let cgImage = try await captureCGImage(displayID: displayID, windowID: windowID, width: maxWidth, height: maxHeight)
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let isJPEG = format.lowercased() == "jpeg" || format.lowercased() == "jpg"
        let data: Data?
        let mimeType: String
        if isJPEG {
            data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
            mimeType = "image/jpeg"
        } else {
            data = rep.representation(using: .png, properties: [:])
            mimeType = "image/png"
        }
        guard let encoded = data else {
            throw NSError(domain: "AgentScreen.Capture", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode screenshot"])
        }
        return (encoded, cgImage.width, cgImage.height, mimeType)
    }

    private func captureCGImage(
        displayID: CGDirectDisplayID,
        windowID: CGWindowID?,
        width: Int,
        height: Int
    ) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let filter: SCContentFilter
        var targetWidth = width
        var targetHeight = height

        if let windowID,
           let scWindow = content.windows.first(where: { $0.windowID == windowID }) {
            filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let frame = scWindow.frame
            if frame.width > 0 && frame.height > 0 {
                let scale = min(1.0, min(Double(width) / Double(frame.width), Double(height) / Double(frame.height)))
                targetWidth = max(1, Int(Double(frame.width) * scale))
                targetHeight = max(1, Int(Double(frame.height) * scale))
            }
        } else {
            guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                throw NSError(domain: "AgentScreen.Capture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Virtual display not found in SCShareableContent"])
            }
            filter = SCContentFilter(display: scDisplay, excludingWindows: [])
            let dispW = Double(scDisplay.width)
            let dispH = Double(scDisplay.height)
            if dispW > 0 && dispH > 0 {
                let scale = min(1.0, min(Double(width) / dispW, Double(height) / dispH))
                targetWidth = max(1, Int(dispW * scale))
                targetHeight = max(1, Int(dispH * scale))
            }
        }

        let config = SCStreamConfiguration()
        config.width = targetWidth
        config.height = targetHeight
        config.showsCursor = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
