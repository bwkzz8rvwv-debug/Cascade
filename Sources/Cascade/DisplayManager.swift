import AppKit
import ApplicationServices
#if canImport(CascadeCore)
import CascadeCore
#endif

/// Display boundaries, multiple monitors and display configuration changes.
///
/// AppKit describes screens with the origin at the bottom-left corner of the primary
/// display; the Accessibility API and the window server use the top-left corner. All
/// rectangles leaving this class are in the latter coordinate space.
final class DisplayManager {
    /// Called on the main thread when displays are connected, removed or reconfigured.
    var onChange: (() -> Void)?
    private var observer: NSObjectProtocol?

    func startObserving() {
        if observer != nil {
            return
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil,
                                                          queue: OperationQueue.main) { [weak self] _ in
            CascadeLog.info("Display configuration changed")
            if let callback = self?.onChange {
                callback()
            }
        }
    }

    func stopObserving() {
        if let token = observer {
            NotificationCenter.default.removeObserver(token)
            observer = nil
        }
    }

    /// Height of the primary display, needed to convert between the two coordinate spaces.
    static func primaryHeight() -> CGFloat {
        if let primary = NSScreen.screens.first {
            return primary.frame.size.height
        }
        return 0
    }

    /// Converts an AppKit screen rectangle to top-left based screen coordinates.
    static func convert(_ rect: NSRect, primaryHeight: CGFloat) -> ScreenRect {
        let top = primaryHeight - rect.origin.y - rect.size.height
        return ScreenRect(x: Double(rect.origin.x), y: Double(top), width: Double(rect.size.width), height: Double(rect.size.height))
    }

    /// The pointer position in top-left based screen coordinates.
    static func mouseLocation() -> ScreenPoint {
        let location = NSEvent.mouseLocation
        return ScreenPoint(x: Double(location.x), y: Double(primaryHeight() - location.y))
    }

    func displays() -> [DisplayDescriptor] {
        let screens = NSScreen.screens
        let height = DisplayManager.primaryHeight()
        var result = Array<DisplayDescriptor>()
        var usedKeys = Set<String>()
        for (index, screen) in screens.enumerated() {
            var displayID = UInt32(index + 1)
            if let number = screen.deviceDescription[NSDeviceDescriptionKey(rawValue: "NSScreenNumber")] as? NSNumber {
                displayID = number.uint32Value
            }
            // Vendor, model and serial number stay the same when a display is reconnected,
            // unlike the display identifier.
            var key = "\(CGDisplayVendorNumber(displayID))-\(CGDisplayModelNumber(displayID))-\(CGDisplaySerialNumber(displayID))"
            if CGDisplayIsBuiltin(displayID) != 0 {
                key = "builtin-" + key
            }
            var uniqueKey = key
            var suffix = 2
            while usedKeys.contains(uniqueKey) {
                uniqueKey = "\(key)#\(suffix)"
                suffix += 1
            }
            usedKeys.insert(uniqueKey)
            result.append(DisplayDescriptor(id: displayID,
                                            key: uniqueKey,
                                            name: screen.localizedName,
                                            frame: DisplayManager.convert(screen.frame, primaryHeight: height),
                                            visibleFrame: DisplayManager.convert(screen.visibleFrame, primaryHeight: height),
                                            isMain: index == 0))
        }
        return result
    }
}
