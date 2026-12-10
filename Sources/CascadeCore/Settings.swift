import Foundation

/// How inactive windows are ordered in the organizer.
///
/// Position 1 is the window right next to the active window; higher positions are
/// further out towards the screen edge.
public enum OrderingMode: String, Codable, CaseIterable {
    /// The most recently used window sits next to the active window. This follows the
    /// stacking order macOS maintains anyway, so switching never needs windows to be re-stacked.
    case recentNearActive
    /// The most recently used window sits at the screen edge. Needs windows to be re-raised
    /// after every switch.
    case recentAtEdge
    /// A fixed order chosen by the user. Needs windows to be re-raised after most switches.
    case manual

    public var displayName: String {
        switch self {
        case .recentNearActive: return "Most recent first (next to the active window)"
        case .recentAtEdge: return "Most recent last (at the screen edge)"
        case .manual: return "Manually arranged"
        }
    }

    /// True when the order differs from the natural macOS stacking order and therefore
    /// has to be enforced by raising windows.
    public var requiresStackingEnforcement: Bool {
        return self != .recentNearActive
    }
}

public enum SmallWindowPolicy: String, Codable, CaseIterable {
    /// Small windows keep their own size when they become the active window.
    case keepSize
    /// Small windows are expanded like every other window.
    case expand

    public var displayName: String {
        switch self {
        case .keepSize: return "Keep their size"
        case .expand: return "Expand like other windows"
        }
    }
}

/// How windows get from one place to another.
public enum OrganizerTransition: String, Codable, CaseIterable {
    case subtle, instant

    public var displayName: String {
        switch self {
        case .subtle: return "Subtle"
        case .instant: return "Instant"
        }
    }
}

public struct OrganizerSettings: Codable, Equatable {
    /// Screen edge the organizer is attached to.
    public var edge: OrganizerEdge
    /// Width (left/right) or height (top/bottom) the organizer may use.
    public var thickness: Double
    /// When true the full thickness is always reserved; otherwise the organizer is only as
    /// large as the edges it currently shows.
    public var reserveFullThickness: Bool
    /// How much of each inactive window stays visible.
    public var edgeSize: Double
    /// Extra distance between neighbouring edges. Given up first when space runs out.
    public var edgeSpacing: Double
    /// Stagger applied to successive windows across the stacking direction (0 keeps each
    /// window at its own position).
    public var windowOffset: Double
    /// Number of windows that get a full edge. Older windows beyond this are reduced to thin slivers.
    public var maxVisibleWindows: Int

    public init(edge: OrganizerEdge = .left,
                thickness: Double = 200,
                reserveFullThickness: Bool = false,
                edgeSize: Double = 20,
                edgeSpacing: Double = 0,
                windowOffset: Double = 0,
                maxVisibleWindows: Int = 10) {
        self.edge = edge
        self.thickness = thickness
        self.reserveFullThickness = reserveFullThickness
        self.edgeSize = edgeSize
        self.edgeSpacing = edgeSpacing
        self.windowOffset = windowOffset
        self.maxVisibleWindows = maxVisibleWindows
    }

    private enum CodingKeys: String, CodingKey {
        case edge, thickness, reserveFullThickness, edgeSize, edgeSpacing, windowOffset, maxVisibleWindows
    }

    public init(from decoder: Decoder) throws {
        let defaults = OrganizerSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        edge = c.value(.edge, default: defaults.edge)
        thickness = c.value(.thickness, default: defaults.thickness)
        reserveFullThickness = c.value(.reserveFullThickness, default: defaults.reserveFullThickness)
        edgeSize = c.value(.edgeSize, default: defaults.edgeSize)
        edgeSpacing = c.value(.edgeSpacing, default: defaults.edgeSpacing)
        windowOffset = c.value(.windowOffset, default: defaults.windowOffset)
        maxVisibleWindows = c.value(.maxVisibleWindows, default: defaults.maxVisibleWindows)
    }

    /// A copy with every value forced into its supported range.
    public func sanitized() -> OrganizerSettings {
        var copy = self
        copy.thickness = clampValue(thickness, 20, 1200)
        copy.edgeSize = clampValue(edgeSize, 4, 400)
        copy.edgeSpacing = clampValue(edgeSpacing, 0, 200)
        copy.windowOffset = clampValue(windowOffset, 0, 200)
        copy.maxVisibleWindows = min(max(maxVisibleWindows, 1), 60)
        return copy
    }
}

public struct DisplayOverride: Codable, Equatable {
    /// Whether windows on this display are organized at all.
    public var isEnabled: Bool
    /// Whether this display uses its own organizer settings instead of the general ones.
    public var layoutMode: LayoutMode?
    public var usesCustomOrganizer: Bool
    public var organizer: OrganizerSettings

