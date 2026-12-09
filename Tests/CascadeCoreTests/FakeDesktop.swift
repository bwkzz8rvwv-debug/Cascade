import Foundation
import XCTest
@testable import CascadeCore

/// A simulated window server: windows with a stacking order, focus, size constraints and a
/// virtual clock. It behaves like macOS in the respects the organizer relies on — clicking
/// a window brings that one window to the front, activating an application brings all of
/// its windows to the front, and windows may refuse or adjust the frames they are given.
final class FakeDesktop: WindowSystemDriver {
    struct FakeWindow {
        var descriptor: WindowDescriptor
        var minSize = ScreenSize(width: 120, height: 80)
        var maxSize: ScreenSize?
        /// Sizes snap down to multiples of this (like Terminal's character grid).
        var sizeStep: Double = 0
        /// Every request fails with an error.
        var rejectsRequests = false
        /// Requests succeed but the window jumps back to this frame afterwards.
        var snapsBackTo: ScreenRect?
        /// A new size only takes effect a moment after the request (some applications
        /// resize asynchronously), so the frame read back immediately still has the old size.
        var resizesLate = false
        /// A new position only takes effect a moment after the request.
        var movesLate = false
        /// Requests report success but the window stays where it is.
        var ignoresMoves = false
    }

    struct ApplyRecord {
        var id: WinID
        var frame: ScreenRect
        var changeSize: Bool
    }

    var displays: [DisplayDescriptor]
    var windows = Dictionary<WinID, FakeWindow>()
    /// Front to back.
    var order = Array<WinID>()
    var focused: WinID?
    var trusted = true
    var mouseDown = false
    var pointer = ScreenPoint.zero
    var time: Double = 100
    var applyLog = Array<ApplyRecord>()
    var raiseLog = Array<WinID>()
    var focusLog = Array<WinID>()
    weak var controller: OrganizerController?

    private struct Pending {
        var fire: Double
        var sequence: Int
        var task: ScheduledTask
        var work: () -> Void
    }
    private var pending = Array<Pending>()
    private var counter = 0
    private var nextID: WinID = 100

    static let mainDisplay = DisplayDescriptor(id: 1,
                                               key: "main",
                                               name: "Built-in",
                                               frame: ScreenRect(x: 0, y: 0, width: 1512, height: 982),
                                               visibleFrame: ScreenRect(x: 0, y: 38, width: 1512, height: 944),
                                               isMain: true)

    static let secondDisplay = DisplayDescriptor(id: 2,
                                                 key: "external",
                                                 name: "External",
                                                 frame: ScreenRect(x: 1512, y: 0, width: 2560, height: 1440),
                                                 visibleFrame: ScreenRect(x: 1512, y: 25, width: 2560, height: 1415),
                                                 isMain: false)

    init(displays: [DisplayDescriptor] = [FakeDesktop.mainDisplay]) {
        self.displays = displays
    }

    // MARK: - WindowSystemDriver

    var isTrusted: Bool {
        return trusted
    }

    func snapshot() -> DesktopSnapshot {
        var descriptors = Array<WindowDescriptor>()
        for id in windows.keys.sorted() {
            if var descriptor = windows[id]?.descriptor {
                descriptor.isOnScreen = isShown(descriptor)
                descriptors.append(descriptor)
            }
        }
        let visibleOrder = order.filter { id in
            if let descriptor = windows[id]?.descriptor {
                return isShown(descriptor) && descriptor.layer == 0
            }
            return false
        }
        var frontmost: Int32?
        if let focused = focused {
            frontmost = windows[focused]?.descriptor.pid
        }
        return DesktopSnapshot(displays: displays,
                               windows: descriptors,
                               frontToBack: visibleOrder,
                               focusedWindow: focused,
                               frontmostPID: frontmost)
    }

