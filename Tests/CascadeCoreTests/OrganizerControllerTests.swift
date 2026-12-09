import Foundation
import XCTest
@testable import CascadeCore

final class OrganizerControllerTests: XCTestCase {
    private let big = ScreenRect(x: 120, y: 80, width: 1200, height: 800)

    /// Four ordinary application windows; `safari` is frontmost, then `mail`, `notes`, `xcode`.
    private func standardDesktop() -> (FakeDesktop, [WinID]) {
        let desktop = FakeDesktop()
        let xcode = desktop.addWindow(app: "Xcode", title: "Project", frame: ScreenRect(x: 60, y: 60, width: 1300, height: 850))
        let notes = desktop.addWindow(app: "Notes", title: "Ideas", frame: ScreenRect(x: 200, y: 120, width: 1000, height: 700))
        let mail = desktop.addWindow(app: "Mail", title: "Inbox", frame: ScreenRect(x: 150, y: 90, width: 1100, height: 760))
        let safari = desktop.addWindow(app: "Safari", title: "Apple", frame: big)
        return (desktop, [safari, mail, notes, xcode])
    }

    private func stackPositions(_ controller: OrganizerController, display: ScreenID = 1) -> [WinID] {
        return controller.lastSequences[display] ?? []
    }

    // MARK: - Basic behaviour

