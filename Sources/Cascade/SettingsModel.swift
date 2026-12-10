import AppKit
import Combine
#if canImport(CascadeCore)
import CascadeCore
#endif

/// A running application offered in the exclusion list.
struct RunningApplicationInfo: Equatable {
    var bundleID: String
    var name: String
}

/// The state behind the settings window and the menu: the preferences themselves plus a
/// read-only picture of what the organizer is doing.
///
/// This is the only place where the interface and the window-management logic meet. Views
/// change `settings`; the application delegate forwards every change to the organizer.
final class SettingsModel: ObservableObject {
    /// The preferences. Every change is saved and passed on immediately.
    @Published var settings: AppSettings {
        didSet {
            if settings != oldValue {
                SettingsStorage.save(settings)
                if let callback = onSettingsChanged {
                    callback(settings)
                }
            }
        }
    }

    // What the organizer currently reports.
    @Published var status: OrganizerStatus
    @Published var windows: [OrganizerWindowSummary]
    @Published var displays: [DisplayDescriptor]
    @Published var shortcutProblems: [String: String]

    // Interface state.
    @Published var recordingAction: ShortcutAction?
    @Published var launchAtLogin: Bool
    @Published var launchAtLoginError: String?
    @Published var diagnosticsReport: String
    @Published var newExclusion: String

    /// Called after `settings` has changed.
    var onSettingsChanged: ((AppSettings) -> Void)?
    /// Commands the views can trigger; set by the application delegate.
    var onCommand: ((SettingsCommand) -> Void)?
    /// Called when shortcut recording starts and stops (global shortcuts are released meanwhile).
    var onRecordingChanged: ((Bool) -> Void)?

    @Published var recordingStrip: StripAction?
    var canStrip: ((StripAction,ScreenID)->Bool)?
    var stripTarget: ScreenID?
    private var keyMonitor: Any?

    init(settings: AppSettings) {
        self.settings = settings
        self.status = OrganizerStatus(isRunning: false,
                                      isPaused: false,
                                      isEnabled: settings.organizationEnabled,
                                      needsPermission: false,
                                      isOrganizerHidden: false,
                                      organizedCount: 0,
                                      problemCount: 0)
        self.windows = Array<OrganizerWindowSummary>()
        self.displays = Array<DisplayDescriptor>()
        self.shortcutProblems = Dictionary<String, String>()
        self.recordingAction = nil
        self.launchAtLogin = LoginItem.isEnabled
        self.launchAtLoginError = nil
        self.diagnosticsReport = ""
        self.newExclusion = ""
    }

    func send(_ command: SettingsCommand) {
        if let callback = onCommand {
            callback(command)
        }
    }