    func apply(frame: ScreenRect, to window: WinID, changeSize: Bool) -> FrameApplyOutcome {
        applyLog.append(ApplyRecord(id: window, frame: frame, changeSize: changeSize))
        guard var entry = windows[window] else {
            return FrameApplyOutcome(actual: nil, error: "no such window")
        }
        if entry.rejectsRequests {
            return FrameApplyOutcome(actual: entry.descriptor.frame, error: "the application rejected the request (simulated)")
        }
        var result = entry.descriptor.frame
        if entry.ignoresMoves {
            // Nothing happens, and no error is reported either.
        } else if entry.movesLate {
            let origin = frame.origin
            _ = schedule(after: 0.05) { [weak self] in
                guard let desktop = self, var current = desktop.windows[window] else { return }
                current.descriptor.frame.origin = origin
                desktop.windows[window] = current
                desktop.emit(.frameChanged(window))
            }
        } else if entry.descriptor.canMove {
            result.x = frame.x
            result.y = frame.y
        }
        if changeSize && entry.descriptor.canResize {
            var width = max(frame.width, entry.minSize.width)
            var height = max(frame.height, entry.minSize.height)
            if let maxSize = entry.maxSize {
                width = min(width, maxSize.width)
                height = min(height, maxSize.height)
            }
            if entry.sizeStep > 0 {
                width = (width / entry.sizeStep).rounded(.down) * entry.sizeStep
                height = (height / entry.sizeStep).rounded(.down) * entry.sizeStep
            }
            if entry.resizesLate && (width != result.width || height != result.height) {
                let late = ScreenSize(width: width, height: height)
                _ = schedule(after: 0.05) { [weak self] in
                    guard let desktop = self, var current = desktop.windows[window] else { return }
                    current.descriptor.frame.size = late
                    desktop.windows[window] = current
                    desktop.emit(.frameChanged(window))
                }
            } else {
                result.width = width
                result.height = height
            }
        }
        entry.descriptor.frame = result
        windows[window] = entry
        if let home = entry.snapsBackTo {
            // The application undoes the change a moment later.
            _ = schedule(after: 0.1) { [weak self] in
                guard let desktop = self, var current = desktop.windows[window] else { return }
                current.descriptor.frame = home
                desktop.windows[window] = current
                desktop.emit(.frameChanged(window))
            }
        }
        return FrameApplyOutcome(actual: result, error: nil)
    }

    func raise(_ window: WinID) -> Bool {
        guard windows[window] != nil else {
            return false
        }
        raiseLog.append(window)
        bringToFront(window)
        return true
    }

    func focus(_ window: WinID) -> Bool {
        guard windows[window] != nil else {
            return false
        }
        focusLog.append(window)
        bringToFront(window)
        focused = window
        emit(.focusChanged)
        return true
    }

    func isMouseButtonDown() -> Bool {
        return mouseDown
    }

    func mouseLocation() -> ScreenPoint {
        return pointer
    }

    func now() -> Double {
        return time
    }

    func schedule(after delay: Double, _ work: @escaping () -> Void) -> ScheduledTask {
        let task = ScheduledTask()
        counter += 1
        pending.append(Pending(fire: time + max(0, delay), sequence: counter, task: task, work: work))
        return task
    }

    // MARK: - Virtual time

    /// Runs everything that is due within the next `seconds`.
    func advance(by seconds: Double = 1.0) {
        let target = time + seconds
        var guardCounter = 0
        while true {
            guardCounter += 1
            if guardCounter > 100_000 {
                XCTFail("The scheduler did not come to rest")
                break
            }
            var bestIndex: Int?
            for (index, item) in pending.enumerated() where item.fire <= target {
                if let best = bestIndex {
                    let current = pending[best]
                    if item.fire < current.fire || (item.fire == current.fire && item.sequence < current.sequence) {
                        bestIndex = index
                    }
                } else {
                    bestIndex = index
                }
            }
            guard let index = bestIndex else {
                break
            }
            let item = pending.remove(at: index)
            time = max(time, item.fire)
            if !item.task.isCancelled {
                item.work()
            }
        }
        time = target
    }

    var pendingTaskCount: Int {
        return pending.filter { !$0.task.isCancelled }.count
    }

    // MARK: - Building the desktop

    @discardableResult
    func addWindow(app: String,
                   title: String = "",
                   pid: Int32? = nil,
                   frame: ScreenRect,
                   resizable: Bool = true,
                   subrole: String = WindowSubrole.standard,
                   inFront: Bool = true) -> WinID {
        let id = nextID
        nextID += 1
        let processID = pid ?? Int32(1000 + Int(id))
        let descriptor = WindowDescriptor(id: id,
                                          pid: processID,
                                          bundleID: "com.example.\(app.lowercased())",
                                          appName: app,
                                          title: title,
                                          frame: frame,
                                          subrole: subrole,
                                          canMove: true,
                                          canResize: resizable)
        windows[id] = FakeWindow(descriptor: descriptor)
        if inFront {
            order.insert(id, at: 0)
            focused = id
        } else {
            order.append(id)
        }
        return id
    }

    func emit(_ event: OrganizerEvent) {
        controller?.handle(event)
    }

    func frame(of id: WinID) -> ScreenRect {
        return windows[id]?.descriptor.frame ?? .zero
    }

    // MARK: - Things a user (or an application) does

