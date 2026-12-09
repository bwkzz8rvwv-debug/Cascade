import Foundation
import XCTest
@testable import CascadeCore

final class GeometryTests: XCTestCase {
    func testSubtractingProducesDisjointPieces() {
        let base = ScreenRect(x: 0, y: 0, width: 100, height: 100)
        let hole = ScreenRect(x: 25, y: 25, width: 50, height: 50)
        let pieces = base.subtracting(hole)
        XCTAssertEqual(pieces.count, 4)
        var area = 0.0
        for piece in pieces {
            area += piece.area
            XCTAssertNil(piece.intersection(hole))
        }
        XCTAssertEqual(area, 100 * 100 - 50 * 50, accuracy: 0.001)
    }

    func testVisibleRegion() {
        let window = ScreenRect(x: 0, y: 0, width: 1000, height: 800)
        let cover = ScreenRect(x: 20, y: 0, width: 1400, height: 900)
        let visible = visibleRegion(of: window, coveredBy: [cover])
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(visible.first, ScreenRect(x: 0, y: 0, width: 20, height: 800))
        XCTAssertTrue(visibleRegion(of: window, coveredBy: [ScreenRect(x: -10, y: -10, width: 2000, height: 2000)]).isEmpty)
    }

    func testEdgeSpaceRoundTrip() {
        let bounds = ScreenRect(x: 100, y: 50, width: 1400, height: 900)
        let rect = ScreenRect(x: 300, y: 200, width: 640, height: 480)
        for edge in OrganizerEdge.allCases {
            let space = EdgeSpace(edge: edge, bounds: bounds)
            XCTAssertEqual(space.toScreen(space.toEdgeFrame(rect)), rect, "edge \(edge)")
        }
        let left = EdgeSpace(edge: .left, bounds: bounds)
        XCTAssertEqual(left.toEdgeFrame(rect).a, 200)
        let right = EdgeSpace(edge: .right, bounds: bounds)
        XCTAssertEqual(right.toEdgeFrame(rect).a, 1500 - 940)
        let top = EdgeSpace(edge: .top, bounds: bounds)
        XCTAssertEqual(top.toEdgeFrame(rect).a, 150)
        let bottom = EdgeSpace(edge: .bottom, bounds: bounds)
        XCTAssertEqual(bottom.toEdgeFrame(rect).a, 950 - 680)
    }

    func testDisplayAssignment() {
        let displays = [FakeDesktop.mainDisplay, FakeDesktop.secondDisplay]
        XCTAssertEqual(WindowStateManager.display(for: ScreenRect(x: 100, y: 100, width: 500, height: 400), in: displays), 1)
        XCTAssertEqual(WindowStateManager.display(for: ScreenRect(x: 1600, y: 100, width: 500, height: 400), in: displays), 2)
        // Straddling: the centre decides.
        XCTAssertEqual(WindowStateManager.display(for: ScreenRect(x: 1400, y: 100, width: 500, height: 400), in: displays), 2)
        // Entirely off every display: falls back to the main display.
        XCTAssertEqual(WindowStateManager.display(for: ScreenRect(x: -5000, y: -5000, width: 10, height: 10), in: displays), 1)
    }
}

final class StackOffsetTests: XCTestCase {
    func testWindowsGetFullEdgesWhileThereIsRoom() {
        let plan = WindowArrangementEngine.stackOffsets(count: 3, band: 60, edgeSize: 20, spacing: 0, maxVisible: 10)
        XCTAssertEqual(plan.offsets, [0, 20, 40])
        XCTAssertEqual(plan.step, 20)
    }

    func testSpacingIsGivenUpFirst() {
        // Preferred step is 30 but only 100 points are available for five windows.
        let plan = WindowArrangementEngine.stackOffsets(count: 5, band: 100, edgeSize: 20, spacing: 10, maxVisible: 10)
        XCTAssertEqual(plan.step, 20)
        XCTAssertEqual(plan.offsets, [0, 20, 40, 60, 80])
    }

    func testEdgesShrinkWhenCrowded() {
        let plan = WindowArrangementEngine.stackOffsets(count: 10, band: 100, edgeSize: 20, spacing: 0, maxVisible: 10)
        XCTAssertEqual(plan.step, 10)
        XCTAssertEqual(plan.offsets.last, 90)
    }

