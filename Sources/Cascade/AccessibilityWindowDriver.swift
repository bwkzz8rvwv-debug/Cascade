import AppKit
import ApplicationServices
#if canImport(CascadeCore)
import CascadeCore
#endif

/// The macOS implementation of `WindowSystemDriver`: everything the organizer asks of the
/// system goes through here.
///
/// Positions and sizes are changed through the Accessibility API, which is the only public
/// way to control another application's windows. Every request is read back afterwards, so
/// the organizer always works with what the window really did rather than with what was
/// asked for.
final class AccessibilityWindowDriver: WindowSystemDriver {
    private let discovery: WindowDiscoveryService
    private let displayManager: DisplayManager
    private let permission: AccessibilityPermissionManager
    private let focusController = WindowFocusController()

    init(discovery: WindowDiscoveryService, displayManager: DisplayManager, permission: AccessibilityPermissionManager) {
        self.discovery = discovery
        self.displayManager = displayManager
        self.permission = permission
    }

    // MARK: - WindowSystemDriver

    var isTrusted: Bool {
        return permission.isTrusted
    }

    func snapshot() -> DesktopSnapshot {
        let displays = displayManager.displays()
        let serverWindows = WindowServer.onScreenWindows()
        var bounds = Dictionary<UInt32, ScreenRect>()
        var layers = Dictionary<UInt32, Int>()
        var serverOrder = Array<UInt32>()
        for entry in serverWindows {
            if bounds[entry.id] == nil {
                bounds[entry.id] = entry.bounds
                layers[entry.id] = entry.layer
                serverOrder.append(entry.id)
            }
        }

        var focusedID: WinID?
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let pid = frontmostPID, let app = discovery.applications[pid] {
            if let window = discovery.focusedWindow(of: app) {
                focusedID = window.id
                // The focused window is the one most likely to have just entered or left
                // full-screen mode.
                window.needsStateRefresh = true
            }
        }

        var descriptors = Array<WindowDescriptor>()
        var tracked = Set<WinID>()
        for app in discovery.sortedApplications {
            for window in app.windows {
                if window.needsStateRefresh {
                    discovery.refreshState(of: window, app: app)
                }
                var isOnScreen = false
                var layer = 0
                if window.hasServerID {
                    if let current = bounds[window.id] {
                        isOnScreen = true
                        layer = layers[window.id] ?? 0
                        var changed = true
                        if let seen = window.serverBounds, seen.isClose(to: current, tolerance: 0.5) {
                            changed = false
                        }
                        if changed {
                            // The window has moved or been resized since its frame was
                            // last read. The Accessibility frame is the authoritative
                            // one: it is what requests and their results are expressed in.
                            var frame = current
                            if discovery.isResponsive(app) {
                                let measured = AXQuery.frame(of: window.element)
                                discovery.note(measured.error, for: app)
                                if let exact = measured.value {
                                    frame = exact
                                }
                            }
                            window.frame = frame
                            window.serverBounds = current
                        }
                    }
                } else {
                    // No window-server identifier: assume the window is visible unless told otherwise.
                    isOnScreen = !window.isMinimized && !app.isHidden
                }
                tracked.insert(window.id)
                descriptors.append(WindowDescriptor(id: window.id,
                                                    pid: app.pid,
                                                    bundleID: app.bundleID,
                                                    appName: app.name,
                                                    title: window.title,
                                                    frame: window.frame,
                                                    subrole: window.subrole,
                                                    isMinimized: window.isMinimized,
                                                    isFullscreen: window.isFullscreen,
                                                    isAppHidden: app.isHidden,
                                                    isOnScreen: isOnScreen,
                                                    canMove: window.canMove,
                                                    canResize: window.canResize,
                                                    layer: layer))
            }
        }

        var frontToBack = Array<WinID>()
        for id in serverOrder where tracked.contains(id) && layers[id] == 0 {
            frontToBack.append(id)
        }
        return DesktopSnapshot(displays: displays,
                               windows: descriptors,
                               frontToBack: frontToBack,
                               focusedWindow: focusedID,
                               frontmostPID: frontmostPID)
    }

