import AppKit
import SwiftUI
#if canImport(CascadeCore)
import CascadeCore
#endif

/// Hosts the SwiftUI settings interface in an ordinary window.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private var window: NSWindow?

    init(model: SettingsModel) {
        self.model = model
        super.init()
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model))
            let created = NSWindow(contentViewController: hosting)
            created.title = "\(AppIdentity.name) Settings"
            created.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            created.isReleasedWhenClosed = false
            created.delegate = self
            created.setContentSize(NSSize(width: 660, height: 600))
            created.contentMinSize = NSSize(width: 600, height: 460)
            created.center()
            window = created
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let window = window {
            window.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        model.cancelRecording()
    }
}
