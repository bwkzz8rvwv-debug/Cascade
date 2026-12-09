import Foundation
import XCTest
@testable import CascadeCore

/// Deterministic random numbers so that a failing run can be reproduced from its seed.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z ^= z >> 33
        z = z &* 0xff51afd7ed558ccd
        z ^= z >> 33
        return z
    }

    mutating func pick(_ upperBound: Int) -> Int {
        return Int(next() % UInt64(max(1, upperBound)))
    }

    mutating func chance(_ percent: Int) -> Bool {
        return pick(100) < percent
    }
}

/// Long random sequences of everything a user and their applications can do, checking after
/// every step that the organizer is in a consistent state and has stopped moving windows.
final class StressTests: XCTestCase {
    /// Number of random sessions per test. Set CASCADE_STRESS_SESSIONS for a longer run.
    private var sessionCount: Int {
        if let text = ProcessInfo.processInfo.environment["CASCADE_STRESS_SESSIONS"], let value = Int(text), value > 0 {
            return value
        }
        return 15
    }

    func testRandomSessionsOnOneDisplay() {
        for seed in 1...sessionCount {
            runSession(seed: UInt64(seed), displays: [FakeDesktop.mainDisplay], steps: 250)
        }
    }

    func testRandomSessionsOnTwoDisplays() {
        for seed in 1001...(1000 + sessionCount) {
            runSession(seed: UInt64(seed), displays: [FakeDesktop.mainDisplay, FakeDesktop.secondDisplay], steps: 250)
        }
    }

