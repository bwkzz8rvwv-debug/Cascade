// Stands in for Sources/Cascade/MenuSupport.swift during verification on Linux, where
// Objective-C selectors are not available. Same public shape as the real class.
import AppKit

final class ActionMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    convenience init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.init(title: title, action: nil, keyEquivalent: keyEquivalent)
        self.handler = handler
        self.target = self
    }
}
