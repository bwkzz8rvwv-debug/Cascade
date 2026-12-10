import Foundation

/// A window as shown in the menu and in the settings window.
public struct OrganizerWindowSummary: Equatable {
    public var id: WinID
    public var displayID: ScreenID
    public var pid: Int32
    public var bundleID: String
    public var appName: String
    public var title: String
    public var role: OrganizerRole
    /// Position in the organizer; 1 is the window next to the active window.
    public var stackPosition: Int?
    /// Why the window is not organized, or what went wrong with it.
    public var note: String?
    /// True when the last request for this window was rejected or only partly honoured.
    public var hasProblem: Bool

    public init(id: WinID,
                displayID: ScreenID,
                pid: Int32,
                bundleID: String,
                appName: String,
                title: String,
                role: OrganizerRole,
                stackPosition: Int?,
                note: String?,
                hasProblem: Bool) {
        self.id = id
        self.displayID = displayID
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.role = role
        self.stackPosition = stackPosition
        self.note = note
        self.hasProblem = hasProblem
    }

    public var displayName: String {
        if title.isEmpty {
            return appName
        }
        return "\(appName) — \(title)"
    }
}

public struct OrganizerStatus: Equatable {
    public var isRunning: Bool
    public var isPaused: Bool
    public var isEnabled: Bool
    public var needsPermission: Bool
    public var isOrganizerHidden: Bool
    public var organizedCount: Int
    public var problemCount: Int

    public init(isRunning: Bool,
                isPaused: Bool,
                isEnabled: Bool,
                needsPermission: Bool,
                isOrganizerHidden: Bool,
                organizedCount: Int,
                problemCount: Int) {
        self.isRunning = isRunning
        self.isPaused = isPaused
        self.isEnabled = isEnabled
        self.needsPermission = needsPermission
        self.isOrganizerHidden = isOrganizerHidden
        self.organizedCount = organizedCount
        self.problemCount = problemCount
    }

    /// True when windows are actually being organized.
    public var isActive: Bool {
        return isRunning && isEnabled && !isPaused && !needsPermission
    }
}

/// Coordinates everything: reacts to events from the system, decides which window is the
/// primary one on each display, asks the arrangement engine for the layout and applies it.
///
/// The controller only talks to the system through `WindowSystemDriver`, so the complete
/// behaviour can be exercised against a simulated desktop.
public final class OrganizerController {
    /// A pointer movement larger than this while the button is held is treated as a drag.
    public static let dragThreshold: Double = 12
    /// How long after a change the layout is verified once more.
    public static let settleDelay: Double = 0.4
    /// More than this many layout passes that change something within `activityWindow`
    /// seconds pause the organizer briefly; this guarantees there can be no endless loop
    /// with an application that keeps undoing changes.
    public static let activityLimit = 24
    public static let activityWindow: Double = 2
    public static let throttleDuration: Double = 2

    public let state: WindowStateManager
    private let driver: WindowSystemDriver
    private let engine = WindowArrangementEngine()
    private let store: WindowStateStore?

    /// The current preferences. Assigning a new value re-arranges the windows.
    public var settings: AppSettings {
        didSet {
            let clean = settings.sanitized()
            if clean != settings {
                // Assigning inside the observer does not trigger it again.
                settings = clean
            }
            if settings != oldValue {
                settingsDidChange(from: oldValue)
            }
        }
    }

    public private(set) var isRunning = false
    public private(set) var isPaused = false
    public private(set) var isOrganizerHidden = false
    public private(set) var needsPermission = false
    /// Called (on the main thread) whenever something the interface shows has changed.
    public var onChange: (() -> Void)?

    /// Supplied by the platform so changes to Reduce Motion take effect immediately.
    public var allowsMotion: () -> Bool = { false }
    public var onFramesChanged: (() -> Void)?
    private struct Slide {
        let window: ManagedWindow
        let start: ScreenRect
        let end: ScreenRect
        let edge: OrganizerEdge
    }
    private var slideTask: ScheduledTask?

    private func cancelSlide() {
        slideTask?.cancel()
        slideTask = nil
    }

    private func advanceSlide(_ slides: [Slide], started: Double) {
        slideTask = nil
        guard status.isActive, driver.isTrusted, !driver.isMouseButtonDown() else {
            requestArrange(after: 0)
            return
        }
        let now = driver.now()
        let progress = allowsMotion() ? min(1, (now - started) / 0.12) : 1
        let remaining = pow(1 - progress, 3)
        var continuing = [Slide]()
        for slide in slides {
            var frame = slide.end
            // Resize once. Repeated live resizing makes document and browser views reflow.
            let dx = ((slide.start.x - frame.x) * remaining).rounded()
            let dy = ((slide.start.y - frame.y) * remaining).rounded()
            if abs(dx) > 1 { frame.x += dx }
            if abs(dy) > 1 { frame.y += dy }
            _ = applyFrame(frame, to: slide.window, edge: slide.edge, now: now)
            if !slide.window.hasProblem && !slide.window.awaitingMove {
                continuing.append(slide)
            }
        }
        onFramesChanged?()
        if progress < 1 && !continuing.isEmpty {
            slideTask = driver.schedule(after: 1.0 / 60) { [weak self] in
                self?.advanceSlide(continuing, started: started)
            }
        } else {
            requestArrange(after: 0)
        }
    }

    private var pendingArrange: ScheduledTask?
    private var pendingFireTime: Double = 0
    private var settleTask: ScheduledTask?
    private var mousePoll: ScheduledTask?
    private var saveTask: ScheduledTask?
    private var resumeTask: ScheduledTask?
    private var pressSeen = false
    private var pressStart = ScreenPoint.zero
    private var isArranging = false

    private(set) var primaryByDisplay = Dictionary<ScreenID, WinID>()
    private var forcedPrimary = Dictionary<ScreenID, WinID>()
    private(set) var lastInputs = Dictionary<ScreenID, ArrangementInput>()
    private(set) var lastResults = Dictionary<ScreenID, ArrangementResult>()
    private(set) var lastOrder = Dictionary<ScreenID, [WinID]>()
    private(set) var lastSequences = Dictionary<ScreenID, [WinID]>()
    private var lastFocusedDisplay: ScreenID?
    private var lastDisplays = Array<DisplayDescriptor>()
    /// Most recently active window first.
    private(set) var recency = Array<WinID>()
    /// User-defined order; the first element is position 1 (next to the active window).
    private(set) var manualOrder = Array<WinID>()
    private var activityTimes = Array<Double>()
    private var throttledUntil: Double = 0
    private var stackingAttempts = Dictionary<ScreenID, [Double]>()
    private var lastSummaries = Array<OrganizerWindowSummary>()
    private var lastStatus: OrganizerStatus?

    public init(driver: WindowSystemDriver, settings: AppSettings, ownPID: Int32, store: WindowStateStore? = nil) {
        self.driver = driver
        self.settings = settings.sanitized()
        self.store = store
        let persisted = store?.load() ?? Array<PersistedWindowState>()
        self.state = WindowStateManager(ownPID: ownPID, persisted: persisted)
    }

    // MARK: - Lifecycle