    // MARK: - General

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = LoginItem.setEnabled(enabled)
        launchAtLogin = LoginItem.isEnabled
    }

    func resetAllSettings() {
        cancelRecording()
        SettingsStorage.reset()
        settings = AppSettings()
    }

    // MARK: - Exclusions

    /// Applications that currently have a Dock icon, for the "exclude" menu.
    var runningApplications: [RunningApplicationInfo] {
        var result = Array<RunningApplicationInfo>()
        var seen = Set<String>()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty, !seen.contains(bundleID) else {
                continue
            }
            if bundleID == AppIdentity.bundleIdentifier || settings.isExcluded(bundleID: bundleID) {
                continue
            }
            seen.insert(bundleID)
            result.append(RunningApplicationInfo(bundleID: bundleID, name: app.localizedName ?? bundleID))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func addExclusion(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || settings.isExcluded(bundleID: trimmed) {
            return
        }
        var updated = settings
        updated.excludedBundleIDs.append(trimmed)
        settings = updated
    }

    func removeExclusion(_ bundleID: String) {
        var updated = settings
        updated.excludedBundleIDs.removeAll { $0.lowercased() == bundleID.lowercased() }
        settings = updated
    }

    // MARK: - Displays

    func displayOverride(for key: String) -> DisplayOverride {
        if let existing = settings.displayOverrides[key] {
            return existing
        }
        return DisplayOverride(isEnabled: true, usesCustomOrganizer: false, organizer: settings.organizer)
    }

    func setDisplayOverride(_ value: DisplayOverride, for key: String) {
        var updated = settings
        updated.displayOverrides[key] = value
        settings = updated
    }

    // MARK: - Keyboard shortcuts

    func shortcutText(for action: ShortcutAction) -> String {
        if recordingAction == action {
            return "Type shortcut…"
        }
        if let combo = settings.combo(for: action) {
            return combo.displayString
        }
        return "None"
    }

    /// Starts listening for the next key combination typed in the settings window.
    func beginRecording(_ action: ShortcutAction) {
        cancelRecording()
        recordingAction = action
        if let callback = onRecordingChanged {
            callback(true)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let model = self, model.recordingAction != nil else {
                return event
            }
            model.handleRecordedKey(keyCode: UInt32(event.keyCode), flags: event.modifierFlags)
            return nil
        }
    }

    func beginStripRecording(_ action: StripAction) {
        cancelRecording()
        recordingStrip = action
        onRecordingChanged?(true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            self?.handleRecordedKey(keyCode:UInt32(event.keyCode),flags:event.modifierFlags)
            return nil
        }
    }

    func clearStrip(_ action: StripAction) {
        cancelRecording()
        settings.clearedStripBindings.insert(action.rawValue)
    }

    func stripPreset(_ name: String) {
        var updated = settings
        updated.stripBindings = [:]
        updated.clearedStripBindings = []
        for action in StripAction.allCases {
            guard var combo = action.defaultBinding else { continue }
            if name == "Vim", let key = [UInt32(123):UInt32(4),124:37,125:38,126:40][combo.keyCode] {
                combo.keyCode = key
            }
            if ["Option","Command–Option"].contains(name), combo.modifiers.contains(.option) {
                var mods = combo.modifiers
                mods.remove(.control)
                if name == "Command–Option" { mods.insert(.command) }
                combo = KeyCombo(keyCode:combo.keyCode,modifiers:mods)
            }
            updated.stripBindings[action.rawValue] = combo
        }
        settings = updated
    }

    func cancelRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if recordingAction != nil || recordingStrip != nil {
            recordingStrip = nil
            recordingAction = nil
            if let callback = onRecordingChanged {
                callback(false)
            }
        }
    }

    func clearShortcut(_ action: ShortcutAction) {
        cancelRecording()
        var updated = settings
        updated.setCombo(nil, for: action)
        settings = updated
    }

    func useDefaultShortcuts() {
        cancelRecording()
        var updated = settings
        updated.shortcuts = ShortcutAction.defaultBindings
        settings = updated
    }

    /// Switches to the bindings exactly as proposed in the product specification.
    func useSpecificationShortcuts() {
        cancelRecording()
        var updated = settings
        updated.shortcuts = ShortcutAction.specificationBindings
        settings = updated
    }

    private func handleRecordedKey(keyCode: UInt32, flags: NSEvent.ModifierFlags) {
        let action = recordingAction
        let strip = recordingStrip
        guard action != nil || strip != nil else {
            return
        }
        let modifiers = KeyboardShortcutManager.modifiers(from: flags)
        if keyCode == KeyCodes.escape && modifiers.isEmpty {
            cancelRecording()
            return
        }
        if keyCode == KeyCodes.delete && modifiers.isEmpty {
            if let action { clearShortcut(action) }
            if let strip { clearStrip(strip) }
            return
        }
        let combo = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        if !combo.isUsableAsGlobalShortcut {
            // Keep listening: a plain key cannot be a global shortcut.
            NSSound.beep()
            return
        }
        var updated = settings
        let legacy = ShortcutAction.allCases.filter { $0 != action && updated.combo(for:$0) == combo }
        let conflicts = StripAction.allCases.filter { $0 != strip && updated.stripBinding($0) == combo }
        let number = updated.numberShortcutsEnabled && KeyCodes.digits.contains(keyCode) && modifiers == ShortcutAction.numberShortcutModifiers
        cancelRecording()
        if number || !legacy.isEmpty || !conflicts.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Shortcut already assigned"
            alert.informativeText = ([number ? "Number navigation" : ""] + legacy.map(\.title) + conflicts.map(\.rawValue)).filter { !$0.isEmpty }.joined(separator:", ")
            alert.addButton(withTitle:"Keep Existing")
            // Number keys represent one setting for the complete row.
            if number { alert.runModal(); return }
            alert.addButton(withTitle:"Replace Binding")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        for key in legacy { updated.setCombo(nil,for:key) }
        for key in conflicts { updated.clearedStripBindings.insert(key.rawValue) }
        if let action { updated.setCombo(combo,for:action) }
        if let strip {
            updated.clearedStripBindings.remove(strip.rawValue)
            updated.stripBindings[strip.rawValue] = combo
        }
        settings = updated
    }
}

/// Things the settings window and the menu can ask the application to do.
enum SettingsCommand {
    case strip(StripAction, ScreenID, Double?)
    case togglePause
    case pauseForMinutes(Int)
    case reorganize
    case restoreLayout
    case toggleOrganizer
    case requestPermission
    case openPermissionSettings
    case runDiagnostics(moveTest: Bool)
    case copyDiagnostics
    case revealLog
    case activateWindow(WinID)
    case moveWindow(WinID, Int)
    case showSettings
    case quit
}