    public init(isEnabled: Bool = true, usesCustomOrganizer: Bool = false, organizer: OrganizerSettings = OrganizerSettings()) {
        self.isEnabled = isEnabled
        self.usesCustomOrganizer = usesCustomOrganizer
        self.organizer = organizer
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, usesCustomOrganizer, organizer, layoutMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        layoutMode = try? c.decode(LayoutMode.self, forKey: .layoutMode)
        isEnabled = c.value(.isEnabled, default: true)
        usesCustomOrganizer = c.value(.usesCustomOrganizer, default: false)
        organizer = c.value(.organizer, default: OrganizerSettings())
    }
}

/// Every user preference of the application.
public struct AppSettings: Codable, Equatable {
    public var stripBindings = [String:KeyCombo]()
    public var clearedStripBindings = Set<String>()
    public func stripBinding(_ action: StripAction) -> KeyCombo? {
        clearedStripBindings.contains(action.rawValue) ? nil : stripBindings[action.rawValue] ?? action.defaultBinding
    }
    public var layoutMode = LayoutMode.edge
    public var strip = StripPreferences()
    public func mode(_ key: String) -> LayoutMode { displayOverrides[key]?.layoutMode ?? layoutMode }
    // General
    public var organizationEnabled: Bool
    public var manageExistingWindows: Bool
    public var showMenuBarIcon: Bool
    public var restoreLayoutOnQuit: Bool

    // Organizer
    public var organizer: OrganizerSettings
    public var ordering: OrderingMode
    public var iconBorders: Bool
    public var transition: OrganizerTransition
    public var dragReorderEnabled: Bool

    // Focus mode
    public var focusModeEnabled: Bool
    public var expandSelectedWindows: Bool
    public var restoreSizeWhenLeavingWorkspace: Bool
    public var workspaceMargin: Double

    // Window behaviour
    public var positionInactiveWindows: Bool
    public var smallWindowPolicy: SmallWindowPolicy
    public var smallWindowWidth: Double
    public var smallWindowHeight: Double
    public var manageFloatingWindows: Bool
    public var manageDialogs: Bool
    public var manageNonStandardWindows: Bool
    public var manageNewWindows: Bool
    public var excludedBundleIDs: [String]

    // Keyboard shortcuts (keyed by ShortcutAction.rawValue)
    public var shortcuts: [String: KeyCombo]
    public var numberShortcutsEnabled: Bool

    // Displays (keyed by DisplayDescriptor.key)
    public var displayOverrides: [String: DisplayOverride]

    public init() {
        organizationEnabled = true
        manageExistingWindows = true
        showMenuBarIcon = true
        restoreLayoutOnQuit = true
        organizer = OrganizerSettings()
        ordering = .recentNearActive
        transition = .subtle
        iconBorders = true
        dragReorderEnabled = true
        focusModeEnabled = true
        expandSelectedWindows = true
        restoreSizeWhenLeavingWorkspace = false
        workspaceMargin = 0
        positionInactiveWindows = true
        smallWindowPolicy = .keepSize
        smallWindowWidth = 720
        smallWindowHeight = 520
        manageFloatingWindows = false
        manageDialogs = false
        manageNonStandardWindows = false
        manageNewWindows = true
        excludedBundleIDs = AppSettings.defaultExcludedBundleIDs
        shortcuts = ShortcutAction.defaultBindings
        numberShortcutsEnabled = false
        displayOverrides = Dictionary<String, DisplayOverride>()
    }

    /// Applications that are left alone unless the user removes them from the list.
    public static let defaultExcludedBundleIDs: [String] = Array<String>()

    private enum CodingKeys: String, CodingKey {
        case layoutMode, strip, stripBindings, clearedStripBindings
        case organizationEnabled, manageExistingWindows, showMenuBarIcon, restoreLayoutOnQuit
        case organizer, ordering, transition, iconBorders, dragReorderEnabled
        case focusModeEnabled, expandSelectedWindows, restoreSizeWhenLeavingWorkspace, workspaceMargin
        case positionInactiveWindows, smallWindowPolicy, smallWindowWidth, smallWindowHeight
        case manageFloatingWindows, manageDialogs, manageNonStandardWindows, manageNewWindows
        case excludedBundleIDs
        case shortcuts, numberShortcutsEnabled
        case displayOverrides
    }

