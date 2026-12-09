// Verification stub: the subset of AppKit the application uses, with the optionality,
// labels and types of the real declarations.
@_exported import Foundation

public struct Selector {}

public struct NSDeviceDescriptionKey: RawRepresentable, Hashable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

open class NSResponder: NSObject {}

open class NSImage: NSObject {
    public init?(systemSymbolName symbolName: String, accessibilityDescription description: String?) { super.init() }
    public init(size: NSSize) { super.init() }
    open var isTemplate: Bool = false
    open var size: NSSize = NSSize(width: 0, height: 0)
}

open class NSSound: NSObject {
    open class func beep() {}
}

open class NSScreen: NSObject {
    open class var screens: [NSScreen] { return [] }
    open class var main: NSScreen? { return nil }
    open var frame: NSRect { return .zero }
    open var visibleFrame: NSRect { return .zero }
    open var deviceDescription: [NSDeviceDescriptionKey: Any] { return [:] }
    open var localizedName: String { return "" }
}

open class NSEvent: NSObject {
    public struct ModifierFlags: OptionSet, Hashable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let capsLock = ModifierFlags(rawValue: 1 << 16)
        public static let shift = ModifierFlags(rawValue: 1 << 17)
        public static let control = ModifierFlags(rawValue: 1 << 18)
        public static let option = ModifierFlags(rawValue: 1 << 19)
        public static let command = ModifierFlags(rawValue: 1 << 20)
        public static let function = ModifierFlags(rawValue: 1 << 23)
        public static let deviceIndependentFlagsMask = ModifierFlags(rawValue: 0xffff0000)
    }
    public struct EventTypeMask: OptionSet {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }
        public static let leftMouseDown = EventTypeMask(rawValue: 1 << 1)
        public static let leftMouseUp = EventTypeMask(rawValue: 1 << 2)
        public static let keyDown = EventTypeMask(rawValue: 1 << 10)
        public static let keyUp = EventTypeMask(rawValue: 1 << 11)
        public static let flagsChanged = EventTypeMask(rawValue: 1 << 12)
    }
    open class var pressedMouseButtons: Int { return 0 }
    open class var mouseLocation: NSPoint { return .zero }
    open class var modifierFlags: NSEvent.ModifierFlags { return [] }
    open var keyCode: UInt16 { return 0 }
    open var modifierFlags: NSEvent.ModifierFlags { return [] }
    open var charactersIgnoringModifiers: String? { return nil }
    open class func addLocalMonitorForEvents(matching mask: NSEvent.EventTypeMask, handler block: @escaping (NSEvent) -> NSEvent?) -> Any? { return nil }
    open class func addGlobalMonitorForEvents(matching mask: NSEvent.EventTypeMask, handler block: @escaping (NSEvent) -> Void) -> Any? { return nil }
    open class func removeMonitor(_ eventMonitor: Any) {}
}

open class NSRunningApplication: NSObject {
    public convenience init?(processIdentifier pid: pid_t) { self.init() }
    open class func runningApplications(withBundleIdentifier bundleIdentifier: String) -> [NSRunningApplication] { return [] }
    open class var current: NSRunningApplication { return NSRunningApplication() }
    open var processIdentifier: pid_t { return 0 }
    open var bundleIdentifier: String? { return nil }
    open var localizedName: String? { return nil }
    open var icon: NSImage? { return nil }
    open var isTerminated: Bool { return false }
    open var isHidden: Bool { return false }
    open var isActive: Bool { return false }
    open var isFinishedLaunching: Bool { return true }
    open var activationPolicy: NSApplication.ActivationPolicy { return .regular }
    @discardableResult open func activate(options: NSApplication.ActivationOptions = []) -> Bool { return false }
    @discardableResult open func hide() -> Bool { return false }
}

open class NSWorkspace: NSObject {
    open class var shared: NSWorkspace { return NSWorkspace() }
    open var notificationCenter: NotificationCenter { return NotificationCenter.default }
    open var runningApplications: [NSRunningApplication] { return [] }
    open var frontmostApplication: NSRunningApplication? { return nil }
    @discardableResult open func open(_ url: URL) -> Bool { return false }
    open func activateFileViewerSelecting(_ fileURLs: [URL]) {}
    public static let didLaunchApplicationNotification = NSNotification.Name("NSWorkspaceDidLaunchApplicationNotification")
    public static let didTerminateApplicationNotification = NSNotification.Name("NSWorkspaceDidTerminateApplicationNotification")
    public static let didActivateApplicationNotification = NSNotification.Name("NSWorkspaceDidActivateApplicationNotification")
    public static let didDeactivateApplicationNotification = NSNotification.Name("NSWorkspaceDidDeactivateApplicationNotification")
    public static let didHideApplicationNotification = NSNotification.Name("NSWorkspaceDidHideApplicationNotification")
    public static let didUnhideApplicationNotification = NSNotification.Name("NSWorkspaceDidUnhideApplicationNotification")
    public static let activeSpaceDidChangeNotification = NSNotification.Name("NSWorkspaceActiveSpaceDidChangeNotification")
    public static let didWakeNotification = NSNotification.Name("NSWorkspaceDidWakeNotification")
    public static let applicationUserInfoKey: String = "NSWorkspaceApplicationKey"
}