    func openWindow(app: String, title: String = "", pid: Int32? = nil, frame: ScreenRect, resizable: Bool = true) -> WinID {
        let id = addWindow(app: app, title: title, pid: pid, frame: frame, resizable: resizable, inFront: true)
        emit(.windowsChanged)
        emit(.focusChanged)
        return id
    }

    func closeWindow(_ id: WinID) {
        windows.removeValue(forKey: id)
        order.removeAll { $0 == id }
        if focused == id {
            focused = order.first { isShown($0) }
        }
        emit(.windowsChanged)
        emit(.focusChanged)
    }

    func minimize(_ id: WinID) {
        windows[id]?.descriptor.isMinimized = true
        if focused == id {
            focused = order.first { isShown($0) }
        }
        emit(.windowsChanged)
        emit(.focusChanged)
    }

    func unminimize(_ id: WinID) {
        windows[id]?.descriptor.isMinimized = false
        bringToFront(id)
        focused = id
        emit(.windowsChanged)
        emit(.focusChanged)
    }

    /// Keyboard-style activation of a single window (no mouse involved).
    func userFocus(_ id: WinID) {
        bringToFront(id)
        focused = id
        emit(.focusChanged)
    }

    /// Command-Tab or a Dock click: every window of the application comes to the front.
    func activateApplication(pid: Int32) {
        let mine = order.filter { windows[$0]?.descriptor.pid == pid }
        let others = order.filter { windows[$0]?.descriptor.pid != pid }
        order = mine + others
        focused = mine.first { isShown($0) }
        emit(.focusChanged)
    }

    /// The frontmost visible window at a point.
    func topWindow(at point: ScreenPoint) -> WinID? {
        for id in order {
            if let descriptor = windows[id]?.descriptor, isShown(descriptor), descriptor.frame.contains(point) {
                return id
            }
        }
        return nil
    }

    /// A full mouse click: press, the window under the pointer comes forward, release.
    @discardableResult
    func click(at point: ScreenPoint, holdFor duration: Double = 0.08) -> WinID? {
        pointer = point
        mouseDown = true
        let hit = topWindow(at: point)
        if let hit = hit {
            bringToFront(hit)
            focused = hit
            emit(.focusChanged)
        }
        advance(by: duration)
        mouseDown = false
        advance(by: 1.0)
        return hit
    }

    /// Press on a window, drag it by the given amount, release.
    func drag(from start: ScreenPoint, to end: ScreenPoint) {
        pointer = start
        mouseDown = true
        guard let hit = topWindow(at: start) else {
            mouseDown = false
            return
        }
        bringToFront(hit)
        focused = hit
        emit(.focusChanged)
        advance(by: 0.05)
        let steps = 5
        for step in 1...steps {
            let fraction = Double(step) / Double(steps)
            let dx = (end.x - start.x) / Double(steps)
            let dy = (end.y - start.y) / Double(steps)
            pointer = ScreenPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction)
            if var entry = windows[hit] {
                entry.descriptor.frame = entry.descriptor.frame.offsetBy(dx: dx, dy: dy)
                windows[hit] = entry
            }
            emit(.frameChanged(hit))
            advance(by: 0.03)
        }
        mouseDown = false
        advance(by: 1.0)
    }

    /// The user resizes a window with the mouse.
    func userResize(_ id: WinID, to frame: ScreenRect) {
        mouseDown = true
        advance(by: 0.05)
        windows[id]?.descriptor.frame = frame
        emit(.frameChanged(id))
        advance(by: 0.2)
        mouseDown = false
        advance(by: 1.0)
    }

    /// The application moves its own window (no mouse involved).
    func applicationMoves(_ id: WinID, to frame: ScreenRect) {
        windows[id]?.descriptor.frame = frame
        emit(.frameChanged(id))
    }

    // MARK: - Private

    private func bringToFront(_ id: WinID) {
        order.removeAll { $0 == id }
        order.insert(id, at: 0)
    }

    private func isShown(_ id: WinID) -> Bool {
        if let descriptor = windows[id]?.descriptor {
            return isShown(descriptor)
        }
        return false
    }

    private func isShown(_ descriptor: WindowDescriptor) -> Bool {
        return !descriptor.isMinimized && !descriptor.isAppHidden && !descriptor.isFullscreen
    }
}

/// In-memory replacement for the file that keeps original window geometry.
final class MemoryStore: WindowStateStore {
    var states = Array<PersistedWindowState>()
    var saveCount = 0

    func load() -> [PersistedWindowState] {
        return states
    }