    // Decoding never fails on a missing or unreadable key: unknown values fall back to
    // their defaults so that preferences survive application updates.
    public init(from decoder: Decoder) throws {
        let d = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stripBindings = c.value(.stripBindings,default:[:])
        clearedStripBindings = c.value(.clearedStripBindings,default:[])
        layoutMode = c.value(.layoutMode, default: .edge)
        strip = c.value(.strip, default: StripPreferences())
        organizationEnabled = c.value(.organizationEnabled, default: d.organizationEnabled)
        manageExistingWindows = c.value(.manageExistingWindows, default: d.manageExistingWindows)
        showMenuBarIcon = c.value(.showMenuBarIcon, default: d.showMenuBarIcon)
        restoreLayoutOnQuit = c.value(.restoreLayoutOnQuit, default: d.restoreLayoutOnQuit)
        organizer = c.value(.organizer, default: d.organizer)
        ordering = c.value(.ordering, default: d.ordering)
        // Earlier versions saved Instant automatically when it was the sole option.
        transition = c.contains(.iconBorders) ? c.value(.transition, default: d.transition) : .subtle
        iconBorders = c.value(.iconBorders, default: true)
        dragReorderEnabled = c.value(.dragReorderEnabled, default: d.dragReorderEnabled)
        focusModeEnabled = c.value(.focusModeEnabled, default: d.focusModeEnabled)
        expandSelectedWindows = c.value(.expandSelectedWindows, default: d.expandSelectedWindows)
        restoreSizeWhenLeavingWorkspace = c.value(.restoreSizeWhenLeavingWorkspace, default: d.restoreSizeWhenLeavingWorkspace)
        workspaceMargin = c.value(.workspaceMargin, default: d.workspaceMargin)
        positionInactiveWindows = c.value(.positionInactiveWindows, default: d.positionInactiveWindows)
        smallWindowPolicy = c.value(.smallWindowPolicy, default: d.smallWindowPolicy)
        smallWindowWidth = c.value(.smallWindowWidth, default: d.smallWindowWidth)
        smallWindowHeight = c.value(.smallWindowHeight, default: d.smallWindowHeight)
        manageFloatingWindows = c.value(.manageFloatingWindows, default: d.manageFloatingWindows)
        manageDialogs = c.value(.manageDialogs, default: d.manageDialogs)
        manageNonStandardWindows = c.value(.manageNonStandardWindows, default: d.manageNonStandardWindows)
        manageNewWindows = c.value(.manageNewWindows, default: d.manageNewWindows)
        excludedBundleIDs = c.value(.excludedBundleIDs, default: d.excludedBundleIDs)
        shortcuts = c.value(.shortcuts, default: d.shortcuts)
        numberShortcutsEnabled = c.value(.numberShortcutsEnabled, default: d.numberShortcutsEnabled)
        displayOverrides = c.value(.displayOverrides, default: d.displayOverrides)
    }

    /// A copy with every numeric value forced into its supported range.
    public func sanitized() -> AppSettings {
        var copy = self
        copy.organizer = organizer.sanitized()
        copy.strip.innerGap = clampValue(strip.innerGap,0,64)
        copy.strip.outerGap = clampValue(strip.outerGap,0,64)
        copy.strip.sliver = clampValue(strip.sliver,1,64)
        copy.strip.sensitivity = clampValue(strip.sensitivity,0.25,3)
        copy.strip.presets = Array(Set(strip.presets.filter { $0 >= 0.1 && $0 <= 1 })).sorted()
        if copy.strip.presets.isEmpty { copy.strip.presets = [0.5] }
        copy.workspaceMargin = clampValue(workspaceMargin, 0, 300)
        copy.smallWindowWidth = clampValue(smallWindowWidth, 0, 4000)
        copy.smallWindowHeight = clampValue(smallWindowHeight, 0, 4000)
        var overrides = Dictionary<String, DisplayOverride>()
        for (key, value) in displayOverrides {
            var entry = value
            entry.organizer = value.organizer.sanitized()
            overrides[key] = entry
        }
        copy.displayOverrides = overrides
        var seen = Set<String>()
        var bundles = Array<String>()
        for id in excludedBundleIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !seen.contains(trimmed.lowercased()) {
                seen.insert(trimmed.lowercased())
                bundles.append(trimmed)
            }
        }
        copy.excludedBundleIDs = bundles
        return copy
    }

    public func isDisplayEnabled(_ displayKey: String) -> Bool {
        if let entry = displayOverrides[displayKey] {
            return entry.isEnabled
        }
        return true
    }

    /// The organizer settings that apply to the given display.
    public func organizerSettings(forDisplay displayKey: String) -> OrganizerSettings {
        if let entry = displayOverrides[displayKey], entry.usesCustomOrganizer {
            return entry.organizer.sanitized()
        }
        return organizer.sanitized()
    }

    public func isExcluded(bundleID: String) -> Bool {
        if bundleID.isEmpty {
            return false
        }
        let needle = bundleID.lowercased()
        for id in excludedBundleIDs where id.lowercased() == needle {
            return true
        }
        return false
    }

    public func combo(for action: ShortcutAction) -> KeyCombo? {
        return shortcuts[action.rawValue]
    }

    public mutating func setCombo(_ combo: KeyCombo?, for action: ShortcutAction) {
        if let combo = combo {
            shortcuts[action.rawValue] = combo
        } else {
            shortcuts.removeValue(forKey: action.rawValue)
        }
    }

    public func encodedData() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    public static func decode(from data: Data) -> AppSettings? {
        return try? JSONDecoder().decode(AppSettings.self, from: data)
    }
}

extension KeyedDecodingContainer {
    /// Decodes a value, falling back to `defaultValue` when the key is missing or malformed.
    func value<T: Decodable>(_ key: Key, default defaultValue: T) -> T {
        if let decoded = try? decodeIfPresent(T.self, forKey: key) {
            return decoded
        }
        return defaultValue
    }
}
