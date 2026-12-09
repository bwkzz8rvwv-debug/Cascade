import Foundation

/// One window as the arrangement engine sees it.
public struct ArrangementItem: Equatable {
    public var id: WinID
    /// The size the window should have when it is not expanded.
    public var preferredSize: ScreenSize
    /// The window's own preferred position; used to place windows that do not span the display.
    public var anchor: ScreenPoint
    public var canResize: Bool
    /// Whether the window fills the workspace when it is the primary window.
    public var expandsWhenPrimary: Bool
    /// When set, the engine returns exactly this frame (window is left where it is).
    public var fixedFrame: ScreenRect?

    public init(id: WinID,
                preferredSize: ScreenSize,
                anchor: ScreenPoint,
                canResize: Bool = true,
                expandsWhenPrimary: Bool = true,
                fixedFrame: ScreenRect? = nil) {
        self.id = id
        self.preferredSize = preferredSize
        self.anchor = anchor
        self.canResize = canResize
        self.expandsWhenPrimary = expandsWhenPrimary
        self.fixedFrame = fixedFrame
    }
}

public struct ArrangementInput: Equatable {
    /// The usable area of the display (without menu bar and Dock).
    public var visibleFrame: ScreenRect
    public var organizer: OrganizerSettings
    /// Margin kept around the primary window.
    public var workspaceMargin: Double
    /// False while the organizer is hidden: inactive windows are tucked behind the primary window.
    public var organizerVisible: Bool
    public var primary: ArrangementItem?
    /// Inactive windows from the screen edge inwards: the first element is the outermost
    /// window, the last one sits right next to the primary window.
    public var stack: [ArrangementItem]

    public init(visibleFrame: ScreenRect,
                organizer: OrganizerSettings,
                workspaceMargin: Double = 0,
                organizerVisible: Bool = true,
                primary: ArrangementItem?,
                stack: [ArrangementItem]) {
        self.visibleFrame = visibleFrame
        self.organizer = organizer
        self.workspaceMargin = workspaceMargin
        self.organizerVisible = organizerVisible
        self.primary = primary
        self.stack = stack
    }
}

public struct ArrangementResult: Equatable {
    /// The strip of the display reserved for the organizer (empty when nothing is reserved).
    public var band: ScreenRect
    /// The area the primary window fills.
    public var workspace: ScreenRect
    /// Target frame of every window that took part.
    public var frames: [WinID: ScreenRect]
    /// The part of each inactive window that is meant to stay visible.
    public var exposure: [WinID: ScreenRect]
    /// Distance of each stack window from the organizer's screen edge (same order as the input stack).
    public var stackOffsets: [Double]
    /// Distance between neighbouring full-size edges.
    public var step: Double
    /// Required stacking order, frontmost first: the primary window, then the stack from
    /// the innermost to the outermost window.
    public var frontToBack: [WinID]
}

/// Calculates the organizer geometry: where the primary workspace is, where every inactive
/// window goes and which part of it stays exposed.
///
/// The engine is a pure function of its input. It never talks to the system, which is what
/// makes it testable and keeps window-management logic independent of the interface.
public struct WindowArrangementEngine {
    /// Edges are never deliberately made narrower than this while there is room.
    public static let minimumEdge: Double = 10
    /// Width of the slivers that windows beyond the visible maximum are reduced to.
    public static let sliverSize: Double = 6
    /// The organizer never takes more than this share of the display.
    public static let maximumBandShare: Double = 0.6

    public init() {}