    private var strips = [ScreenID:ScrollingStrip]()
    public var sessionIdentity: ((WindowDescriptor)->String?)?
    public var loadStripSession: (() -> Data?)?
    public var saveStripSession: ((Data?) -> Void)?
    public var onStripOverview: ((ScreenID,[ScreenRect],ScreenRect,WinID?,Int?) -> Void)?
    private var savedStrips = [String:SavedStrip]()
    private var sleepingStrips = [ScreenID:[ScrollingStrip]]()
    private func saveStrips() {
        guard settings.strip.resumeSession else { return }
        var output = savedStrips
        for display in lastDisplays {
            guard let layout = strips[display.id] else { continue }
            var identities = [WinID:String]()
            for id in Set(layout.ids).union(layout.floated) {
                if let w = state.window(id), let identity = sessionIdentity?(w.descriptor) { identities[id] = identity }
            }
            output[display.key] = SavedStrip(layout:layout,identities:identities)
        }
        if let data = try? JSONEncoder().encode(output) { saveStripSession?(data) }
    }
    private func overview(_ display:DisplayDescriptor,_ strip:ScrollingStrip) {
        guard settings.strip.miniMap else { return }
        let viewport = ScreenRect(x:display.visibleFrame.x+strip.offset,y:display.visibleFrame.y,width:display.visibleFrame.width,height:display.visibleFrame.height)
        onStripOverview?(display.id,strip.logical(display.visibleFrame,settings.strip),viewport,strip.focused,strip.index)
    }
    public func canPerform(_ action:StripAction,on id:ScreenID) -> Bool {
        guard stripDisplay(id) != nil, let strip = strips[id] else { return false }
        if action == .raiseFloats { return !strip.floated.isEmpty }
        if action == .float { return strip.focused != nil }
        if action == .resume { return strip.grid != nil }
        guard let i = strip.index else { return false }
        let column = strip.columns[i]
        switch action {
        case .left,.swapLeft,.stack,.first: return i > 0
        case .right,.swapRight,.last: return i+1 < strip.columns.count
        case .up,.swapUp: return column.members.first != column.active
        case .down,.swapDown: return column.members.last != column.active
        case .tabs,.extract,.equal: return column.members.count > 1
        case .transfer: return lastDisplays.filter { settings.isDisplayEnabled($0.key) }.count > 1
        case .two,.three,.four,.five,.six,.leftTriple,.rightTriple: return strip.ids.count >= 2
        default: return true
        }
    }
    private var lastLanding: WinID?
    private var publishedStripTarget: ScreenID?
    private var gestureDisplay: ScreenID?
    public var stripTarget: ScreenID? {
        guard let id = currentDisplay(), stripDisplay(id) != nil else { return nil }
        return id
    }
    private func stripDisplay(_ id: ScreenID) -> DisplayDescriptor? {
        guard isRunning, !isPaused, driver.isTrusted, settings.organizationEnabled else { return nil }
        return lastDisplays.first { $0.id == id && settings.isDisplayEnabled($0.key) && settings.mode($0.key) == .strip }
    }
    public func beginStrip(at point: ScreenPoint) -> Bool {
        guard let display = lastDisplays.first(where: { $0.frame.contains(point) }),
              stripDisplay(display.id) != nil, let strip = strips[display.id], strip.columns.count > 1, strip.grid == nil else { return false }
        guard !driver.isMouseButtonDown() else { return false }
        cancelStripSettle()
        gestureDisplay = display.id
        return true
    }
    private var settling: ScheduledTask?
    private var settleGeneration = 0
    private func cancelStripSettle() {
        settleGeneration += 1
        settling?.cancel()
        settling = nil
    }
    private func settleStrip(_ id:ScreenID, from:Double, to:Double, target:WinID, started:Double, generation:Int) {
        guard generation == settleGeneration, let display = stripDisplay(id),
              var strip = strips[id], strip.focused == target, state.window(target)?.isInLayout == true else { return }
        let progress = min(1,max(0,(driver.now()-started)/0.12))
        strip.offset = from + (to-from)*(1-pow(1-progress,3))
        strips[id] = strip
        let frames = strip.frames(display.visibleFrame,settings.strip,avoiding:lastDisplays.filter { $0.id != id }.map(\.frame))
        for window in state.layoutMembers(on:id) {
            if let frame = frames[window.id] { _ = applyFrame(frame,to:window,edge:.left,now:driver.now()) }
        }
        onFramesChanged?()
        overview(display,strip)
        if progress < 1 {
            settling = driver.schedule(after:1.0/60) { [weak self] in
                self?.settleStrip(id,from:from,to:to,target:target,started:started,generation:generation)
            }
        } else { settling = nil; scheduleSave() }
    }
    private var motionTask: ScheduledTask?
    public func moveStrip(_ delta: Double) -> Bool {
        guard let id = gestureDisplay, let display = stripDisplay(id), var strip = strips[id] else { return false }
        strip.offset += delta * settings.strip.sensitivity * (settings.strip.reverse ? -1 : 1)
        strip.clamp(display.visibleFrame,settings.strip)
        strips[id] = strip
        if motionTask == nil {
            motionTask = driver.schedule(after: 0) { [weak self] in
                guard let self else { return }
                self.motionTask = nil
                guard self.gestureDisplay == id, self.stripDisplay(id) != nil, let current = self.strips[id] else { return }
                let frames = current.frames(display.visibleFrame,self.settings.strip,avoiding:self.lastDisplays.filter { $0.id != id }.map(\.frame))
                let ordered = self.state.layoutMembers(on:id).sorted { a,b in
                    let av = (frames[a.id]?.intersection(display.visibleFrame)?.width ?? 0) > self.settings.strip.sliver
                    let bv = (frames[b.id]?.intersection(display.visibleFrame)?.width ?? 0) > self.settings.strip.sliver
                    return av != bv ? av : a.id < b.id
                }
                for window in ordered {
                    guard let target = frames[window.id] else { continue }
                    _ = self.applyFrame(target,to:window,edge:.left,now:self.driver.now())
                }
                self.overview(display,current)
                self.onFramesChanged?()
            }
        }
        return true
    }
    public func endStrip(velocity: Double, commit: Bool) {
        cancelStripSettle()
        guard let id = gestureDisplay else { return }
        gestureDisplay = nil
        motionTask?.cancel(); motionTask = nil
        guard commit, let display = stripDisplay(id), var strip = strips[id],
              let target = strip.landing(display.visibleFrame,settings.strip,velocity:velocity * settings.strip.sensitivity * (settings.strip.reverse ? -1 : 1)) else { return }
        let initialOffset = strip.offset
        lastLanding = target
        strip.select(target)
        strip.reveal(display.visibleFrame,settings.strip,center:true)
        let finalOffset = strip.offset
        let animate = settings.transition == .subtle && allowsMotion() && abs(finalOffset-initialOffset) > 1
        if animate { strip.offset = initialOffset }
        strips[id] = strip
        activate(target)
        if animate {
            settleStrip(id,from:initialOffset,to:finalOffset,target:target,started:driver.now(),generation:settleGeneration)
        }
    }
    public func stripAction(_ action: StripAction, display id: ScreenID, width: Double? = nil) {
        guard let display = stripDisplay(id), var strip = strips[id] else { return }
        endStrip(velocity:0,commit:false)
        if action == .raiseFloats {
            for window in strip.floated.sorted() { _ = driver.raise(window) }
            return
        }
        if action == .transfer {
            let enabled = lastDisplays.filter { settings.isDisplayEnabled($0.key) }
            guard enabled.count > 1, let from = enabled.firstIndex(where:{ $0.id == id }),
                  let focus = strip.focused, let window = state.window(focus) else { return }
            let dest = enabled[(from+1)%enabled.count]
            var desired = window.userFrame
            desired.x = dest.visibleFrame.x + max(0,(dest.visibleFrame.width-desired.width)/2)
            desired.y = dest.visibleFrame.y + max(0,(dest.visibleFrame.height-desired.height)/2)
            let target = Self.fitted(desired,into:dest.visibleFrame,canResize:window.descriptor.canResize)
            _ = applyFrame(target,to:window,edge:.left,now:driver.now())
            guard window.knownFrame.intersects(dest.visibleFrame) else { return }
            window.displayID = dest.id
            window.userFrame = target
            strip.floated.remove(focus)
            strips[id] = strip
            activate(focus)
            return
        }
        let prior = strip.focused
        if [.cycle,.full,.match].contains(action) || width != nil {
            for i in strip.columns.indices where action == .match || i == strip.index { strip.columns[i].acceptedWidth = nil }
        }
        if let width, let i = strip.index { strip.columns[i].width = min(1,max(0.1,width)) }
        else { strip.act(action,prefs:settings.strip) }
        if [.two,.three,.four,.five,.six,.leftTriple,.rightTriple].contains(action), let focus = strip.focused, let i = strip.ids.firstIndex(of:focus) {
            let count = [StripAction.two:2,.three:3,.four:4,.five:5,.six:6,.leftTriple:3,.rightTriple:3][action] ?? 0
            let selected = (Array(strip.ids[i...])+Array(strip.ids[..<i])).prefix(count)
            for id in selected.reversed() { _ = driver.raise(id) }
        }
        if action == .float, let prior, strip.floated.contains(prior), let window = state.window(prior) {
            _ = release(window,now:driver.now())
        }
        strip.reveal(display.visibleFrame,settings.strip,center:action == .center)
        strips[id] = strip
        overview(display,strip)
        scheduleSave()
        if let target = strip.focused, prior != target { activate(target) }
        else { requestArrange(after:0) }
    }