    func testOverflowWindowsBecomeSlivers() {
        // 14 windows, 10 keep a full edge, the 4 oldest become slivers at the screen edge.
        let plan = WindowArrangementEngine.stackOffsets(count: 14, band: 200, edgeSize: 20, spacing: 0, maxVisible: 10)
        XCTAssertEqual(plan.sliver, 6)
        XCTAssertEqual(Array(plan.offsets.prefix(5)), [0, 6, 12, 18, 24])
        XCTAssertEqual(plan.step, 17.6, accuracy: 0.001)
        // Offsets strictly increase and stay inside the band.
        for index in 1..<plan.offsets.count {
            XCTAssertGreaterThan(plan.offsets[index], plan.offsets[index - 1])
        }
        XCTAssertLessThan(plan.offsets.last ?? 0, 200)
    }

    func testExtremeCrowdingFallsBackToEvenSpacing() {
        let plan = WindowArrangementEngine.stackOffsets(count: 40, band: 120, edgeSize: 20, spacing: 0, maxVisible: 10)
        XCTAssertEqual(plan.step, 3)
        XCTAssertEqual(plan.offsets.count, 40)
        XCTAssertLessThan(plan.offsets.last ?? 0, 120)
    }

    func testEmptyAndZeroBand() {
        XCTAssertTrue(WindowArrangementEngine.stackOffsets(count: 0, band: 100, edgeSize: 20, spacing: 0, maxVisible: 5).offsets.isEmpty)
        XCTAssertEqual(WindowArrangementEngine.stackOffsets(count: 2, band: 0, edgeSize: 20, spacing: 0, maxVisible: 5).offsets, [0, 0])
    }
}

final class ArrangementEngineTests: XCTestCase {
    let visible = ScreenRect(x: 0, y: 38, width: 1512, height: 944)
    let engine = WindowArrangementEngine()

    private func item(_ id: WinID, _ width: Double, _ height: Double, x: Double = 200, y: Double = 150, resizable: Bool = true, expands: Bool = true) -> ArrangementItem {
        return ArrangementItem(id: id,
                               preferredSize: ScreenSize(width: width, height: height),
                               anchor: ScreenPoint(x: x, y: y),
                               canResize: resizable,
                               expandsWhenPrimary: expands)
    }

    func testLeftOrganizerMatchesReferenceLayout() {
        // Two inactive windows behind the active one, each showing a 20-point left edge,
        // and the active window starting right where the last edge ends.
        let input = ArrangementInput(visibleFrame: visible,
                                     organizer: OrganizerSettings(),
                                     primary: item(1, 1200, 800),
                                     stack: [item(2, 1300, 900), item(3, 1400, 944)])
        let result = engine.arrange(input)
        XCTAssertEqual(result.band, ScreenRect(x: 0, y: 38, width: 40, height: 944))
        XCTAssertEqual(result.workspace, ScreenRect(x: 40, y: 38, width: 1472, height: 944))
        XCTAssertEqual(result.frames[1], result.workspace)
        // The stacked windows keep their size.
        XCTAssertEqual(result.frames[2], ScreenRect(x: 0, y: 82, width: 1300, height: 900))
        XCTAssertEqual(result.frames[3], ScreenRect(x: 20, y: 38, width: 1400, height: 944))
        XCTAssertEqual(result.exposure[2], ScreenRect(x: 0, y: 82, width: 20, height: 900))
        XCTAssertEqual(result.exposure[3], ScreenRect(x: 20, y: 38, width: 20, height: 944))
        XCTAssertEqual(result.frontToBack, [1, 3, 2])
    }

    func testNoBandWithoutInactiveWindows() {
        let input = ArrangementInput(visibleFrame: visible, organizer: OrganizerSettings(), primary: item(1, 800, 600), stack: [])
        let result = engine.arrange(input)
        XCTAssertTrue(result.band.isEmpty)
        XCTAssertEqual(result.frames[1], visible)
    }

    func testReservedBand() {
        var organizer = OrganizerSettings()
        organizer.reserveFullThickness = true
        organizer.thickness = 180
        let input = ArrangementInput(visibleFrame: visible, organizer: organizer, primary: item(1, 800, 600), stack: [item(2, 900, 700)])
        let result = engine.arrange(input)
        XCTAssertEqual(result.band.width, 180)
        XCTAssertEqual(result.workspace.minX, 180)
        // The only inactive window is exposed across the whole band.
        XCTAssertEqual(result.exposure[2]?.width, 180)
    }

