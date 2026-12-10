import Foundation

/// The geometry that is written to disk so that the original layout can still be restored
/// after the application has been restarted (or has crashed) while windows were organized.
public struct PersistedWindowState: Codable, Equatable {
    public var id: WinID
    public var pid: Int32
    public var bundleID: String
    public var title: String
    public var originalFrame: ScreenRect
    public var userFrame: ScreenRect

    public init(id: WinID, pid: Int32, bundleID: String, title: String, originalFrame: ScreenRect, userFrame: ScreenRect) {
        self.id = id
        self.pid = pid
        self.bundleID = bundleID
        self.title = title
        self.originalFrame = originalFrame
        self.userFrame = userFrame
    }
}

/// Storage for `PersistedWindowState` records.
public protocol WindowStateStore: AnyObject {
    func load() -> [PersistedWindowState]
    func save(_ states: [PersistedWindowState])
}

/// The record the organizer keeps for every window it knows about.
public final class ManagedWindow {
    public let id: WinID
    /// The latest information reported by the system.
    public internal(set) var descriptor: WindowDescriptor
    /// Geometry of the window when it was first seen, before the organizer touched it.
    public internal(set) var originalFrame: ScreenRect
    /// The last geometry chosen by the user (or by the window's own application). This is
    /// what "restore" returns the window to; automatic changes never overwrite it.
    public internal(set) var userFrame: ScreenRect
    /// The frame the window is believed to have right now.
    public internal(set) var knownFrame: ScreenRect
    /// The last frame the organizer asked for.
    var lastStripWidth: Double?
    public internal(set) var lastRequested: ScreenRect?
    /// The frame the system reported in answer to that request.
    public internal(set) var lastResult: ScreenRect?
    public internal(set) var lastApplyTime: Double = -1_000_000
    public internal(set) var role: OrganizerRole = .unassigned
    /// The role the window had before its current one.
    public internal(set) var previousRole: OrganizerRole = .unassigned
    /// Position in the organizer; 1 is the window next to the active window.
    public internal(set) var stackPosition: Int?
    public internal(set) var displayID: ScreenID
    public internal(set) var exclusion: ExclusionReason?
    public internal(set) var absence: AbsenceReason?
    /// The user moved or resized the window while it was the primary window; it is left
    /// alone until another window takes its place.
    public internal(set) var userOverride = false
    /// The window was already open when the organizer started.
    public internal(set) var existedAtStart: Bool
    /// The organizer has moved or resized this window at least once.
    public internal(set) var wasTouched = false
    public internal(set) var lastFailure: String?
    /// Consecutive requests the system rejected with an error.
    public internal(set) var failureCount = 0
    /// Requests after which the window did not stay at the requested position.
    public internal(set) var refusalCount = 0
    public internal(set) var coolDownUntil: Double = 0
    /// The last request did not show its effect when the frame was read back. Some
    /// applications move a moment later, so this is only judged at the next verification.
    var awaitingMove = false
    var conflictTimes = Array<Double>()

    init(descriptor: WindowDescriptor, displayID: ScreenID, existedAtStart: Bool) {
        self.id = descriptor.id
        self.descriptor = descriptor
        self.originalFrame = descriptor.frame
        self.userFrame = descriptor.frame
        self.knownFrame = descriptor.frame
        self.displayID = displayID
        self.existedAtStart = existedAtStart
    }

    /// The organizer is allowed to move this window.
    public var isManaged: Bool {
        return exclusion == nil
    }

    /// The window currently takes part in the layout.
    public var isInLayout: Bool {
        return exclusion == nil && absence == nil
    }

    /// The window's current size was set by the organizer rather than by the user.
    public var isAutoSized: Bool {
        return wasTouched && !knownFrame.hasSameSize(as: userFrame)
    }

    /// Something about this window did not work and the user should be told.
    public var hasProblem: Bool {
        return lastFailure != nil && (exclusion == nil || exclusion == .repeatedFailures)
    }
}