    public func start() {
        if isRunning {
            return
        }
        isRunning = true
        CascadeLog.info("Organizer started")
        requestArrange(after: 0)
        notifyIfChanged(force: true)
    }

    /// Stops organizing. With `restoreWindows` every window the organizer has moved is put
    /// back to the geometry its user chose.
    public func stop(restoreWindows: Bool) {
        cancelTasks()
        saveStrips()
        if restoreWindows && isRunning {
            restoreAllWindows()
            store?.save(Array<PersistedWindowState>())
        } else {
            for display in lastDisplays where settings.mode(display.key) == .strip {
                for window in state.allWindows where window.displayID == display.id && window.wasTouched {
                    if (window.knownFrame.intersection(display.visibleFrame)?.width ?? 0) < min(80,window.knownFrame.width) {
                        _ = release(window,now:driver.now())
                    }
                }
            }
            store?.save(state.persistedStates())
        }
        isRunning = false
        CascadeLog.info("Organizer stopped (windows restored: \(restoreWindows))")
        notifyIfChanged(force: true)
    }

    /// Entry point for notifications from the platform layer.
    public func handle(_ event: OrganizerEvent) {
        if !isRunning {
            return
        }
        switch event {
        case .focusChanged, .permissionChanged:
            requestArrange(after: 0)
        case .windowsChanged:
            requestArrange(after: 0.03)
        case .frameChanged:
            if slideTask != nil { return }
            requestArrange(after: 0.05)
        case .displaysChanged:
            endStrip(velocity:0,commit:false)
            cancelSlide()
            requestArrange(after: 0.3)
        case .spaceChanged:
            endStrip(velocity:0,commit:false)
            cancelSlide()
            requestArrange(after: 0.35)
        }
    }

    // MARK: - Commands

    public func setPaused(_ paused: Bool) {
        resumeTask?.cancel()
        resumeTask = nil
        if isPaused == paused {
            return
        }
        isPaused = paused
        resumeTask?.cancel()
        resumeTask = nil
        CascadeLog.info(paused ? "Organization paused" : "Organization resumed")
        if paused {
                endStrip(velocity:0,commit:false)
            cancelSlide()
            clearRoles()
        } else {
            requestArrange(after: 0)
        }
        notifyIfChanged(force: true)
    }

    public func togglePause() {
        setPaused(!isPaused)
    }

    /// Pauses organization and resumes it automatically after the given number of seconds.
    public func pause(forSeconds seconds: Double) {
        setPaused(true)
        resumeTask = driver.schedule(after: seconds) { [weak self] in
            self?.setPaused(false)
        }
    }

    public func setOrganizerHidden(_ hidden: Bool) {
        if isOrganizerHidden == hidden {
            return
        }
        isOrganizerHidden = hidden
        requestArrange(after: 0)
        notifyIfChanged(force: true)
    }

    public func toggleOrganizerVisibility() {
        setOrganizerHidden(!isOrganizerHidden)
    }

    /// Forgets failures and user overrides and lays everything out again.
    public func reorganizeNow() {
        state.resetTransientState()
        stackingAttempts.removeAll()
        throttledUntil = 0
        activityTimes.removeAll()
        if isPaused {
            setPaused(false)
        } else {
            requestArrange(after: 0)
        }
    }

    /// Puts every window back to the geometry its user chose and, optionally, pauses.
    /// Without the pause the windows are organized again on the next event.
    public func restoreOriginalLayout(andPause pause: Bool) {
        cancelTasks()
        restoreAllWindows()
        store?.save(Array<PersistedWindowState>())
        if pause {
            isPaused = true
            CascadeLog.info("Original layout restored; organization paused")
        }
        notifyIfChanged(force: true)
    }

    /// Gives a window keyboard focus; the layout follows through the normal event path.
    public func activate(_ id: WinID) {
        guard isRunning, state.window(id) != nil else {
            return
        }
        if !driver.focus(id) {
            CascadeLog.warning("The system did not activate window \(id)")
        }
        requestArrange(after: 0)
        scheduleSettle()
    }

    /// Cycles forwards: activates the window that has been inactive the longest (or the
    /// following window in manual order).
    public func activateNext() {
        if let target = neighbour(forward: true) {
            activate(target)
        }
    }

    /// Goes back: activates the most recently used inactive window (or the preceding
    /// window in manual order).
    public func activatePrevious() {
        if let target = neighbour(forward: false) {
            activate(target)
        }
    }

    /// Activates the window at the given organizer position (1 = next to the active window).
    public func activateStackPosition(_ position: Int) {
        guard let display = currentDisplay(), let sequence = lastSequences[display] else {
            return
        }
        if position >= 1 && position <= sequence.count {
            activate(sequence[position - 1])
        }
    }

