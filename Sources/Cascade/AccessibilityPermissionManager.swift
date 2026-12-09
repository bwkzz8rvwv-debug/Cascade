import AppKit
import ApplicationServices
#if canImport(CascadeCore)
import CascadeCore
#endif

/// Checks whether the user has allowed this application to control other applications'
/// windows, and guides them to the setting when they have not.
///
/// macOS offers no notification for the permission being granted or revoked, so the state
/// is re-read on a slow timer: every two seconds while access is missing (the user is
/// probably in System Settings at that moment) and every fifteen seconds once it is there.
final class AccessibilityPermissionManager {
    /// Called on the main thread when access is granted or revoked.
    var onChange: ((Bool) -> Void)?
    private(set) var isTrusted: Bool
    private var timer: Timer?

    init() {
        isTrusted = AXIsProcessTrusted()
    }

    func startMonitoring() {
        scheduleTimer()
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    /// Re-reads the permission immediately (used after an Accessibility call was refused).
    func refresh() {
        let current = AXIsProcessTrusted()
        if current != isTrusted {
            isTrusted = current
            CascadeLog.info(current ? "Accessibility access granted" : "Accessibility access revoked")
            scheduleTimer()
            if let callback = onChange {
                callback(current)
            }
        }
    }

    /// Shows the system dialog that offers to open the Accessibility settings.
    func requestAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Opens Privacy & Security > Accessibility in System Settings.
    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let interval: TimeInterval = isTrusted ? 15 : 2
        let created = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        created.tolerance = interval / 4
        RunLoop.main.add(created, forMode: .common)
        timer = created
    }
}