/// Maintains window identity, geometry, original dimensions and current state.
public final class WindowStateManager {
    /// Changes that arrive this soon after one of our own requests are treated as the
    /// application settling on its final frame, not as a user action.
    public static let settleInterval: Double = 0.6
    /// A reported frame this close to the requested one is treated as an adjustment.
    public static let adjustmentTolerance: Double = 24
    /// A window that is moved away from its place this many times within `conflictWindow`
    /// seconds is left alone for `coolDown` seconds.
    public static let conflictLimit = 4
    public static let conflictWindow: Double = 3
    public static let coolDown: Double = 20
    /// Requests that fail this many times in a row take the window out of the layout.
    public static let failureLimit = 3
    /// How long a window is given to carry out a move before it counts as not honoured.
    public static let moveGracePeriod: Double = 0.3
    /// After this many seconds a window whose requests were rejected is tried again
    /// (the application may only have been busy).
    public static let failureRetryDelay: Double = 30

    public struct SyncReport: Equatable {
        public var added = Array<WinID>()
        public var removed = Array<WinID>()
        /// Windows whose frame was changed by the user or by their application.
        public var externallyChanged = Array<WinID>()
        /// Windows the organizer had moved and that are no longer managed.
        public var releaseCandidates = Array<WinID>()
    }

    public let ownPID: Int32
    public private(set) var windows = Dictionary<WinID, ManagedWindow>()
    private let exclusions = ApplicationExclusionManager()
    private var persisted = Dictionary<WinID, PersistedWindowState>()
    private var hasSynced = false

    public init(ownPID: Int32, persisted: [PersistedWindowState] = Array<PersistedWindowState>()) {
        self.ownPID = ownPID
        for record in persisted {
            self.persisted[record.id] = record
        }
    }

    public func window(_ id: WinID) -> ManagedWindow? {
        return windows[id]
    }

    /// All known windows in a stable order.
    public var allWindows: [ManagedWindow] {
        return windows.values.sorted { $0.id < $1.id }
    }

    /// Brings the table in line with a fresh snapshot of the desktop.
    public func sync(snapshot: DesktopSnapshot, settings: AppSettings, now: Double, changedDuringPress: Bool) -> SyncReport {
        var report = SyncReport()
        var seen = Set<WinID>()
        var displayKeys = Dictionary<ScreenID, String>()
        for display in snapshot.displays {
            displayKeys[display.id] = display.key
        }

        for descriptor in snapshot.windows {
            seen.insert(descriptor.id)
            let window: ManagedWindow
            if let existing = windows[descriptor.id], existing.descriptor.pid == descriptor.pid, existing.descriptor.bundleID == descriptor.bundleID {
                window = existing
                update(existing, with: descriptor, displays: snapshot.displays, now: now, changedDuringPress: changedDuringPress, report: &report)
            } else {
                if windows[descriptor.id] != nil { report.removed.append(descriptor.id) }
                window = insert(descriptor, displays: snapshot.displays)
                report.added.append(descriptor.id)
            }

            let wasManaged = window.exclusion == nil
            if window.failureCount >= WindowStateManager.failureLimit
                && now - window.lastApplyTime > WindowStateManager.failureRetryDelay {
                window.failureCount = 0
            }
            var exclusion = exclusions.exclusion(for: descriptor, settings: settings, ownPID: ownPID, existedAtStart: window.existedAtStart)
            if exclusion == nil, let key = displayKeys[window.displayID], !settings.isDisplayEnabled(key) {
                exclusion = .displayDisabled
            }
            if exclusion == nil
                && (window.failureCount >= WindowStateManager.failureLimit || window.refusalCount >= WindowStateManager.failureLimit) {
                exclusion = .repeatedFailures
            }
            window.exclusion = exclusion
            if wasManaged && exclusion != nil && window.wasTouched && exclusion != .repeatedFailures {
                report.releaseCandidates.append(window.id)
            }

            var absence = exclusions.absence(for: descriptor)
            if absence == nil && now < window.coolDownUntil {
                absence = .coolingDown
            }
            window.absence = absence
        }

        for id in Array(windows.keys) where !seen.contains(id) {
            windows.removeValue(forKey: id)
            report.removed.append(id)
        }
        // Records from an earlier session that no longer match any window are dropped once
        // the first complete snapshot has been processed.
        if !hasSynced {
            hasSynced = true
            persisted.removeAll()
        }
        report.added.sort()
        report.removed.sort()
        return report
    }

