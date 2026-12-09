import Foundation

/// Modifier keys of a keyboard shortcut. The raw values are private to this application;
/// the hot-key manager converts them to the values the system expects.
public struct KeyModifiers: OptionSet, Codable, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let control = KeyModifiers(rawValue: 1 << 2)
    public static let shift = KeyModifiers(rawValue: 1 << 3)

    /// The usual macOS notation, for example "⌃⌥⌘".
    public var displayString: String {
        var text = ""
        if contains(.control) { text += "⌃" }
        if contains(.option) { text += "⌥" }
        if contains(.shift) { text += "⇧" }
        if contains(.command) { text += "⌘" }
        return text
    }
}

/// A key (identified by its hardware key code) together with modifier keys.
public struct KeyCombo: Codable, Equatable, Hashable {
    public var keyCode: UInt32
    public var modifierMask: UInt32

    public init(keyCode: UInt32, modifiers: KeyModifiers) {
        self.keyCode = keyCode
        self.modifierMask = modifiers.rawValue
    }

    public var modifiers: KeyModifiers {
        return KeyModifiers(rawValue: modifierMask)
    }

    /// A global shortcut needs Command, Option or Control, unless it is a function key.
    public var isUsableAsGlobalShortcut: Bool {
        let strong: KeyModifiers = [.command, .option, .control]
        if !modifiers.intersection(strong).isEmpty {
            return true
        }
        return KeyCodes.functionKeys.contains(keyCode)
    }

    public var displayString: String {
        return modifiers.displayString + KeyCodes.name(for: keyCode)
    }
}

/// Hardware key codes of the keys this application refers to by name.
public enum KeyCodes {
    public static let tab: UInt32 = 48
    public static let space: UInt32 = 49
    public static let escape: UInt32 = 53
    public static let returnKey: UInt32 = 36
    public static let delete: UInt32 = 51
    public static let f: UInt32 = 3
    public static let o: UInt32 = 31
    public static let p: UInt32 = 35
    public static let r: UInt32 = 15

    /// Key codes of the digit keys 1 to 9, in order.
    public static let digits: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    public static let functionKeys: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]

    private static let names: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 109: "F10",
        111: "F12", 115: "↖", 116: "⇞", 117: "⌦", 118: "F4", 119: "↘", 120: "F2", 121: "⇟",
        122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    /// A printable name for a key code. Letters are named after the US keyboard layout.
    public static func name(for keyCode: UInt32) -> String {
        if let name = names[keyCode] {
            return name
        }
        return "Key \(keyCode)"
    }
}

/// The actions that can be bound to a global keyboard shortcut.
public enum ShortcutAction: String, Codable, CaseIterable {
    case nextWindow
    case previousWindow
    case toggleFocusMode
    case togglePause
    case reorganize
    case toggleOrganizer
    case emergencyRestore

    public var title: String {
        switch self {
        case .nextWindow: return "Next window"
        case .previousWindow: return "Previous window"
        case .toggleFocusMode: return "Toggle Focus mode"
        case .togglePause: return "Pause organization"
        case .reorganize: return "Reorganize windows"
        case .toggleOrganizer: return "Toggle organizer visibility"
        case .emergencyRestore: return "Emergency bypass (restore windows and pause)"
        }
    }

    /// The default binding.
    ///
    /// The window-switching shortcuts are the ones proposed in the product specification.
    /// The remaining ones add Control to the proposed Option+Command combinations, because
    /// ⌥⌘F, ⌥⌘P, ⌥⌘R and ⌥⌘O are in common use (Find and Replace, Finder's path bar,
    /// Safari's reload-from-origin and others) and a global shortcut would take them
    /// away from every application.
    public var defaultCombo: KeyCombo {
        let hyper: KeyModifiers = [.control, .option, .command]
        switch self {
        case .nextWindow: return KeyCombo(keyCode: KeyCodes.tab, modifiers: [.option])
        case .previousWindow: return KeyCombo(keyCode: KeyCodes.tab, modifiers: [.option, .shift])
        case .toggleFocusMode: return KeyCombo(keyCode: KeyCodes.f, modifiers: hyper)
        case .togglePause: return KeyCombo(keyCode: KeyCodes.p, modifiers: hyper)
        case .reorganize: return KeyCombo(keyCode: KeyCodes.r, modifiers: hyper)
        case .toggleOrganizer: return KeyCombo(keyCode: KeyCodes.o, modifiers: hyper)
        case .emergencyRestore: return KeyCombo(keyCode: KeyCodes.escape, modifiers: hyper)
        }
    }

    /// The binding exactly as proposed in the product specification (nil where it proposes none).
    public var specificationCombo: KeyCombo? {
        let optionCommand: KeyModifiers = [.option, .command]
        switch self {
        case .nextWindow: return KeyCombo(keyCode: KeyCodes.tab, modifiers: [.option])
        case .previousWindow: return KeyCombo(keyCode: KeyCodes.tab, modifiers: [.option, .shift])
        case .toggleFocusMode: return KeyCombo(keyCode: KeyCodes.f, modifiers: optionCommand)
        case .togglePause: return KeyCombo(keyCode: KeyCodes.p, modifiers: optionCommand)
        case .reorganize: return KeyCombo(keyCode: KeyCodes.r, modifiers: optionCommand)
        case .toggleOrganizer: return KeyCombo(keyCode: KeyCodes.o, modifiers: optionCommand)
        case .emergencyRestore: return nil
        }
    }

    public static var defaultBindings: [String: KeyCombo] {
        var bindings = Dictionary<String, KeyCombo>()
        for action in ShortcutAction.allCases {
            bindings[action.rawValue] = action.defaultCombo
        }
        return bindings
    }

    public static var specificationBindings: [String: KeyCombo] {
        var bindings = Dictionary<String, KeyCombo>()
        for action in ShortcutAction.allCases {
            if let combo = action.specificationCombo {
                bindings[action.rawValue] = combo
            } else {
                bindings[action.rawValue] = action.defaultCombo
            }
        }
        return bindings
    }

    /// The modifiers used by the optional "activate window 1…9" shortcuts.
    public static let numberShortcutModifiers: KeyModifiers = [.control, .option]
}