    func testEveryEdgeKeepsWindowsOnTheDisplayAndExposesEachOne() {
        for edge in OrganizerEdge.allCases {
            var organizer = OrganizerSettings()
            organizer.edge = edge
            let stack = [item(2, 1512, 944), item(3, 900, 500, x: 300, y: 250), item(4, 1100, 944)]
            let input = ArrangementInput(visibleFrame: visible, organizer: organizer, primary: item(1, 1000, 700), stack: stack)
            let result = engine.arrange(input)
            XCTAssertEqual(result.frames[1], result.workspace, "edge \(edge)")
            XCTAssertNil(result.band.intersection(result.workspace), "edge \(edge): band and workspace overlap")
            XCTAssertEqual(result.band.area + result.workspace.area, visible.area, accuracy: 1, "edge \(edge)")
            // Simulate the stacking order and check what is really visible.
            let order = result.frontToBack
            for (depth, id) in order.enumerated() where id != 1 {
                guard let frame = result.frames[id], let strip = result.exposure[id] else {
                    XCTFail("missing frame for \(id)")
                    continue
                }
                XCTAssertNotNil(visible.intersection(frame), "edge \(edge): window \(id) left the display")
                XCTAssertEqual(frame.intersection(visible), frame, "edge \(edge): window \(id) is not fully on the display")
                var covers = Array<ScreenRect>()
                for other in order.prefix(depth) {
                    if let cover = result.frames[other] {
                        covers.append(cover)
                    }
                }
                let seen = visibleRegion(of: strip, coveredBy: covers)
                var area = 0.0
                for piece in seen {
                    area += piece.area
                }
                XCTAssertEqual(area, strip.area, accuracy: 0.5, "edge \(edge): the edge of window \(id) is partly covered")
                XCTAssertGreaterThanOrEqual(min(strip.width, strip.height), 19.5, "edge \(edge)")
            }
        }
    }

    func testRightOrganizerExposesRightEdges() {
        var organizer = OrganizerSettings()
        organizer.edge = .right
        let input = ArrangementInput(visibleFrame: visible, organizer: organizer, primary: item(1, 1000, 700), stack: [item(2, 1000, 944)])
        let result = engine.arrange(input)
        XCTAssertEqual(result.workspace, ScreenRect(x: 0, y: 38, width: 1492, height: 944))
        XCTAssertEqual(result.frames[2], ScreenRect(x: 512, y: 38, width: 1000, height: 944))
        XCTAssertEqual(result.exposure[2], ScreenRect(x: 1492, y: 38, width: 20, height: 944))
    }

    func testTopOrganizerExposesTitleBars() {
        var organizer = OrganizerSettings()
        organizer.edge = .top
        organizer.edgeSize = 28
        let input = ArrangementInput(visibleFrame: visible, organizer: organizer, primary: item(1, 1000, 700), stack: [item(2, 1512, 900), item(3, 800, 600, x: 100, y: 300)])
        let result = engine.arrange(input)
        XCTAssertEqual(result.workspace, ScreenRect(x: 0, y: 94, width: 1512, height: 888))
        XCTAssertEqual(result.frames[2], ScreenRect(x: 0, y: 38, width: 1512, height: 900))
        XCTAssertEqual(result.frames[3], ScreenRect(x: 100, y: 66, width: 800, height: 600))
        XCTAssertEqual(result.exposure[3], ScreenRect(x: 100, y: 66, width: 800, height: 28))
    }

    func testSmallPrimaryKeepsItsSizeAndMovesIntoTheWorkspace() {
        // A small window whose own position overlaps the organizer is pushed just inside the workspace.
        let small = item(1, 232, 408, x: 10, y: 300, resizable: false, expands: false)
        let input = ArrangementInput(visibleFrame: visible, organizer: OrganizerSettings(), primary: small, stack: [item(2, 1400, 944), item(3, 1400, 944)])
        let result = engine.arrange(input)
        XCTAssertEqual(result.frames[1], ScreenRect(x: 40, y: 300, width: 232, height: 408))
        // A small window that is already inside the workspace is not moved at all.
        let inside = item(1, 232, 408, x: 700, y: 300, resizable: false, expands: false)
        let second = engine.arrange(ArrangementInput(visibleFrame: visible, organizer: OrganizerSettings(), primary: inside, stack: [item(2, 1400, 944)]))
        XCTAssertEqual(second.frames[1], ScreenRect(x: 700, y: 300, width: 232, height: 408))
    }