    /// The windows that take part in the layout of the given display, in a stable order.
    public func layoutMembers(on display: ScreenID) -> [ManagedWindow] {
        return windows.values.filter { $0.isInLayout && $0.displayID == display }.sorted { $0.id < $1.id }
    }

    /// Records for every window the organizer has moved, for writing to disk.
    public func persistedStates() -> [PersistedWindowState] {
        var states = Array<PersistedWindowState>()
        for window in allWindows where window.wasTouched {
            states.append(PersistedWindowState(id: window.id,
                                               pid: window.descriptor.pid,
                                               bundleID: window.descriptor.bundleID,
                                               title: window.descriptor.title,
                                               originalFrame: window.originalFrame,
                                               userFrame: window.userFrame))
        }
        return states
    }

    /// Forgets failures, cool-downs and user overrides (used by "Reorganize windows").
    public func resetTransientState() {
        for window in windows.values {
            window.failureCount = 0
            window.refusalCount = 0
            window.lastFailure = nil
            window.coolDownUntil = 0
            window.conflictTimes.removeAll()
            window.userOverride = false
            window.lastRequested = nil
            window.lastResult = nil
            window.awaitingMove = false
        }
    }

    /// The display a frame belongs to: the one containing its centre, otherwise the one it
    /// overlaps most, otherwise the main display.
    public static func display(for frame: ScreenRect, in displays: [DisplayDescriptor]) -> ScreenID? {
        let center = frame.center
        for display in displays where display.frame.contains(center) {
            return display.id
        }
        var best: ScreenID?
        var bestArea: Double = 0
        for display in displays {
            if let overlap = display.frame.intersection(frame), overlap.area > bestArea {
                bestArea = overlap.area
                best = display.id
            }
        }
        if let best = best {
            return best
        }
        for display in displays where display.isMain {
            return display.id
        }
        return displays.first?.id
    }

    // MARK: - Private

    private func insert(_ descriptor: WindowDescriptor, displays: [DisplayDescriptor]) -> ManagedWindow {
        let displayID = WindowStateManager.display(for: descriptor.frame, in: displays) ?? 0
        let window = ManagedWindow(descriptor: descriptor, displayID: displayID, existedAtStart: !hasSynced)
        if let record = persisted[descriptor.id], record.pid == descriptor.pid, record.bundleID == descriptor.bundleID, record.title == descriptor.title {
            // The window was organized in an earlier session: keep its real original geometry.
            window.originalFrame = record.originalFrame
            window.userFrame = record.userFrame
            window.wasTouched = true
            window.existedAtStart = true
            persisted.removeValue(forKey: descriptor.id)
        }
        windows[descriptor.id] = window
        return window
    }

