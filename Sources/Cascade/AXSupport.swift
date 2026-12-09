import AppKit
import ApplicationServices
#if canImport(CascadeCore)
import CascadeCore
#endif

/// Names used with the Accessibility API. They are spelled out here (rather than taken from
/// the system headers) because several of them — "AXFullScreen", "AXEnhancedUserInterface" —
/// have no public constant.
enum AXName {
    // Attributes
    static let role = "AXRole"
    static let subrole = "AXSubrole"
    static let title = "AXTitle"
    static let position = "AXPosition"
    static let size = "AXSize"
    static let windows = "AXWindows"
    static let focusedWindow = "AXFocusedWindow"
    static let minimized = "AXMinimized"
    static let fullScreen = "AXFullScreen"
    static let main = "AXMain"
    static let frontmost = "AXFrontmost"
    static let hidden = "AXHidden"
    static let enhancedUserInterface = "AXEnhancedUserInterface"

    // Values
    static let windowRole = "AXWindow"

    // Actions
    static let raise = "AXRaise"

    // Notifications
    static let windowCreated = "AXWindowCreated"
    static let focusedWindowChanged = "AXFocusedWindowChanged"
    static let mainWindowChanged = "AXMainWindowChanged"
    static let windowMoved = "AXWindowMoved"
    static let windowResized = "AXWindowResized"
    static let windowMiniaturized = "AXWindowMiniaturized"
    static let windowDeminiaturized = "AXWindowDeminiaturized"
    static let elementDestroyed = "AXUIElementDestroyed"
    static let titleChanged = "AXTitleChanged"
    static let applicationActivated = "AXApplicationActivated"
    static let applicationDeactivated = "AXApplicationDeactivated"
    static let applicationHidden = "AXApplicationHidden"
    static let applicationShown = "AXApplicationShown"
}

/// Raw values of the Accessibility error codes this application reacts to.
enum AXCode {
    static let success: Int32 = 0
    static let failure: Int32 = -25200
    static let invalidElement: Int32 = -25202
    static let cannotComplete: Int32 = -25204
    static let apiDisabled: Int32 = -25211

    static func name(_ error: AXError) -> String {
        switch error.rawValue {
        case 0: return "success"
        case -25200: return "failure"
        case -25201: return "illegal argument"
        case -25202: return "invalid element (the window no longer exists)"
        case -25203: return "invalid observer"
        case -25204: return "cannot complete (the application did not answer)"
        case -25205: return "attribute unsupported"
        case -25206: return "action unsupported"
        case -25207: return "notification unsupported"
        case -25208: return "not implemented"
        case -25209: return "notification already registered"
        case -25210: return "notification not registered"
        case -25211: return "Accessibility access is disabled"
        case -25212: return "no value"
        case -25213: return "parameterized attribute unsupported"
        case -25214: return "not enough precision"
        default: return "error \(error.rawValue)"
        }
    }
}

