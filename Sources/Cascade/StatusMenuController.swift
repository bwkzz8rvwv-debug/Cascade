import AppKit
#if canImport(CascadeCore)
import CascadeCore
#endif

/// The menu-bar item: status at a glance, every window by name, and the main commands.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let model: SettingsModel
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()

    init(model: SettingsModel) {
        self.model = model
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Shows or hides the menu-bar icon according to the preferences.
    func setVisible(_ visible: Bool) {
        if visible {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.menu = menu
                statusItem = item
            }
            refreshIcon()
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    /// Updates the icon so that a paused or blocked organizer is visible at a glance.
    func refreshIcon() {
        guard let button = statusItem?.button else {
            return
        }
        let status = model.status
        var symbol = "rectangle.stack.fill"
        var tooltip = "\(AppIdentity.name) is organizing your windows"
        if status.needsPermission {
            symbol = "exclamationmark.triangle"
            tooltip = "\(AppIdentity.name) needs Accessibility access"
        } else if !status.isEnabled || status.isPaused {
            symbol = "rectangle.stack"
            tooltip = "\(AppIdentity.name) is paused"
        } else if status.problemCount > 0 {
            symbol = "rectangle.stack.badge.minus"
            tooltip = "\(AppIdentity.name): \(status.problemCount) window(s) could not be organized"
        }
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: AppIdentity.name) {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.image = nil
            button.title = "▤"
        }
        button.toolTip = tooltip
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // Local copies, so that the menu items' closures do not have to capture `self`.
        let settingsModel = self.model
        let status = settingsModel.status

        // Status line.
        var headline = "Organizing \(status.organizedCount) window(s)"
        if status.needsPermission {
            headline = "Accessibility access is needed"
        } else if !status.isEnabled {
            headline = "Organization is turned off"
        } else if status.isPaused {
            headline = "Paused"
        }
        let header = NSMenuItem(title: headline, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        if status.problemCount > 0 {
            let problems = NSMenuItem(title: "\(status.problemCount) window(s) could not be organized — see Settings › Diagnostics", action: nil, keyEquivalent: "")
            problems.isEnabled = false
            menu.addItem(problems)
        }
        if status.needsPermission {
            menu.addItem(ActionMenuItem(title: "Grant Accessibility Access…") {
                settingsModel.send(.requestPermission)
            })
        }
        menu.addItem(NSMenuItem.separator())

        for display in settingsModel.displays {
            let mode = settingsModel.settings.mode(display.key)
            let root = NSMenuItem(title:"\(display.name) — \(mode.rawValue)",action:nil,keyEquivalent:"")
            let choices = NSMenu()
            choices.autoenablesItems = false
            for choice in [nil as LayoutMode?, .edge, .strip] {
                let item = ActionMenuItem(title:choice?.rawValue ?? "Use Global Layout") {
                    var override = settingsModel.displayOverride(for:display.key)
                    override.layoutMode = choice
                    settingsModel.setDisplayOverride(override,for:display.key)
                }
                item.state = settingsModel.settings.displayOverrides[display.key]?.layoutMode == choice ? .on : .off
                choices.addItem(item)
            }
            if mode == .strip && settingsModel.settings.isDisplayEnabled(display.key) {
                choices.addItem(.separator())
                for (label,width) in zip(["¼","⅓","½","⅔","¾","Full"],[0.25,1.0/3,0.5,2.0/3,0.75,1]) {
                    choices.addItem(ActionMenuItem(title:"Width: "+label) { settingsModel.send(.strip(.center,display.id,width)) })
                }
                for action in StripAction.allCases {
                    let command = ActionMenuItem(title:action.rawValue) { settingsModel.send(.strip(action,display.id,nil)) }
                    command.isEnabled = settingsModel.canStrip?(action,display.id) ?? false
                    choices.addItem(command)
                }
            }
            root.submenu = choices
            menu.addItem(root)
        }
        // Windows, grouped by display.
        let organized = settingsModel.windows.filter { $0.role != .unassigned }
        var displayOrder = Array<ScreenID>()
        for window in organized where !displayOrder.contains(window.displayID) {
            displayOrder.append(window.displayID)
        }
        for displayID in displayOrder {
            if displayOrder.count > 1 {
                var name = "Display \(displayID)"
                for display in settingsModel.displays where display.id == displayID {
                    name = display.name
                }
                let title = NSMenuItem(title: name, action: nil, keyEquivalent: "")
                title.isEnabled = false
                menu.addItem(title)
            }
            for window in organized where window.displayID == displayID {
                let identifier = window.id
                var label = StatusMenuController.shortened(window.displayName)
                if let position = window.stackPosition {
                    label = "\(position).  \(label)"
                }
                let item = ActionMenuItem(title: label) {
                    settingsModel.send(.activateWindow(identifier))
                }
                item.state = window.role == .primary ? .on : .off
                if let app = NSRunningApplication(processIdentifier: window.pid), let icon = app.icon {
                    let small = icon.copy() as? NSImage ?? icon
                    small.size = NSSize(width: 16, height: 16)
                    item.image = small
                }
                menu.addItem(item)
            }
        }
        if organized.isEmpty {
            let none = NSMenuItem(title: "No organized windows", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        menu.addItem(NSMenuItem.separator())

        // Commands.
        if settingsModel.stripTarget == nil {
        let focusItem = ActionMenuItem(title: "Focus Mode") {
            settingsModel.settings.focusModeEnabled.toggle()
        }
        focusItem.state = settingsModel.settings.focusModeEnabled ? .on : .off
        menu.addItem(focusItem)

        let organizerItem = ActionMenuItem(title: status.isOrganizerHidden ? "Show Organizer" : "Hide Organizer") {
            settingsModel.send(.toggleOrganizer)
        }
        menu.addItem(organizerItem)

        let positionItem = NSMenuItem(title: "Organizer Position", action: nil, keyEquivalent: "")
        let positionMenu = NSMenu()
        positionMenu.autoenablesItems = false
        for edge in OrganizerEdge.allCases {
            let item = ActionMenuItem(title: edge.displayName) {
                settingsModel.settings.organizer.edge = edge
            }
            item.state = settingsModel.settings.organizer.edge == edge ? .on : .off
            positionMenu.addItem(item)
        }
        positionItem.submenu = positionMenu
        menu.addItem(positionItem)
        }

        menu.addItem(ActionMenuItem(title: "Reorganize Windows") {
            settingsModel.send(.reorganize)
        })
        menu.addItem(NSMenuItem.separator())

        menu.addItem(ActionMenuItem(title: status.isPaused ? "Resume Organization" : "Pause Organization") {
            settingsModel.send(.togglePause)
        })
        if !status.isPaused {
            menu.addItem(ActionMenuItem(title: "Pause for 15 Minutes") {
                settingsModel.send(.pauseForMinutes(15))
            })
        }
        menu.addItem(ActionMenuItem(title: "Restore Original Layout and Pause") {
            settingsModel.send(.restoreLayout)
        })
        menu.addItem(NSMenuItem.separator())

        menu.addItem(ActionMenuItem(title: "Settings…", keyEquivalent: ",") {
            settingsModel.send(.showSettings)
        })
        menu.addItem(ActionMenuItem(title: "Quit \(AppIdentity.name)", keyEquivalent: "q") {
            settingsModel.send(.quit)
        })
    }

    private static func shortened(_ text: String) -> String {
        let limit = 60
        if text.count <= limit {
            return text
        }
        return String(text.prefix(limit - 1)) + "…"
    }
}