    private func update(_ window: ManagedWindow,
                        with descriptor: WindowDescriptor,
                        displays: [DisplayDescriptor],
                        now: Double,
                        changedDuringPress: Bool,
                        report: inout SyncReport) {
        let previous = window.knownFrame
        window.descriptor = descriptor

        // Make sure the window is assigned to a display that still exists.
        var displayExists = false
        for display in displays where display.id == window.displayID {
            displayExists = true
        }
        if !displayExists, let replacement = WindowStateManager.display(for: descriptor.frame, in: displays) {
            window.displayID = replacement
        }

        if descriptor.frame.isClose(to: previous) {
            // Unchanged since the last look.
            let sinceApply = now - window.lastApplyTime
            if window.awaitingMove {
                if sinceApply >= WindowStateManager.moveGracePeriod {
                    // The window was asked to move, did not, and has had time to.
                    window.awaitingMove = false
                    window.refusalCount += 1
                    window.lastFailure = "the window did not go to the requested position"
                    window.lastResult = nil
                }
            } else if window.lastRequested != nil, let result = window.lastResult,
                      sinceApply >= WindowStateManager.settleInterval, previous.isClose(to: result) {
                // Still exactly where the last request left it: the request was honoured.
                window.refusalCount = 0
                if window.failureCount == 0 {
                    window.lastFailure = nil
                }
            }
            return
        }

        if let requested = window.lastRequested {
            // What the window was last seen with after our own request.
            let expected = window.awaitingMove ? requested : (window.lastResult ?? requested)
            let sinceApply = now - window.lastApplyTime
            var isAdjustment = false
            if sinceApply < WindowStateManager.settleInterval && !changedDuringPress {
                isAdjustment = true
            } else if descriptor.frame.isClose(to: expected, tolerance: WindowStateManager.adjustmentTolerance) {
                isAdjustment = true
            }
            if isAdjustment {
                let movedAway = !descriptor.frame.hasSameOrigin(as: expected, tolerance: WindowStateManager.adjustmentTolerance)
                let resized = !descriptor.frame.hasSameSize(as: previous)
                window.knownFrame = descriptor.frame
                window.lastResult = descriptor.frame
                window.awaitingMove = false
                if movedAway {
                    // The application put the window somewhere else right after the request.
                    window.refusalCount += 1
                    window.lastFailure = "the application moved the window away from the requested position"
                    window.lastResult = nil
                } else {
                    // The window is where it was asked to be (possibly a moment late).
                    window.refusalCount = 0
                    if window.failureCount == 0 {
                        window.lastFailure = nil
                    }
                    if resized {
                        // The size arrived late; the position has to be evaluated once more.
                        window.lastResult = nil
                    }
                }
                return
            }
        }
        if window.lastStripWidth != nil && !changedDuringPress && window.lastRequested != nil {
            // Late AX geometry, including system clamping at display edges, is physical state.
            window.knownFrame = descriptor.frame
            window.lastResult = descriptor.frame
            return
        }
        handleExternalChange(window, from: previous, to: descriptor.frame, displays: displays, now: now)
        report.externallyChanged.append(window.id)
    }

    private func handleExternalChange(_ window: ManagedWindow,
                                      from previous: ScreenRect,
                                      to frame: ScreenRect,
                                      displays: [DisplayDescriptor],
                                      now: Double) {
        let sizeChanged = !frame.hasSameSize(as: previous)
        if !window.wasTouched {
            // Never organized so far: the window simply is where its user put it.
            window.userFrame = frame
            window.originalFrame = frame
        } else {
            switch window.role {
            case .primary:
                window.userOverride = true
                if sizeChanged {
                    window.userFrame = frame
                } else if !window.isAutoSized {
                    window.userFrame.origin = frame.origin
                }
            case .stacked:
                if sizeChanged {
                    window.userFrame.size = frame.size
                }
                noteConflict(window, now: now)
            case .unassigned:
                if window.exclusion != nil {
                    window.userFrame = frame
                } else if sizeChanged {
                    window.userFrame.size = frame.size
                }
            }
        }
        window.knownFrame = frame
        window.lastResult = nil
        window.awaitingMove = false
        if let display = WindowStateManager.display(for: frame, in: displays), display != window.displayID {
            window.displayID = display
        }
    }

    private func noteConflict(_ window: ManagedWindow, now: Double) {
        window.conflictTimes = window.conflictTimes.filter { now - $0 < WindowStateManager.conflictWindow }
        window.conflictTimes.append(now)
        if window.conflictTimes.count >= WindowStateManager.conflictLimit {
            window.conflictTimes.removeAll()
            window.coolDownUntil = now + WindowStateManager.coolDown
            window.lastFailure = "the window kept being moved away from its place; left alone for \(Int(WindowStateManager.coolDown)) seconds"
            CascadeLog.warning("Window \(window.id) (\(window.descriptor.displayName)) keeps moving; pausing it for a while")
        }
    }
}