    func apply(frame: ScreenRect, to window: WinID, changeSize: Bool) -> FrameApplyOutcome {
        guard let target = discovery.lookup(window) else {
            return FrameApplyOutcome(actual: nil, error: "the window no longer exists")
        }
        let app = target.application
        let tracked = target.window
        if !discovery.isResponsive(app) {
            return FrameApplyOutcome(actual: tracked.frame, error: "\(app.name) is not responding")
        }

        // Assistive software can switch an application into "enhanced user interface"
        // mode, in which several applications animate every frame change. Switch it off
        // for the duration of the request, as other window managers do.
        var restoreEnhancedInterface = false
        let enhanced = AXQuery.copy(app.element, AXName.enhancedUserInterface)
        if enhanced.error.rawValue == AXCode.cannotComplete {
            // The application does not answer; do not queue up more requests behind this one.
            discovery.note(enhanced.error, for: app)
            return FrameApplyOutcome(actual: tracked.frame, error: "\(app.name) is not responding")
        }
        if let flag = enhanced.value as? NSNumber, flag.boolValue {
            if AXQuery.setBool(app.element, AXName.enhancedUserInterface, false).rawValue == AXCode.success {
                restoreEnhancedInterface = true
            }
        }

        let origin = CGPoint(x: CGFloat(frame.x), y: CGFloat(frame.y))
        let extent = CGSize(width: CGFloat(frame.width), height: CGFloat(frame.height))
        var positionError: AXError
        if changeSize {
            // Size, position, size: the first resize makes room for the move, the second
            // one applies limits that depend on the display the window has arrived on.
            let sizeError = AXQuery.setSize(tracked.element, AXName.size, extent)
            if sizeError.rawValue == AXCode.cannotComplete {
                discovery.note(sizeError, for: app)
                return FrameApplyOutcome(actual: tracked.frame, error: "\(app.name) is not responding")
            }
            positionError = AXQuery.setPoint(tracked.element, AXName.position, origin)
            _ = AXQuery.setSize(tracked.element, AXName.size, extent)
        } else {
            positionError = AXQuery.setPoint(tracked.element, AXName.position, origin)
        }
        if positionError.rawValue == AXCode.cannotComplete {
            discovery.note(positionError, for: app)
            return FrameApplyOutcome(actual: tracked.frame, error: "\(app.name) is not responding")
        }

        var measured = AXQuery.frame(of: tracked.element)
        if positionError.rawValue == AXCode.success, let first = measured.value,
           !first.hasSameOrigin(as: frame, tolerance: 2.0) {
            // A few applications only honour a move on the second attempt after a resize.
            positionError = AXQuery.setPoint(tracked.element, AXName.position, origin)
            measured = AXQuery.frame(of: tracked.element)
        }

        if restoreEnhancedInterface {
            _ = AXQuery.setBool(app.element, AXName.enhancedUserInterface, true)
        }

        discovery.note(positionError, for: app)
        discovery.note(measured.error, for: app)
        if let actual = measured.value {
            tracked.frame = actual
        }

        var message: String?
        if positionError.rawValue != AXCode.success {
            message = "\(app.name) rejected the move: \(AXCode.name(positionError))"
        } else if measured.value == nil {
            message = "the result could not be verified: \(AXCode.name(measured.error))"
        }
        return FrameApplyOutcome(actual: measured.value, error: message)
    }

    func raise(_ window: WinID) -> Bool {
        guard let target = discovery.lookup(window), discovery.isResponsive(target.application) else {
            return false
        }
        let error = focusController.raise(target.window)
        discovery.note(error, for: target.application)
        return error.rawValue == AXCode.success
    }

    func focus(_ window: WinID) -> Bool {
        guard let target = discovery.lookup(window), discovery.isResponsive(target.application) else {
            return false
        }
        return focusController.focus(target.window, of: target.application)
    }

    func isMouseButtonDown() -> Bool {
        return NSEvent.pressedMouseButtons != 0
    }

    func mouseLocation() -> ScreenPoint {
        return DisplayManager.mouseLocation()
    }

    func now() -> Double {
        return ProcessInfo.processInfo.systemUptime
    }

    func schedule(after delay: Double, _ work: @escaping () -> Void) -> ScheduledTask {
        let task = ScheduledTask()
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
            if !task.isCancelled {
                work()
            }
        }
        return task
    }
}
