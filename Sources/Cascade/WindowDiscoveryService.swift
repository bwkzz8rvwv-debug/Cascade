import AppKit
import ApplicationServices
#if canImport(CascadeCore)
import CascadeCore
#endif

/// A window of another application that the discovery service is following.
final class TrackedWindow {
    let element: AXUIElement
    var id: WinID
    /// True when `id` is the window server's identifier (needed for stacking order).
    var hasServerID: Bool
    var title: String
    var frame: ScreenRect
    var subrole: String
    var isMinimized: Bool
    var isFullscreen: Bool
    var canMove: Bool
    var canResize: Bool
    /// The full-screen state has to be read again before it is used.
    var needsStateRefresh = false
    /// The window server's bounds at the time `frame` was last read. The window server
    /// reports every window's bounds in one cheap call; a difference tells the driver that
    /// the frame has to be read again through the Accessibility API.
    var serverBounds: ScreenRect?

    init(element: AXUIElement, id: WinID, hasServerID: Bool, title: String, frame: ScreenRect, subrole: String,
         isMinimized: Bool, isFullscreen: Bool, canMove: Bool, canResize: Bool) {
        self.element = element
        self.id = id
        self.hasServerID = hasServerID
        self.title = title
        self.frame = frame
        self.subrole = subrole
        self.isMinimized = isMinimized
        self.isFullscreen = isFullscreen
        self.canMove = canMove
        self.canResize = canResize
    }
}

/// A running application whose windows are being followed.
final class TrackedApplication {
    let pid: pid_t
    let element: AXUIElement
    let bundleID: String
    let name: String
    var isHidden: Bool
    var observer: AXObserver?
    var windows = Array<TrackedWindow>()
    /// Accessibility calls to this application are skipped until this time.
    var unresponsiveUntil: TimeInterval = 0
    var observerAttempts = 0
    var scanAttempts = 0
    var rescanPending = false

    init(pid: pid_t, element: AXUIElement, bundleID: String, name: String, isHidden: Bool) {
        self.pid = pid
        self.element = element
        self.bundleID = bundleID
        self.name = name
        self.isHidden = isHidden
    }
}

// The Accessibility observer calls a plain C function. The process identifier of the
// observed application travels in the context pointer, so no object has to be kept alive
// for the callback.
private func cascadeObserverCallback(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString, _ context: UnsafeMutableRawPointer?) {
    let pid = pid_t(truncatingIfNeeded: Int(bitPattern: context))
    if let service = WindowDiscoveryService.current {
        service.handleNotification(pid: pid, element: element, name: notification as String)
    }
}

/// Discovers the windows of all eligible running applications and tracks changes.
///
/// Discovery is event driven: workspace notifications report applications starting,
/// quitting, hiding and becoming active, and one Accessibility observer per application
/// reports windows being created, destroyed, moved, resized, minimized and focused. Nothing
/// is polled.
final class WindowDiscoveryService {
    /// The running instance, for the C callback above.
    static weak var current: WindowDiscoveryService?

    var onEvent: ((OrganizerEvent) -> Void)?
    /// Called when the system reports that Accessibility access has been withdrawn.
    var onAccessDenied: (() -> Void)?

    private(set) var applications = Dictionary<pid_t, TrackedApplication>()
    private var observers = Array<NSObjectProtocol>()
    private var nextSyntheticID: UInt32 = 0xF000_0000
    private(set) var isRunning = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private static let applicationNotifications = [
        AXName.windowCreated,
        AXName.focusedWindowChanged,
        AXName.mainWindowChanged,
        AXName.windowMoved,
        AXName.windowResized,
        AXName.titleChanged,
        AXName.applicationActivated,
        AXName.applicationDeactivated,
        AXName.applicationHidden,
        AXName.applicationShown
    ]

    private static let windowNotifications = [
        AXName.elementDestroyed,
        AXName.windowMiniaturized,
        AXName.windowDeminiaturized
    ]

    // MARK: - Lifecycle

