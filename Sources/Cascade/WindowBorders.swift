import AppKit
#if canImport(CascadeCore)
import CascadeCore
#endif

/// A click-through border directly above each real window in the normal stacking order.
final class WindowBorders {
    private var panels = [WinID: NSPanel]()
    private let colors = NSCache<NSString, NSColor>()

    /// Accessibility gives Cascade a foreign window's bounds, but not its frame mask.
    /// Sample the decoration of a standard titled window once for this macOS session.
    private lazy var nativeCornerRadius: CGFloat = {
        let sample = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        var view = sample.contentView
        while let current = view {
            current.layoutSubtreeIfNeeded()
            if let radius = current.layer?.cornerRadius, radius > 0 {
                return radius
            }
            view = current.superview
        }
        // Some macOS versions apply their window mask entirely in the compositor.
        if #available(macOS 26, *) { return 16 }
        return 10
    }()

    func update(windows: [ManagedWindow], focusedWindow: WinID?, discovery: WindowDiscoveryService) {
        var visible = Set<WinID>()
        let primaryHeight = DisplayManager.primaryHeight()
        for window in windows where window.id != focusedWindow && window.isInLayout && window.role != .unassigned {
            guard let target = discovery.lookup(window.id), target.window.hasServerID else { continue }
            visible.insert(window.id)
            let panel: NSPanel
            if let existing = panels[window.id] {
                panel = existing
            } else {
                panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
                panel.backgroundColor = .clear
                panel.isOpaque = false
                // The owning app already casts the window shadow. A shadow on this
                // transparent outline would double it, especially along the exposed strips.
                panel.hasShadow = false
                panel.hidesOnDeactivate = false
                panel.ignoresMouseEvents = true
                panel.isExcludedFromWindowsMenu = true
                panel.collectionBehavior = [.transient, .ignoresCycle]
                panel.contentView?.wantsLayer = true
                let layer = panel.contentView?.layer
                layer?.cornerCurve = .continuous
                layer?.cornerRadius = nativeCornerRadius
                layer?.masksToBounds = true
                layer?.borderWidth = 1.5
                layer?.borderColor = color(for: window.descriptor).withAlphaComponent(0.52).cgColor
                panels[window.id] = panel
            }
            let frame = window.knownFrame
            let rect = NSRect(x: frame.x, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
            if panel.frame != rect { panel.setFrame(rect, display: true) }
            panel.order(.above, relativeTo: Int(window.id))
        }
        for id in Set(panels.keys).subtracting(visible) {
            panels.removeValue(forKey: id)?.orderOut(nil)
        }
    }

    private func color(for window: WindowDescriptor) -> NSColor {
        let key = (window.bundleID.isEmpty ? String(window.pid) : window.bundleID) as NSString
        if let color = colors.object(forKey: key) { return color }
        let icon = NSRunningApplication(processIdentifier: window.pid)?.icon
        let color = icon.flatMap(Self.tint) ?? NSColor.systemGray
        colors.setObject(color, forKey: key)
        return color
    }

    /// Vote by hue so transparent padding and white icon backgrounds do not wash out the tint.
    private static func tint(_ icon: NSImage) -> NSColor? {
        let size = 24
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero,
                  operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        var votes = Array(repeating: CGFloat.zero, count: 24)
        for y in 0..<size {
            for x in 0..<size {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      color.alphaComponent > 0.5, color.saturationComponent > 0.15 else { continue }
                let bin = Int((color.hueComponent * 24).rounded()) % 24
                votes[bin] += color.alphaComponent * color.saturationComponent * color.brightnessComponent
            }
        }
        guard let bin = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[bin] > 1 else {
            return NSColor(white: 0.72, alpha: 1)
        }
        return NSColor(calibratedHue: CGFloat(bin) / 24, saturation: 0.48, brightness: 0.95, alpha: 1)
    }
}