    /// Moves a window by `delta` places in the manual order (negative = towards the active window).
    public func moveInManualOrder(_ id: WinID, by delta: Int) {
        guard let window = state.window(id), delta != 0 else {
            return
        }
        let siblings = manualOrder.filter { other in
            if let candidate = state.window(other) {
                return candidate.displayID == window.displayID && candidate.isInLayout
            }
            return false
        }
        guard let from = siblings.firstIndex(of: id) else {
            return
        }
        let to = min(max(from + delta, 0), siblings.count - 1)
        if to == from {
            return
        }
        var reordered = siblings
        reordered.remove(at: from)
        reordered.insert(id, at: to)
        replaceManualOrder(of: siblings, with: reordered)
        requestArrange(after: 0)
    }

    // MARK: - Information for the interface

    public var status: OrganizerStatus {
        var organized = 0
        var problems = 0
        for window in state.windows.values {
            if window.role != .unassigned {
                organized += 1
            }
            if window.hasProblem {
                problems += 1
            }
        }
        return OrganizerStatus(isRunning: isRunning,
                               isPaused: isPaused,
                               isEnabled: settings.organizationEnabled,
                               needsPermission: needsPermission,
                               isOrganizerHidden: isOrganizerHidden,
                               organizedCount: organized,
                               problemCount: problems)
    }

    /// Every known window: the primary window of each display first, then the organizer
    /// from position 1 outwards, then windows that are not organized.
    public func windowSummaries() -> [OrganizerWindowSummary] {
        var summaries = Array<OrganizerWindowSummary>()
        for window in state.allWindows {
            var note: String?
            if let exclusion = window.exclusion {
                note = exclusion.explanation
            } else if let absence = window.absence {
                note = absence.explanation
            }
            if let failure = window.lastFailure, window.hasProblem {
                note = failure
            }
            summaries.append(OrganizerWindowSummary(id: window.id,
                                                    displayID: window.displayID,
                                                    pid: window.descriptor.pid,
                                                    bundleID: window.descriptor.bundleID,
                                                    appName: window.descriptor.appName,
                                                    title: window.descriptor.title,
                                                    role: window.role,
                                                    stackPosition: window.stackPosition,
                                                    note: note,
                                                    hasProblem: window.hasProblem))
        }
        return summaries.sorted { lhs, rhs in
            let left = OrganizerController.sortKey(lhs)
            let right = OrganizerController.sortKey(rhs)
            if left.0 != right.0 { return left.0 < right.0 }
            if left.1 != right.1 { return left.1 < right.1 }
            if left.2 != right.2 { return left.2 < right.2 }
            return lhs.id < rhs.id
        }
    }

    /// The displays seen in the most recent snapshot.
    public var knownDisplays: [DisplayDescriptor] {
        return lastDisplays
    }

    /// The reserved organizer strip of a display in the most recent layout.
    public func organizerBand(on display: ScreenID) -> ScreenRect? {
        return lastResults[display]?.band
    }

    /// A plain-text description of the organizer's state for the diagnostics report.
    public func stateReport() -> String {
        var lines = Array<String>()
        let current = status
        lines.append("Organizer: running=\(current.isRunning) enabled=\(current.isEnabled) paused=\(current.isPaused) needsPermission=\(current.needsPermission) organizerHidden=\(current.isOrganizerHidden)")
        lines.append("Ordering: \(settings.ordering.rawValue)  focusMode=\(settings.focusModeEnabled)  expand=\(settings.expandSelectedWindows)")
        for display in lastDisplays {
            let organizer = settings.organizerSettings(forDisplay: display.key)
            lines.append("Display \(display.id) \"\(display.name)\" key=\(display.key) visible=\(display.visibleFrame) enabled=\(settings.isDisplayEnabled(display.key)) edge=\(organizer.edge.rawValue)")
            if settings.mode(display.key) == .strip, let strip = strips[display.id] {
                lines.append("  Scrolling Strip columns=\(strip.columns.map(\.members)) offset=\(strip.offset) focus=\(String(describing:strip.focused)) gesture=\(gestureDisplay == display.id)")
            }
            if let result = lastResults[display.id] {
                lines.append("  workspace=\(result.workspace) band=\(result.band) step=\(Int(result.step.rounded()))")
            }
        }
        for window in state.allWindows {
            var flags = Array<String>()
            flags.append("role=\(window.role.rawValue)")
            if let position = window.stackPosition { flags.append("position=\(position)") }
            if let exclusion = window.exclusion { flags.append("excluded=\(exclusion.rawValue)") }
            if let absence = window.absence { flags.append("absent=\(absence.rawValue)") }
            if window.userOverride { flags.append("userOverride") }
            if window.isAutoSized { flags.append("autoSized") }
            if !window.descriptor.canResize { flags.append("fixedSize") }
            if let failure = window.lastFailure { flags.append("problem=\"\(failure)\"") }
            lines.append("Window \(window.id) pid=\(window.descriptor.pid) [\(window.descriptor.bundleID)] \"\(window.descriptor.title)\" subrole=\(window.descriptor.subrole) display=\(window.displayID)")
            lines.append("  now=\(window.knownFrame) user=\(window.userFrame) original=\(window.originalFrame) \(flags.joined(separator: " "))")
        }
        lines.append("Last strip landing: " + (lastLanding.map(String.init) ?? "none"))
        return lines.joined(separator: "\n")
    }

    // MARK: - Scheduling