    func start() {
        if isRunning {
            return
        }
        isRunning = true
        WindowDiscoveryService.current = self
        // An application that does not answer must not be able to stall this one for long.
        _ = AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)

        observeWorkspace(NSWorkspace.didLaunchApplicationNotification) { service, note in
            if let app = WindowDiscoveryService.runningApplication(from: note) {
                service.track(app)
                service.emit(.windowsChanged)
            }
        }
        observeWorkspace(NSWorkspace.didTerminateApplicationNotification) { service, note in
            if let app = WindowDiscoveryService.runningApplication(from: note) {
                service.untrack(pid: app.processIdentifier)
                service.emit(.windowsChanged)
                service.emit(.focusChanged)
            }
        }
        observeWorkspace(NSWorkspace.didActivateApplicationNotification) { service, note in
            if let app = WindowDiscoveryService.runningApplication(from: note) {
                if let tracked = service.applications[app.processIdentifier] {
                    // Cheap safety net for applications that do not announce new windows.
                    service.rescan(tracked, refreshExisting: false)
                } else {
                    service.track(app)
                }
            }
            service.emit(.focusChanged)
        }
        observeWorkspace(NSWorkspace.didHideApplicationNotification) { service, note in
            if let app = WindowDiscoveryService.runningApplication(from: note), let tracked = service.applications[app.processIdentifier] {
                tracked.isHidden = true
            }
            service.emit(.windowsChanged)
            service.emit(.focusChanged)
        }
        observeWorkspace(NSWorkspace.didUnhideApplicationNotification) { service, note in
            if let app = WindowDiscoveryService.runningApplication(from: note), let tracked = service.applications[app.processIdentifier] {
                tracked.isHidden = false
            }
            service.emit(.windowsChanged)
            service.emit(.focusChanged)
        }
        observeWorkspace(NSWorkspace.activeSpaceDidChangeNotification) { service, _ in
            service.emit(.spaceChanged)
            // Windows on the Space that just appeared may not have been seen before.
            service.after(0.4) {
                service.rescanAll()
                service.emit(.windowsChanged)
            }
        }
        observeWorkspace(NSWorkspace.didWakeNotification) { service, _ in
            service.after(1.0) {
                service.rescanAll()
                service.emit(.displaysChanged)
            }
        }