    func testOversizedInactiveWindowIsKeptOnTheDisplay() {
        // A resizable window wider than the remaining space is trimmed so that it does not
        // spill onto a neighbouring display.
        let input = ArrangementInput(visibleFrame: visible, organizer: OrganizerSettings(), primary: item(1, 1000, 700), stack: [item(2, 1512, 944), item(3, 1512, 944)])
        let result = engine.arrange(input)
        XCTAssertEqual(result.frames[2], ScreenRect(x: 0, y: 38, width: 1512, height: 944))
        XCTAssertEqual(result.frames[3], ScreenRect(x: 20, y: 38, width: 1492, height: 944))
    }

    func testMarginsSurroundThePrimaryWindow() {
        let input = ArrangementInput(visibleFrame: visible, organizer: OrganizerSettings(), workspaceMargin: 8, primary: item(1, 1000, 700), stack: [item(2, 1000, 700)])
        let result = engine.arrange(input)
        XCTAssertEqual(result.workspace, ScreenRect(x: 28, y: 46, width: 1476, height: 928))
    }

    func testHiddenOrganizerTucksWindowsBehindThePrimary() {
        let input = ArrangementInput(visibleFrame: visible, organizer: OrganizerSettings(), organizerVisible: false, primary: item(1, 1000, 700), stack: [item(2, 1400, 944), item(3, 1300, 900)])
        let result = engine.arrange(input)
        XCTAssertTrue(result.band.isEmpty)
        XCTAssertEqual(result.frames[1], visible)
        XCTAssertEqual(result.frames[2]?.minX, 0)
        XCTAssertEqual(result.frames[3]?.minX, 0)
        XCTAssertTrue(result.exposure.isEmpty)
    }

    func testFixedFramesAreReturnedUntouched() {
        var pinned = item(1, 500, 400)
        pinned.fixedFrame = ScreenRect(x: 333, y: 222, width: 500, height: 400)
        var stuck = item(2, 600, 500)
        stuck.fixedFrame = ScreenRect(x: 900, y: 500, width: 600, height: 500)
        let result = engine.arrange(ArrangementInput(visibleFrame: visible, organizer: OrganizerSettings(), primary: pinned, stack: [stuck]))
        XCTAssertEqual(result.frames[1], pinned.fixedFrame)
        XCTAssertEqual(result.frames[2], stuck.fixedFrame)
    }

    func testStaggerSpreadsSmallWindowsAcrossTheStack() {
        var organizer = OrganizerSettings()
        organizer.windowOffset = 30
        let stack = [item(2, 600, 400), item(3, 600, 400), item(4, 600, 400)]
        let result = engine.arrange(ArrangementInput(visibleFrame: visible, organizer: organizer, primary: item(1, 1000, 700), stack: stack))
        XCTAssertEqual(result.frames[2]?.minY, 38)
        XCTAssertEqual(result.frames[3]?.minY, 68)
        XCTAssertEqual(result.frames[4]?.minY, 98)
    }

    func testStackIndexFromDropPoint() {
        let input = ArrangementInput(visibleFrame: visible, organizer: OrganizerSettings(), primary: item(1, 1000, 700), stack: [item(2, 1400, 944), item(3, 1400, 944), item(4, 1400, 944)])
        let result = engine.arrange(input)
        XCTAssertEqual(engine.stackIndex(at: ScreenPoint(x: 5, y: 400), input: input, result: result), 0)
        XCTAssertEqual(engine.stackIndex(at: ScreenPoint(x: 25, y: 400), input: input, result: result), 1)
        XCTAssertEqual(engine.stackIndex(at: ScreenPoint(x: 59, y: 400), input: input, result: result), 2)
    }
}

final class ZOrderPlannerTests: XCTestCase {
    func testNothingToDoWhenOrderIsRight() {
        XCTAssertTrue(ZOrderPlanner.raisesNeeded(required: [1, 2, 3], actual: [1, 2, 3]).isEmpty)
        // Unrelated windows in between do not matter.
        XCTAssertTrue(ZOrderPlanner.raisesNeeded(required: [1, 2, 3], actual: [9, 1, 8, 2, 3, 7]).isEmpty)
    }

    func testMinimalRaises() {
        // Only window 2 has to pass window 3; window 1 is raised last to stay in front.
        let raises = ZOrderPlanner.raisesNeeded(required: [1, 2, 3, 4], actual: [1, 3, 2, 4])
        XCTAssertEqual(raises, [2, 1])
        XCTAssertEqual(ZOrderPlanner.simulate(actual: [1, 3, 2, 4], raises: raises), [1, 2, 3, 4])
    }