    private func requestArrange(after delay: Double) {
        let fireTime = driver.now() + delay
        if let pending = pendingArrange, !pending.isCancelled, pendingFireTime <= fireTime {
            return
        }
        pendingArrange?.cancel()
        pendingFireTime = fireTime
        pendingArrange = driver.schedule(after: delay) { [weak self] in
            self?.arrangeNow()
        }
    }

    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = driver.schedule(after: OrganizerController.settleDelay) { [weak self] in
            self?.settleTask = nil
            self?.arrangeNow()
        }
    }

    private func scheduleSave() {
        guard store != nil else {
            return
        }
        saveTask?.cancel()
        saveTask = driver.schedule(after: 1.0) { [weak self] in
            guard let controller = self else { return }
            controller.saveTask = nil
            controller.saveStrips()
            controller.store?.save(controller.state.persistedStates())
        }
    }

    private func cancelTasks() {
        endStrip(velocity:0,commit:false)
        cancelSlide()
        pendingArrange?.cancel()
        pendingArrange = nil
        settleTask?.cancel()
        settleTask = nil
        mousePoll?.cancel()
        mousePoll = nil
        saveTask?.cancel()
        saveTask = nil
        resumeTask?.cancel()
        resumeTask = nil
        pressSeen = false
    }

    private func beginPressTracking() {
        if !pressSeen {
            pressSeen = true
            pressStart = driver.mouseLocation()
        }
        if mousePoll == nil {
            pollMouse()
        }
    }

    private func pollMouse() {
        mousePoll = driver.schedule(after: 0.03) { [weak self] in
            guard let controller = self else { return }
            controller.mousePoll = nil
            if controller.driver.isMouseButtonDown() {
                controller.pollMouse()
            } else {
                controller.arrangeNow()
            }
        }
    }

    // MARK: - The layout pass

    private func arrangeNow() {
        cancelSlide()
        pendingArrange?.cancel()
        pendingArrange = nil
        if !isRunning {
            return
        }
        if isArranging {
            requestArrange(after: 0.02)
            return
        }
        let trusted = driver.isTrusted
        if needsPermission == trusted {
            needsPermission = !trusted
            CascadeLog.info(trusted ? "Accessibility permission is available" : "Accessibility permission is missing")
            notifyIfChanged(force: true)
        }
        if !trusted {
            endStrip(velocity:0,commit:false)
            return
        }
        // Never move windows while a mouse button is held: the user may be dragging or
        // resizing one, or may just be clicking an exposed edge. The pass runs on release.
        if driver.isMouseButtonDown() {
            beginPressTracking()
            return
        }
        let now = driver.now()
        if now < throttledUntil {
            requestArrange(after: throttledUntil - now + 0.01)
            return
        }
        let pressed = pressSeen
        let pressEnd = driver.mouseLocation()
        let pressDistance = pressed ? pressStart.distance(to: pressEnd) : 0
        pressSeen = false

        isArranging = true
        defer { isArranging = false }

        let snapshot = driver.snapshot()
        lastDisplays = snapshot.displays
        let previousFrames = Dictionary(uniqueKeysWithValues:state.allWindows.map { ($0.id,$0.knownFrame) })
        let report = state.sync(snapshot: snapshot, settings: settings, now: now, changedDuringPress: pressed)
        forget(report.removed)
        for id in report.added {
            if !manualOrder.contains(id) {
                manualOrder.insert(id, at: 0)
            }
            if !recency.contains(id) {
                recency.append(id)
            }
        }
        if let focused = snapshot.focusedWindow, let window = state.window(focused) {
            lastFocusedDisplay = window.displayID
        }

        var appliedCount = 0

        // Windows that stopped being managed go back to where their user had them.
        for id in report.releaseCandidates {
            if let window = state.window(id) {
                if release(window, now: now) {
                    appliedCount += 1
                }
            }
        }

        let active = !isPaused && settings.organizationEnabled
        if !active {
            clearRoles()
            if appliedCount > 0 || !report.added.isEmpty || !report.removed.isEmpty {
                scheduleSave()
            }
            notifyIfChanged(force: false)
            return
        }

        if pressed && pressDistance > OrganizerController.dragThreshold {
            handleDrop(report: report, snapshot: snapshot, at: pressEnd)
        }

        // Plan every display.
        struct Planned {
            var id: WinID
            var target: ScreenRect
            var priority: Int
            var edge: OrganizerEdge
        }
        struct Requirement {
            var display: ScreenID
            var primary: WinID
            var frontToBack: [WinID]
        }
        var planned = Array<Planned>()
        var requirements = Array<Requirement>()
        var newPrimaries = Dictionary<ScreenID, WinID>()
        var newRoles = Dictionary<WinID, OrganizerRole>()
        var newPositions = Dictionary<WinID, Int>()
        var newInputs = Dictionary<ScreenID, ArrangementInput>()
        var newResults = Dictionary<ScreenID, ArrangementResult>()
        var newOrder = Dictionary<ScreenID, [WinID]>()
        var newSequences = Dictionary<ScreenID, [WinID]>()

        for display in snapshot.displays {
            if !settings.isDisplayEnabled(display.key) {
                continue
            }
            let members = state.layoutMembers(on: display.id)
            if members.isEmpty {
                continue
            }
            var memberIDs = Set<WinID>()
            for member in members {
                memberIDs.insert(member.id)
            }
            // Front-to-back order; windows whose depth is unknown go to the back.
            var ordered = snapshot.frontToBack.filter { memberIDs.contains($0) }
            let known = Set(ordered)
            for member in members where !known.contains(member.id) {
                ordered.append(member.id)
            }
            guard var primaryID = ordered.first else {
                continue
            }
            if settings.mode(display.key) == .strip {
                var strip = strips[display.id] ?? ScrollingStrip()
                if strips[display.id] == nil && settings.strip.resumeSession {
                    if savedStrips.isEmpty, let data = loadStripSession?() { savedStrips = (try? JSONDecoder().decode([String:SavedStrip].self,from:data)) ?? [:] }
                    if let saved = savedStrips[display.key] {
                        let valid = Set(memberIDs.filter { id in
                            guard let window = state.window(id), let identity = sessionIdentity?(window.descriptor) else { return false }
                            return saved.identities[id] == identity
                        })
                        if !valid.isEmpty { strip = saved.layout; strip.reconcile(strip.ids.filter(valid.contains)); strip.floated.formIntersection(valid) }
                    }
                }
                let missing = Set(strip.ids).subtracting(memberIDs)
                if missing.contains(where:{ state.window($0)?.absence != nil }) {
                    var history = sleepingStrips[display.id] ?? []
                    history.removeAll { Set($0.ids) == Set(strip.ids) }
                    history.append(strip)
                    sleepingStrips[display.id] = Array(history.suffix(16))
                }
                if let history = sleepingStrips[display.id], let previous = history.last(where:{ Set($0.ids) == memberIDs && Set(strip.ids) != memberIDs }) {
                    strip = previous
                }
                let oldFocus = strip.focused
                strip.reconcile(ordered)
                if pressed {
                    for id in report.externallyChanged {
                        guard let window = state.window(id), window.displayID == display.id else { continue }
                        if strip.floated.contains(id) { window.userFrame = window.knownFrame; continue }
                        guard let i = strip.columns.firstIndex(where:{ $0.members.contains(id) }), let prior = previousFrames[id] else { continue }
                        if !window.knownFrame.hasSameSize(as:prior) {
                            let count = strip.columns[i].members.count
                            if count > 1 && !strip.columns[i].tabs && abs(prior.height-window.knownFrame.height) > 1 {
                                strip.columns[i].heightWeights[id] = max(0.15,Double(count)*window.knownFrame.height/display.visibleFrame.height)
                            }
                            strip.columns[i].acceptedWidth = nil
                            strip.columns[i].width = min(1,max(0.1,(window.knownFrame.width+settings.strip.innerGap)/(display.visibleFrame.width-2*settings.strip.outerGap+settings.strip.innerGap)))
                        } else if pressDistance > OrganizerController.dragThreshold && settings.dragReorderEnabled {
                            let x = pressEnd.x+strip.offset
                            let rects = strip.logical(display.visibleFrame,settings.strip)
                            if let dest = rects.indices.min(by:{ abs(rects[$0].midX-x) < abs(rects[$1].midX-x) }), dest != i {
                                let column = strip.columns.remove(at:i)
                                strip.columns.insert(column,at:dest)
                            }
                        }
                    }
                }
                let focus = snapshot.focusedWindow.flatMap { memberIDs.contains($0) ? $0 : nil }
                    ?? oldFocus.flatMap { memberIDs.contains($0) ? $0 : nil } ?? primaryID
                strip.select(focus)
                if gestureDisplay != display.id && oldFocus != focus { strip.reveal(display.visibleFrame,settings.strip) }
                strip.clamp(display.visibleFrame,settings.strip)
                strips[display.id] = strip
                newPrimaries[display.id] = focus
                newOrder[display.id] = strip.ids
                newSequences[display.id] = strip.columns.map(\.active)
                if strip.grid == nil {
                    for i in strip.columns.indices {
                        guard let w = state.window(strip.columns[i].active), let req = w.lastRequested,
                              let actual = w.lastResult, let previous = w.lastStripWidth,
                              abs(req.width-previous)<1, abs(actual.width-req.width)>1 else { continue }
                        strip.columns[i].acceptedWidth = actual.width
                    }
                }
                strips[display.id] = strip
                let frames = strip.frames(display.visibleFrame,settings.strip,avoiding:snapshot.displays.filter { $0.id != display.id }.map(\.frame))
                if strip.grid != nil && oldFocus != focus { _ = driver.raise(focus) }
                for (index,id) in strip.ids.enumerated() {
                    newRoles[id] = id == focus ? .primary : .stacked
                    newPositions[id] = index+1
                    if let frame = frames[id] {
                        state.window(id)?.lastStripWidth = frame.width
                        planned.append(Planned(id:id,target:frame,priority:id == focus ? 0 : index+1,edge:.left))
                    }
                }
                continue
            }
            for member in members { member.lastStripWidth = nil }
            if let forced = forcedPrimary[display.id], memberIDs.contains(forced) {
                primaryID = forced
            }
            guard let primaryWindow = state.window(primaryID) else {
                continue
            }
            if primaryByDisplay[display.id] != primaryID {
                if let previous = primaryByDisplay[display.id], let previousWindow = state.window(previous) {
                    previousWindow.userOverride = false
                }
                primaryWindow.userOverride = false
                markRecent(primaryID)
                CascadeLog.info("Display \(display.id): active window is now \(primaryID) (\(primaryWindow.descriptor.displayName)), \(ordered.count - 1) inactive")
            }
            newPrimaries[display.id] = primaryID

            let inactive = ordered.filter { $0 != primaryID }
            var sequence: [WinID]
            switch settings.ordering {
            case .recentNearActive:
                sequence = inactive
            case .recentAtEdge:
                sequence = inactive.sorted { recencyRank($0) > recencyRank($1) }
            case .manual:
                sequence = inactive.sorted { manualRank($0) < manualRank($1) }
            }
            if !settings.positionInactiveWindows {
                sequence = Array<WinID>()
            }

            let organizer = settings.organizerSettings(forDisplay: display.key)
            let primaryItem = makePrimaryItem(primaryWindow, display: display)
            var stack = Array<ArrangementItem>()
            for id in sequence.reversed() {
                if let window = state.window(id) {
                    stack.append(makeStackItem(window))
                }
            }
            let input = ArrangementInput(visibleFrame: display.visibleFrame,
                                         organizer: organizer,
                                         workspaceMargin: settings.workspaceMargin,
                                         organizerVisible: !isOrganizerHidden,
                                         primary: primaryItem,
                                         stack: stack)
            let result = engine.arrange(input)
            newInputs[display.id] = input
            newResults[display.id] = result
            newOrder[display.id] = ordered
            newSequences[display.id] = sequence

            newRoles[primaryID] = .primary
            if let target = result.frames[primaryID] {
                planned.append(Planned(id: primaryID, target: target, priority: 0, edge: organizer.edge))
            }
            for (index, id) in sequence.enumerated() {
                newRoles[id] = .stacked
                newPositions[id] = index + 1
                if let target = result.frames[id] {
                    planned.append(Planned(id: id, target: target, priority: index + 1, edge: organizer.edge))
                }
            }
            if settings.ordering.requiresStackingEnforcement && !sequence.isEmpty {
                requirements.append(Requirement(display: display.id, primary: primaryID, frontToBack: result.frontToBack))
            }
        }

        // Record the new roles.
        for window in state.windows.values {
            let role = newRoles[window.id] ?? .unassigned
            if role != window.role {
                window.previousRole = window.role
                window.role = role
            }
            window.stackPosition = newPositions[window.id]
        }
        let switched = newPrimaries.filter { display, id in
            primaryByDisplay[display].map { $0 != id } ?? false
        }
        primaryByDisplay = newPrimaries
        forcedPrimary.removeAll()
        lastInputs = newInputs
        lastResults = newResults
        lastOrder = newOrder
        lastSequences = newSequences

        // Apply: the primary windows first, then the organizer from the inside out.
        planned.sort { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.id < rhs.id
        }
        var slides = [Slide]()
        for operation in planned {
            if let window = state.window(operation.id) {
                if !snapshot.displays.contains(where: { $0.id == window.displayID && settings.mode($0.key) == .strip }), settings.transition == .subtle, switched[window.displayID] != nil,
                   allowsMotion(), !window.hasProblem, !window.knownFrame.hasSameOrigin(as: operation.target) {
                    slides.append(Slide(window: window, start: window.knownFrame, end: operation.target, edge: operation.edge))
                    continue
                }
                if applyFrame(operation.target, to: window, edge: operation.edge, now: now) {
                    appliedCount += 1
                }
            }
        }

        // Orders other than the natural one have to be produced by raising windows.
        for requirement in requirements {
            appliedCount += enforceStacking(display: requirement.display,
                                            primary: requirement.primary,
                                            required: requirement.frontToBack,
                                            snapshot: snapshot,
                                            now: now)
        }

        if !slides.isEmpty {
            advanceSlide(slides, started: now)
        }
        onFramesChanged?()
        if appliedCount > 0 || !slides.isEmpty {
            noteActivity(now: now)
            scheduleSettle()
            scheduleSave()
        } else if !report.added.isEmpty || !report.removed.isEmpty {
            scheduleSave()
        }
        notifyIfChanged(force: false)
    }

    private func makePrimaryItem(_ window: ManagedWindow, display: DisplayDescriptor) -> ArrangementItem {
        var item = ArrangementItem(id: window.id,
                                   preferredSize: window.userFrame.size,
                                   anchor: window.userFrame.origin,
                                   canResize: window.descriptor.canResize,
                                   expandsWhenPrimary: false,
                                   fixedFrame: nil)
        if window.userOverride {
            item.fixedFrame = window.knownFrame
            return item
        }
        if !settings.focusModeEnabled {
            // Focus mode off: the active window simply returns to its own geometry.
            item.fixedFrame = OrganizerController.fitted(window.userFrame, into: display.visibleFrame, canResize: window.descriptor.canResize)
            return item
        }
        let keepsSize = isSmall(window) && settings.smallWindowPolicy == .keepSize
        item.expandsWhenPrimary = settings.expandSelectedWindows && window.descriptor.canResize && !keepsSize
        return item
    }

    private func makeStackItem(_ window: ManagedWindow) -> ArrangementItem {
        var size = window.knownFrame.size
        var anchor = window.userFrame.origin
        if window.isAutoSized {
            if settings.restoreSizeWhenLeavingWorkspace || !settings.focusModeEnabled {
                size = window.userFrame.size
            } else {
                // Keeps the size it had in the workspace, and with it its position across the stack.
                anchor = window.knownFrame.origin
            }
        }
        return ArrangementItem(id: window.id,
                               preferredSize: size,
                               anchor: anchor,
                               canResize: window.descriptor.canResize,
                               expandsWhenPrimary: false,
                               fixedFrame: nil)
    }

    private func isSmall(_ window: ManagedWindow) -> Bool {
        return window.userFrame.width < settings.smallWindowWidth || window.userFrame.height < settings.smallWindowHeight
    }

    /// Moves (and if necessary and possible shrinks) a frame so that it lies inside `bounds`.
    static func fitted(_ frame: ScreenRect, into bounds: ScreenRect, canResize: Bool) -> ScreenRect {
        var result = frame
        if canResize {
            result.width = min(result.width, bounds.width)
            result.height = min(result.height, bounds.height)
        }
        result.x = clampValue(result.x, bounds.minX, bounds.maxX - result.width)
        result.y = clampValue(result.y, bounds.minY, bounds.maxY - result.height)
        return result.rounded()
    }

    /// A frame of the given size whose side facing the organizer's screen edge coincides
    /// with that side of `target`. Windows are positioned by their top-left corner, so a
    /// window that ends up with another size than requested has to be shifted to keep its
    /// exposed edge where the layout wants it (this matters for right and bottom organizers).
    static func anchored(_ target: ScreenRect, size: ScreenSize, edge: OrganizerEdge) -> ScreenRect {
        var frame = ScreenRect(origin: target.origin, size: size)
        switch edge {
        case .left, .top:
            break
        case .right:
            frame.x = target.maxX - size.width
        case .bottom:
            frame.y = target.maxY - size.height
        }
        return frame
    }

    /// Asks the system for a frame unless the window already has it. Returns true when a
    /// request was actually sent.
    private func applyFrame(_ target: ScreenRect, to window: ManagedWindow, edge: OrganizerEdge, now: Double) -> Bool {
        let current = window.knownFrame
        if target.isClose(to: current, tolerance: 1.0) {
            return false
        }
        if let requested = window.lastRequested, requested.isClose(to: target, tolerance: 0.5),
           let result = window.lastResult, result.isClose(to: current, tolerance: 1.0) {
            // This exact request has been made before and the window settled on its
            // current frame. Asking again would only start a loop.
            return false
        }
        var request = target
        var changeSize = !target.hasSameSize(as: current, tolerance: 1.0)
        if changeSize, let requested = window.lastRequested, let result = window.lastResult,
           requested.hasSameSize(as: target, tolerance: 0.5), result.hasSameSize(as: current, tolerance: 1.0) {
            // This size has been asked for before and the window answered with the size it
            // has now (fixed, minimum or stepped sizes): only its position is still open.
            request = OrganizerController.anchored(target, size: current.size, edge: edge)
            changeSize = false
            if request.isClose(to: current, tolerance: 1.0) {
                window.lastRequested = target
                return false
            }
        }

        var outcome = driver.apply(frame: request, to: window.id, changeSize: changeSize)
        CascadeLog.debug("Window \(window.id): \(current) -> \(request)\(changeSize ? " (resize)" : ""), got \(outcome.actual.map { $0.description } ?? "no answer")\(outcome.error.map { ", error: " + $0 } ?? "")")
        if outcome.error == nil, changeSize, let actual = outcome.actual, !actual.hasSameSize(as: target, tolerance: 1.0) {
            // The window chose another size: keep the side that faces the organizer in place.
            // The comparison is with the position that was asked for, not with the one
            // just read back: an application that moves a moment late would otherwise
            // still carry out the first, uncorrected request.
            let corrected = OrganizerController.anchored(target, size: actual.size, edge: edge)
            if !corrected.hasSameOrigin(as: request, tolerance: 1.0) {
                let second = driver.apply(frame: corrected, to: window.id, changeSize: false)
                if second.error == nil {
                    outcome = second
                }
            }
        }

        window.lastRequested = target
        window.lastApplyTime = now
        if let actual = outcome.actual {
            if !actual.isClose(to: current, tolerance: 1.0) {
                window.wasTouched = true
            }
            window.knownFrame = actual
            window.lastResult = actual
        } else {
            window.lastResult = nil
        }
        if let error = outcome.error {
            // Rejected outright. The request is repeated on the following passes until the
            // failure limit takes the window out of the layout.
            window.failureCount += 1
            window.lastFailure = error
            window.lastResult = nil
            CascadeLog.warning("Window \(window.id) (\(window.descriptor.displayName)): \(error)")
        } else {
            window.wasTouched = true
            window.failureCount = 0
            let actual = outcome.actual ?? target
            let expected = OrganizerController.anchored(target, size: actual.size, edge: edge)
            if !actual.hasSameOrigin(as: expected, tolerance: WindowStateManager.adjustmentTolerance) {
                // Not there, or not there yet: some applications carry out a move a moment
                // after the request. The verification pass decides; until then the same
                // request is not repeated.
                window.awaitingMove = true
                CascadeLog.debug("Window \(window.id) (\(window.descriptor.displayName)) reports \(actual) after being asked for \(expected)")
            } else {
                // A different size is normal for windows with a fixed, minimum or stepped size.
                window.awaitingMove = false
                window.lastFailure = nil
            }
        }
        return true
    }

    /// Returns a window the organizer no longer manages to its user's geometry.
    private func release(_ window: ManagedWindow, now: Double) -> Bool {
        var sent = false
        if window.wasTouched && !window.userFrame.isClose(to: window.knownFrame, tolerance: 1.0) {
            let changeSize = !window.userFrame.hasSameSize(as: window.knownFrame, tolerance: 1.0)
            let outcome = driver.apply(frame: window.userFrame, to: window.id, changeSize: changeSize)
            if let actual = outcome.actual {
                window.knownFrame = actual
            }
            if let error = outcome.error {
                window.lastFailure = error
                CascadeLog.warning("Could not restore window \(window.id): \(error)")
                return false
            }
            sent = true
        }
        window.lastRequested = nil
        window.lastStripWidth = nil
        window.lastResult = nil
        window.awaitingMove = false
        window.lastApplyTime = now
        window.wasTouched = false
        window.userOverride = false
        return sent
    }

    private func restoreAllWindows() {
        let now = driver.now()
        var restored = 0
        for window in state.allWindows where window.wasTouched {
            if release(window, now: now) {
                restored += 1
            }
        }
        clearRoles()
        primaryByDisplay.removeAll()
        lastResults.removeAll()
        lastInputs.removeAll()
        lastSequences.removeAll()
        lastOrder.removeAll()
        CascadeLog.info("Restored \(restored) window(s) to their own geometry")
    }

    private func clearRoles() {
        for window in state.windows.values {
            if window.role != .unassigned {
                window.previousRole = window.role
                window.role = .unassigned
            }
            window.stackPosition = nil
            window.userOverride = false
        }
        primaryByDisplay.removeAll()
    }

    /// Raises windows until the stacking order matches the required one. Returns the number
    /// of windows raised.
    private func enforceStacking(display: ScreenID, primary: WinID, required: [WinID], snapshot: DesktopSnapshot, now: Double) -> Int {
        let raises = ZOrderPlanner.raisesNeeded(required: required, actual: snapshot.frontToBack)
        if raises.isEmpty {
            return 0
        }
        var attempts = (stackingAttempts[display] ?? Array<Double>()).filter { now - $0 < 2.0 }
        if attempts.count >= 3 {
            if attempts.count == 3 {
                CascadeLog.warning("The stacking order on display \(display) could not be established; giving up until the next change")
                attempts.append(now)
                stackingAttempts[display] = attempts
            }
            return 0
        }
        attempts.append(now)
        stackingAttempts[display] = attempts
        var raised = 0
        for id in raises {
            if driver.raise(id) {
                raised += 1
            } else {
                CascadeLog.warning("The system did not raise window \(id)")
            }
        }
        // Raising must not take keyboard focus away from the primary window.
        if snapshot.focusedWindow == primary {
            let after = driver.snapshot()
            if after.focusedWindow != primary {
                _ = driver.focus(primary)
            }
        }
        return raised
    }

    /// A window was dragged and dropped. In manual order, dropping it on the organizer
    /// moves it to that place instead of making it the primary window.
    private func handleDrop(report: WindowStateManager.SyncReport, snapshot: DesktopSnapshot, at point: ScreenPoint) {
        guard settings.ordering == .manual, settings.dragReorderEnabled else {
            return
        }
        for id in report.externallyChanged {
            guard let window = state.window(id), window.role == .stacked, window.isInLayout else {
                continue
            }
            let display = window.displayID
            guard let result = lastResults[display], let input = lastInputs[display], result.band.contains(point) else {
                continue
            }
            let previousStack = input.stack.map { $0.id }
            guard previousStack.contains(id), let previousPrimary = primaryByDisplay[display] else {
                continue
            }
            let dropIndex = engine.stackIndex(at: point, input: input, result: result)
            // Positions count from the active window outwards, the stack from the screen edge inwards.
            let previousSequence = Array(previousStack.reversed())
            var sequence = previousSequence
            sequence.removeAll { $0 == id }
            let position = min(max(previousStack.count - 1 - dropIndex, 0), sequence.count)
            sequence.insert(id, at: position)
            replaceManualOrder(of: previousSequence, with: sequence)
            forcedPrimary[display] = previousPrimary
            window.conflictTimes.removeAll()
            // The click that started the drag activated the dragged window; hand focus back.
            _ = driver.focus(previousPrimary)
            CascadeLog.info("Window \(id) moved to organizer position \(position + 1)")
        }
    }

    /// Rewrites the manual order so that the given windows appear in the new relative
    /// order while every other window keeps its place.
    private func replaceManualOrder(of windows: [WinID], with reordered: [WinID]) {
        for id in windows where !manualOrder.contains(id) {
            manualOrder.append(id)
        }
        let members = Set(windows)
        var slots = Array<Int>()
        for (index, id) in manualOrder.enumerated() where members.contains(id) {
            slots.append(index)
        }
        if slots.count != reordered.count {
            return
        }
        for (offset, slot) in slots.enumerated() {
            manualOrder[slot] = reordered[offset]
        }
    }

    // MARK: - Helpers

    private func settingsDidChange(from old: AppSettings) {
        endStrip(velocity:0,commit:false)
        cancelSlide()
        if !isRunning {
            return
        }
        if old.strip.resumeSession && !settings.strip.resumeSession { savedStrips.removeAll(); saveStripSession?(nil) }
        if old.organizationEnabled && !settings.organizationEnabled {
            // Turning organization off hands every window back to its user.
            restoreOriginalLayout(andPause: false)
        } else {
            requestArrange(after: 0)
        }
        notifyIfChanged(force: true)
    }

    private func forget(_ ids: [WinID]) {
        if ids.isEmpty {
            return
        }
        let gone = Set(ids)
        for display in Array(strips.keys) {
            if var layout = strips[display] {
                layout.floated.subtract(gone)
                layout.reconcile(layout.ids.filter { !gone.contains($0) })
                strips[display] = layout
            }
            sleepingStrips[display]?.removeAll { !Set($0.ids).isDisjoint(with:gone) }
        }
        recency.removeAll { gone.contains($0) }
        manualOrder.removeAll { gone.contains($0) }
        for (display, primary) in primaryByDisplay where gone.contains(primary) {
            primaryByDisplay.removeValue(forKey: display)
        }
    }

    private func markRecent(_ id: WinID) {
        recency.removeAll { $0 == id }
        recency.insert(id, at: 0)
    }

    private func recencyRank(_ id: WinID) -> Int {
        return recency.firstIndex(of: id) ?? Int.max
    }

    private func manualRank(_ id: WinID) -> Int {
        return manualOrder.firstIndex(of: id) ?? Int.max
    }

    private func noteActivity(now: Double) {
        activityTimes = activityTimes.filter { now - $0 < OrganizerController.activityWindow }
        activityTimes.append(now)
        if activityTimes.count > OrganizerController.activityLimit {
            activityTimes.removeAll()
            throttledUntil = now + OrganizerController.throttleDuration
            CascadeLog.warning("Too many layout changes in a short time; pausing for \(Int(OrganizerController.throttleDuration)) seconds")
        }
    }

    /// The display the next keyboard command applies to.
    private func currentDisplay() -> ScreenID? {
        if let display = lastFocusedDisplay, lastOrder[display] != nil {
            return display
        }
        let pointer = driver.mouseLocation()
        for display in lastDisplays where display.frame.contains(pointer) && lastOrder[display.id] != nil {
            return display.id
        }
        return lastOrder.keys.sorted().first
    }

    private func neighbour(forward: Bool) -> WinID? {
        guard let display = currentDisplay(), let ordered = lastOrder[display], ordered.count > 1 else {
            return nil
        }
        guard let primary = primaryByDisplay[display] else {
            return ordered.first
        }
        if stripDisplay(display) != nil, let i = ordered.firstIndex(of:primary) {
            return ordered[(i + (forward ? 1 : ordered.count-1)) % ordered.count]
        }
        if settings.ordering == .manual {
            let members = Set(ordered)
            let cycle = manualOrder.filter { members.contains($0) }
            guard let index = cycle.firstIndex(of: primary), cycle.count > 1 else {
                return nil
            }
            let next = forward ? (index + 1) % cycle.count : (index + cycle.count - 1) % cycle.count
            return cycle[next]
        }
        let inactive = ordered.filter { $0 != primary }
        // `ordered` is front to back: the last element has been inactive the longest.
        return forward ? inactive.last : inactive.first
    }

    private static func sortKey(_ summary: OrganizerWindowSummary) -> (Int, UInt32, Int) {
        switch summary.role {
        case .primary:
            return (0, summary.displayID, 0)
        case .stacked:
            return (0, summary.displayID, summary.stackPosition ?? Int.max)
        case .unassigned:
            return (1, summary.displayID, 0)
        }
    }

    private func notifyIfChanged(force: Bool) {
        let summaries = windowSummaries()
        let current = status
        let target = stripTarget
        let contextChanged = target != publishedStripTarget
        publishedStripTarget = target
        if force || contextChanged || summaries != lastSummaries || current != lastStatus {
            lastSummaries = summaries
            lastStatus = current
            if let callback = onChange {
                callback()
            }
        }
    }
}