/// Thin, typed wrappers around the C Accessibility functions.
enum AXQuery {
    /// Reads an attribute. The error is returned alongside the value so that callers can
    /// tell "no such attribute" from "the application is not answering".
    static func copy(_ element: AXUIElement, _ attribute: String) -> (value: AnyObject?, error: AXError) {
        var result: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &result)
        return (result, error)
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        return copy(element, attribute).value as? String
    }

    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        if let number = copy(element, attribute).value as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    static func point(_ element: AXUIElement, _ attribute: String) -> (value: CGPoint?, error: AXError) {
        let result = copy(element, attribute)
        guard let raw = result.value, CFGetTypeID(raw) == AXValueGetTypeID() else {
            return (nil, result.error)
        }
        let boxed = raw as! AXValue
        var point = CGPoint.zero
        if AXValueGetValue(boxed, .cgPoint, &point) {
            return (point, result.error)
        }
        return (nil, result.error)
    }

    static func size(_ element: AXUIElement, _ attribute: String) -> (value: CGSize?, error: AXError) {
        let result = copy(element, attribute)
        guard let raw = result.value, CFGetTypeID(raw) == AXValueGetTypeID() else {
            return (nil, result.error)
        }
        let boxed = raw as! AXValue
        var size = CGSize.zero
        if AXValueGetValue(boxed, .cgSize, &size) {
            return (size, result.error)
        }
        return (nil, result.error)
    }

    /// The frame of a window in screen coordinates (top-left origin), if it can be read.
    static func frame(of window: AXUIElement) -> (value: ScreenRect?, error: AXError) {
        let position = point(window, AXName.position)
        guard let origin = position.value else {
            return (nil, position.error)
        }
        let extent = size(window, AXName.size)
        guard let dimensions = extent.value else {
            return (nil, extent.error)
        }
        let rect = ScreenRect(x: Double(origin.x), y: Double(origin.y), width: Double(dimensions.width), height: Double(dimensions.height))
        return (rect, extent.error)
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let raw = copy(element, attribute).value, CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        let found = raw as! AXUIElement
        return found
    }

    static func elements(_ element: AXUIElement, _ attribute: String) -> (value: [AXUIElement], error: AXError) {
        let result = copy(element, attribute)
        var list = Array<AXUIElement>()
        if let items = result.value as? [AnyObject] {
            for item in items where CFGetTypeID(item) == AXUIElementGetTypeID() {
                list.append(item as! AXUIElement)
            }
        }
        return (list, result.error)
    }

    static func setPoint(_ element: AXUIElement, _ attribute: String, _ point: CGPoint) -> AXError {
        var value = point
        guard let boxed = AXValueCreate(.cgPoint, &value) else {
            return .failure
        }
        return AXUIElementSetAttributeValue(element, attribute as CFString, boxed)
    }

    static func setSize(_ element: AXUIElement, _ attribute: String, _ size: CGSize) -> AXError {
        var value = size
        guard let boxed = AXValueCreate(.cgSize, &value) else {
            return .failure
        }
        return AXUIElementSetAttributeValue(element, attribute as CFString, boxed)
    }

    static func setBool(_ element: AXUIElement, _ attribute: String, _ flag: Bool) -> AXError {
        return AXUIElementSetAttributeValue(element, attribute as CFString, NSNumber(value: flag))
    }

    static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        let error = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return error.rawValue == AXCode.success && settable.boolValue
    }

    static func perform(_ element: AXUIElement, _ action: String) -> AXError {
        return AXUIElementPerformAction(element, action as CFString)
    }

    static func pid(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid).rawValue == AXCode.success {
            return pid
        }
        return nil
    }

    static func isSame(_ lhs: AXUIElement, _ rhs: AXUIElement) -> Bool {
        return CFEqual(lhs, rhs)
    }

    // MARK: Window identifiers

    // `_AXUIElementGetWindow` maps an Accessibility window to its window-server identifier.
    // It is not part of the public headers, but there is no public equivalent and every
    // window manager on macOS depends on it. It is looked up at run time; if a future
    // system removes it the application falls back to matching windows by their frames.
    private typealias GetWindowFunction = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<UInt32>) -> Int32

    private static let getWindowFunction: GetWindowFunction? = {
        guard let handle = dlopen(nil, RTLD_LAZY), let symbol = dlsym(handle, "_AXUIElementGetWindow") else {
            return nil
        }
        return unsafeBitCast(symbol, to: GetWindowFunction.self)
    }()

    static var canResolveWindowIdentifiers: Bool {
        return getWindowFunction != nil
    }

    static func windowIdentifier(of window: AXUIElement) -> UInt32? {
        guard let function = getWindowFunction else {
            return nil
        }
        var identifier: UInt32 = 0
        let pointer = UnsafeRawPointer(Unmanaged.passUnretained(window).toOpaque())
        let status = function(pointer, &identifier)
        if status == 0 && identifier != 0 {
            return identifier
        }
        return nil
    }
}

/// One entry of the window server's list of on-screen windows.
struct ServerWindow {
    var id: UInt32
    var pid: pid_t
    var layer: Int
    var bounds: ScreenRect
    var alpha: Double
}

/// Access to the window server's own view of the desktop. This needs no permission; it
/// provides the stacking order and the current bounds of every window in a single call.
enum WindowServer {
    /// Every window on the current Space of every display, frontmost first.
    static func onScreenWindows() -> [ServerWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, CGWindowID(0)) else {
            return Array<ServerWindow>()
        }
        guard let entries = raw as? [[String: Any]] else {
            return Array<ServerWindow>()
        }
        var result = Array<ServerWindow>()
        result.reserveCapacity(entries.count)
        for entry in entries {
            guard let number = entry[kCGWindowNumber as String] as? NSNumber,
                  let owner = entry[kCGWindowOwnerPID as String] as? NSNumber,
                  let box = entry[kCGWindowBounds as String] as? [String: Any] else {
                continue
            }
            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            let x = (box["X"] as? NSNumber)?.doubleValue ?? 0
            let y = (box["Y"] as? NSNumber)?.doubleValue ?? 0
            let width = (box["Width"] as? NSNumber)?.doubleValue ?? 0
            let height = (box["Height"] as? NSNumber)?.doubleValue ?? 0
            result.append(ServerWindow(id: number.uint32Value,
                                       pid: owner.int32Value,
                                       layer: layer,
                                       bounds: ScreenRect(x: x, y: y, width: width, height: height),
                                       alpha: alpha))
        }
        return result
    }
}
