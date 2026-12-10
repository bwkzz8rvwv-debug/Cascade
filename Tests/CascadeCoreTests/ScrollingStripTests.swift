import XCTest

@testable import CascadeCore

final class ScrollingStripTests: XCTestCase {
  let bounds = ScreenRect(x: -100, y: 38, width: 1200, height: 800)
  let prefs = StripPreferences()
  func testInsertionPreservesWidthsAndSpatialOrder() {
    var strip = ScrollingStrip()
    strip.reconcile([1, 2, 3])
    strip.select(2)
    strip.columns[2].width = 1.0 / 3
    strip.reconcile([4, 3, 2, 1])
    XCTAssertEqual(strip.ids, [1, 2, 4, 3])
    strip.select(1)
    strip.reconcile([1, 4, 2, 3])
    XCTAssertEqual(strip.ids, [1, 2, 4, 3])
    XCTAssertEqual(strip.columns[3].width, 1.0 / 3)
  }
  func testFocusLandingAndClamp() {
    var strip = ScrollingStrip()
    strip.reconcile([1, 2, 3, 4])
    strip.select(1)
    strip.offset = 90000
    strip.clamp(bounds, prefs)
    XCTAssertEqual(
      strip.logical(bounds, prefs).last!.maxX - strip.offset, bounds.maxX - prefs.outerGap)
    XCTAssertEqual(strip.landing(bounds, prefs, velocity: 99999), 4)
    strip.offset = -100
    strip.clamp(bounds, prefs)
    XCTAssertEqual(strip.offset, 0)
    strip.select(2)
    strip.reveal(bounds, prefs)
    XCTAssertEqual(strip.offset, 0)
  }
  func testStackGridFloatAndReinsert() {
    var strip = ScrollingStrip()
    strip.reconcile([1, 2, 3])
    strip.select(2)
    strip.act(.stack, prefs: prefs)
    XCTAssertEqual(strip.columns[0].members, [1, 2])
    strip.act(.tabs, prefs: prefs)
    XCTAssertEqual(strip.frames(bounds, prefs)[1], strip.frames(bounds, prefs)[2])
    strip.act(.three, prefs: prefs)
    XCTAssertNotEqual(strip.frames(bounds, prefs)[1], strip.frames(bounds, prefs)[2])
    strip.act(.resume, prefs: prefs)
    strip.act(.float, prefs: prefs)
    strip.reconcile([3, 2, 1, 4])
    XCTAssertFalse(strip.ids.contains(2))
    strip.select(2)
    strip.act(.float, prefs: prefs)
    XCTAssertTrue(strip.ids.contains(2))
  }
  func testUpgradeAndMixedDisplayRecovery() throws {
    var settings = try JSONDecoder().decode(
      AppSettings.self, from: Data(#"{"shortcuts":{},"restoreLayoutOnQuit":false}"#.utf8))
    XCTAssertEqual(settings.layoutMode, .edge)
    XCTAssertTrue(settings.shortcuts.isEmpty)
    XCTAssertFalse(settings.restoreLayoutOnQuit)
    let first = FakeDesktop.mainDisplay
    let area = ScreenRect(x: first.frame.maxX, y: 0, width: 1200, height: 800)
    let second = DisplayDescriptor(
      id: 22, key: "external", name: "External", frame: area, visibleFrame: area, isMain: false)
    let desktop = FakeDesktop(displays: [first, second])
    let original = ScreenRect(x: 100, y: 100, width: 700, height: 520)
    for i in 0..<6 {
      _ = desktop.addWindow(app: "Editor", title: "Window " + String(i), frame: original)
    }
    let external = desktop.addWindow(app: "Mail", title: "Inbox", frame: area)
    var override = DisplayOverride()
    override.layoutMode = .strip
    settings.displayOverrides[first.key] = override
    let controller = makeOrganizer(desktop: desktop, settings: settings)
    controller.start()
    desktop.advance(by: 1)
    let externalFrame = desktop.frame(of: external)
    XCTAssertTrue(controller.beginStrip(at: first.visibleFrame.center))
    XCTAssertTrue(controller.moveStrip(700))
    desktop.advance(by: 0.02)
    XCTAssertEqual(desktop.frame(of: external), externalFrame)
    controller.pause(forSeconds: 3)
    controller.restoreOriginalLayout(andPause: true)
    desktop.advance(by: 5)
    XCTAssertTrue(controller.isPaused)
    XCTAssertFalse(controller.moveStrip(300))
    for window in desktop.windows.keys where window != external {
      XCTAssertEqual(desktop.frame(of: window), original)
    }
  }

  func testDirectTrackingReversesCoalescesAndLandsWithoutResizing() {
    for count in [5, 15, 30] {
      let desktop = FakeDesktop()
      let frame = ScreenRect(x: 100, y: 70, width: 630, height: 580)
      var settings = AppSettings()
      settings.layoutMode = .strip
      for i in 0..<count {
        _ = desktop.addWindow(app: "Editor", title: String(i), pid: 100, frame: frame)
      }
      let c = makeOrganizer(desktop: desktop, settings: settings)
      c.start()
      desktop.advance(by: 1)
      let first = desktop.focused!
      XCTAssertTrue(c.beginStrip(at: FakeDesktop.mainDisplay.visibleFrame.center))
      let before = desktop.frame(of: first)
      desktop.applyLog.removeAll()
      for _ in 0..<15 { XCTAssertTrue(c.moveStrip(15)) }
      desktop.advance(by: 0.01)
      let during = desktop.frame(of: first)
      XCTAssertLessThan(during.x, before.x)
      XCTAssertLessThanOrEqual(desktop.applyLog.count, count)
      XCTAssertTrue(desktop.applyLog.allSatisfy { !$0.changeSize })
      desktop.advance(by: 0.3)
      XCTAssertEqual(desktop.frame(of: first), during)
      _ = c.moveStrip(-100)
      desktop.advance(by: 0.01)
      XCTAssertGreaterThan(desktop.frame(of: first).x, during.x)
      _ = c.moveStrip(800)
      desktop.advance(by: 0.01)
      c.endStrip(velocity: 500, commit: true)
      desktop.advance(by: 1)
      XCTAssertNotEqual(desktop.focused, first)
      XCTAssertEqual(c.state.window(first)?.userFrame, frame)
    }
  }

  func testParkingChoosesFreeEdgeAndGridKeepsStartingMember() {
    var strip = ScrollingStrip()
    strip.reconcile([1, 2, 3, 4, 5, 6])
    strip.select(2)
    let right = ScreenRect(x: bounds.maxX, y: bounds.y, width: 1800, height: 1200)
    XCTAssertNil(strip.frames(bounds, prefs, avoiding: [right])[6]?.intersection(right))
    strip.act(.four, prefs: prefs)
    let initial = strip.frames(bounds, prefs)
    strip.select(3)
    XCTAssertEqual(strip.frames(bounds, prefs), initial)
    strip.act(.resume, prefs: prefs)
    XCTAssertEqual(strip.ids, [1, 2, 3, 4, 5, 6])
  }
}