    public func arrange(_ input: ArrangementInput) -> ArrangementResult {
        let settings = input.organizer.sanitized()
        let space = EdgeSpace(edge: settings.edge, bounds: input.visibleFrame)
        let mainLength = space.mainLength
        let crossLength = space.crossLength
        let crossOrigin = space.crossOrigin
        let margin = max(0, min(input.workspaceMargin, min(mainLength, crossLength) / 4))
        let count = input.stack.count

        // 1. Size of the reserved band.
        var band: Double = 0
        if input.organizerVisible && count > 0 {
            let limit = min(settings.thickness, (mainLength * WindowArrangementEngine.maximumBandShare).rounded(.down))
            if settings.reserveFullThickness {
                band = limit
            } else {
                let wanted = Double(count) * (settings.edgeSize + settings.edgeSpacing)
                band = min(limit, wanted)
            }
            band = max(0, band.rounded())
        }

        // 2. Offsets of the stacked windows.
        var offsets: [Double]
        var step: Double = 0
        if input.organizerVisible {
            let plan = WindowArrangementEngine.stackOffsets(count: count,
                                                            band: band,
                                                            edgeSize: settings.edgeSize,
                                                            spacing: settings.edgeSpacing,
                                                            maxVisible: settings.maxVisibleWindows)
            offsets = plan.offsets
            step = plan.step
        } else {
            // Hidden organizer: every inactive window sits directly behind the primary window.
            offsets = Array(repeating: margin, count: count)
        }

        // 3. Primary workspace.
        let workspaceFrame = EdgeFrame(a: band + margin,
                                       c: crossOrigin + margin,
                                       la: max(1, mainLength - band - 2 * margin),
                                       lc: max(1, crossLength - 2 * margin))
        let workspace = space.toScreen(workspaceFrame).rounded()
        let bandRect = space.toScreen(EdgeFrame(a: 0, c: crossOrigin, la: band, lc: crossLength)).rounded()

        var frames = Dictionary<WinID, ScreenRect>()
        var exposure = Dictionary<WinID, ScreenRect>()

        // 4. Stacked windows.
        for index in 0..<count {
            let item = input.stack[index]
            if let fixed = item.fixedFrame {
                frames[item.id] = fixed
                continue
            }
            let offset = offsets[index]
            let preferred = space.lengths(of: item.preferredSize)
            var la = preferred.la
            var lc = preferred.lc
            if item.canResize {
                // Keep the window on its display; a window that already fits is never resized.
                la = min(la, max(1, mainLength - offset))
                lc = min(lc, crossLength)
            }
            var c: Double
            if lc >= crossLength - 0.5 {
                c = crossOrigin
            } else {
                var wanted = space.crossPosition(of: item.anchor)
                if settings.windowOffset > 0 {
                    wanted = crossOrigin + margin + Double(index) * settings.windowOffset
                }
                c = clampValue(wanted, crossOrigin, crossOrigin + crossLength - lc)
            }
            let frame = space.toScreen(EdgeFrame(a: offset, c: c, la: la, lc: lc)).rounded()
            frames[item.id] = frame

            if input.organizerVisible {
                let nextOffset = index + 1 < count ? offsets[index + 1] : band
                let visibleLength = max(0, min(nextOffset - offset, la))
                exposure[item.id] = space.toScreen(EdgeFrame(a: offset, c: c, la: visibleLength, lc: lc)).rounded()
            }
        }

        // 5. Primary window.
        if let primary = input.primary {
            if let fixed = primary.fixedFrame {
                frames[primary.id] = fixed
            } else if primary.expandsWhenPrimary && primary.canResize {
                frames[primary.id] = workspace
            } else {
                let preferred = space.lengths(of: primary.preferredSize)
                var la = preferred.la
                var lc = preferred.lc
                if primary.canResize {
                    la = min(la, workspaceFrame.la)
                    lc = min(lc, workspaceFrame.lc)
                }
                let home = space.toEdgeFrame(ScreenRect(origin: primary.anchor, size: primary.preferredSize))
                let a = clampValue(home.a, workspaceFrame.a, workspaceFrame.a + workspaceFrame.la - la)
                let c = clampValue(home.c, workspaceFrame.c, workspaceFrame.c + workspaceFrame.lc - lc)
                frames[primary.id] = space.toScreen(EdgeFrame(a: a, c: c, la: la, lc: lc)).rounded()
            }
        }

        var order = Array<WinID>()
        if let primary = input.primary {
            order.append(primary.id)
        }
        for item in input.stack.reversed() {
            order.append(item.id)
        }

        return ArrangementResult(band: bandRect,
                                 workspace: workspace,
                                 frames: frames,
                                 exposure: exposure,
                                 stackOffsets: offsets,
                                 step: step,
                                 frontToBack: order)
    }

    /// Distributes `count` window edges over a band of the given size.
    ///
    /// While there is room every window gets `edgeSize + spacing`. When the band is too
    /// small the spacing is given up first, then the edges shrink. Windows beyond
    /// `maxVisible` (the outermost ones) are reduced to thin slivers so that the most
    /// recent windows keep a usable edge.
    public static func stackOffsets(count: Int,
                                    band: Double,
                                    edgeSize: Double,
                                    spacing: Double,
                                    maxVisible: Int) -> (offsets: [Double], step: Double, sliver: Double) {
        if count <= 0 {
            return (Array<Double>(), 0, 0)
        }
        if band <= 0 {
            return (Array(repeating: 0, count: count), 0, 0)
        }
        let preferred = max(1, edgeSize + spacing)
        let visible = max(1, min(count, maxVisible))
        let overflow = count - visible
        var sliver: Double = 0
        var step: Double
        if overflow == 0 {
            step = min(preferred, band / Double(count))
        } else {
            sliver = min(sliverSize, band / Double(count))
            let remaining = band - sliver * Double(overflow)
            step = min(preferred, remaining / Double(visible))
            if step < min(minimumEdge, edgeSize) {
                // Too crowded for slivers plus full edges: share the band evenly.
                sliver = band / Double(count)
                step = sliver
            }
        }
        var offsets = Array<Double>()
        offsets.reserveCapacity(count)
        for index in 0..<count {
            let value: Double
            if index < overflow {
                value = Double(index) * sliver
            } else {
                value = Double(overflow) * sliver + Double(index - overflow) * step
            }
            offsets.append(value.rounded())
        }
        return (offsets, step, sliver)
    }

    /// The stack position (0 = outermost) that corresponds to a point inside the organizer band.
    /// Used when a window is dropped on the organizer to reorder it.
    public func stackIndex(at point: ScreenPoint, input: ArrangementInput, result: ArrangementResult) -> Int {
        let count = result.stackOffsets.count
        if count == 0 {
            return 0
        }
        let space = EdgeSpace(edge: input.organizer.edge, bounds: input.visibleFrame)
        let distance = space.mainDistance(of: point)
        var index = 0
        for position in 0..<count where distance >= result.stackOffsets[position] {
            index = position
        }
        return index
    }
}
