import AppKit

#if canImport(CascadeCore)
  import CascadeCore
#endif

final class StripOverview {
  private let panel = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 260, height: 38),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
  private let drawing = StripOverviewDrawing()
  private var dismissal: DispatchWorkItem?
  init() {
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.collectionBehavior = [.transient, .ignoresCycle]
    panel.contentView = drawing
  }
  func hide() {
    dismissal?.cancel()
    panel.orderOut(nil)
  }
  func show(display: ScreenID, columns: [ScreenRect], viewport: ScreenRect, focus: Int?) {
    guard
      let screen = NSScreen.screens.first(where: {
        ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
          == display
      })
    else { return }
    drawing.columns = columns
    drawing.viewport = viewport
    drawing.focus = focus
    drawing.needsDisplay = true
    panel.setFrameOrigin(
      NSPoint(x: screen.visibleFrame.midX - 130, y: screen.visibleFrame.minY + 16))
    panel.orderFrontRegardless()
    dismissal?.cancel()
    let task = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
    dismissal = task
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: task)
  }
}
private final class StripOverviewDrawing: NSView {
  var columns = [ScreenRect]()
  var viewport = ScreenRect.zero
  var focus: Int?
  override func draw(_ dirtyRect: NSRect) {
    guard let first = columns.first, let last = columns.last else { return }
    NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    let origin = min(first.minX, viewport.minX)
    let scale = (bounds.width - 16) / max(1, max(last.maxX, viewport.maxX) - origin)
    func tile(_ r: ScreenRect, _ y: CGFloat, _ h: CGFloat) -> NSRect {
      NSRect(x: 8 + (r.x - origin) * scale, y: y, width: max(1, r.width * scale), height: h)
    }
    for (i, r) in columns.enumerated() {
      (i == focus ? NSColor.controlAccentColor : NSColor.secondaryLabelColor).setFill()
      NSBezierPath(roundedRect: tile(r, 10, 18), xRadius: 2, yRadius: 2).fill()
    }
    NSColor.labelColor.setStroke()
    NSBezierPath(rect: tile(viewport, 6, 26)).stroke()
  }
}