    func testEveryPermutationOfFiveWindowsIsSolved() {
        let required: [WinID] = [1, 2, 3, 4, 5]
        var permutations = Array<[WinID]>()
        func permute(_ items: [WinID], _ start: Int) {
            if start == items.count {
                permutations.append(items)
                return
            }
            var copy = items
            for index in start..<items.count {
                copy.swapAt(start, index)
                permute(copy, start + 1)
                copy.swapAt(start, index)
            }
        }
        permute(required, 0)
        XCTAssertEqual(permutations.count, 120)
        for actual in permutations {
            let raises = ZOrderPlanner.raisesNeeded(required: required, actual: actual)
            XCTAssertEqual(ZOrderPlanner.simulate(actual: actual, raises: raises), required, "from \(actual)")
            XCTAssertLessThanOrEqual(raises.count, 5)
        }
    }

    func testUnknownWindowsAreIgnored() {
        let raises = ZOrderPlanner.raisesNeeded(required: [1, 2, 99, 3], actual: [3, 2, 1])
        XCTAssertEqual(ZOrderPlanner.simulate(actual: [3, 2, 1], raises: raises), [1, 2, 3])
    }
}

final class SettingsTests: XCTestCase {
    func testRoundTrip() throws {
        var settings = AppSettings()
        settings.organizer.edge = .bottom
        settings.organizer.edgeSize = 33
        settings.ordering = .manual
        settings.excludedBundleIDs = ["com.apple.calculator"]
        settings.displayOverrides["external"] = DisplayOverride(isEnabled: false, usesCustomOrganizer: true, organizer: OrganizerSettings(edge: .top))
        settings.setCombo(KeyCombo(keyCode: 12, modifiers: [.control, .shift]), for: .reorganize)
        let data = try XCTUnwrap(settings.encodedData())
        let decoded = try XCTUnwrap(AppSettings.decode(from: data))
        XCTAssertEqual(decoded, settings)
    }

    func testMissingAndMalformedKeysFallBackToDefaults() throws {
        let json = "{\"focusModeEnabled\": false, \"ordering\": \"somethingNew\", \"organizer\": {\"edge\": \"right\", \"edgeSize\": \"wide\"}}"
        let decoded = try XCTUnwrap(AppSettings.decode(from: Data(json.utf8)))
        XCTAssertFalse(decoded.focusModeEnabled)
        XCTAssertEqual(decoded.ordering, .recentNearActive)
        XCTAssertEqual(decoded.organizer.edge, .right)
        XCTAssertEqual(decoded.organizer.edgeSize, 20)
        XCTAssertEqual(decoded.shortcuts, ShortcutAction.defaultBindings)
        XCTAssertTrue(decoded.manageNewWindows)
    }

    func testSanitizing() {
        var settings = AppSettings()
        settings.organizer.edgeSize = -5
        settings.organizer.maxVisibleWindows = 0
        settings.workspaceMargin = 5000
        settings.excludedBundleIDs = [" com.a.b ", "com.a.b", "", "COM.A.B", "com.c"]
        let clean = settings.sanitized()
        XCTAssertEqual(clean.organizer.edgeSize, 4)
        XCTAssertEqual(clean.organizer.maxVisibleWindows, 1)
        XCTAssertEqual(clean.workspaceMargin, 300)
        XCTAssertEqual(clean.excludedBundleIDs, ["com.a.b", "com.c"])
        XCTAssertTrue(clean.isExcluded(bundleID: "Com.A.B"))
        XCTAssertFalse(clean.isExcluded(bundleID: ""))
    }

    func testPerDisplayOrganizer() {
        var settings = AppSettings()
        settings.displayOverrides["external"] = DisplayOverride(isEnabled: true, usesCustomOrganizer: true, organizer: OrganizerSettings(edge: .right, edgeSize: 30))
        settings.displayOverrides["tv"] = DisplayOverride(isEnabled: false)
        XCTAssertEqual(settings.organizerSettings(forDisplay: "main").edge, .left)
        XCTAssertEqual(settings.organizerSettings(forDisplay: "external").edge, .right)
        XCTAssertEqual(settings.organizerSettings(forDisplay: "external").edgeSize, 30)
        XCTAssertTrue(settings.isDisplayEnabled("main"))
        XCTAssertFalse(settings.isDisplayEnabled("tv"))
    }

