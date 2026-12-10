import AppKit
import Carbon
#if canImport(CascadeCore)
import CascadeCore
#endif

// Carbon delivers hot-key events to a plain C function.
private func cascadeHotKeyHandler(_ call: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event = event else {
        return KeyboardShortcutManager.eventNotHandled
    }
    var identifier = EventHotKeyID(signature: 0, id: 0)
    let status = GetEventParameter(event,
                                   KeyboardShortcutManager.directObjectParameter,
                                   KeyboardShortcutManager.hotKeyIDType,
                                   nil,
                                   MemoryLayout<EventHotKeyID>.size,
                                   nil,
                                   &identifier)
    if status != 0 {
        return status
    }
    if identifier.signature != KeyboardShortcutManager.signature {
        return KeyboardShortcutManager.eventNotHandled
    }
    if let manager = KeyboardShortcutManager.current {
        manager.hotKeyPressed(identifier.id)
    }
    return 0
}

/// Registers the global keyboard shortcuts.
///
/// Uses the Carbon hot-key API, which is still the supported way to receive a key
/// combination system-wide without asking for Input Monitoring permission.
final class KeyboardShortcutManager {
    // Carbon constants, written out so that this file does not depend on how the
    // toolchain imports the corresponding C enumerations.
    static let signature: OSType = 0x43534344                 // 'CSCD'
    static let keyboardEventClass: OSType = 0x6B657962        // kEventClassKeyboard, 'keyb'
    static let hotKeyPressedKind: UInt32 = 5                  // kEventHotKeyPressed
    static let directObjectParameter: EventParamName = 0x2D2D2D2D   // kEventParamDirectObject, '----'
    static let hotKeyIDType: EventParamType = 0x686B6964      // typeEventHotKeyID, 'hkid'
    static let eventNotHandled: OSStatus = -9874              // eventNotHandledErr
    static let hotKeyExists: OSStatus = -9878                 // eventHotKeyExistsErr
    private static let carbonCommand: UInt32 = 0x0100         // cmdKey
    private static let carbonShift: UInt32 = 0x0200           // shiftKey
    private static let carbonOption: UInt32 = 0x0800          // optionKey
    private static let carbonControl: UInt32 = 0x1000         // controlKey

    /// The running instance, for the C callback above.
    static weak var current: KeyboardShortcutManager?

    /// Called on the main thread when a shortcut is pressed.
    var onAction: ((ShortcutAction) -> Void)?
    /// Called for the optional "activate window 1…9" shortcuts.
    var onNumber: ((Int) -> Void)?
    /// Shortcuts that could not be registered, keyed by action name, with the reason.
    private(set) var problems = Dictionary<String, String>()

    var onStrip: ((StripAction)->Void)?
    private var stripActions = [UInt32:StripAction]()
    private var stripContext = false
    func setStripContext(_ active: Bool) {
        guard active != stripContext else { return }
        stripContext = active
        if let settings = lastSettings { apply(settings) }
    }
    private var handler: EventHandlerRef?
    private var registered = Array<EventHotKeyRef>()
    private var actions = Dictionary<UInt32, ShortcutAction>()
    private var numbers = Dictionary<UInt32, Int>()
    private var nextIdentifier: UInt32 = 1
    private var lastSettings: AppSettings?
    private var isSuspended = false

    init() {
        KeyboardShortcutManager.current = self
    }

