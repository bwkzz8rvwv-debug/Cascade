// Verification stub: CoreFoundation, CoreGraphics window-list and Accessibility APIs with
// the signatures the Swift importer gives them on macOS.
import Foundation

// MARK: CoreFoundation (on macOS these come with Foundation)
public typealias CFTypeRef = AnyObject
public typealias CFString = NSString
public typealias CFArray = NSArray
public typealias CFDictionary = NSDictionary
public typealias CFTypeID = UInt
public typealias CFIndex = Int
public func CFGetTypeID(_ cf: CFTypeRef!) -> CFTypeID { return 0 }
public func CFEqual(_ cf1: CFTypeRef!, _ cf2: CFTypeRef!) -> Bool { return cf1 === cf2 }
public final class CFRunLoop {}
public final class CFRunLoopSource {}
public struct CFRunLoopMode: RawRepresentable, Equatable {
    public var rawValue: CFString
    public init(rawValue: CFString) { self.rawValue = rawValue }
    public init(_ rawValue: CFString) { self.rawValue = rawValue }
    public static let defaultMode = CFRunLoopMode("kCFRunLoopDefaultMode")
    public static let commonModes = CFRunLoopMode("kCFRunLoopCommonModes")
}
public func CFRunLoopGetMain() -> CFRunLoop! { return CFRunLoop() }
public func CFRunLoopGetCurrent() -> CFRunLoop! { return CFRunLoop() }
public func CFRunLoopAddSource(_ rl: CFRunLoop!, _ source: CFRunLoopSource!, _ mode: CFRunLoopMode!) {}
public func CFRunLoopRemoveSource(_ rl: CFRunLoop!, _ source: CFRunLoopSource!, _ mode: CFRunLoopMode!) {}

public struct DarwinBoolean: ExpressibleByBooleanLiteral {
    private var value: UInt8
    public init(_ value: Bool) { self.value = value ? 1 : 0 }
    public init(booleanLiteral value: Bool) { self.value = value ? 1 : 0 }
    public var boolValue: Bool { return value != 0 }
}

// MARK: CoreGraphics (window list and displays)
public typealias CGWindowID = UInt32
public typealias CGDirectDisplayID = UInt32
public struct CGWindowListOption: OptionSet {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let optionAll = CGWindowListOption([])
    public static let optionOnScreenOnly = CGWindowListOption(rawValue: 1 << 0)
    public static let optionOnScreenAboveWindow = CGWindowListOption(rawValue: 1 << 1)
    public static let optionOnScreenBelowWindow = CGWindowListOption(rawValue: 1 << 2)
    public static let optionIncludingWindow = CGWindowListOption(rawValue: 1 << 3)
    public static let excludeDesktopElements = CGWindowListOption(rawValue: 1 << 4)
}
public let kCGNullWindowID: CGWindowID = 0
public let kCGWindowNumber: CFString = "kCGWindowNumber"
public let kCGWindowOwnerPID: CFString = "kCGWindowOwnerPID"
public let kCGWindowOwnerName: CFString = "kCGWindowOwnerName"
public let kCGWindowName: CFString = "kCGWindowName"
public let kCGWindowLayer: CFString = "kCGWindowLayer"
public let kCGWindowBounds: CFString = "kCGWindowBounds"
public let kCGWindowAlpha: CFString = "kCGWindowAlpha"
public let kCGWindowIsOnscreen: CFString = "kCGWindowIsOnscreen"
public func CGWindowListCopyWindowInfo(_ option: CGWindowListOption, _ relativeToWindow: CGWindowID) -> CFArray? { return nil }
public func CGMainDisplayID() -> CGDirectDisplayID { return 0 }
public func CGDisplayVendorNumber(_ display: CGDirectDisplayID) -> UInt32 { return 0 }
public func CGDisplayModelNumber(_ display: CGDirectDisplayID) -> UInt32 { return 0 }
public func CGDisplaySerialNumber(_ display: CGDirectDisplayID) -> UInt32 { return 0 }
public func CGDisplayIsBuiltin(_ display: CGDirectDisplayID) -> UInt32 { return 0 }
public func CGDisplayBounds(_ display: CGDirectDisplayID) -> CGRect { return .zero }

// MARK: Accessibility (HIServices)
public final class AXUIElement {}
public final class AXObserver {}
public final class AXValue {}

public enum AXError: Int32 {
    case success = 0
    case failure = -25200
    case illegalArgument = -25201
    case invalidUIElement = -25202
    case invalidUIElementObserver = -25203
    case cannotComplete = -25204
    case attributeUnsupported = -25205
    case actionUnsupported = -25206
    case notificationUnsupported = -25207
    case notImplemented = -25208
    case notificationAlreadyRegistered = -25209
    case notificationNotRegistered = -25210
    case apiDisabled = -25211
    case noValue = -25212
    case parameterizedAttributeUnsupported = -25213
    case notEnoughPrecision = -25214
}

public enum AXValueType: UInt32 {
    case cgPoint = 1
    case cgSize = 2
    case cgRect = 3
    case cfRange = 4
    case axError = 5
    case illegal = 0
}

// On macOS this is a @convention(c) function pointer; class types cannot appear in C
// function types on Linux, so the stub uses an ordinary function type. The application
// passes a global function, which satisfies both.
public typealias AXObserverCallback = (AXObserver, AXUIElement, CFString, UnsafeMutableRawPointer?) -> Void

public func AXIsProcessTrusted() -> Bool { return false }
public func AXIsProcessTrustedWithOptions(_ options: CFDictionary?) -> Bool { return false }
public func AXUIElementGetTypeID() -> CFTypeID { return 1 }
public func AXValueGetTypeID() -> CFTypeID { return 2 }
public func AXUIElementCreateApplication(_ pid: pid_t) -> AXUIElement { return AXUIElement() }
public func AXUIElementCreateSystemWide() -> AXUIElement { return AXUIElement() }
public func AXUIElementCopyAttributeValue(_ element: AXUIElement, _ attribute: CFString, _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError { return .failure }
public func AXUIElementSetAttributeValue(_ element: AXUIElement, _ attribute: CFString, _ value: CFTypeRef) -> AXError { return .failure }
public func AXUIElementIsAttributeSettable(_ element: AXUIElement, _ attribute: CFString, _ settable: UnsafeMutablePointer<DarwinBoolean>) -> AXError { return .failure }
public func AXUIElementPerformAction(_ element: AXUIElement, _ action: CFString) -> AXError { return .failure }
public func AXUIElementGetPid(_ element: AXUIElement, _ pid: UnsafeMutablePointer<pid_t>) -> AXError { return .failure }
public func AXUIElementSetMessagingTimeout(_ element: AXUIElement, _ timeoutInSeconds: Float) -> AXError { return .failure }
public func AXValueCreate(_ theType: AXValueType, _ valuePtr: UnsafeRawPointer) -> AXValue? { return nil }
public func AXValueGetValue(_ value: AXValue, _ theType: AXValueType, _ valuePtr: UnsafeMutableRawPointer) -> Bool { return false }
public func AXObserverCreate(_ application: pid_t, _ callback: AXObserverCallback, _ outObserver: UnsafeMutablePointer<AXObserver?>) -> AXError { return .failure }
public func AXObserverAddNotification(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) -> AXError { return .failure }
public func AXObserverRemoveNotification(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString) -> AXError { return .failure }
public func AXObserverGetRunLoopSource(_ observer: AXObserver) -> CFRunLoopSource { return CFRunLoopSource() }
