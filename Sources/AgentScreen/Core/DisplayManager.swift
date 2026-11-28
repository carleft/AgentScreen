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

@MainActor
final class DisplayManager: ObservableObject {
    @Published private(set) var virtualDisplayID: CGDirectDisplayID?
    @Published private(set) var virtualDisplayBounds: CGRect = .zero
    @Published private(set) var lastError: String?

    private var virtualDisplayObject: AnyObject?

    var isRunning: Bool { virtualDisplayID != nil }

    func createVirtualDisplay(width: Int32 = 1920, height: Int32 = 1080, hiDPI: Bool = true) {
        guard virtualDisplayID == nil else { return }
        lastError = nil

        let targetOrigin = computeSafeOrigin(width: width, height: height)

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

        // Place virtual display safely away from the user's Dock edge
        var cfg: CGDisplayConfigRef?
        if CGBeginDisplayConfiguration(&cfg) == .success {
            CGConfigureDisplayOrigin(cfg, created.id, targetOrigin.x, targetOrigin.y)
            CGCompleteDisplayConfiguration(cfg, .forSession)
        }

        virtualDisplayObject = created.obj
        virtualDisplayID = created.id
        virtualDisplayBounds = CGDisplayBounds(created.id)
    }

    func destroyVirtualDisplay() {
        autoreleasepool {
            virtualDisplayObject = nil
        }
        virtualDisplayID = nil
        virtualDisplayBounds = .zero
    }

    private func computeSafeOrigin(width: Int32, height: Int32) -> (x: Int32, y: Int32) {
        let physicalIDs = activeDisplayIDs()
        let bounds = physicalIDs.map { CGDisplayBounds($0) }
        let minX = Int32(bounds.map(\.minX).min() ?? 0)
        let maxX = Int32(bounds.map(\.maxX).max() ?? CGFloat(width))

        switch DockOrientation.current() {
        case .right:
            // Keep physical display(s) as the rightmost edge so right-pinned Dock never jumps
            return (minX - width, 0)
        case .left:
            // Keep physical display(s) as the leftmost edge so left-pinned Dock never jumps
            return (maxX, 0)
        case .bottom:
            // Place to the left (or right) so bottom Dock stays on the main physical display
            return (minX - width, 0)
        }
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