    func save(_ states: [PersistedWindowState]) {
        self.states = states
        saveCount += 1
    }
}

extension XCTestCase {
    /// Creates a desktop with a running organizer.
    func makeOrganizer(desktop: FakeDesktop,
                       settings: AppSettings = AppSettings(),
                       store: WindowStateStore? = nil) -> OrganizerController {
        let controller = OrganizerController(driver: desktop, settings: settings, ownPID: 1, store: store)
        desktop.controller = controller
        return controller
    }

    /// Checks the properties that must hold whenever the organizer is at rest.
    func assertConsistent(_ desktop: FakeDesktop,
                          _ controller: OrganizerController,
                          context: String = "",
                          file: StaticString = #filePath,
                          line: UInt = #line) {
        let snapshot = desktop.snapshot()
        for display in snapshot.displays {
            let members = controller.state.layoutMembers(on: display.id)
            if members.isEmpty {
                continue
            }
            let memberIDs = Set(members.map { $0.id })
            let ordered = snapshot.frontToBack.filter { memberIDs.contains($0) }
            guard let front = ordered.first else {
                continue
            }
            // The frontmost organized window is the primary window.
            XCTAssertEqual(controller.state.window(front)?.role, .primary, "frontmost window should be primary", file: file, line: line)
            var primaries = 0
            for member in members where member.role == .primary {
                primaries += 1
            }
            XCTAssertEqual(primaries, 1, "exactly one primary window per display", file: file, line: line)

            guard let result = controller.lastResults[display.id] else {
                XCTFail("no layout for display \(display.id)", file: file, line: line)
                continue
            }
            // A primary window its user has placed by hand may legitimately cover the organizer.
            let primaryPlacedByUser = controller.state.window(front)?.userOverride ?? false
            for member in members {
                // The fake window is where the organizer believes it is.
                XCTAssertTrue(desktop.frame(of: member.id).isClose(to: member.knownFrame),
                              "\(context) window \(member.id) is at \(desktop.frame(of: member.id)) but believed at \(member.knownFrame)",
                              file: file, line: line)
                if member.role == .stacked, !controller.isOrganizerHidden, !primaryPlacedByUser {
                    // Clicking the middle of the exposed edge reaches exactly this window.
                    guard let strip = result.exposure[member.id] else {
                        XCTFail("no exposed edge for window \(member.id)", file: file, line: line)
                        continue
                    }
                    XCTAssertGreaterThan(strip.width, 1.5, "edge of window \(member.id) too thin", file: file, line: line)
                    XCTAssertGreaterThan(strip.height, 1.5, "edge of window \(member.id) too thin", file: file, line: line)
                    let hit = desktop.topWindow(at: strip.center)
                    if let other = hit, other != member.id, let cover = controller.state.window(other) {
                        if cover.userOverride {
                            // Covered by a window its user dragged there (possibly from another display).
                            continue
                        }
                        if cover.displayID != display.id, let requested = cover.lastRequested, !cover.knownFrame.hasSameSize(as: requested) {
                            // A window on the neighbouring display that cannot be made small
                            // enough for its workspace hangs over the display boundary. The
                            // simulation does not clip windows to their display; macOS does
                            // (with "Displays have separate Spaces" on, the default).
                            continue
                        }
                    }
                    XCTAssertEqual(hit, member.id, "\(context) the exposed edge of window \(member.id) is covered by \(String(describing: hit))", file: file, line: line)
                    if hit != member.id && !context.isEmpty {
                        print("---- \(context)\norder=\(desktop.order)\nsequence=\(controller.lastSequences[display.id] ?? [])\nstrip=\(strip)\n" + controller.stateReport())
                    }
                }
            }
        }
    }

    /// Lets the organizer finish and verifies that it then leaves the windows alone.
    func assertAtRest(_ desktop: FakeDesktop,
                      _ controller: OrganizerController,
                      context: String = "",
                      file: StaticString = #filePath,
                      line: UInt = #line) {
        desktop.advance(by: 2.0)
        let applied = desktop.applyLog.count
        let raised = desktop.raiseLog.count
        desktop.emit(.windowsChanged)
        desktop.emit(.focusChanged)
        desktop.advance(by: 2.0)
        XCTAssertEqual(desktop.applyLog.count, applied, "\(context) the organizer keeps moving windows while nothing changes", file: file, line: line)
        XCTAssertEqual(desktop.raiseLog.count, raised, "\(context) the organizer keeps raising windows while nothing changes", file: file, line: line)
        assertConsistent(desktop, controller, context: context, file: file, line: line)
    }
}
