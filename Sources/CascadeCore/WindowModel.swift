import Foundation

/// Accessibility subroles the organizer distinguishes.
public enum WindowSubrole {
    public static let standard = "AXStandardWindow"
    public static let dialog = "AXDialog"
    public static let systemDialog = "AXSystemDialog"
    public static let floating = "AXFloatingWindow"
    public static let systemFloating = "AXSystemFloatingWindow"
    public static let unknown = "AXUnknown"
}

/// What the platform layer knows about one window of another application.
public struct WindowDescriptor: Equatable {
    public var id: WinID
    public var pid: Int32
    public var bundleID: String
    public var appName: String
    public var title: String
    public var frame: ScreenRect
    public var subrole: String
    public var isMinimized: Bool
    public var isFullscreen: Bool
    /// The window's application is hidden (Command-H).
    public var isAppHidden: Bool
    /// The window is shown on the current Space of some display.
    public var isOnScreen: Bool
    public var canMove: Bool
    public var canResize: Bool
    /// Window-server layer. Ordinary windows are on layer 0.
    public var layer: Int

    public init(id: WinID,
                pid: Int32,
                bundleID: String,
                appName: String,
                title: String,
                frame: ScreenRect,
                subrole: String = WindowSubrole.standard,
                isMinimized: Bool = false,
                isFullscreen: Bool = false,
                isAppHidden: Bool = false,
                isOnScreen: Bool = true,
                canMove: Bool = true,
                canResize: Bool = true,
                layer: Int = 0) {
        self.id = id
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.frame = frame
        self.subrole = subrole
        self.isMinimized = isMinimized
        self.isFullscreen = isFullscreen
        self.isAppHidden = isAppHidden
        self.isOnScreen = isOnScreen
        self.canMove = canMove
        self.canResize = canResize
        self.layer = layer
    }

    /// "Application — Title", or just the application name for untitled windows.
    public var displayName: String {
        if title.isEmpty {
            return appName
        }
        return "\(appName) — \(title)"
    }
}

public struct DisplayDescriptor: Equatable {
    public var id: ScreenID
    /// Identifier that stays the same across reconnects; used to store per-display preferences.
    public var key: String
    public var name: String
    /// The whole display.
    public var frame: ScreenRect
    /// The display without the menu bar and the Dock.
    public var visibleFrame: ScreenRect
    public var isMain: Bool

    public init(id: ScreenID, key: String, name: String, frame: ScreenRect, visibleFrame: ScreenRect, isMain: Bool) {
        self.id = id
        self.key = key
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isMain = isMain
    }
}

/// The state of the desktop at one moment, as reported by the platform layer.
public struct DesktopSnapshot {
    public var displays: [DisplayDescriptor]
    public var windows: [WindowDescriptor]
    /// Identifiers of the ordinary windows currently on screen, frontmost first.
    public var frontToBack: [WinID]
    /// The window that has keyboard focus, if it is one of `windows`.
    public var focusedWindow: WinID?
    public var frontmostPID: Int32?

    public init(displays: [DisplayDescriptor],
                windows: [WindowDescriptor],
                frontToBack: [WinID],
                focusedWindow: WinID?,
                frontmostPID: Int32?) {
        self.displays = displays
        self.windows = windows
        self.frontToBack = frontToBack
        self.focusedWindow = focusedWindow
        self.frontmostPID = frontmostPID
    }
}

/// The result of asking the system to move or resize a window.
public struct FrameApplyOutcome: Equatable {
    /// The frame the window reported after the request, if it could be read.
    public var actual: ScreenRect?
    /// Set when the system rejected the request outright.
    public var error: String?

    public init(actual: ScreenRect?, error: String?) {
        self.actual = actual
        self.error = error
    }
}

/// A unit of deferred work that can be cancelled.
public final class ScheduledTask {
    public private(set) var isCancelled = false

    public init() {}

    public func cancel() {
        isCancelled = true
    }
}

/// Everything the organizer needs from the operating system.
///
/// The macOS implementation talks to the Accessibility API; the tests use a simulated desktop.
public protocol WindowSystemDriver: AnyObject {
    /// Whether the process is currently allowed to control other applications' windows.
    var isTrusted: Bool { get }
    func snapshot() -> DesktopSnapshot
    /// Moves and optionally resizes a window, then reports the frame it ended up with.
    func apply(frame: ScreenRect, to window: WinID, changeSize: Bool) -> FrameApplyOutcome
    /// Brings a window to the front of the stacking order without giving it focus.
    func raise(_ window: WinID) -> Bool
    /// Brings a window to the front and gives it keyboard focus.
    func focus(_ window: WinID) -> Bool
    func isMouseButtonDown() -> Bool
    func mouseLocation() -> ScreenPoint
    /// Monotonic time in seconds.
    func now() -> Double
    func schedule(after delay: Double, _ work: @escaping () -> Void) -> ScheduledTask
}