    /// Registers the shortcuts of the given settings, replacing all earlier ones.
    func apply(_ settings: AppSettings) {
        lastSettings = settings
        if isSuspended {
            return
        }
        unregisterAll()
        stripActions.removeAll()
        installHandlerIfNeeded()
        var used = Set<KeyCombo>()
        for action in ShortcutAction.allCases {
            if stripContext && [.toggleOrganizer,.toggleFocusMode].contains(action) { continue }
            guard let combo = settings.combo(for: action) else {
                continue
            }
            if !combo.isUsableAsGlobalShortcut {
                problems[action.rawValue] = "needs ⌘, ⌥ or ⌃"
                continue
            }
            if used.contains(combo) {
                problems[action.rawValue] = "used twice"
                continue
            }
            used.insert(combo)
            let identifier = nextIdentifier
            nextIdentifier += 1
            if let message = register(combo, identifier: identifier) {
                problems[action.rawValue] = message
            } else {
                actions[identifier] = action
            }
        }
        if settings.numberShortcutsEnabled {
            for (index, keyCode) in KeyCodes.digits.enumerated() {
                let combo = KeyCombo(keyCode: keyCode, modifiers: ShortcutAction.numberShortcutModifiers)
                if used.contains(combo) {
                    problems["Column \(index+1)"] = "Shortcut already assigned"
                    continue
                }
                let identifier = nextIdentifier
                nextIdentifier += 1
                used.insert(combo)
                if let error = register(combo, identifier: identifier) { problems["Number \(index+1)"] = error } else {
                    numbers[identifier] = index + 1
                }
            }
        }
        if stripContext {
            for action in StripAction.allCases {
                guard let combo = settings.stripBinding(action) else { continue }
                if used.contains(combo) { problems[action.rawValue] = "Shortcut already assigned"; continue }
                let identifier = nextIdentifier
                nextIdentifier += 1
                used.insert(combo)
                if let error = register(combo,identifier:identifier) { problems[action.rawValue] = error }
                else { stripActions[identifier] = action }
            }
        }
    }

    /// Releases every shortcut (while the user is recording a new one, and at exit).
    func suspend() {
        isSuspended = true
        unregisterAll()
    }

    func resume() {
        isSuspended = false
        if let settings = lastSettings {
            apply(settings)
        }
    }

    fileprivate func hotKeyPressed(_ identifier: UInt32) {
        if let action = stripActions[identifier] { onStrip?(action); return }
        if let action = actions[identifier] {
            if let callback = onAction {
                callback(action)
            }
        } else if let number = numbers[identifier] {
            if let callback = onNumber {
                callback(number)
            }
        }
    }

    // MARK: - Private

    private func installHandlerIfNeeded() {
        if handler != nil {
            return
        }
        let types = [EventTypeSpec(eventClass: KeyboardShortcutManager.keyboardEventClass, eventKind: KeyboardShortcutManager.hotKeyPressedKind)]
        var reference: EventHandlerRef?
        let status = InstallEventHandler(GetEventDispatcherTarget(), cascadeHotKeyHandler, 1, types, nil, &reference)
        if status == 0 {
            handler = reference
        } else {
            CascadeLog.error("Could not install the keyboard shortcut handler (status \(status))")
        }
    }

    /// Returns nil on success, otherwise a short explanation.
    private func register(_ combo: KeyCombo, identifier: UInt32) -> String? {
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: KeyboardShortcutManager.signature, id: identifier)
        let status = RegisterEventHotKey(combo.keyCode,
                                         KeyboardShortcutManager.carbonModifiers(combo.modifiers),
                                         hotKeyID,
                                         GetEventDispatcherTarget(),
                                         0,
                                         &reference)
        if status == 0, let created = reference {
            registered.append(created)
            return nil
        }
        if status == KeyboardShortcutManager.hotKeyExists {
            return "already used by another application"
        }
        CascadeLog.warning("Could not register \(combo.displayString) (status \(status))")
        return "could not be registered (status \(status))"
    }

    private func unregisterAll() {
        for reference in registered {
            _ = UnregisterEventHotKey(reference)
        }
        registered.removeAll()
        actions.removeAll()
        numbers.removeAll()
        problems.removeAll()
    }

    private static func carbonModifiers(_ modifiers: KeyModifiers) -> UInt32 {
        var mask: UInt32 = 0
        if modifiers.contains(.command) { mask |= carbonCommand }
        if modifiers.contains(.shift) { mask |= carbonShift }
        if modifiers.contains(.option) { mask |= carbonOption }
        if modifiers.contains(.control) { mask |= carbonControl }
        return mask
    }

    /// Translates the modifier flags of a key event into the application's own representation.
    static func modifiers(from flags: NSEvent.ModifierFlags) -> KeyModifiers {
        var result = KeyModifiers()
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.shift) { result.insert(.shift) }
        return result
    }
}
