import AppKit
import ApplicationServices
#if canImport(CascadeCore)
import CascadeCore
#endif

/// Produces the diagnostics report: what the system allows this application to do, what it
/// knows about every window, and — on request — a live test that nudges each window by one
/// point and puts it back.
///
/// This is the feasibility check of the development roadmap in executable form. It is the
/// first thing to run on a new machine or a new macOS version.
final class DiagnosticsService {
    private let discovery: WindowDiscoveryService
    private let displayManager: DisplayManager
    private let permission: AccessibilityPermissionManager

    init(discovery: WindowDiscoveryService, displayManager: DisplayManager, permission: AccessibilityPermissionManager) {
        self.discovery = discovery
        self.displayManager = displayManager
        self.permission = permission
    }

    func report(organizerState: String, shortcutProblems: [String: String], includeMoveTest: Bool) -> String {
        var lines = Array<String>()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        lines.append("\(AppIdentity.name) \(AppIdentity.version) — diagnostics, \(formatter.string(from: Date()))")
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Bundle: \(AppIdentity.bundleIdentifier) at \(Bundle.main.bundlePath)")
        lines.append("")

        lines.append("== System ==")
        permission.refresh()
        lines.append("Accessibility access: \(permission.isTrusted ? "granted" : "MISSING — nothing can be organized without it")")
        lines.append("Window identifiers: \(AXQuery.canResolveWindowIdentifiers ? "available" : "UNAVAILABLE — windows are matched by frame, stacking order may be unreliable")")
        lines.append("Activation: \(WindowFocusController.capabilities)")
        if let stageManager = UserDefaults(suiteName: "com.apple.WindowManager")?.object(forKey: "GloballyEnabled") as? Bool, stageManager {
            lines.append("Stage Manager: ON — it rearranges windows itself and conflicts with this application; turn it off in System Settings > Desktop & Dock")
        } else {
            lines.append("Stage Manager: off")
        }
        if let spans = UserDefaults(suiteName: "com.apple.spaces")?.object(forKey: "spans-displays") as? Bool, spans {
            lines.append("Displays have separate Spaces: off (windows can span displays)")
        } else {
            lines.append("Displays have separate Spaces: on")
        }
        for display in displayManager.displays() {
            lines.append("Display \(display.id) \"\(display.name)\"\(display.isMain ? " (primary)" : "") frame=\(display.frame) usable=\(display.visibleFrame) key=\(display.key)")
        }
        if !shortcutProblems.isEmpty {
            for (action, problem) in shortcutProblems.sorted(by: { $0.key < $1.key }) {
                lines.append("Shortcut \"\(action)\": \(problem)")
            }
        }
        lines.append("")

        lines.append("== Applications and windows as reported by the system ==")
        if !permission.isTrusted {
            lines.append("(not available without Accessibility access)")
        }
        var onScreen = Dictionary<UInt32, ServerWindow>()
        for entry in WindowServer.onScreenWindows() where onScreen[entry.id] == nil {
            onScreen[entry.id] = entry
        }
        var windowCount = 0
        for app in discovery.sortedApplications {
            var flags = Array<String>()
            flags.append(app.observer == nil ? "NO OBSERVER (changes are only noticed when it becomes active)" : "observed")
            if app.isHidden { flags.append("hidden") }
            if !discovery.isResponsive(app) { flags.append("NOT RESPONDING") }
            lines.append("\(app.name) [\(app.bundleID)] pid \(app.pid): \(app.windows.count) window(s), \(flags.joined(separator: ", "))")
            for window in app.windows {
                windowCount += 1
                var details = Array<String>()
                details.append(window.hasServerID ? "id \(window.id)" : "id \(window.id) (no window-server identifier)")
                details.append(window.subrole.isEmpty ? "no subrole" : window.subrole)
                details.append("\(window.frame)")
                if !window.canMove { details.append("NOT MOVABLE") }
                if !window.canResize { details.append("fixed size") }
                if window.isMinimized { details.append("minimized") }
                if window.isFullscreen { details.append("full screen") }
                if let server = onScreen[window.id] {
                    if server.layer != 0 { details.append("layer \(server.layer)") }
                } else if window.hasServerID {
                    details.append("not on this Space")
                }
                lines.append("  \"\(window.title)\"  \(details.joined(separator: ", "))")
            }
        }
        lines.append("\(discovery.sortedApplications.count) application(s), \(windowCount) window(s)")
        lines.append("")

        if includeMoveTest {
            lines.append("== Move test (each window is moved by one point and put back) ==")
            lines.append(contentsOf: moveTest(onScreen: onScreen))
            lines.append("")
        }

        lines.append("== Organizer ==")
        lines.append(organizerState)
        lines.append("")

        lines.append("== Recent log ==")
        let recent = CascadeLog.recentLines
        lines.append(contentsOf: recent.suffix(80))
        return lines.joined(separator: "\n")
    }

    /// Moves every ordinary on-screen window one point to the right and back again, reading
    /// the position after each step. The windows end up exactly where they were.
    private func moveTest(onScreen: [UInt32: ServerWindow]) -> [String] {
        var lines = Array<String>()
        if !permission.isTrusted {
            lines.append("skipped: no Accessibility access")
            return lines
        }
        var passed = 0
        var failed = 0
        for app in discovery.sortedApplications {
            for window in app.windows {
                if window.isMinimized || window.isFullscreen || app.isHidden {
                    continue
                }
                if window.hasServerID && onScreen[window.id] == nil {
                    continue
                }
                let label = "\(app.name) \"\(window.title)\""
                if !discovery.isResponsive(app) {
                    lines.append("FAILED  \(label): the application is not responding")
                    failed += 1
                    continue
                }
                let started = ProcessInfo.processInfo.systemUptime
                guard let before = AXQuery.frame(of: window.element).value else {
                    lines.append("FAILED  \(label): the frame could not be read")
                    failed += 1
                    continue
                }
                let home = CGPoint(x: CGFloat(before.x), y: CGFloat(before.y))
                let nudged = CGPoint(x: CGFloat(before.x + 1), y: CGFloat(before.y))
                let moveError = AXQuery.setPoint(window.element, AXName.position, nudged)
                let between = AXQuery.frame(of: window.element).value
                let backError = AXQuery.setPoint(window.element, AXName.position, home)
                let after = AXQuery.frame(of: window.element).value
                let milliseconds = Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded())
                discovery.note(moveError, for: app)

                var problems = Array<String>()
                if moveError.rawValue != AXCode.success {
                    problems.append("move rejected (\(AXCode.name(moveError)))")
                } else if let between = between, abs(between.x - (before.x + 1)) > 0.5 {
                    problems.append("did not move (stayed at x=\(Int(between.x)))")
                }
                if backError.rawValue != AXCode.success {
                    problems.append("could not be put back (\(AXCode.name(backError)))")
                } else if let after = after, !after.isClose(to: before, tolerance: 0.5) {
                    problems.append("ended at \(after) instead of \(before)")
                }
                if problems.isEmpty {
                    passed += 1
                    lines.append("ok      \(label)  (\(milliseconds) ms\(window.canResize ? "" : ", fixed size"))")
                } else {
                    failed += 1
                    lines.append("FAILED  \(label): \(problems.joined(separator: "; "))")
                }
            }
        }
        lines.append("\(passed) window(s) passed, \(failed) failed")
        return lines
    }
}
