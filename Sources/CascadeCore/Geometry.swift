import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// All geometry in CascadeCore uses the coordinate space of the macOS Accessibility
// and Quartz window APIs: the origin is the top-left corner of the primary display
// and y grows downwards. The AppKit layer converts NSScreen (bottom-left) rectangles
// before handing them to the core.
//
// The type names are deliberately not `Point`, `Size` and `Rect`: those names are
// already taken by MacTypes.h and would be ambiguous in files that import AppKit.

/// Identifier of a window (a CGWindowID where one is available).
public typealias WinID = UInt32
/// Identifier of a display (a CGDirectDisplayID on macOS).
public typealias ScreenID = UInt32

public struct ScreenPoint: Equatable, Hashable, Codable, CustomStringConvertible {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = ScreenPoint(x: 0, y: 0)

    public func distance(to other: ScreenPoint) -> Double {
        let dx = other.x - x
        let dy = other.y - y
        return (dx * dx + dy * dy).squareRoot()
    }

    public var description: String {
        return "(\(Int(x.rounded())), \(Int(y.rounded())))"
    }
}

public struct ScreenSize: Equatable, Hashable, Codable, CustomStringConvertible {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public static let zero = ScreenSize(width: 0, height: 0)

    public func isClose(to other: ScreenSize, tolerance: Double = ScreenRect.tolerance) -> Bool {
        return abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }

    public var description: String {
        return "\(Int(width.rounded()))x\(Int(height.rounded()))"
    }
}

public struct ScreenRect: Equatable, Hashable, Codable, CustomStringConvertible {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    /// Two frames closer than this (in points) are treated as the same frame.
    public static let tolerance: Double = 2.0

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(origin: ScreenPoint, size: ScreenSize) {
        self.init(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }

    public static let zero = ScreenRect(x: 0, y: 0, width: 0, height: 0)

    public var origin: ScreenPoint {
        get { return ScreenPoint(x: x, y: y) }
        set { x = newValue.x; y = newValue.y }
    }

    public var size: ScreenSize {
        get { return ScreenSize(width: width, height: height) }
        set { width = newValue.width; height = newValue.height }
    }

    public var minX: Double { return x }
    public var maxX: Double { return x + width }
    public var minY: Double { return y }
    public var maxY: Double { return y + height }
    public var midX: Double { return x + width / 2 }
    public var midY: Double { return y + height / 2 }
    public var center: ScreenPoint { return ScreenPoint(x: midX, y: midY) }
    public var area: Double { return max(0, width) * max(0, height) }
    public var isEmpty: Bool { return width <= 0 || height <= 0 }

    /// Half-open containment test: the right and bottom edges are outside.
    public func contains(_ point: ScreenPoint) -> Bool {
        return point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
    }

    public func intersection(_ other: ScreenRect) -> ScreenRect? {
        let left = max(minX, other.minX)
        let right = min(maxX, other.maxX)
        let top = max(minY, other.minY)
        let bottom = min(maxY, other.maxY)
        if right <= left || bottom <= top {
            return nil
        }
        return ScreenRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    public func intersects(_ other: ScreenRect) -> Bool {
        return intersection(other) != nil
    }

    /// Shrinks the rectangle by the given amounts on every side. The result never has a negative size.
    public func insetBy(dx: Double, dy: Double) -> ScreenRect {
        let newWidth = max(0, width - 2 * dx)
        let newHeight = max(0, height - 2 * dy)
        return ScreenRect(x: x + (width - newWidth) / 2, y: y + (height - newHeight) / 2, width: newWidth, height: newHeight)
    }

    public func offsetBy(dx: Double, dy: Double) -> ScreenRect {
        return ScreenRect(x: x + dx, y: y + dy, width: width, height: height)
    }

    public func rounded() -> ScreenRect {
        return ScreenRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }

    public func isClose(to other: ScreenRect, tolerance: Double = ScreenRect.tolerance) -> Bool {
        return abs(x - other.x) <= tolerance
            && abs(y - other.y) <= tolerance
            && abs(width - other.width) <= tolerance
            && abs(height - other.height) <= tolerance
    }

    public func hasSameSize(as other: ScreenRect, tolerance: Double = ScreenRect.tolerance) -> Bool {
        return size.isClose(to: other.size, tolerance: tolerance)
    }

    public func hasSameOrigin(as other: ScreenRect, tolerance: Double = ScreenRect.tolerance) -> Bool {
        return abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
    }

    /// The parts of this rectangle that are not covered by `other` (at most four pieces).
    public func subtracting(_ other: ScreenRect) -> [ScreenRect] {
        guard let overlap = intersection(other) else {
            return isEmpty ? [] : [self]
        }
        var pieces: [ScreenRect] = []
        if overlap.minY > minY {
            pieces.append(ScreenRect(x: minX, y: minY, width: width, height: overlap.minY - minY))
        }
        if overlap.maxY < maxY {
            pieces.append(ScreenRect(x: minX, y: overlap.maxY, width: width, height: maxY - overlap.maxY))
        }
        if overlap.minX > minX {
            pieces.append(ScreenRect(x: minX, y: overlap.minY, width: overlap.minX - minX, height: overlap.height))
        }
        if overlap.maxX < maxX {
            pieces.append(ScreenRect(x: overlap.maxX, y: overlap.minY, width: maxX - overlap.maxX, height: overlap.height))
        }
        return pieces.filter { !$0.isEmpty }
    }

    public var description: String {
        return "[\(Int(x.rounded())),\(Int(y.rounded())) \(Int(width.rounded()))x\(Int(height.rounded()))]"
    }
}

public extension ScreenRect {
    init(_ rect: CGRect) {
        self.init(x: Double(rect.origin.x), y: Double(rect.origin.y), width: Double(rect.size.width), height: Double(rect.size.height))
    }

    var cgRect: CGRect {
        return CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height))
    }
}