        for app in NSWorkspace.shared.runningApplications {
            track(app)
        }
        CascadeLog.info("Window discovery started: \(applications.count) application(s), window identifiers \(AXQuery.canResolveWindowIdentifiers ? "available" : "unavailable (matching by frame)")")
    }

    func stop() {
        if !isRunning {
            return
        }
        isRunning = false
        let center = NSWorkspace.shared.notificationCenter
        for token in observers {
            center.removeObserver(token)
        }
        observers.removeAll()
        for pid in Array(applications.keys) {
            untrack(pid: pid)
        }
    }

    // MARK: - Queries

    func lookup(_ id: WinID) -> (application: TrackedApplication, window: TrackedWindow)? {
        for app in applications.values {
            for window in app.windows where window.id == id {
                return (app, window)
            }
        }
        return nil
    }

    /// Applications ordered by process identifier, for stable output.
    var sortedApplications: [TrackedApplication] {
        return applications.values.sorted { $0.pid < $1.pid }
    }

    func isResponsive(_ app: TrackedApplication) -> Bool {
        return ProcessInfo.processInfo.systemUptime >= app.unresponsiveUntil
    }

    /// Records the outcome of an Accessibility call so that applications that do not
    /// answer are left in peace for a moment.
    func note(_ error: AXError, for app: TrackedApplication) {
        if error.rawValue == AXCode.cannotComplete {
            app.unresponsiveUntil = ProcessInfo.processInfo.systemUptime + 3
        } else if error.rawValue == AXCode.apiDisabled {
            if let callback = onAccessDenied {
                callback()
            }
        }
    }

    /// The tracked window that currently has keyboard focus in the given application.
    func focusedWindow(of app: TrackedApplication) -> TrackedWindow? {
        if !isResponsive(app) {
            return nil
        }
        let result = AXQuery.copy(app.element, AXName.focusedWindow)
        note(result.error, for: app)
        guard let raw = result.value, CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = raw as! AXUIElement
        if let known = find(element, in: app) {
            return known
        }
        // A window this service has not been told about yet.
        rescan(app, refreshExisting: false)
        return find(element, in: app)
    }

    // MARK: - Applications

    private func track(_ running: NSRunningApplication) {
        let pid = running.processIdentifier
        if pid <= 0 || pid == ownPID || running.isTerminated || applications[pid] != nil {
            return
        }
        // Only applications that appear in the Dock own ordinary windows.
        if running.activationPolicy != .regular {
            return
        }
        let app = TrackedApplication(pid: pid,
                                     element: AXUIElementCreateApplication(pid),
                                     bundleID: running.bundleIdentifier ?? "",
                                     name: running.localizedName ?? "Application",
                                     isHidden: running.isHidden)
        applications[pid] = app
        installObserver(for: app)
        rescan(app)
    }

    private func untrack(pid: pid_t) {
        guard let app = applications.removeValue(forKey: pid) else {
            return
        }
        if let observer = app.observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), CFRunLoopMode.commonModes)
            app.observer = nil
        }
        app.windows.removeAll()
    }

    private func installObserver(for app: TrackedApplication) {
        if app.observer != nil {
            return
        }
        var created: AXObserver?
        let error = AXObserverCreate(app.pid, cascadeObserverCallback, &created)
        guard error.rawValue == AXCode.success, let observer = created else {
            retryObserver(for: app, error: error)
            return
        }
        let context = UnsafeMutableRawPointer(bitPattern: Int(app.pid))
        var registered = 0
        for name in WindowDiscoveryService.applicationNotifications {
            let result = AXObserverAddNotification(observer, app.element, name as CFString, context)
            if result.rawValue == AXCode.success {
                registered += 1
            }
        }
        if registered == 0 {
            // The application is not ready for Accessibility requests yet.
            retryObserver(for: app, error: .cannotComplete)
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), CFRunLoopMode.commonModes)
        app.observer = observer
        for window in app.windows {
            observe(window, of: app)
        }
    }

    private func retryObserver(for app: TrackedApplication, error: AXError) {
        app.observerAttempts += 1
        if app.observerAttempts > 6 {
            CascadeLog.warning("\(app.name) does not accept Accessibility observers (\(AXCode.name(error))); its windows are only refreshed when it becomes active")
            return
        }
        let delay = 0.4 * Double(app.observerAttempts)
        after(delay) { [weak self, weak app] in
            guard let service = self, let target = app, service.applications[target.pid] === target else {
                return
            }
            service.installObserver(for: target)
            service.rescan(target)
            service.emit(.windowsChanged)
        }
    }

    private func observe(_ window: TrackedWindow, of app: TrackedApplication) {
        guard let observer = app.observer else {
            return
        }
        let context = UnsafeMutableRawPointer(bitPattern: Int(app.pid))
        for name in WindowDiscoveryService.windowNotifications {
            _ = AXObserverAddNotification(observer, window.element, name as CFString, context)
        }
    }

    // MARK: - Windows

    func rescanAll() {
        if !isRunning {
            return
        }
        let running = NSWorkspace.shared.runningApplications
        var alive = Set<pid_t>()
        for app in running {
            alive.insert(app.processIdentifier)
            track(app)
        }
        for pid in Array(applications.keys) where !alive.contains(pid) {
            untrack(pid: pid)
        }
        for app in sortedApplications {
            rescan(app)
        }
    }

    /// Brings the window list of one application up to date. With `refreshExisting` the
    /// title and state of windows that are already known are read again as well; without
    /// it a scan usually costs a single Accessibility call.
    func rescan(_ app: TrackedApplication, refreshExisting: Bool = true) {
        if !isRunning || !isResponsive(app) {
            return
        }
        let listed = AXQuery.elements(app.element, AXName.windows)
        if listed.error.rawValue == AXCode.cannotComplete || listed.error.rawValue == AXCode.apiDisabled {
            note(listed.error, for: app)
            retryScan(of: app)
            return
        }
        app.scanAttempts = 0
        var serverWindows: [ServerWindow]?
        var updated = Array<TrackedWindow>()
        for element in listed.value {
            if let existing = find(element, in: app) {
                if refreshExisting {
                    refresh(existing)
                }
                updated.append(existing)
                continue
            }
            if !isResponsive(app) {
                break
            }
            if let window = makeWindow(element, app: app, serverWindows: &serverWindows, taken: updated) {
                updated.append(window)
                observe(window, of: app)
            }
        }
        // A window that is no longer listed has either been closed or is on another Space.
        // Its element stays valid in the second case, and its state is worth keeping.
        for old in app.windows {
            var stillListed = false
            for window in updated where window === old {
                stillListed = true
            }
            if stillListed {
                continue
            }
            let probe = AXQuery.copy(old.element, AXName.role)
            if probe.error.rawValue == AXCode.success || probe.error.rawValue == AXCode.cannotComplete {
                // Still exists (or the application is too busy to say): keep its record.
                updated.append(old)
            }
        }
        app.windows = updated
    }

    private func retryScan(of app: TrackedApplication) {
        app.scanAttempts += 1
        if app.scanAttempts > 4 {
            return
        }
        after(1.0 * Double(app.scanAttempts)) { [weak self, weak app] in
            guard let service = self, let target = app, service.applications[target.pid] === target else {
                return
            }
            target.unresponsiveUntil = 0
            service.rescan(target)
            service.emit(.windowsChanged)
        }
    }

    private func refresh(_ window: TrackedWindow) {
        if let title = AXQuery.string(window.element, AXName.title) {
            window.title = title
        }
        if let minimized = AXQuery.bool(window.element, AXName.minimized) {
            window.isMinimized = minimized
        }
        if let fullscreen = AXQuery.bool(window.element, AXName.fullScreen) {
            window.isFullscreen = fullscreen
        }
        window.needsStateRefresh = false
        if !window.hasServerID, let frame = AXQuery.frame(of: window.element).value {
            window.frame = frame
        }
    }

    /// Reads the full-screen flag of a window again (used lazily after resize notifications).
    func refreshState(of window: TrackedWindow, app: TrackedApplication) {
        window.needsStateRefresh = false
        if !isResponsive(app) {
            return
        }
        if let fullscreen = AXQuery.bool(window.element, AXName.fullScreen) {
            window.isFullscreen = fullscreen
        }
    }

    private func makeWindow(_ element: AXUIElement, app: TrackedApplication, serverWindows: inout [ServerWindow]?, taken: [TrackedWindow]) -> TrackedWindow? {
        guard AXQuery.string(element, AXName.role) == AXName.windowRole else {
            return nil
        }
        let measured = AXQuery.frame(of: element)
        guard let frame = measured.value else {
            note(measured.error, for: app)
            return nil
        }
        let subrole = AXQuery.string(element, AXName.subrole) ?? ""
        let title = AXQuery.string(element, AXName.title) ?? ""
        let minimized = AXQuery.bool(element, AXName.minimized) ?? false
        let fullscreen = AXQuery.bool(element, AXName.fullScreen) ?? false
        let canMove = AXQuery.isSettable(element, AXName.position)
        let canResize = AXQuery.isSettable(element, AXName.size)

        var identifier: UInt32?
        if let direct = AXQuery.windowIdentifier(of: element) {
            identifier = direct
        } else {
            // Fallback: find the window-server entry of this application with the same frame.
            if serverWindows == nil {
                serverWindows = WindowServer.onScreenWindows()
            }
            if let candidates = serverWindows {
                for candidate in candidates where candidate.pid == app.pid && candidate.layer == 0 && candidate.bounds.isClose(to: frame, tolerance: 1.0) {
                    if !isIdentifierInUse(candidate.id, extra: taken) {
                        identifier = candidate.id
                        break
                    }
                }
            }
        }
        var hasServerID = true
        var id: WinID
        if let found = identifier, !isIdentifierInUse(found, extra: taken) {
            id = found
        } else {
            nextSyntheticID += 1
            id = nextSyntheticID
            hasServerID = false
        }
        return TrackedWindow(element: element,
                             id: id,
                             hasServerID: hasServerID,
                             title: title,
                             frame: frame,
                             subrole: subrole,
                             isMinimized: minimized,
                             isFullscreen: fullscreen,
                             canMove: canMove,
                             canResize: canResize)
    }

    private func isIdentifierInUse(_ id: UInt32, extra: [TrackedWindow]) -> Bool {
        for window in extra where window.id == id {
            return true
        }
        return lookup(id) != nil
    }

    private func find(_ element: AXUIElement, in app: TrackedApplication) -> TrackedWindow? {
        for window in app.windows where AXQuery.isSame(window.element, element) {
            return window
        }
        return nil
    }

    // MARK: - Notifications

    /// Called (on the main thread) for every Accessibility notification.
    func handleNotification(pid: pid_t, element: AXUIElement, name: String) {
        guard isRunning, let app = applications[pid] else {
            return
        }
        switch name {
        case AXName.windowCreated:
            scheduleRescan(app)
        case AXName.elementDestroyed:
            var remaining = Array<TrackedWindow>()
            for window in app.windows where !AXQuery.isSame(window.element, element) {
                remaining.append(window)
            }
            if remaining.count != app.windows.count {
                app.windows = remaining
                emit(.windowsChanged)
                emit(.focusChanged)
            }
        case AXName.windowMiniaturized, AXName.windowDeminiaturized:
            if let window = find(element, in: app) {
                window.isMinimized = (name == AXName.windowMiniaturized)
                emit(.windowsChanged)
                emit(.focusChanged)
            }
        case AXName.windowMoved, AXName.windowResized:
            if let window = find(element, in: app) {
                if name == AXName.windowResized {
                    // Entering or leaving full-screen mode shows up as a resize.
                    window.needsStateRefresh = true
                }
                if !window.hasServerID, let frame = AXQuery.frame(of: element).value {
                    window.frame = frame
                }
                emit(.frameChanged(window.id))
            }
        case AXName.focusedWindowChanged, AXName.mainWindowChanged:
            if find(element, in: app) == nil {
                scheduleRescan(app)
            }
            emit(.focusChanged)
        case AXName.applicationActivated, AXName.applicationDeactivated:
            emit(.focusChanged)
        case AXName.applicationHidden:
            app.isHidden = true
            emit(.windowsChanged)
            emit(.focusChanged)
        case AXName.applicationShown:
            app.isHidden = false
            emit(.windowsChanged)
            emit(.focusChanged)
        case AXName.titleChanged:
            if let window = find(element, in: app), let title = AXQuery.string(element, AXName.title) {
                window.title = title
            }
        default:
            break
        }
    }

    /// Several windows are often created in one go; scan once for all of them.
    private func scheduleRescan(_ app: TrackedApplication) {
        if app.rescanPending {
            return
        }
        app.rescanPending = true
        after(0.05) { [weak self, weak app] in
            guard let service = self, let target = app else {
                return
            }
            target.rescanPending = false
            if service.applications[target.pid] === target {
                service.rescan(target, refreshExisting: false)
                service.emit(.windowsChanged)
                service.emit(.focusChanged)
            }
        }
    }

    // MARK: - Helpers

    private func emit(_ event: OrganizerEvent) {
        if let callback = onEvent {
            callback(event)
        }
    }

    private func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func observeWorkspace(_ name: Notification.Name, _ handler: @escaping (WindowDiscoveryService, Notification) -> Void) {
        let token = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: OperationQueue.main) { [weak self] note in
            if let service = self, service.isRunning {
                handler(service, note)
            }
        }
        observers.append(token)
    }

    private static func runningApplication(from note: Notification) -> NSRunningApplication? {
        return note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    }
}