    func testShortcutDisplayStrings() {
        XCTAssertEqual(ShortcutAction.nextWindow.defaultCombo.displayString, "⌥⇥")
        XCTAssertEqual(ShortcutAction.previousWindow.defaultCombo.displayString, "⌥⇧⇥")
        XCTAssertEqual(ShortcutAction.toggleFocusMode.defaultCombo.displayString, "⌃⌥⌘F")
        XCTAssertEqual(ShortcutAction.toggleFocusMode.specificationCombo?.displayString, "⌥⌘F")
        XCTAssertEqual(ShortcutAction.emergencyRestore.defaultCombo.displayString, "⌃⌥⌘⎋")
        XCTAssertTrue(KeyCombo(keyCode: 122, modifiers: []).isUsableAsGlobalShortcut)
        XCTAssertFalse(KeyCombo(keyCode: 0, modifiers: [.shift]).isUsableAsGlobalShortcut)
        // Every default binding is distinct.
        let combos = ShortcutAction.allCases.map { $0.defaultCombo }
        XCTAssertEqual(Set(combos).count, combos.count)
    }

    func testExclusionRules() {
        let rules = ApplicationExclusionManager()
        var settings = AppSettings()
        let frame = ScreenRect(x: 0, y: 0, width: 800, height: 600)
        func window(_ subrole: String = WindowSubrole.standard, pid: Int32 = 50, bundle: String = "com.example.app", size: ScreenSize? = nil, movable: Bool = true, layer: Int = 0) -> WindowDescriptor {
            var rect = frame
            if let size = size { rect.size = size }
            return WindowDescriptor(id: 1, pid: pid, bundleID: bundle, appName: "App", title: "T", frame: rect, subrole: subrole, canMove: movable, layer: layer)
        }
        XCTAssertNil(rules.exclusion(for: window(), settings: settings, ownPID: 1, existedAtStart: true))
        XCTAssertEqual(rules.exclusion(for: window(pid: 1), settings: settings, ownPID: 1, existedAtStart: true), .ownApplication)
        XCTAssertEqual(rules.exclusion(for: window(WindowSubrole.dialog), settings: settings, ownPID: 1, existedAtStart: true), .dialog)
        XCTAssertEqual(rules.exclusion(for: window(WindowSubrole.systemDialog), settings: settings, ownPID: 1, existedAtStart: true), .dialog)
        XCTAssertEqual(rules.exclusion(for: window(WindowSubrole.floating), settings: settings, ownPID: 1, existedAtStart: true), .floatingWindow)
        XCTAssertEqual(rules.exclusion(for: window(WindowSubrole.unknown), settings: settings, ownPID: 1, existedAtStart: true), .nonStandardWindow)
        XCTAssertEqual(rules.exclusion(for: window(""), settings: settings, ownPID: 1, existedAtStart: true), .nonStandardWindow)
        XCTAssertEqual(rules.exclusion(for: window(size: ScreenSize(width: 80, height: 300)), settings: settings, ownPID: 1, existedAtStart: true), .tooSmall)
        XCTAssertEqual(rules.exclusion(for: window(movable: false), settings: settings, ownPID: 1, existedAtStart: true), .notMovable)
        XCTAssertEqual(rules.exclusion(for: window(layer: 3), settings: settings, ownPID: 1, existedAtStart: true), .elevatedLayer)
        settings.manageDialogs = true
        settings.manageFloatingWindows = true
        settings.manageNonStandardWindows = true
        XCTAssertNil(rules.exclusion(for: window(WindowSubrole.dialog), settings: settings, ownPID: 1, existedAtStart: true))
        XCTAssertNil(rules.exclusion(for: window(WindowSubrole.floating), settings: settings, ownPID: 1, existedAtStart: true))
        XCTAssertNil(rules.exclusion(for: window(WindowSubrole.unknown), settings: settings, ownPID: 1, existedAtStart: true))
        settings.excludedBundleIDs = ["com.example.app"]
        XCTAssertEqual(rules.exclusion(for: window(), settings: settings, ownPID: 1, existedAtStart: true), .excludedApplication)
        settings.excludedBundleIDs = []
        settings.manageNewWindows = false
        XCTAssertEqual(rules.exclusion(for: window(), settings: settings, ownPID: 1, existedAtStart: false), .newWindowsNotManaged)
        XCTAssertNil(rules.exclusion(for: window(), settings: settings, ownPID: 1, existedAtStart: true))
        settings.manageExistingWindows = false
        XCTAssertEqual(rules.exclusion(for: window(), settings: settings, ownPID: 1, existedAtStart: true), .existingWindowsNotManaged)
    }
}
