import AppKit
import CoreGraphics
import Foundation

@objc private protocol VDisplaySettingsProtocol {
    var hiDPI: UInt32 { get set }
    var modes: [AnyObject]? { get set }
}

@objc private protocol VDisplayDescriptorProtocol {
    var name: String? { get set }
    var maxPixelsWide: UInt32 { get set }
    var maxPixelsHigh: UInt32 { get set }
    var sizeInMillimeters: CGSize { get set }
    var productID: UInt32 { get set }
    var vendorID: UInt32 { get set }
    var serialNum: UInt32 { get set }
    var queue: DispatchQueue? { get set }
}

@objc private protocol VDisplayProtocol {
    var displayID: CGDirectDisplayID { get }
    func applySettings(_ settings: AnyObject) -> Bool
}

enum DockOrientation: String {
    case left
    case right
    case bottom

    static func current() -> DockOrientation {
        let raw = UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") ?? "bottom"
        return DockOrientation(rawValue: raw.lowercased()) ?? .bottom
    }
}

private struct DisplayBaselineEntry {
    let displayID: CGDirectDisplayID
    let origin: CGPoint
    let width: CGFloat
    let isMirrored: Bool
}

@MainActor
final class DisplayManager: ObservableObject {
    @Published private(set) var virtualDisplayID: CGDirectDisplayID?
    @Published private(set) var virtualDisplayBounds: CGRect = .zero
    @Published private(set) var lastError: String?

    private var virtualDisplayObject: AnyObject?
    private var savedBaseline: [DisplayBaselineEntry] = []

    var isRunning: Bool { virtualDisplayID != nil }

