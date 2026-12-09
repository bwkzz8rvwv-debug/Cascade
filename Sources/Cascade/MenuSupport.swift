import AppKit

/// A menu item that runs a closure when it is chosen.
///
/// This is the only place in the application that needs Objective-C selectors.
final class ActionMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    convenience init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(ActionMenuItem.runHandler(_:)), keyEquivalent: keyEquivalent)
        self.handler = handler
        self.target = self
    }

    @objc private func runHandler(_ sender: Any?) {
        if let handler = handler {
            handler()
        }
    }
}
