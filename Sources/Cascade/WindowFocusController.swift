import AppKit
import ApplicationServices
#if canImport(CascadeCore)
import CascadeCore
#endif

/// Activation of individual windows of other applications.
///
/// Clicking an exposed window edge needs nothing from this class: macOS activates the
/// clicked window by itself. It is used for the keyboard shortcuts and the menu, and for
/// re-stacking windows in the ordering modes that need it.
///
/// Since macOS 14 an application can no longer simply activate another one
/// (`NSRunningApplication.activate` has become a request that is ignored when the caller
/// is not the active application). Three mechanisms are therefore tried in turn.
final class WindowFocusController {
    // Deprecated but still functional Process Manager calls; they bring exactly one window
    // of an application forward. They are looked up at run time so that the application
    // keeps working (through the fallbacks) should a future system remove them.
    private typealias GetProcessFunction = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
    private typealias SetFrontFunction = @convention(c) (UnsafeRawPointer, UInt32) -> Int16

    private static let getProcess: GetProcessFunction? = {
        guard let handle = dlopen(nil, RTLD_LAZY), let symbol = dlsym(handle, "GetProcessForPID") else {
            return nil
        }
        return unsafeBitCast(symbol, to: GetProcessFunction.self)
    }()

    private static let setFront: SetFrontFunction? = {
        guard let handle = dlopen(nil, RTLD_LAZY), let symbol = dlsym(handle, "SetFrontProcessWithOptions") else {
            return nil
        }
        return unsafeBitCast(symbol, to: SetFrontFunction.self)
    }()

    /// Value of kSetFrontProcessFrontWindowOnly.
    private static let frontWindowOnly: UInt32 = 1

    /// Describes which activation mechanisms are available, for the diagnostics report.
    static var capabilities: String {
        let processManager = (getProcess != nil && setFront != nil) ? "available" : "unavailable"
        return "single-window activation through the Process Manager: \(processManager)"
    }

    /// Brings a window to the front of the stacking order without giving it focus.
    func raise(_ window: TrackedWindow) -> AXError {
        return AXQuery.perform(window.element, AXName.raise)
    }

    /// Brings a window to the front and makes its application the active one.
    func focus(_ window: TrackedWindow, of app: TrackedApplication) -> Bool {
        if window.isMinimized {
            if AXQuery.setBool(window.element, AXName.minimized, false).rawValue == AXCode.success {
                window.isMinimized = false
            }
        }
        // The main window is the one that comes forward when the application is activated.
        let mainError = AXQuery.setBool(window.element, AXName.main, true)
        if mainError.rawValue == AXCode.cannotComplete {
            // The application does not answer; further requests would only wait as well.
            CascadeLog.warning("\(app.name) is not responding; could not activate its window")
            return false
        }
        let raised = AXQuery.perform(window.element, AXName.raise).rawValue == AXCode.success

        var activated = WindowFocusController.bringProcessForward(app.pid)
        if !activated {
            // An application may always activate itself, and does so when asked through
            // the Accessibility API. This brings all of its windows forward.
            activated = AXQuery.setBool(app.element, AXName.frontmost, true).rawValue == AXCode.success
        }
        if !activated, let running = NSRunningApplication(processIdentifier: app.pid) {
            activated = running.activate(options: [])
        }
        if !raised && !activated {
            CascadeLog.warning("Could not activate \(app.name) — \(window.title)")
        }
        return raised || activated
    }

    private static func bringProcessForward(_ pid: pid_t) -> Bool {
        guard let getProcess = getProcess, let setFront = setFront else {
            return false
        }
        // A ProcessSerialNumber is two 32-bit integers.
        var serial = Array<UInt32>(repeating: 0, count: 2)
        return serial.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress else {
                return false
            }
            if getProcess(pid, base) != 0 {
                return false
            }
            return setFront(UnsafeRawPointer(base), frontWindowOnly) == 0
        }
    }
}
