import AppKit

// The application runs as a menu-bar utility: no Dock icon and no main window.
// (LSUIElement in Info.plist says the same; setting the policy here keeps the behaviour
// identical when the executable is started directly during development.)
let application = NSApplication.shared
let applicationDelegate = AppDelegate()
application.delegate = applicationDelegate
_ = application.setActivationPolicy(.accessory)
application.run()