    var virtualDisplayName: String {
        if let id = virtualDisplayID,
           let screen = NSScreen.screens.first(where: { Self.displayID(of: $0) == id }) {
            return screen.localizedName
        }
        return "AgentScreen"
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    func createVirtualDisplay(width: Int32 = 1920, height: Int32 = 1080, hiDPI: Bool = true) {
        guard virtualDisplayID == nil else { return }
        lastError = nil

        let baseline = captureBaseline()
        let targetOrigin = computeSafeOrigin(
            from: baseline,
            virtualSize: CGSize(width: Int(width), height: Int(height))
        )

        let created: (obj: AnyObject, id: CGDirectDisplayID)? = autoreleasepool {
            guard
                let descCls = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
                let dispCls = NSClassFromString("CGVirtualDisplay") as? NSObject.Type,
                let settingsCls = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
                let modeCls = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type
            else {
                lastError = "系统不支持 CGVirtualDisplay"
                return nil
            }

            let descObj = descCls.init()
            let desc = unsafeBitCast(descObj, to: VDisplayDescriptorProtocol.self)
            desc.name = "AgentScreen"
            desc.maxPixelsWide = UInt32(hiDPI ? width * 2 : width)
            desc.maxPixelsHigh = UInt32(hiDPI ? height * 2 : height)
            desc.sizeInMillimeters = CGSize(width: 527, height: 296)
            desc.vendorID = 0x4147
            desc.productID = 0x5343
            desc.serialNum = 1
            desc.queue = DispatchQueue.main

            let allocSel = NSSelectorFromString("alloc")
            let initSel = NSSelectorFromString("initWithDescriptor:")
            typealias AllocIMP = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
            typealias InitDescIMP = @convention(c) (UnsafeMutableRawPointer, Selector, AnyObject) -> Unmanaged<AnyObject>?

            let dispAllocIMP = unsafeBitCast(
                class_getMethodImplementation(object_getClass(dispCls), allocSel),
                to: AllocIMP.self
            )
            guard let rawAlloc = dispAllocIMP(dispCls, allocSel) else {
                lastError = "分配 CGVirtualDisplay 失败"
                return nil
            }
            let dispInitIMP = unsafeBitCast(
                class_getMethodImplementation(dispCls, initSel),
                to: InitDescIMP.self
            )
            guard let dispObj = dispInitIMP(rawAlloc.toOpaque(), initSel, descObj)?.takeRetainedValue() else {
                lastError = "初始化 CGVirtualDisplay 失败"
                return nil
            }

            let modeAllocIMP = unsafeBitCast(
                class_getMethodImplementation(object_getClass(modeCls), allocSel),
                to: AllocIMP.self
            )
            guard let modeAlloc = modeAllocIMP(modeCls, allocSel) else {
                lastError = "分配 DisplayMode 失败"
                return nil
            }
            let modeSel = NSSelectorFromString("initWithWidth:height:refreshRate:")
            typealias ModeInitIMP = @convention(c) (UnsafeMutableRawPointer, Selector, UInt32, UInt32, Double) -> Unmanaged<AnyObject>?
            let modeIMP = unsafeBitCast(class_getMethodImplementation(modeCls, modeSel), to: ModeInitIMP.self)
            guard let modeObj = modeIMP(modeAlloc.toOpaque(), modeSel, UInt32(width), UInt32(height), 60.0)?.takeRetainedValue() else {
                lastError = "初始化 DisplayMode 失败"
                return nil
            }

            let settingsObj = settingsCls.init()
            let settings = unsafeBitCast(settingsObj, to: VDisplaySettingsProtocol.self)
            settings.hiDPI = hiDPI ? 1 : 0
            settings.modes = [modeObj]

            let disp = unsafeBitCast(dispObj, to: VDisplayProtocol.self)
            guard disp.applySettings(settingsObj) else {
                lastError = "应用虚拟屏分辨率失败"
                return nil
            }
            return (dispObj, disp.displayID)
        }

        guard let created else { return }

        savedBaseline = baseline
        waitForDisplayOnline(created.id)
        applyTopology(virtualDisplayID: created.id, virtualOrigin: targetOrigin, baseline: baseline)

        virtualDisplayObject = created.obj
        virtualDisplayID = created.id
        virtualDisplayBounds = CGDisplayBounds(created.id)
    }

    func destroyVirtualDisplay() {
        let oldID = virtualDisplayID
        let baseline = savedBaseline
        savedBaseline = []

        autoreleasepool {
            virtualDisplayObject = nil
        }
        virtualDisplayID = nil
        virtualDisplayBounds = .zero

        if let oldID, !baseline.isEmpty {
            waitForDisplayOffline(oldID)
            restoreBaselineIfNeeded(baseline)
        }
    }

    private func captureBaseline() -> [DisplayBaselineEntry] {
        activeDisplayIDs().map { id in
            let bounds = CGDisplayBounds(id)
            return DisplayBaselineEntry(
                displayID: id,
                origin: bounds.origin,
                width: bounds.width,
                isMirrored: CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay
            )
        }
    }

    /// macOS anchors the Dock to the outermost display edge in the Dock's direction: with a
    /// right-pinned Dock the Dock is drawn on the rightmost display, with a left-pinned Dock on
    /// the leftmost one, and with a bottom-pinned Dock on the bottommost one. Attaching the
    /// virtual display on that side therefore steals the Dock (and the mouse travel to it) from
    /// the user's physical screen. Park the virtual display on the opposite side instead, offset
    /// diagonally so it shares at most a corner with the physical arrangement.
    private func computeSafeOrigin(
        from baseline: [DisplayBaselineEntry],
        virtualSize: CGSize
    ) -> (x: Int32, y: Int32) {
        let active = baseline.filter { !$0.isMirrored }
        guard let minX = active.map(\.origin.x).min(),
              let maxX = active.map({ $0.origin.x + $0.width }).max(),
              let minY = active.map(\.origin.y).min()
        else {
            return (0, 0)
        }
        let width = Int32(virtualSize.width)
        let height = Int32(virtualSize.height)

        switch DockOrientation.current() {
        case .right:
            return (Int32(minX) - width, Int32(minY) - height)
        case .left:
            return (Int32(maxX), Int32(minY) - height)
        case .bottom:
            return (Int32(maxX), Int32(minY) - height)
        }
    }

    private func waitForDisplayOnline(_ displayID: CGDirectDisplayID) {
        for _ in 0..<15 {
            if activeDisplayIDs().contains(displayID) { return }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
    }

    private func waitForDisplayOffline(_ displayID: CGDirectDisplayID) {
        for _ in 0..<15 {
            if !activeDisplayIDs().contains(displayID) { return }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
    }

    private func applyTopology(
        virtualDisplayID: CGDirectDisplayID,
        virtualOrigin: (x: Int32, y: Int32),
        baseline: [DisplayBaselineEntry]
    ) {
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return }
        for entry in baseline where !entry.isMirrored {
            CGConfigureDisplayOrigin(cfg, entry.displayID, Int32(entry.origin.x), Int32(entry.origin.y))
        }
        CGConfigureDisplayOrigin(cfg, virtualDisplayID, virtualOrigin.x, virtualOrigin.y)
        _ = CGCompleteDisplayConfiguration(cfg, .forSession)
    }

    private func restoreBaselineIfNeeded(_ baseline: [DisplayBaselineEntry]) {
        let drifted = baseline.contains { entry in
            guard !entry.isMirrored else { return false }
            let current = CGDisplayBounds(entry.displayID).origin
            return abs(current.x - entry.origin.x) > 1 || abs(current.y - entry.origin.y) > 1
        }
        guard drifted else { return }

        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return }
        for entry in baseline where !entry.isMirrored {
            CGConfigureDisplayOrigin(cfg, entry.displayID, Int32(entry.origin.x), Int32(entry.origin.y))
        }
        _ = CGCompleteDisplayConfiguration(cfg, .forSession)
    }

    private func activeDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return ids
    }
}
