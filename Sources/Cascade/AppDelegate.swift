import AppKit
import ApplicationServices
#if canImport(CascadeCore)
import CascadeCore
#endif

/// Application lifecycle: creates the components, connects them and handles commands.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger: FileLogger
    private let model: SettingsModel
    private let permission: AccessibilityPermissionManager
    private let displayManager: DisplayManager
    private let discovery: WindowDiscoveryService
    private let driver: AccessibilityWindowDriver
    private let controller: OrganizerController
    private let miniMap = StripOverview()
    private lazy var stripInput = StripInput(controller)
    private let shortcuts: KeyboardShortcutManager
    private let borders = WindowBorders()
    private let diagnostics: DiagnosticsService
    // The two interface controllers are created on first use, after launch.
    private lazy var menuController = StatusMenuController(model: model)
    private lazy var settingsWindow = SettingsWindowController(model: model)
    private var signalSources = Array<DispatchSourceSignal>()
    private var isTerminating = false

    override init() {
        let fileLogger = FileLogger()
        CascadeLog.minimumLevel = ProcessInfo.processInfo.arguments.contains("--verbose") ? .debug : .info
        CascadeLog.sink = { level, message in
            fileLogger.write(level: level, message: message)
        }

        let settings = SettingsStorage.load()
        let settingsModel = SettingsModel(settings: settings)
        let permissionManager = AccessibilityPermissionManager()
        let displays = DisplayManager()
        let discoveryService = WindowDiscoveryService()
        let windowDriver = AccessibilityWindowDriver(discovery: discoveryService, displayManager: displays, permission: permissionManager)

        logger = fileLogger
        model = settingsModel
        permission = permissionManager
        displayManager = displays
        discovery = discoveryService
        driver = windowDriver
        controller = OrganizerController(driver: windowDriver,
                                         settings: settings,
                                         ownPID: ProcessInfo.processInfo.processIdentifier,
                                         store: FileWindowStateStore())
        shortcuts = KeyboardShortcutManager()
        diagnostics = DiagnosticsService(discovery: discoveryService, displayManager: displays, permission: permissionManager)
        super.init()
    }

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        CascadeLog.info("\(AppIdentity.name) \(AppIdentity.version) starting on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        if anotherInstanceIsRunning() {
            CascadeLog.info("Another copy is already running; quitting this one")
            isTerminating = true
            NSApplication.shared.terminate(nil)
            return
        }
        connect()
        installSignalHandlers()
        menuController.setVisible(model.settings.showMenuBarIcon)
        shortcuts.apply(model.settings)
        model.shortcutProblems = shortcuts.problems
        permission.startMonitoring()
        displayManager.startObserving()

        if permission.isTrusted {
            startOrganizing()
        } else {
            CascadeLog.info("Waiting for Accessibility access")
            controller.start()
            permission.requestAccess()
        }
        publishState()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if isTerminating {
            return
        }
        isTerminating = true
        CascadeLog.info("Quitting")
        model.cancelRecording()
        shortcuts.suspend()
        stripInput.setEnabled(false)
        controller.stop(restoreWindows: model.settings.restoreLayoutOnQuit)
        borders.update(windows: [], focusedWindow: nil, discovery: discovery)
        discovery.stop()
        permission.stopMonitoring()
        displayManager.stopObserving()
    }

    /// Opening the application again (from Finder or Spotlight) shows the settings. This is
    /// also the way back in when the menu-bar icon has been hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return true
    }

    // MARK: - Wiring

    private func connect() {
        model.canStrip = { [weak self] action,id in self?.controller.canPerform(action,on:id) ?? false }
        controller.sessionIdentity = { w in
            guard !w.title.isEmpty, !w.bundleID.isEmpty, let launch = NSRunningApplication(processIdentifier:w.pid)?.launchDate else { return nil }
            return "\(w.bundleID)|\(w.pid)|\(launch.timeIntervalSince1970)|\(w.id)|\(w.title)"
        }
        controller.saveStripSession = { UserDefaults.standard.set($0,forKey:"strip.session.v1") }
        controller.loadStripSession = { UserDefaults.standard.data(forKey:"strip.session.v1") }
        controller.onStripOverview = { [weak self] display,columns,viewport,_,index in
            self?.miniMap.show(display:display,columns:columns,viewport:viewport,focus:index)
        }
        controller.allowsMotion = { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        controller.onFramesChanged = { [weak self] in self?.updateBorders() }
        discovery.onEvent = { [weak self] event in
            guard let self else { return }
            if case .focusChanged = event, self.model.settings.iconBorders, self.permission.isTrusted {
                self.driver.refreshFocusedWindow(for: NSWorkspace.shared.frontmostApplication?.processIdentifier)
                self.updateBorders()
            }
            self.controller.handle(event)
        }
        discovery.onAccessDenied = { [weak self] in
            self?.permission.refresh()
        }
        displayManager.onChange = { [weak self] in
            self?.controller.handle(.displaysChanged)
        }
        permission.onChange = { [weak self] trusted in
            guard let delegate = self else { return }
            if trusted {
                delegate.startOrganizing()
            }
            delegate.controller.handle(.permissionChanged)
            delegate.publishState()
        }
        controller.onChange = { [weak self] in
            self?.publishState()
        }
        model.onSettingsChanged = { [weak self] settings in
            guard let delegate = self else { return }
            delegate.controller.settings = settings
            delegate.shortcuts.apply(settings)
            delegate.model.shortcutProblems = delegate.shortcuts.problems
            delegate.menuController.setVisible(settings.showMenuBarIcon)
        }
        model.onCommand = { [weak self] command in
            self?.handleCommand(command)
        }
        model.onRecordingChanged = { [weak self] recording in
            guard let delegate = self else { return }
            if recording {
                delegate.shortcuts.suspend()
            } else {
                delegate.shortcuts.resume()
                delegate.model.shortcutProblems = delegate.shortcuts.problems
            }
        }
        shortcuts.onAction = { [weak self] action in
            self?.handleShortcut(action)
        }
        shortcuts.onStrip = { [weak self] action in
            guard let self, let display = self.controller.stripTarget else { return }
            self.controller.stripAction(action,display:display)
        }
        shortcuts.onNumber = { [weak self] number in
            self?.controller.activateStackPosition(number)
        }
    }

    /// Called once Accessibility access is available.
    private func startOrganizing() {
        // The very first time, say what is about to happen before any window moves.
        if showWelcomeIfNeeded() {
            controller.setPaused(true)
        }
        if discovery.isRunning {
            // Access was withdrawn and has been granted again: everything may have changed.
            discovery.rescanAll()
        } else {
            discovery.start()
        }
        controller.start()
        controller.handle(.windowsChanged)
    }

    /// Copies the organizer's state into the model the interface observes.
    private func updateBorders() {
        let enabled = model.settings.iconBorders && controller.status.isActive && permission.isTrusted
        borders.update(windows: enabled ? controller.state.allWindows : [], focusedWindow: driver.focusedWindowID, discovery: discovery)
    }

    private func publishState() {
        updateBorders()
        let status = controller.status
        if model.status != status {
            model.status = status
        }
        let windows = controller.windowSummaries()
        if model.windows != windows {
            model.windows = windows
        }
        let displays = controller.knownDisplays.isEmpty ? displayManager.displays() : controller.knownDisplays
        if model.displays != displays {
            model.displays = displays
        }
        stripInput.setEnabled(status.isActive && permission.isTrusted && displays.contains { model.settings.mode($0.key) == .strip && model.settings.isDisplayEnabled($0.key) })
        if !status.isActive || !model.settings.strip.miniMap { miniMap.hide() }
        model.stripTarget = controller.stripTarget
        shortcuts.setStripContext(controller.stripTarget != nil)
        model.shortcutProblems = shortcuts.problems
        menuController.refreshIcon()
    }

    // MARK: - Commands

    private func handleShortcut(_ action: ShortcutAction) {
        CascadeLog.debug("Shortcut: \(action.rawValue)")
        switch action {
        case .nextWindow:
            controller.activateNext()
        case .previousWindow:
            controller.activatePrevious()
        case .toggleFocusMode:
            model.settings.focusModeEnabled.toggle()
        case .togglePause:
            controller.togglePause()
        case .reorganize:
            controller.reorganizeNow()
        case .toggleOrganizer:
            controller.toggleOrganizerVisibility()
        case .emergencyRestore:
            controller.restoreOriginalLayout(andPause: true)
        }
    }

    private func handleCommand(_ command: SettingsCommand) {
        switch command {
        case .strip(let action,let display,let width): controller.stripAction(action,display:display,width:width)
        case .togglePause:
            controller.togglePause()
        case .pauseForMinutes(let minutes):
            controller.pause(forSeconds: Double(minutes) * 60)
        case .reorganize:
            controller.reorganizeNow()
        case .restoreLayout:
            controller.restoreOriginalLayout(andPause: true)
        case .toggleOrganizer:
            controller.toggleOrganizerVisibility()
        case .requestPermission:
            showPermissionGuide()
        case .openPermissionSettings:
            permission.openSystemSettings()
        case .runDiagnostics(let moveTest):
            runDiagnostics(moveTest: moveTest)
        case .copyDiagnostics:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(model.diagnosticsReport, forType: .string)
        case .revealLog:
            NSWorkspace.shared.activateFileViewerSelecting([logger.fileURL])
        case .activateWindow(let id):
            controller.activate(id)
        case .moveWindow(let id, let delta):
            controller.moveInManualOrder(id, by: delta)
        case .showSettings:
            settingsWindow.show()
        case .quit:
            NSApplication.shared.terminate(nil)
        }
    }

    private func runDiagnostics(moveTest: Bool) {
        // The organizer must not react to the test's own window movements.
        let wasPaused = controller.isPaused
        if moveTest && !wasPaused {
            controller.setPaused(true)
        }
        if permission.isTrusted {
            discovery.rescanAll()
        }
        model.diagnosticsReport = diagnostics.report(organizerState: controller.stateReport(),
                                                     shortcutProblems: shortcuts.problems,
                                                     includeMoveTest: moveTest)
        model.diagnosticsReport += "\nStrip scroll event tap: " + (stripInput.available ? "active" : "inactive")
        if moveTest && !wasPaused {
            controller.setPaused(false)
        }
    }

    // MARK: - Dialogs

    /// Explains the first arrangement before it happens. Returns true when the user chose
    /// to start paused.
    private func showWelcomeIfNeeded() -> Bool {
        if SettingsStorage.welcomeShown {
            return false
        }
        SettingsStorage.welcomeShown = true
        let restore = model.settings.combo(for: .emergencyRestore)?.displayString ?? "the menu-bar icon"
        let alert = NSAlert()
        alert.messageText = "\(AppIdentity.name) is about to arrange your windows"
        alert.informativeText = "The window you are working in fills the screen. Every other window is tucked behind it with one edge showing — click an edge to switch to that window.\n\nNothing is closed or minimized, and every window gets its own size and position back when you quit \(AppIdentity.name) or choose “Restore Original Layout” from its menu-bar icon (\(restore))."
        alert.addButton(withTitle: "Arrange My Windows")
        alert.addButton(withTitle: "Start Paused")
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func showPermissionGuide() {
        permission.refresh()
        if permission.isTrusted {
            return
        }
        let alert = NSAlert()
        alert.messageText = "\(AppIdentity.name) needs Accessibility access"
        alert.informativeText = "macOS only lets an application move other applications' windows when you allow it under System Settings › Privacy & Security › Accessibility.\n\nSwitch \(AppIdentity.name) on in that list. Organizing starts by itself as soon as access is granted.\n\nIf \(AppIdentity.name) is already switched on there but this message keeps appearing, the entry belongs to an older build: select it, remove it with the minus button, then add this copy again."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApplication.shared.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            permission.requestAccess()
            permission.openSystemSettings()
        }
    }

    // MARK: - Process

    private func anotherInstanceIsRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else {
            return false
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where app.processIdentifier != ownPID {
            return true
        }
        return false
    }

    /// `kill` and Ctrl-C end the application the same way Quit does, so windows are put back.
    private func installSignalHandlers() {
        let numbers: [Int32] = [SIGTERM, SIGINT]
        for number in numbers {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: DispatchQueue.main)
            source.setEventHandler {
                NSApplication.shared.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