/// Notifications the platform layer sends to the organizer.
public enum OrganizerEvent: Equatable {
    /// A window appeared, disappeared, was minimized, restored, hidden or shown.
    case windowsChanged
    /// Keyboard focus or the frontmost application changed.
    case focusChanged
    /// A window was moved or resized.
    case frameChanged(WinID)
    /// Displays were connected, disconnected or reconfigured.
    case displaysChanged
    /// The active Space changed.
    case spaceChanged
    /// The Accessibility permission was granted or revoked.
    case permissionChanged
}

/// The part a window currently plays in the layout.
public enum OrganizerRole: String, Equatable {
    /// Not part of the layout (excluded, minimized, on another Space, …).
    case unassigned
    /// The window in the primary workspace of its display.
    case primary
    /// One of the inactive windows in the organizer.
    case stacked
}

/// Why a window is not being organized.
public enum ExclusionReason: String, Equatable {
    case ownApplication
    case excludedApplication
    case dialog
    case floatingWindow
    case nonStandardWindow
    case tooSmall
    case notMovable
    case elevatedLayer
    case newWindowsNotManaged
    case existingWindowsNotManaged
    case displayDisabled
    case repeatedFailures

    public var explanation: String {
        switch self {
        case .ownApplication: return "belongs to this application"
        case .excludedApplication: return "application is on the exclusion list"
        case .dialog: return "dialog window"
        case .floatingWindow: return "floating or utility window"
        case .nonStandardWindow: return "does not report itself as a standard window"
        case .tooSmall: return "too small to be a regular window"
        case .notMovable: return "the application does not allow this window to be moved"
        case .elevatedLayer: return "shown above ordinary windows"
        case .newWindowsNotManaged: return "new windows are not managed (see Settings)"
        case .existingWindowsNotManaged: return "windows that were already open are not managed (see Settings)"
        case .displayDisabled: return "organization is turned off for this display"
        case .repeatedFailures: return "the application kept rejecting or undoing changes"
        }
    }
}

/// Why a window that is otherwise managed is temporarily not part of the layout.
public enum AbsenceReason: String, Equatable {
    case minimized
    case fullscreen
    case applicationHidden
    case notOnScreen
    case coolingDown

    public var explanation: String {
        switch self {
        case .minimized: return "minimized"
        case .fullscreen: return "in native full-screen mode"
        case .applicationHidden: return "application is hidden"
        case .notOnScreen: return "on another Space"
        case .coolingDown: return "paused after repeated conflicts"
        }
    }
}

/// Decides which windows the organizer may touch.
public struct ApplicationExclusionManager {
    /// Windows smaller than this in either direction are treated as popovers or tooltips.
    public static let minimumWidth: Double = 100
    public static let minimumHeight: Double = 60

    public init() {}

    /// Returns nil when the window may be organized, otherwise the reason it must be left alone.
    public func exclusion(for window: WindowDescriptor,
                          settings: AppSettings,
                          ownPID: Int32,
                          existedAtStart: Bool) -> ExclusionReason? {
        if window.pid == ownPID {
            return .ownApplication
        }
        if settings.isExcluded(bundleID: window.bundleID) {
            return .excludedApplication
        }
        if window.layer != 0 {
            return .elevatedLayer
        }
        switch window.subrole {
        case WindowSubrole.standard:
            break
        case WindowSubrole.dialog, WindowSubrole.systemDialog:
            if !settings.manageDialogs {
                return .dialog
            }
        case WindowSubrole.floating, WindowSubrole.systemFloating:
            if !settings.manageFloatingWindows {
                return .floatingWindow
            }
        default:
            if !settings.manageNonStandardWindows {
                return .nonStandardWindow
            }
        }
        if window.frame.width < ApplicationExclusionManager.minimumWidth
            || window.frame.height < ApplicationExclusionManager.minimumHeight {
            return .tooSmall
        }
        if !window.canMove {
            return .notMovable
        }
        if existedAtStart && !settings.manageExistingWindows {
            return .existingWindowsNotManaged
        }
        if !existedAtStart && !settings.manageNewWindows {
            return .newWindowsNotManaged
        }
        return nil
    }

    /// Returns nil when the window can take part in the layout right now.
    public func absence(for window: WindowDescriptor) -> AbsenceReason? {
        if window.isMinimized {
            return .minimized
        }
        if window.isFullscreen {
            return .fullscreen
        }
        if window.isAppHidden {
            return .applicationHidden
        }
        if !window.isOnScreen {
            return .notOnScreen
        }
        return nil
    }
}
