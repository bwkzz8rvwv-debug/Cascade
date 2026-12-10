import AppKit

#if canImport(CascadeCore)
  import CascadeCore
#endif

/// A main-run-loop event tap can consume just the scroll stream claimed by the strip.
final class StripInput {
  private unowned let organizer: OrganizerController
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private var wheelEnd: DispatchWorkItem?
  private var touchMonitor: Any?
  private var touchStart: ScreenPoint?
  private var previousTouchX: Double?
  private var touchOrigin = ScreenPoint.zero
  private var tracking = false
  private var discardMomentum = false
  private var samples: [(TimeInterval, Double)] = []
  init(_ organizer: OrganizerController) { self.organizer = organizer }

  func setEnabled(_ enabled: Bool) {
    if !enabled {
      finish(commit: false)
      if let touchMonitor {
        NSEvent.removeMonitor(touchMonitor)
        self.touchMonitor = nil
      }
      touchStart = nil
      previousTouchX = nil
      if let tap { CFMachPortInvalidate(tap) }
      tap = nil
      source = nil
      discardMomentum = false
      return
    }
    if organizer.settings.strip.bareFingers > 0, touchMonitor == nil {
      touchMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
        .gesture, .beginGesture, .endGesture,
      ]) { [weak self] in self?.touchEvent($0) }
    } else if organizer.settings.strip.bareFingers == 0, let touchMonitor {
      NSEvent.removeMonitor(touchMonitor)
      self.touchMonitor = nil
      touchStart = nil
      previousTouchX = nil
    }
    guard tap == nil else { return }
    let mask = (1 << CGEventType.scrollWheel.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
    tap = CGEvent.tapCreate(
      tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
      eventsOfInterest: CGEventMask(mask),
      callback: { _, type, event, context in
        let input = Unmanaged<StripInput>.fromOpaque(context!).takeUnretainedValue()
        return input.consume(type, event) ? nil : Unmanaged.passUnretained(event)
      }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    guard let tap else { return }
    source = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
  }
  private func touchEvent(_ event: NSEvent) {
    if event.type == .endGesture {
      if previousTouchX != nil { finish(commit: true) }
      touchStart = nil
      previousTouchX = nil
      return
    }
    guard event.type == .gesture, !event.modifierFlags.contains(.option) else { return }
    let touches = event.touches(matching: .touching, in: nil)
    guard touches.count == organizer.settings.strip.bareFingers, let touch = touches.first else {
      if previousTouchX != nil { finish(commit: true) }
      touchStart = nil
      previousTouchX = nil
      return
    }
    let n = Double(touches.count)
    let point = ScreenPoint(
      x: touches.reduce(0) { $0 + $1.normalizedPosition.x } / n * touch.deviceSize.width,
      y: touches.reduce(0) { $0 + $1.normalizedPosition.y } / n * touch.deviceSize.height)
    guard let start = touchStart else {
      touchStart = point
      touchOrigin = DisplayManager.mouseLocation()
      return
    }
    if previousTouchX == nil {
      guard abs(point.x - start.x) > 3, abs(point.x - start.x) > abs(point.y - start.y) * 1.4,
        !tracking,
        organizer.beginStrip(at: touchOrigin)
      else { return }
      previousTouchX = start.x
      tracking = true
    }
    let delta = -(point.x - (previousTouchX ?? point.x)) * 4
    previousTouchX = point.x
    if organizer.moveStrip(delta) {
      samples.append((event.timestamp, delta))
      samples.removeAll { event.timestamp - $0.0 > 0.1 }
    } else {
      finish(commit: false)
      previousTouchX = nil
      touchStart = nil
    }
  }

  var available: Bool { tap != nil }
  private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      finish(commit: false)
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return false
    }
    guard event.flags.contains(.maskAlternate) else {
      finish(commit: true)
      return false
    }
    guard type == .scrollWheel, let e = NSEvent(cgEvent: event) else { return false }
    if !e.momentumPhase.isEmpty { return discardMomentum }
    if e.phase == .began || e.phase == .mayBegin { discardMomentum = false }
    if e.phase == .ended || e.phase == .cancelled {
      let captured = tracking
      finish(commit: e.phase == .ended)
      return captured
    }
    let wheel = !e.hasPreciseScrollingDeltas
    let dx = e.scrollingDeltaX
    let dy = e.scrollingDeltaY
    if !tracking {
      guard wheel || abs(dx) >= 1 && abs(dx) > abs(dy) * 1.2 else { return false }
      guard organizer.beginStrip(at: ScreenPoint(x: event.location.x, y: event.location.y)) else {
        return false
      }
      tracking = true
    }
    let delta = -(wheel ? (dx == 0 ? dy : dx) * 32 : dx)
    guard organizer.moveStrip(delta) else {
      finish(commit: false)
      return false
    }
    discardMomentum = true
    samples.append((e.timestamp, delta))
    samples.removeAll { e.timestamp - $0.0 > 0.10 }
    if e.phase.isEmpty {
      wheelEnd?.cancel()
      let item = DispatchWorkItem { [weak self] in self?.finish(commit: true) }
      wheelEnd = item
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }
    return true
  }
  private func finish(commit: Bool) {
    wheelEnd?.cancel()
    wheelEnd = nil
    guard tracking else { return }
    tracking = false
    let now = ProcessInfo.processInfo.systemUptime
    let recent = samples.filter { now - $0.0 < 0.12 }
    var velocity = 0.0
    if let first = recent.first, let last = recent.last, last.0 > first.0 {
      velocity = recent.dropFirst().reduce(0) { $0 + $1.1 } / max(0.016, last.0 - first.0)
    }
    samples.removeAll()
    organizer.endStrip(velocity: velocity, commit: commit)
  }
}