public protocol NSApplicationDelegate: NSObjectProtocol {
    func applicationDidFinishLaunching(_ notification: Notification)
    func applicationWillTerminate(_ notification: Notification)
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
}
extension NSApplicationDelegate {
    public func applicationDidFinishLaunching(_ notification: Notification) {}
    public func applicationWillTerminate(_ notification: Notification) {}
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { return true }
}

open class NSApplication: NSResponder {
    public enum ActivationPolicy: Int {
        case regular = 0
        case accessory = 1
        case prohibited = 2
    }
    public struct ActivationOptions: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let activateAllWindows = ActivationOptions(rawValue: 1 << 0)
        public static let activateIgnoringOtherApps = ActivationOptions(rawValue: 1 << 1)
    }
    public struct ModalResponse: RawRepresentable, Hashable {
        public var rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let OK = ModalResponse(rawValue: 1)
        public static let cancel = ModalResponse(rawValue: 0)
        public static let alertFirstButtonReturn = ModalResponse(rawValue: 1000)
        public static let alertSecondButtonReturn = ModalResponse(rawValue: 1001)
        public static let alertThirdButtonReturn = ModalResponse(rawValue: 1002)
    }
    open class var shared: NSApplication { return NSApplication() }
    open weak var delegate: NSApplicationDelegate?
    open var isActive: Bool { return false }
    open func run() {}
    open func terminate(_ sender: Any?) {}
    open func activate(ignoringOtherApps flag: Bool) {}
    @discardableResult open func setActivationPolicy(_ activationPolicy: NSApplication.ActivationPolicy) -> Bool { return true }
    public static let didChangeScreenParametersNotification = NSNotification.Name("NSApplicationDidChangeScreenParametersNotification")
}

public enum NSControl {
    public struct StateValue: RawRepresentable, Hashable {
        public var rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let on = StateValue(rawValue: 1)
        public static let off = StateValue(rawValue: 0)
        public static let mixed = StateValue(rawValue: -1)
    }
}

public protocol NSMenuDelegate: NSObjectProtocol {
    func menuNeedsUpdate(_ menu: NSMenu)
}
extension NSMenuDelegate {
    public func menuNeedsUpdate(_ menu: NSMenu) {}
}

open class NSMenu: NSObject {
    public override init() { super.init() }
    public init(title: String) { super.init() }
    open weak var delegate: NSMenuDelegate?
    open var autoenablesItems: Bool = true
    open var items: [NSMenuItem] = []
    open func addItem(_ newItem: NSMenuItem) {}
    open func removeAllItems() {}
}

open class NSMenuItem: NSObject {
    public init(title string: String, action selector: Selector?, keyEquivalent charCode: String) { super.init() }
    open class func separator() -> NSMenuItem { return NSMenuItem(title: "", action: nil, keyEquivalent: "") }
    open var title: String = ""
    open var isEnabled: Bool = true
    open var state: NSControl.StateValue = .off
    open var image: NSImage?
    open var submenu: NSMenu?
    open weak var target: AnyObject?
    open var action: Selector?
    open var toolTip: String?
}

open class NSStatusBarButton: NSObject {
    open var image: NSImage?
    open var title: String = ""
    open var toolTip: String?
}

open class NSStatusItem: NSObject {
    public static let variableLength: CGFloat = -1
    public static let squareLength: CGFloat = -2
    open var button: NSStatusBarButton? { return nil }
    open var menu: NSMenu?
    open var isVisible: Bool = true
}

open class NSStatusBar: NSObject {
    open class var system: NSStatusBar { return NSStatusBar() }
    open func statusItem(withLength length: CGFloat) -> NSStatusItem { return NSStatusItem() }
    open func removeStatusItem(_ item: NSStatusItem) {}
}

open class NSViewController: NSResponder {}

public protocol NSWindowDelegate: NSObjectProtocol {
    func windowWillClose(_ notification: Notification)
}
extension NSWindowDelegate {
    public func windowWillClose(_ notification: Notification) {}
}

open class NSWindow: NSResponder {
    public struct StyleMask: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let borderless = StyleMask([])
        public static let titled = StyleMask(rawValue: 1 << 0)
        public static let closable = StyleMask(rawValue: 1 << 1)
        public static let miniaturizable = StyleMask(rawValue: 1 << 2)
        public static let resizable = StyleMask(rawValue: 1 << 3)
    }
    public convenience init(contentViewController: NSViewController) { self.init() }
    open var title: String = ""
    open var styleMask: NSWindow.StyleMask = []
    open var isReleasedWhenClosed: Bool = true
    open weak var delegate: NSWindowDelegate?
    open var contentMinSize: NSSize = NSSize(width: 0, height: 0)
    open var isVisible: Bool { return false }
    open func setContentSize(_ size: NSSize) {}
    open func center() {}
    open func makeKeyAndOrderFront(_ sender: Any?) {}
    open func close() {}
}

open class NSAlert: NSObject {
    public override init() { super.init() }
    open var messageText: String = ""
    open var informativeText: String = ""
    @discardableResult open func addButton(withTitle title: String) -> NSObject { return NSObject() }
    open func runModal() -> NSApplication.ModalResponse { return .alertFirstButtonReturn }
}

open class NSPasteboard: NSObject {
    public struct PasteboardType: RawRepresentable, Hashable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let string = PasteboardType("public.utf8-plain-text")
    }
    open class var general: NSPasteboard { return NSPasteboard() }
    @discardableResult open func clearContents() -> Int { return 0 }
    @discardableResult open func setString(_ string: String, forType dataType: NSPasteboard.PasteboardType) -> Bool { return true }
}