public extension ScreenPoint {
    init(_ point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    var cgPoint: CGPoint {
        return CGPoint(x: CGFloat(x), y: CGFloat(y))
    }
}

public extension ScreenSize {
    init(_ size: CGSize) {
        self.init(width: Double(size.width), height: Double(size.height))
    }

    var cgSize: CGSize {
        return CGSize(width: CGFloat(width), height: CGFloat(height))
    }
}

/// The parts of `rect` that remain visible when the rectangles in `covers` are drawn in front of it.
public func visibleRegion(of rect: ScreenRect, coveredBy covers: [ScreenRect]) -> [ScreenRect] {
    var pieces: [ScreenRect] = rect.isEmpty ? [] : [rect]
    for cover in covers {
        if pieces.isEmpty {
            break
        }
        var next: [ScreenRect] = []
        for piece in pieces {
            next.append(contentsOf: piece.subtracting(cover))
        }
        pieces = next
    }
    return pieces
}

/// The screen edge the organizer is attached to.
public enum OrganizerEdge: String, Codable, CaseIterable {
    case left
    case right
    case top
    case bottom

    /// True when the stack of inactive windows runs along the x axis.
    public var stacksHorizontally: Bool {
        return self == .left || self == .right
    }

    public var displayName: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        case .top: return "Top"
        case .bottom: return "Bottom"
        }
    }
}

/// A frame expressed relative to the organizer edge.
///
/// `a` is the distance of the window's outer side from the organizer's screen edge,
/// measured along the stacking axis, `la` its length along that axis. `c` and `lc`
/// are the absolute position and the length on the other (cross) axis. With this
/// representation the layout rules are identical for all four organizer positions.
struct EdgeFrame: Equatable {
    var a: Double
    var c: Double
    var la: Double
    var lc: Double
}

struct EdgeSpace {
    let edge: OrganizerEdge
    let bounds: ScreenRect

    var mainLength: Double {
        return edge.stacksHorizontally ? bounds.width : bounds.height
    }

    var crossLength: Double {
        return edge.stacksHorizontally ? bounds.height : bounds.width
    }

    var crossOrigin: Double {
        return edge.stacksHorizontally ? bounds.minY : bounds.minX
    }

    func lengths(of size: ScreenSize) -> (la: Double, lc: Double) {
        if edge.stacksHorizontally {
            return (size.width, size.height)
        }
        return (size.height, size.width)
    }

    func crossPosition(of point: ScreenPoint) -> Double {
        return edge.stacksHorizontally ? point.y : point.x
    }

    /// Distance of a point from the organizer's screen edge, along the stacking axis.
    func mainDistance(of point: ScreenPoint) -> Double {
        switch edge {
        case .left: return point.x - bounds.minX
        case .right: return bounds.maxX - point.x
        case .top: return point.y - bounds.minY
        case .bottom: return bounds.maxY - point.y
        }
    }

    func toEdgeFrame(_ rect: ScreenRect) -> EdgeFrame {
        switch edge {
        case .left:
            return EdgeFrame(a: rect.minX - bounds.minX, c: rect.minY, la: rect.width, lc: rect.height)
        case .right:
            return EdgeFrame(a: bounds.maxX - rect.maxX, c: rect.minY, la: rect.width, lc: rect.height)
        case .top:
            return EdgeFrame(a: rect.minY - bounds.minY, c: rect.minX, la: rect.height, lc: rect.width)
        case .bottom:
            return EdgeFrame(a: bounds.maxY - rect.maxY, c: rect.minX, la: rect.height, lc: rect.width)
        }
    }

    func toScreen(_ frame: EdgeFrame) -> ScreenRect {
        switch edge {
        case .left:
            return ScreenRect(x: bounds.minX + frame.a, y: frame.c, width: frame.la, height: frame.lc)
        case .right:
            return ScreenRect(x: bounds.maxX - frame.a - frame.la, y: frame.c, width: frame.la, height: frame.lc)
        case .top:
            return ScreenRect(x: frame.c, y: bounds.minY + frame.a, width: frame.lc, height: frame.la)
        case .bottom:
            return ScreenRect(x: frame.c, y: bounds.maxY - frame.a - frame.la, width: frame.lc, height: frame.la)
        }
    }
}

func clampValue(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
    if upper < lower {
        return lower
    }
    return min(max(value, lower), upper)
}