    func testInitialArrangementExpandsTheFrontWindowAndStacksTheRest() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)

        // Three inactive windows -> a 60-point organizer on the left.
        XCTAssertEqual(desktop.frame(of: ids[0]), ScreenRect(x: 60, y: 38, width: 1452, height: 944))
        XCTAssertEqual(controller.state.window(ids[0])?.role, .primary)
        XCTAssertEqual(stackPositions(controller), [ids[1], ids[2], ids[3]])
        // Inactive windows are only moved: they keep their size and their own vertical position.
        XCTAssertEqual(desktop.frame(of: ids[1]), ScreenRect(x: 40, y: 90, width: 1100, height: 760))
        XCTAssertEqual(desktop.frame(of: ids[2]), ScreenRect(x: 20, y: 120, width: 1000, height: 700))
        XCTAssertEqual(desktop.frame(of: ids[3]), ScreenRect(x: 0, y: 60, width: 1300, height: 850))
        for record in desktop.applyLog where record.id != ids[0] {
            XCTAssertFalse(record.changeSize, "inactive window \(record.id) was resized")
        }
        XCTAssertTrue(desktop.raiseLog.isEmpty, "the natural order needs no re-stacking")
        XCTAssertEqual(controller.status.organizedCount, 4)
        assertAtRest(desktop, controller)
    }

    func testClickingAnExposedEdgeMakesThatWindowPrimary() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        desktop.applyLog.removeAll()

        // Click the edge of Notes (position 2).
        let strip = controller.lastResults[1]!.exposure[ids[2]]!
        XCTAssertEqual(desktop.click(at: strip.center), ids[2])

        XCTAssertEqual(controller.state.window(ids[2])?.role, .primary)
        XCTAssertEqual(desktop.frame(of: ids[2]), ScreenRect(x: 60, y: 38, width: 1452, height: 944))
        // The previously active window is now right next to the active one; the others kept their order.
        XCTAssertEqual(stackPositions(controller), [ids[0], ids[1], ids[3]])
        XCTAssertEqual(controller.state.window(ids[0])?.previousRole, .primary)
        XCTAssertEqual(desktop.frame(of: ids[0]).minX, 40)
        XCTAssertEqual(desktop.frame(of: ids[1]).minX, 20)
        XCTAssertEqual(desktop.frame(of: ids[3]).minX, 0)
        // Xcode did not have to move at all.
        XCTAssertFalse(desktop.applyLog.contains { $0.id == ids[3] })
        XCTAssertTrue(desktop.raiseLog.isEmpty)
        assertAtRest(desktop, controller)
    }

    func testSubtleSwitchMovesBothWindowsAndRestoresAfterInterruption() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.allowsMotion = { true }
        controller.start()
        desktop.advance(by: 1)
        let start = desktop.frame(of: ids[2])
        desktop.userFocus(ids[2])
        desktop.advance(by: 0.04)
        let mid = desktop.frame(of: ids[2])
        XCTAssertGreaterThan(mid.x, start.x)
        XCTAssertLessThan(mid.x, 60)
        XCTAssertLessThan(desktop.frame(of: ids[0]).x, 60)
        desktop.userFocus(ids[1])
        desktop.advance(by: 0.3)
        XCTAssertEqual(desktop.frame(of: ids[1]).x, 60)
        desktop.userFocus(ids[2])
        desktop.advance(by: 0.04)
        controller.restoreOriginalLayout(andPause: true)
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[0]), big)
        XCTAssertEqual(desktop.frame(of: ids[2]), ScreenRect(x: 200, y: 120, width: 1000, height: 700))
    }

    func testNothingMovesWhileTheMouseButtonIsDown() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        let before = desktop.applyLog.count

        desktop.pointer = controller.lastResults[1]!.exposure[ids[3]]!.center
        desktop.mouseDown = true
        desktop.userFocus(ids[3])
        desktop.advance(by: 0.5)
        XCTAssertEqual(desktop.applyLog.count, before, "windows moved during a mouse press")
        desktop.mouseDown = false
        desktop.advance(by: 1)
        XCTAssertGreaterThan(desktop.applyLog.count, before)
        XCTAssertEqual(controller.state.window(ids[3])?.role, .primary)
        assertAtRest(desktop, controller)
    }

    func testSwitchingBetweenExpandedWindowsOnlyMovesThem() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        // Visit every window once so that each has been expanded.
        for id in [ids[1], ids[2], ids[3], ids[0]] {
            desktop.userFocus(id)
            desktop.advance(by: 1)
        }
        assertAtRest(desktop, controller)
        desktop.applyLog.removeAll()

        desktop.userFocus(ids[2])
        desktop.advance(by: 1)
        XCTAssertFalse(desktop.applyLog.isEmpty)
        for record in desktop.applyLog {
            XCTAssertFalse(record.changeSize, "window \(record.id) was resized during a plain switch")
        }
        assertAtRest(desktop, controller)
    }

    func testKeyboardActivationCommands() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)

        // "Previous" goes back to the most recently used window.
        controller.activatePrevious()
        desktop.advance(by: 1)
        XCTAssertEqual(controller.primaryByDisplay[1], ids[1])
        controller.activatePrevious()
        desktop.advance(by: 1)
        XCTAssertEqual(controller.primaryByDisplay[1], ids[0])

        // "Next" walks through every window in turn.
        var visited = Array<WinID>()
        for _ in 0..<4 {
            controller.activateNext()
            desktop.advance(by: 1)
            visited.append(controller.primaryByDisplay[1] ?? 0)
        }
        XCTAssertEqual(Set(visited), Set(ids))

        // Position 1 is the window next to the active one.
        let nearest = stackPositions(controller)[0]
        controller.activateStackPosition(1)
        desktop.advance(by: 1)
        XCTAssertEqual(controller.primaryByDisplay[1], nearest)
        controller.activateStackPosition(9)
        desktop.advance(by: 1)
        XCTAssertEqual(controller.primaryByDisplay[1], nearest)
        assertAtRest(desktop, controller)
    }

    // MARK: - Window sizes

    func testSmallFixedSizeWindowIsNeverStretched() {
        let (desktop, ids) = standardDesktop()
        let calculator = desktop.addWindow(app: "Calculator", frame: ScreenRect(x: 900, y: 400, width: 232, height: 408), resizable: false, inFront: false)
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)

        // In the organizer: same size, own vertical position, edge exposed and clickable.
        XCTAssertEqual(desktop.frame(of: calculator).size, ScreenSize(width: 232, height: 408))
        XCTAssertEqual(desktop.frame(of: calculator).minY, 400)
        assertAtRest(desktop, controller)

        // Activated: it comes back to where its user had it, still at its own size.
        let strip = controller.lastResults[1]!.exposure[calculator]!
        XCTAssertEqual(desktop.click(at: strip.center), calculator)
        XCTAssertEqual(controller.state.window(calculator)?.role, .primary)
        XCTAssertEqual(desktop.frame(of: calculator), ScreenRect(x: 900, y: 400, width: 232, height: 408))
        assertAtRest(desktop, controller)

        // Back into the organizer when another window is selected.
        desktop.userFocus(ids[0])
        desktop.advance(by: 1)
        XCTAssertEqual(controller.state.window(calculator)?.role, .stacked)
        XCTAssertEqual(desktop.frame(of: calculator).size, ScreenSize(width: 232, height: 408))
        for record in desktop.applyLog where record.id == calculator {
            XCTAssertFalse(record.changeSize)
        }
        assertAtRest(desktop, controller)
    }

    func testSmallResizableWindowKeepsItsSizeByDefaultAndExpandsOnRequest() {
        let desktop = FakeDesktop()
        _ = desktop.addWindow(app: "Safari", frame: big)
        let terminal = desktop.addWindow(app: "Terminal", frame: ScreenRect(x: 500, y: 300, width: 585, height: 410))
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: terminal), ScreenRect(x: 500, y: 300, width: 585, height: 410))
        XCTAssertFalse(desktop.applyLog.contains { $0.id == terminal })

        var settings = controller.settings
        settings.smallWindowPolicy = .expand
        controller.settings = settings
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: terminal), ScreenRect(x: 20, y: 38, width: 1492, height: 944))
        assertAtRest(desktop, controller)
    }

    func testRestoreSizeWhenLeavingTheWorkspace() {
        let (desktop, ids) = standardDesktop()
        var settings = AppSettings()
        settings.restoreSizeWhenLeavingWorkspace = true
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)
        desktop.userFocus(ids[1])
        desktop.advance(by: 1)
        // Safari was expanded and is back at its own size now that it is inactive.
        XCTAssertEqual(desktop.frame(of: ids[0]).size, big.size)
        XCTAssertEqual(desktop.frame(of: ids[0]).minY, big.minY)
        assertAtRest(desktop, controller)
    }

    func testWindowWithSizeIncrementsDoesNotCauseALoop() {
        let desktop = FakeDesktop()
        _ = desktop.addWindow(app: "Safari", frame: big)
        let terminal = desktop.addWindow(app: "Terminal", frame: ScreenRect(x: 100, y: 100, width: 1001, height: 700))
        desktop.windows[terminal]?.sizeStep = 7
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 3)
        let frame = desktop.frame(of: terminal)
        XCTAssertEqual(frame.minX, 20)
        XCTAssertLessThanOrEqual(frame.width, 1492)
        XCTAssertGreaterThan(frame.width, 1480)
        let attempts = desktop.applyLog.filter { $0.id == terminal }.count
        XCTAssertLessThanOrEqual(attempts, 2, "the organizer kept asking for a size the window cannot have")
        XCTAssertNil(controller.state.window(terminal)?.lastFailure)
        assertAtRest(desktop, controller)
    }

    func testWindowThatCannotShrinkBelowItsMinimumIsAccepted() {
        let desktop = FakeDesktop(displays: [DisplayDescriptor(id: 1, key: "small", name: "Small", frame: ScreenRect(x: 0, y: 0, width: 1000, height: 700), visibleFrame: ScreenRect(x: 0, y: 25, width: 1000, height: 675), isMain: true)])
        _ = desktop.addWindow(app: "Notes", frame: ScreenRect(x: 0, y: 25, width: 700, height: 600))
        let wide = desktop.addWindow(app: "Wide", frame: ScreenRect(x: 0, y: 25, width: 1000, height: 675))
        desktop.windows[wide]?.minSize = ScreenSize(width: 990, height: 500)
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 3)
        XCTAssertEqual(desktop.frame(of: wide).width, 990)
        XCTAssertLessThanOrEqual(desktop.applyLog.filter { $0.id == wide }.count, 2)
        assertAtRest(desktop, controller)
    }

    // MARK: - Windows coming and going

    func testNewWindowsAreInsertedAndClosedWindowsRemoved() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)

        let fresh = desktop.openWindow(app: "TextEdit", frame: ScreenRect(x: 300, y: 200, width: 900, height: 700))
        desktop.advance(by: 1)
        XCTAssertEqual(controller.state.window(fresh)?.role, .primary)
        XCTAssertEqual(stackPositions(controller), [ids[0], ids[1], ids[2], ids[3]])
        // One more inactive window: the organizer is 80 points wide now.
        XCTAssertEqual(desktop.frame(of: fresh), ScreenRect(x: 80, y: 38, width: 1432, height: 944))
        assertAtRest(desktop, controller)

        desktop.closeWindow(fresh)
        desktop.advance(by: 1)
        XCTAssertNil(controller.state.window(fresh))
        XCTAssertEqual(controller.state.window(ids[0])?.role, .primary)
        XCTAssertEqual(desktop.frame(of: ids[0]), ScreenRect(x: 60, y: 38, width: 1452, height: 944))
        assertAtRest(desktop, controller)

        // Closing an inactive window closes the gap it leaves.
        desktop.closeWindow(ids[2])
        desktop.advance(by: 1)
        XCTAssertEqual(stackPositions(controller), [ids[1], ids[3]])
        XCTAssertEqual(desktop.frame(of: ids[0]).minX, 40)
        assertAtRest(desktop, controller)
    }

    func testMinimizedWindowsLeaveTheOrganizerAndRejoinWhenRestored() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        let slot = desktop.frame(of: ids[1])

        desktop.minimize(ids[1])
        desktop.advance(by: 1)
        XCTAssertEqual(controller.state.window(ids[1])?.role, .unassigned)
        XCTAssertEqual(controller.state.window(ids[1])?.absence, .minimized)
        XCTAssertEqual(stackPositions(controller), [ids[2], ids[3]])
        XCTAssertEqual(desktop.frame(of: ids[1]), slot, "a minimized window must not be moved")
        assertAtRest(desktop, controller)

        desktop.unminimize(ids[1])
        desktop.advance(by: 1)
        XCTAssertEqual(controller.state.window(ids[1])?.role, .primary)
        assertAtRest(desktop, controller)
    }

    func testActivatingAnApplicationBringsAllItsWindowsForward() {
        let desktop = FakeDesktop()
        let mail = desktop.addWindow(app: "Mail", frame: big)
        let chromeA = desktop.addWindow(app: "Chrome", title: "A", pid: 500, frame: big)
        let notes = desktop.addWindow(app: "Notes", frame: big)
        let chromeB = desktop.addWindow(app: "Chrome", title: "B", pid: 500, frame: big)
        let chromeC = desktop.addWindow(app: "Chrome", title: "C", pid: 500, frame: big)
        let safari = desktop.addWindow(app: "Safari", frame: big)
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        XCTAssertEqual(controller.primaryByDisplay[1], safari)

        desktop.activateApplication(pid: 500)
        desktop.advance(by: 1)
        // Every Chrome window is individually reachable; the frontmost one is primary.
        XCTAssertEqual(controller.primaryByDisplay[1], chromeC)
        XCTAssertEqual(stackPositions(controller), [chromeB, chromeA, safari, notes, mail])
        XCTAssertTrue(desktop.raiseLog.isEmpty)
        assertAtRest(desktop, controller)
    }

    // MARK: - User actions

    func testMovingThePrimaryWindowIsRespectedUntilTheNextSwitch() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)

        // Drag the primary window by its title bar.
        desktop.drag(from: ScreenPoint(x: 700, y: 50), to: ScreenPoint(x: 900, y: 250))
        XCTAssertEqual(desktop.frame(of: ids[0]), ScreenRect(x: 260, y: 238, width: 1452, height: 944))
        XCTAssertEqual(controller.state.window(ids[0])?.userOverride, true)
        // The window's own geometry is not replaced by the automatic size.
        XCTAssertEqual(controller.state.window(ids[0])?.userFrame, big)
        desktop.advance(by: 3)
        XCTAssertEqual(desktop.frame(of: ids[0]).minX, 260, "the organizer fought the user")

        // After switching away and back it fills the workspace again.
        desktop.userFocus(ids[1])
        desktop.advance(by: 1)
        desktop.userFocus(ids[0])
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[0]), ScreenRect(x: 60, y: 38, width: 1452, height: 944))
        assertAtRest(desktop, controller)
    }

    func testResizingByTheUserBecomesTheWindowsOwnGeometry() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        let chosen = ScreenRect(x: 300, y: 200, width: 640, height: 480)
        desktop.userResize(ids[0], to: chosen)
        XCTAssertEqual(desktop.frame(of: ids[0]), chosen)
        XCTAssertEqual(controller.state.window(ids[0])?.userFrame, chosen)
        XCTAssertEqual(controller.state.window(ids[0])?.originalFrame, big)

        controller.restoreOriginalLayout(andPause: true)
        XCTAssertEqual(desktop.frame(of: ids[0]), chosen)
    }

    func testDraggedInactiveWindowSnapsBackIntoPlace() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        // An application (or a Command-drag) moves an inactive window without activating it.
        let slot = desktop.frame(of: ids[2])
        desktop.applicationMoves(ids[2], to: slot.offsetBy(dx: 300, dy: 40))
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[2]), slot)
        assertAtRest(desktop, controller)
    }

    func testWindowThatKeepsMovingItselfIsLeftAlone() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        let stubborn = ids[3]
        desktop.windows[stubborn]?.snapsBackTo = ScreenRect(x: 400, y: 300, width: 1300, height: 850)
        desktop.applicationMoves(stubborn, to: ScreenRect(x: 400, y: 300, width: 1300, height: 850))
        desktop.advance(by: 15)
        let attempts = desktop.applyLog.filter { $0.id == stubborn }.count
        XCTAssertLessThan(attempts, 8, "the organizer fought a window endlessly")
        // It is taken out of the layout and reported instead of being fought over.
        XCTAssertEqual(controller.state.window(stubborn)?.exclusion, .repeatedFailures)
        XCTAssertNotNil(controller.state.window(stubborn)?.lastFailure)
        XCTAssertEqual(controller.status.problemCount, 1)
        XCTAssertEqual(desktop.frame(of: stubborn), ScreenRect(x: 400, y: 300, width: 1300, height: 850))
        // The other windows are still organized and close the gap.
        XCTAssertEqual(controller.state.window(ids[0])?.role, .primary)
        XCTAssertEqual(stackPositions(controller), [ids[1], ids[2]])
        let count = desktop.applyLog.count
        desktop.advance(by: 60)
        XCTAssertEqual(desktop.applyLog.count, count)
    }

    func testWindowThatIsMovedAwayAgainAndAgainGetsACoolDown() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        let restless = ids[2]
        // Something moves the inactive window away every 0.7 seconds.
        for _ in 0..<WindowStateManager.conflictLimit {
            desktop.applicationMoves(restless, to: ScreenRect(x: 500, y: 300, width: 1000, height: 700))
            desktop.advance(by: 0.7)
        }
        XCTAssertEqual(controller.state.window(restless)?.absence, .coolingDown)
        XCTAssertEqual(controller.status.problemCount, 1)
        XCTAssertEqual(stackPositions(controller), [ids[1], ids[3]])
        let attempts = desktop.applyLog.filter { $0.id == restless }.count
        // While it cools down it is left wherever it is put.
        desktop.applicationMoves(restless, to: ScreenRect(x: 300, y: 200, width: 1000, height: 700))
        desktop.advance(by: 5)
        XCTAssertEqual(desktop.applyLog.filter { $0.id == restless }.count, attempts)
        // Afterwards it rejoins the organizer.
        desktop.advance(by: WindowStateManager.coolDown)
        desktop.emit(.windowsChanged)
        desktop.advance(by: 2)
        XCTAssertEqual(controller.state.window(restless)?.role, .stacked)
        assertAtRest(desktop, controller)
    }

    func testApplicationThatMovesItsWindowsAMomentLateIsNotMistakenForAProblem() {
        let (desktop, ids) = standardDesktop()
        desktop.windows[ids[0]]?.movesLate = true
        desktop.windows[ids[2]]?.movesLate = true
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        // Notifications arrive in a burst right after the first pass, before the windows have moved.
        desktop.advance(by: 0.01)
        desktop.emit(.focusChanged)
        desktop.advance(by: 0.01)
        desktop.emit(.windowsChanged)
        desktop.advance(by: 3)
        XCTAssertEqual(controller.status.problemCount, 0)
        XCTAssertEqual(desktop.frame(of: ids[0]).minX, 60)
        XCTAssertEqual(desktop.frame(of: ids[2]).minX, 20)
        XCTAssertLessThanOrEqual(desktop.applyLog.filter { $0.id == ids[2] }.count, 1)
        // Switching keeps working with such windows.
        for id in [ids[2], ids[1], ids[0], ids[3], ids[2]] {
            desktop.userFocus(id)
            desktop.advance(by: 0.02)
            desktop.emit(.focusChanged)
            desktop.advance(by: 2)
            XCTAssertEqual(controller.primaryByDisplay[1], id)
            XCTAssertEqual(controller.status.problemCount, 0)
            XCTAssertNil(controller.state.window(ids[0])?.exclusion)
            XCTAssertNil(controller.state.window(ids[2])?.exclusion)
        }
        assertAtRest(desktop, controller)
    }

    func testWindowThatSilentlyIgnoresMovesIsReportedAndLeftOut() {
        let (desktop, ids) = standardDesktop()
        let original = desktop.frame(of: ids[1])
        desktop.windows[ids[1]]?.ignoresMoves = true
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 5)
        XCTAssertEqual(desktop.frame(of: ids[1]), original)
        XCTAssertEqual(controller.state.window(ids[1])?.exclusion, .repeatedFailures)
        XCTAssertEqual(controller.status.problemCount, 1)
        XCTAssertEqual(desktop.applyLog.filter { $0.id == ids[1] }.count, WindowStateManager.failureLimit)
        XCTAssertEqual(stackPositions(controller), [ids[2], ids[3]])
        let count = desktop.applyLog.count
        desktop.advance(by: 30)
        XCTAssertEqual(desktop.applyLog.count, count)
    }

    func testRejectedRequestsAreReportedNotHidden() {
        let (desktop, ids) = standardDesktop()
        desktop.windows[ids[2]]?.rejectsRequests = true
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 5)
        let window = controller.state.window(ids[2])
        XCTAssertEqual(window?.exclusion, .repeatedFailures)
        XCTAssertNotNil(window?.lastFailure)
        XCTAssertEqual(desktop.applyLog.filter { $0.id == ids[2] }.count, WindowStateManager.failureLimit)
        let summary = controller.windowSummaries().first { $0.id == ids[2] }
        XCTAssertEqual(summary?.role, .unassigned)
        XCTAssertNotNil(summary?.note)
        // The remaining windows form the organizer without it.
        XCTAssertEqual(stackPositions(controller), [ids[1], ids[3]])

        // After a while it is tried again by itself (the application may just have been busy) ...
        desktop.advance(by: WindowStateManager.failureRetryDelay + 1)
        desktop.emit(.windowsChanged)
        desktop.advance(by: 5)
        XCTAssertEqual(desktop.applyLog.filter { $0.id == ids[2] }.count, 2 * WindowStateManager.failureLimit)
        XCTAssertEqual(controller.state.window(ids[2])?.exclusion, .repeatedFailures)

        // ... and "Reorganize" gives it another chance at once.
        desktop.windows[ids[2]]?.rejectsRequests = false
        controller.reorganizeNow()
        desktop.advance(by: 2)
        XCTAssertEqual(controller.state.window(ids[2])?.role, .stacked)
        XCTAssertNil(controller.state.window(ids[2])?.lastFailure)
        assertAtRest(desktop, controller)
    }

    // MARK: - Modes

    func testFocusModeOffLeavesTheActiveWindowAtItsOwnGeometry() {
        let (desktop, ids) = standardDesktop()
        var settings = AppSettings()
        settings.focusModeEnabled = false
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[0]), big)
        XCTAssertFalse(desktop.applyLog.contains { $0.id == ids[0] })
        XCTAssertEqual(desktop.frame(of: ids[1]).minX, 40)

        // Selecting an inactive window returns it to where its user had it.
        desktop.userFocus(ids[1])
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[1]), ScreenRect(x: 150, y: 90, width: 1100, height: 760))
        XCTAssertEqual(desktop.frame(of: ids[0]).minX, 40)
        XCTAssertEqual(desktop.frame(of: ids[0]).size, big.size)

        // Turning Focus mode on expands the active window; turning it off restores it.
        settings.focusModeEnabled = true
        controller.settings = settings
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[1]), ScreenRect(x: 60, y: 38, width: 1452, height: 944))
        settings.focusModeEnabled = false
        controller.settings = settings
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[1]), ScreenRect(x: 150, y: 90, width: 1100, height: 760))
    }

    func testPauseStopsAllMovementAndResumeReorganizes() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        controller.setPaused(true)
        let count = desktop.applyLog.count
        desktop.userFocus(ids[3])
        desktop.applicationMoves(ids[2], to: ScreenRect(x: 500, y: 300, width: 1000, height: 700))
        desktop.advance(by: 3)
        XCTAssertEqual(desktop.applyLog.count, count)
        XCTAssertFalse(controller.status.isActive)

        controller.setPaused(false)
        desktop.advance(by: 1)
        XCTAssertEqual(controller.state.window(ids[3])?.role, .primary)
        assertAtRest(desktop, controller)
    }

    func testTimedPauseResumesByItself() {
        let (desktop, _) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        controller.pause(forSeconds: 60)
        XCTAssertTrue(controller.isPaused)
        desktop.advance(by: 59)
        XCTAssertTrue(controller.isPaused)
        desktop.advance(by: 2)
        XCTAssertFalse(controller.isPaused)
    }

    func testRestoreOriginalLayout() {
        let (desktop, ids) = standardDesktop()
        let originals = ids.map { desktop.frame(of: $0) }
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        for id in [ids[2], ids[3], ids[1]] {
            desktop.userFocus(id)
            desktop.advance(by: 1)
        }
        controller.restoreOriginalLayout(andPause: true)
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(desktop.frame(of: id), originals[index], "window \(id) was not restored")
        }
        XCTAssertTrue(controller.isPaused)
        let count = desktop.applyLog.count
        desktop.advance(by: 3)
        XCTAssertEqual(desktop.applyLog.count, count)

        // Stopping with restore puts everything back too.
        controller.setPaused(false)
        desktop.advance(by: 1)
        controller.stop(restoreWindows: true)
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(desktop.frame(of: id), originals[index])
        }
    }

    func testDisablingOrganizationRestoresTheWindows() {
        let (desktop, ids) = standardDesktop()
        let originals = ids.map { desktop.frame(of: $0) }
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        var settings = controller.settings
        settings.organizationEnabled = false
        controller.settings = settings
        desktop.advance(by: 2)
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(desktop.frame(of: id), originals[index])
        }
        XCTAssertFalse(controller.status.isActive)
        settings.organizationEnabled = true
        controller.settings = settings
        desktop.advance(by: 1)
        XCTAssertEqual(controller.state.window(ids[0])?.role, .primary)
        assertAtRest(desktop, controller)
    }

    func testHidingTheOrganizer() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        controller.toggleOrganizerVisibility()
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[0]), ScreenRect(x: 0, y: 38, width: 1512, height: 944))
        for id in ids.dropFirst() {
            // Entirely behind the primary window.
            let visible = visibleRegion(of: desktop.frame(of: id), coveredBy: [desktop.frame(of: ids[0])])
            XCTAssertTrue(visible.isEmpty, "window \(id) is still showing")
        }
        controller.toggleOrganizerVisibility()
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[0]).minX, 60)
        assertAtRest(desktop, controller)
    }

    func testMissingPermissionMeansNoWindowIsTouched() {
        let (desktop, ids) = standardDesktop()
        desktop.trusted = false
        let controller = makeOrganizer(desktop: desktop)
        var notifications = 0
        controller.onChange = { notifications += 1 }
        controller.start()
        desktop.advance(by: 2)
        XCTAssertTrue(desktop.applyLog.isEmpty)
        XCTAssertTrue(controller.status.needsPermission)
        XCTAssertGreaterThan(notifications, 0)

        desktop.trusted = true
        desktop.emit(.permissionChanged)
        desktop.advance(by: 1)
        XCTAssertFalse(controller.status.needsPermission)
        XCTAssertEqual(controller.state.window(ids[0])?.role, .primary)
        assertAtRest(desktop, controller)
    }

    // MARK: - Exclusions

    func testExcludedWindowsAreNeverTouched() {
        let (desktop, ids) = standardDesktop()
        let dialog = desktop.addWindow(app: "Safari", title: "Save", frame: ScreenRect(x: 500, y: 300, width: 500, height: 300), subrole: WindowSubrole.dialog)
        let panel = desktop.addWindow(app: "Zoom", title: "Controls", frame: ScreenRect(x: 600, y: 60, width: 400, height: 80), subrole: WindowSubrole.floating)
        var settings = AppSettings()
        settings.excludedBundleIDs = ["com.example.notes"]
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)
        for id in [dialog, panel, ids[2]] {
            XCTAssertFalse(desktop.applyLog.contains { $0.id == id }, "excluded window \(id) was moved")
            XCTAssertEqual(controller.state.window(id)?.role, .unassigned)
        }
        XCTAssertEqual(controller.state.window(dialog)?.exclusion, .dialog)
        XCTAssertEqual(controller.state.window(panel)?.exclusion, .floatingWindow)
        XCTAssertEqual(controller.state.window(ids[2])?.exclusion, .excludedApplication)
        // The frontmost organized window is primary even though unmanaged windows are in front of it.
        XCTAssertEqual(controller.primaryByDisplay[1], ids[0])
        XCTAssertEqual(stackPositions(controller), [ids[1], ids[3]])
    }

    func testExcludingAnApplicationLaterGivesItsWindowsBack() {
        let (desktop, ids) = standardDesktop()
        let original = desktop.frame(of: ids[1])
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        XCTAssertNotEqual(desktop.frame(of: ids[1]), original)
        var settings = controller.settings
        settings.excludedBundleIDs = ["com.example.mail"]
        controller.settings = settings
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[1]), original)
        XCTAssertEqual(controller.state.window(ids[1])?.exclusion, .excludedApplication)
        XCTAssertEqual(stackPositions(controller), [ids[2], ids[3]])
    }

    func testNewWindowsCanBeLeftUnmanaged() {
        let (desktop, _) = standardDesktop()
        var settings = AppSettings()
        settings.manageNewWindows = false
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)
        let frame = ScreenRect(x: 300, y: 200, width: 900, height: 700)
        let fresh = desktop.openWindow(app: "TextEdit", frame: frame)
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: fresh), frame)
        XCTAssertEqual(controller.state.window(fresh)?.exclusion, .newWindowsNotManaged)
    }

    func testOrganizerCanBeTurnedOffForInactiveWindows() {
        let (desktop, ids) = standardDesktop()
        var settings = AppSettings()
        settings.positionInactiveWindows = false
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[0]), ScreenRect(x: 0, y: 38, width: 1512, height: 944))
        XCTAssertEqual(desktop.applyLog.count, 1)
    }

    // MARK: - Ordering modes

    func testManualOrderIsEnforcedByRaisingWindows() {
        let (desktop, ids) = standardDesktop()
        var settings = AppSettings()
        settings.ordering = .manual
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)
        let initial = stackPositions(controller)
        XCTAssertEqual(initial.count, 3)
        assertAtRest(desktop, controller)

        // Select the window at position 1, then the one at position 3. Each time the
        // previously active window returns to its own place in the fixed order instead of
        // jumping next to the active window.
        desktop.click(at: controller.lastResults[1]!.exposure[initial[0]]!.center)
        XCTAssertEqual(controller.primaryByDisplay[1], initial[0])
        assertAtRest(desktop, controller)
        let target = initial[2]
        desktop.click(at: controller.lastResults[1]!.exposure[target]!.center)
        XCTAssertEqual(controller.primaryByDisplay[1], target)
        let manual = controller.manualOrder
        let expected = manual.filter { $0 != target }
        XCTAssertEqual(stackPositions(controller), expected)
        XCTAssertEqual(expected[1], initial[0])
        XCTAssertFalse(desktop.raiseLog.isEmpty, "a fixed order needs windows to be raised")
        // The real stacking order matches the layout: every edge is clickable.
        assertAtRest(desktop, controller)

        // Moving a window within the order.
        let moved = stackPositions(controller)[0]
        controller.moveInManualOrder(moved, by: 2)
        desktop.advance(by: 1)
        XCTAssertEqual(stackPositions(controller).last, moved)
        assertAtRest(desktop, controller)
        _ = ids
    }

    func testMostRecentAtTheEdge() {
        let (desktop, ids) = standardDesktop()
        var settings = AppSettings()
        settings.ordering = .recentAtEdge
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)
        desktop.userFocus(ids[2])
        desktop.advance(by: 1)
        desktop.userFocus(ids[3])
        desktop.advance(by: 1)
        // Most recently used (Notes) is the outermost window.
        XCTAssertEqual(stackPositions(controller).last, ids[2])
        XCTAssertEqual(desktop.frame(of: ids[2]).minX, 0)
        XCTAssertEqual(stackPositions(controller)[1], ids[0])
        assertAtRest(desktop, controller)
    }

    func testDroppingAWindowOnTheOrganizerReordersItInManualMode() {
        let (desktop, _) = standardDesktop()
        var settings = AppSettings()
        settings.ordering = .manual
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)
        let primary = controller.primaryByDisplay[1]!
        let sequence = stackPositions(controller)
        let dragged = sequence[0]                      // next to the active window (x = 40)
        let strip = controller.lastResults[1]!.exposure[dragged]!
        // Drag it to the outermost place, staying inside the organizer.
        desktop.drag(from: ScreenPoint(x: strip.midX, y: strip.minY + 10), to: ScreenPoint(x: 3, y: strip.minY + 40))
        XCTAssertEqual(controller.primaryByDisplay[1], primary, "the active window must stay active")
        XCTAssertEqual(desktop.focused, primary)
        XCTAssertEqual(stackPositions(controller), [sequence[1], sequence[2], dragged])
        assertAtRest(desktop, controller)

        // The same gesture in automatic order simply activates the window.
        settings.ordering = .recentNearActive
        controller.settings = settings
        desktop.advance(by: 1)
        let other = stackPositions(controller)[1]
        let otherStrip = controller.lastResults[1]!.exposure[other]!
        desktop.drag(from: ScreenPoint(x: otherStrip.midX, y: otherStrip.minY + 10), to: ScreenPoint(x: 3, y: otherStrip.minY + 60))
        XCTAssertEqual(controller.primaryByDisplay[1], other)
        assertAtRest(desktop, controller)
    }

    // MARK: - Organizer positions and displays

    func testEveryOrganizerPositionWorksEndToEnd() {
        for edge in OrganizerEdge.allCases {
            let (desktop, ids) = standardDesktop()
            _ = desktop.addWindow(app: "Calculator", frame: ScreenRect(x: 900, y: 400, width: 232, height: 408), resizable: false, inFront: false)
            var settings = AppSettings()
            settings.organizer.edge = edge
            let controller = makeOrganizer(desktop: desktop, settings: settings)
            controller.start()
            desktop.advance(by: 1)
            assertAtRest(desktop, controller)
            // Click through every exposed edge once.
            for _ in 0..<6 {
                let sequence = stackPositions(controller)
                guard let target = sequence.last, let strip = controller.lastResults[1]?.exposure[target] else {
                    XCTFail("no organizer for edge \(edge)")
                    break
                }
                XCTAssertEqual(desktop.click(at: strip.center), target, "edge \(edge)")
                XCTAssertEqual(controller.primaryByDisplay[1], target, "edge \(edge)")
                assertConsistent(desktop, controller)
            }
            assertAtRest(desktop, controller)
            _ = ids
        }
    }

    func testChangingTheOrganizerPositionRearrangesImmediately() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        var settings = controller.settings
        settings.organizer.edge = .right
        settings.organizer.edgeSize = 30
        controller.settings = settings
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: ids[0]), ScreenRect(x: 0, y: 38, width: 1422, height: 944))
        XCTAssertEqual(desktop.frame(of: ids[3]).maxX, 1512)
        assertAtRest(desktop, controller)
    }

    func testEachDisplayHasItsOwnOrganizer() {
        let desktop = FakeDesktop(displays: [FakeDesktop.mainDisplay, FakeDesktop.secondDisplay])
        let a1 = desktop.addWindow(app: "Mail", frame: big)
        let a2 = desktop.addWindow(app: "Notes", frame: big)
        let b1 = desktop.addWindow(app: "Xcode", frame: ScreenRect(x: 1700, y: 100, width: 1800, height: 1100))
        let b2 = desktop.addWindow(app: "Terminal", frame: ScreenRect(x: 1800, y: 200, width: 1600, height: 1000))
        let b3 = desktop.addWindow(app: "Safari", frame: ScreenRect(x: 1900, y: 150, width: 1700, height: 1200))
        var settings = AppSettings()
        settings.displayOverrides["external"] = DisplayOverride(isEnabled: true, usesCustomOrganizer: true, organizer: OrganizerSettings(edge: .top, edgeSize: 30))
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)

        XCTAssertEqual(controller.primaryByDisplay[1], a2)
        XCTAssertEqual(controller.primaryByDisplay[2], b3)
        XCTAssertEqual(desktop.frame(of: a2), ScreenRect(x: 20, y: 38, width: 1492, height: 944))
        XCTAssertEqual(desktop.frame(of: b3), ScreenRect(x: 1512, y: 85, width: 2560, height: 1355))
        XCTAssertEqual(stackPositions(controller, display: 2), [b2, b1])
        assertAtRest(desktop, controller)

        // Switching on one display leaves the other untouched.
        desktop.applyLog.removeAll()
        desktop.userFocus(a1)
        desktop.advance(by: 1)
        XCTAssertEqual(controller.primaryByDisplay[1], a1)
        XCTAssertEqual(controller.primaryByDisplay[2], b3)
        for record in desktop.applyLog {
            XCTAssertTrue(record.id == a1 || record.id == a2, "a window on the other display moved")
        }

        // Windows never wander onto the neighbouring display.
        for id in [a1, a2] {
            XCTAssertLessThanOrEqual(desktop.frame(of: id).maxX, 1512)
        }
        for id in [b1, b2, b3] {
            XCTAssertGreaterThanOrEqual(desktop.frame(of: id).minX, 1512)
        }

        // Organization can be turned off for one display.
        settings.displayOverrides["main"] = DisplayOverride(isEnabled: false)
        controller.settings = settings
        desktop.advance(by: 1)
        XCTAssertEqual(desktop.frame(of: a1), big)
        XCTAssertEqual(desktop.frame(of: a2), big)
        XCTAssertEqual(controller.state.window(a1)?.exclusion, .displayDisabled)
        XCTAssertEqual(controller.primaryByDisplay[2], b3)
    }

    func testDisconnectingADisplayMovesItsWindowsIntoTheRemainingOrganizer() {
        let desktop = FakeDesktop(displays: [FakeDesktop.mainDisplay, FakeDesktop.secondDisplay])
        let a1 = desktop.addWindow(app: "Mail", frame: big)
        let b1 = desktop.addWindow(app: "Xcode", frame: ScreenRect(x: 1700, y: 100, width: 1800, height: 1100))
        let b2 = desktop.addWindow(app: "Safari", frame: ScreenRect(x: 1900, y: 150, width: 1700, height: 1200))
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        XCTAssertEqual(controller.primaryByDisplay[2], b2)

        // The display goes away; macOS moves its windows onto the main display.
        desktop.displays = [FakeDesktop.mainDisplay]
        desktop.windows[b1]?.descriptor.frame = ScreenRect(x: 50, y: 60, width: 1400, height: 900)
        desktop.windows[b2]?.descriptor.frame = ScreenRect(x: 80, y: 70, width: 1400, height: 900)
        desktop.emit(.displaysChanged)
        desktop.advance(by: 2)
        XCTAssertEqual(controller.state.layoutMembers(on: 1).count, 3)
        XCTAssertEqual(controller.primaryByDisplay[1], b2)
        XCTAssertNil(controller.primaryByDisplay[2])
        assertAtRest(desktop, controller)
        _ = a1
    }

    func testManyWindowsStayReachable() {
        let desktop = FakeDesktop()
        var ids = Array<WinID>()
        for index in 0..<16 {
            ids.append(desktop.addWindow(app: "App\(index)", frame: big))
        }
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        // 15 inactive windows share the 200-point maximum; the five oldest are slivers.
        XCTAssertEqual(controller.lastResults[1]?.band.width, 200)
        XCTAssertEqual(stackPositions(controller).count, 15)
        assertAtRest(desktop, controller)
        // Even the outermost sliver can be clicked.
        let oldest = stackPositions(controller).last!
        desktop.click(at: controller.lastResults[1]!.exposure[oldest]!.center)
        XCTAssertEqual(controller.primaryByDisplay[1], oldest)
        assertAtRest(desktop, controller)
    }

    // MARK: - Persistence

    func testOriginalGeometrySurvivesARestartOfTheOrganizer() {
        let (desktop, ids) = standardDesktop()
        let originals = ids.map { desktop.frame(of: $0) }
        let store = MemoryStore()
        let first = makeOrganizer(desktop: desktop, store: store)
        first.start()
        desktop.advance(by: 3)
        XCTAssertEqual(store.states.count, 4)
        // The organizer goes away without restoring anything (a crash, or "keep layout").
        first.stop(restoreWindows: false)
        XCTAssertEqual(store.states.count, 4)

        let second = makeOrganizer(desktop: desktop, store: store)
        second.start()
        desktop.advance(by: 3)
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(second.state.window(id)?.userFrame, originals[index])
        }
        assertAtRest(desktop, second)
        second.stop(restoreWindows: true)
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(desktop.frame(of: id), originals[index], "window \(id) lost its original geometry")
        }
        XCTAssertTrue(store.states.isEmpty)
    }

    func testChangeNotificationsAndSummaries() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        var notifications = 0
        controller.onChange = { notifications += 1 }
        controller.start()
        desktop.advance(by: 1)
        let afterStart = notifications
        XCTAssertGreaterThan(afterStart, 0)
        // No change, no notification.
        desktop.emit(.focusChanged)
        desktop.advance(by: 1)
        XCTAssertEqual(notifications, afterStart)

        let summaries = controller.windowSummaries()
        XCTAssertEqual(summaries.map { $0.id }, [ids[0], ids[1], ids[2], ids[3]])
        XCTAssertEqual(summaries[0].role, .primary)
        XCTAssertEqual(summaries[1].stackPosition, 1)
        XCTAssertEqual(summaries[3].stackPosition, 3)
        XCTAssertEqual(summaries[1].displayName, "Mail — Inbox")
        XCTAssertFalse(controller.stateReport().isEmpty)
    }

    func testRapidSwitchingStaysConsistent() {
        let (desktop, ids) = standardDesktop()
        let controller = makeOrganizer(desktop: desktop)
        controller.start()
        desktop.advance(by: 1)
        // Focus changes arrive faster than the organizer settles.
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<60 {
            let id = ids[Int(generator.next() % UInt64(ids.count))]
            desktop.userFocus(id)
            desktop.advance(by: 0.01)
        }
        assertAtRest(desktop, controller)
    }
}