    private func runSession(seed: UInt64, displays: [DisplayDescriptor], steps: Int) {
        var random = SeededGenerator(state: seed &* 0x9E3779B97F4A7C15)
        let desktop = FakeDesktop(displays: displays)
        var settings = AppSettings()
        settings.organizer.edge = OrganizerEdge.allCases[random.pick(4)]
        settings.ordering = OrderingMode.allCases[random.pick(3)]
        var sharedPID: Int32 = 700

        func randomFrame(on display: DisplayDescriptor, kind: Int) -> ScreenRect {
            let area = display.visibleFrame
            switch kind {
            case 0:
                return ScreenRect(x: area.minX + Double(random.pick(200)), y: area.minY + Double(random.pick(100)), width: area.width - 250, height: area.height - 120)
            case 1:
                return ScreenRect(x: area.minX + Double(random.pick(600)), y: area.minY + Double(random.pick(300)), width: 520 + Double(random.pick(200)), height: 360 + Double(random.pick(140)))
            default:
                return ScreenRect(x: area.minX + Double(random.pick(900)), y: area.minY + Double(random.pick(400)), width: 232, height: 408)
            }
        }

        func addRandomWindow(announce: Bool) {
            let display = displays[random.pick(displays.count)]
            let kind = random.pick(10) < 6 ? 0 : (random.pick(2) == 0 ? 1 : 2)
            let frame = randomFrame(on: display, kind: kind)
            var pid: Int32?
            if random.chance(30) {
                pid = sharedPID
            } else if random.chance(10) {
                sharedPID += 1
                pid = sharedPID
            }
            let id = desktop.addWindow(app: "App\(random.pick(1000))", title: "W", pid: pid, frame: frame, resizable: kind != 2, inFront: true)
            if random.chance(15) {
                desktop.windows[id]?.sizeStep = 7
            }
            if random.chance(12) {
                desktop.windows[id]?.resizesLate = true
            }
            if random.chance(12) {
                desktop.windows[id]?.movesLate = true
            }
            if random.chance(10) {
                desktop.windows[id]?.minSize = ScreenSize(width: 500 + Double(random.pick(900)), height: 300 + Double(random.pick(500)))
            }
            if announce {
                desktop.emit(.windowsChanged)
                desktop.emit(.focusChanged)
            }
        }

        for _ in 0..<(3 + random.pick(4)) {
            addRandomWindow(announce: false)
        }
        let controller = makeOrganizer(desktop: desktop, settings: settings)
        controller.start()
        desktop.advance(by: 1)

        var strictEdges = true
        for step in 0..<steps {
            let shown = desktop.order.filter { id in
                if let descriptor = desktop.windows[id]?.descriptor {
                    return !descriptor.isMinimized
                }
                return false
            }
            let action = random.pick(100)
            if action < 22, !shown.isEmpty {
                desktop.userFocus(shown[random.pick(shown.count)])
            } else if action < 42 {
                // Click an exposed edge.
                let displayID = displays[random.pick(displays.count)].id
                if let sequence = controller.lastSequences[displayID], !sequence.isEmpty,
                   !controller.isPaused, !controller.isOrganizerHidden, strictEdges,
                   let strip = controller.lastResults[displayID]?.exposure[sequence[random.pick(sequence.count)]] {
                    desktop.click(at: strip.center)
                }
            } else if action < 50, desktop.windows.count < 14 {
                addRandomWindow(announce: true)
            } else if action < 56, desktop.windows.count > 2 {
                let ids = desktop.windows.keys.sorted()
                desktop.closeWindow(ids[random.pick(ids.count)])
            } else if action < 60, shown.count > 1 {
                desktop.minimize(shown[random.pick(shown.count)])
            } else if action < 64 {
                let hidden = desktop.windows.keys.sorted().filter { desktop.windows[$0]?.descriptor.isMinimized == true }
                if !hidden.isEmpty {
                    desktop.unminimize(hidden[random.pick(hidden.count)])
                }
            } else if action < 67 {
                desktop.activateApplication(pid: sharedPID)
            } else if action < 69 {
                // The user drags or resizes the active window.
                if let front = shown.first, let frame = desktop.windows[front]?.descriptor.frame, desktop.windows[front]?.descriptor.canResize == true {
                    if random.chance(50) {
                        desktop.userResize(front, to: ScreenRect(x: frame.x + 30, y: frame.y + 20, width: max(300, frame.width - 200), height: max(240, frame.height - 150)))
                    } else {
                        let grab = ScreenPoint(x: frame.midX, y: frame.minY + 8)
                        if desktop.topWindow(at: grab) == front {
                            desktop.drag(from: grab, to: ScreenPoint(x: grab.x + 90, y: grab.y + 60))
                        }
                    }
                }
            } else if action < 73 {
                controller.activateNext()
            } else if action < 77 {
                controller.activatePrevious()
            } else if action < 80 {
                controller.activateStackPosition(1 + random.pick(4))
            } else if action < 90 {
                // Change a preference.
                switch random.pick(10) {
                case 0: settings.organizer.edge = OrganizerEdge.allCases[random.pick(4)]
                case 1: settings.ordering = OrderingMode.allCases[random.pick(3)]
                case 2: settings.organizer.edgeSize = Double(12 + random.pick(40))
                case 3: settings.organizer.reserveFullThickness.toggle()
                case 4: settings.restoreSizeWhenLeavingWorkspace.toggle()
                case 5: settings.smallWindowPolicy = random.chance(50) ? .keepSize : .expand
                case 6: settings.workspaceMargin = Double(random.pick(3) * 6)
                case 7: settings.organizer.maxVisibleWindows = 2 + random.pick(8)
                case 8: settings.organizer.edgeSpacing = Double(random.pick(3) * 5)
                default: settings.organizer.thickness = Double(80 + random.pick(200))
                }
                controller.settings = settings
            } else if action < 93 {
                controller.toggleOrganizerVisibility()
            } else if action < 96 {
                controller.togglePause()
            } else if action < 98 {
                controller.restoreOriginalLayout(andPause: true)
                desktop.advance(by: 1)
                controller.setPaused(false)
            } else {
                controller.reorganizeNow()
            }

            desktop.advance(by: 1.5)
            if controller.status.isActive {
                let context = "seed \(seed) step \(step) action \(action):"
                assertConsistent(desktop, controller, context: context)
                if step % 10 == 0 {
                    assertAtRest(desktop, controller, context: context)
                }
            }
            if desktop.pendingTaskCount > 4 {
                XCTFail("seed \(seed): tasks keep piling up")
                return
            }
            strictEdges = true
        }

        // Finally everything can be put back.
        controller.setPaused(false)
        desktop.advance(by: 2)
        controller.stop(restoreWindows: true)
        desktop.advance(by: 1)      // windows that move a moment late
        for id in desktop.windows.keys.sorted() {
            if let window = controller.state.window(id) {
                XCTAssertTrue(desktop.frame(of: id).hasSameOrigin(as: window.userFrame),
                              "seed \(seed): window \(id) was not returned to \(window.userFrame) (is at \(desktop.frame(of: id)))")
                XCTAssertFalse(window.wasTouched)
            }
        }
    }
}
