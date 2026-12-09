# Specification coverage

Where each part of the product specification stands. Three levels of evidence are used:

- **Simulated**: implemented in `CascadeCore` and exercised by the unit and stress tests
  against a simulated window server.
- **Type-checked**: implemented in the macOS layer and type-checked against stand-ins for
  the Apple frameworks. Not yet compiled with Apple's SDK and not yet run.
- **Not done**: with the reason.

Nothing in this table has been observed on a real Mac yet. "Simulated" means the decision
logic is proven; whether macOS carries out each request the way the simulation assumes is
exactly what the first run has to show.

## Core interaction (sections 2 to 4)

| Requirement | Status | Notes |
|---|---|---|
| Active window fills the space next to the organizer; no native full screen, no new Space, menu bar untouched, same window, margins | Simulated + type-checked | Only the window's frame is set, inside the display's usable area. |
| Organizer made of the real windows, one exposed edge each, consistent spacing | Simulated | The stress test hit-tests the middle of every exposed edge after every step. |
| Selecting an edge promotes that window and moves the previous one into the organizer, with an optional short slide | Simulated | A switch between two already-expanded windows is two moves and no resize. |
| Positioning engine computes real coordinates; mirrored for right, equivalent for top and bottom | Simulated | One algorithm in edge-relative coordinates serves all four positions. |
| Order preserved on switch; new windows inserted; closed windows removed; positions recalculated | Simulated | |
| Ordering preferences: most recent first / last / manual | Simulated | "First" means next to the active window. The other two need windows to be raised (see constraints, section 4). |
| Drag-and-drop reordering "where technically feasible" | Simulated | Manual order only, and only where the exposed edge contains part of the title bar to drag by. Settings also has Closer/Further buttons. |
| Different window sizes; inactive windows not resized, not minimized, not stranded | Simulated | An inactive window is only resized if it would otherwise leave its display. |
| Small and fixed-size windows keep their dimensions | Simulated | Threshold 720 × 520 pt by default; optional "expand like other windows". |
| Per-window state record (original and current geometry, previous role, position, application, title, identifier) | Simulated | `ManagedWindow`. |
| Restore original geometry; user changes distinguished from automatic ones; original never overwritten by automatic sizes | Simulated | Restore returns each window to the last geometry its *user* chose. Also kept on disk so it survives a crash. |

## Organizer and Focus mode (sections 5 and 6)

| Requirement | Status | Notes |
|---|---|---|
| Left, right, top, bottom | Simulated | |
| Width/height, edge size, spacing, margins, maximum visible windows | Simulated | By default the organizer is only as wide as its edges, as in the reference image; the width setting is the maximum. "Always reserve the full size" gives a fixed strip. |
| "Offset between successive windows" | Simulated | Interpreted as a stagger across the stack (off by default). The distance *along* the stack is edge size plus spacing. Say so if another meaning was intended. |
| More windows than fit | Simulated | Spacing is given up first, then edges narrow; beyond the visible maximum the oldest become 6 pt slivers. All stay clickable and are listed in the menu. |
| Organizer shows real windows, no card interface | By design | |
| Focus mode on/off; pause organization entirely | Simulated | Off: the selected window returns to its own geometry, only inactive windows are organized. |
| Full-display overlay mode | Not done | The specification excludes it from the initial release. |

## Discovery and exclusions (sections 7 and 8)

| Requirement | Status | Notes |
|---|---|---|
| Every window of every eligible application, individually | Type-checked | Applications with a Dock icon. Menu-bar-only applications are not followed. |
| New, closed, minimized, restored windows; quit and relaunch; user moves | Type-checked | Workspace notifications plus one Accessibility observer per application. No polling. |
| Exclude applications, dialogs, utility windows, popovers, protected windows | Simulated (rules) + type-checked | Unmanaged windows are never moved. |
| Leave unmanageable windows untouched and say so | Simulated | Shown in the menu-bar icon, the menu, Settings › Diagnostics and the report. |

## Shortcuts and interaction (section 9)

| Requirement | Status | Notes |
|---|---|---|
| Global, customizable shortcuts | Type-checked | Carbon hot keys; recorder in Settings. |
| Default bindings | **Deviation** | ⌥⇥ and ⌥⇧⇥ as proposed. The four ⌥⌘ combinations are bound with an added ⌃ because ⌥⌘F/P/R/O are common application shortcuts and the specification also asks not to conflict with those. One button switches to the proposed bindings. |
| Click edge to activate | Native behaviour | Nothing to implement: it is a click on a real window. |
| Keyboard navigation | Simulated | Next / Previous, and optional ⌃⌥1…9 for "the window at position n". |
| Emergency bypass; temporary suspension | Simulated | ⌃⌥⌘⎋ restores and pauses. Pause, and "Pause for 15 Minutes". |

## Displays (section 10)

| Requirement | Status | Notes |
|---|---|---|
| Independent organizer and workspace per display; per-display position and size; enable/disable per display | Simulated | Settings are stored per display (vendor, model, serial) and reused on reconnect. |
| Disconnect, reconnect, resolution change | Simulated (disconnect) + type-checked | |
| Never move windows between Spaces | By design | Cascade has no means to and never tries. |

## Settings (section 11)

All six categories exist. Mapping of the items that are not one-to-one:

| Specification item | Where it is |
|---|---|
| Restore previous layout | General › "Restore Previous Layout", menu, ⌃⌥⌘⎋ |
| Animation preferences | Organizer › Transitions. Subtle or Instant, with Reduce Motion support. |
| Restore original dimensions (Focus) | Focus Mode › "Give windows their own size back when they leave that space" |
| Preserve original dimensions (Window behaviour) | General › "Give windows their own size and position back when quitting"; small windows keep their size (Windows) |
| Handle minimized windows | Fixed behaviour, described in Settings › Windows: left alone, rejoin on return |
| Activate window (shortcut) | Shortcuts › "⌃⌥1 … ⌃⌥9 activate the window at that position" |

## Architecture (section 12)

Swift throughout; SwiftUI for settings; AppKit for lifecycle; Accessibility for window
control; Core Graphics for the window list and displays.

| Suggested component | Implementation |
|---|---|
| WindowDiscoveryService | `Sources/Cascade/WindowDiscoveryService.swift` |
| WindowStateManager | `Sources/CascadeCore/WindowStateManager.swift` |
| WindowArrangementEngine | `Sources/CascadeCore/WindowArrangementEngine.swift` |
| WindowFocusController | `Sources/Cascade/WindowFocusController.swift` |
| OrganizerController | `Sources/CascadeCore/OrganizerController.swift` |
| AccessibilityPermissionManager | `Sources/Cascade/AccessibilityPermissionManager.swift` |
| DisplayManager | `Sources/Cascade/DisplayManager.swift` |
| KeyboardShortcutManager | `Sources/Cascade/KeyboardShortcutManager.swift` |
| ApplicationExclusionManager | `Sources/CascadeCore/WindowModel.swift` |

The window-management logic does not import AppKit or SwiftUI; it reaches the system only
through the `WindowSystemDriver` protocol.

## Constraints, performance, roadmap (sections 13 to 15)

| Requirement | Status | Notes |
|---|---|---|
| Investigate macOS limits, document workarounds and alternatives | Done on paper | `docs/MACOS-CONSTRAINTS.md`. Not yet confirmed by experiment. |
| Never claim success when macOS rejected an operation | Simulated | Every request is read back; failures are counted, shown and logged. |
| Event driven, no unnecessary movement, no resize loops, no fights with the user | Simulated | The stress test asserts that the organizer comes to rest after every action. |
| Low CPU and memory | Not measured | |
| Phase 1: prove on real windows before going further | **Not done** | No Mac was available. All five phases were written in one go, which is not the order the specification asks for. Settings › Diagnostics › Run With Move Test is the Phase 1 check; run it first. |

## Acceptance criteria (section 16)

| # | Criterion | In simulation | On a Mac |
|---|---|---|---|
| 1 | Discover multiple real windows | n/a | untested |
| 2 | Organize inactive windows automatically | pass | untested |
| 3 | Keep real windows behind the primary | pass | untested |
| 4 | Expose selectable portions | pass | untested |
| 5 | Select through exposed edges | pass | untested |
| 6 | Promote the selected window | pass | untested |
| 7 | Move the previous window into the organizer | pass | untested |
| 8 | Expand without native full screen | pass | untested |
| 9 | Preserve small and custom-sized windows | pass | untested |
| 10 | Several windows of one application | pass | untested |
| 11 | All four organizer positions | pass | untested |
| 12 | Predictable ordering | pass | untested |
| 13 | Focus mode on and off | pass | untested |
| 14 | Recover when applications or displays change | pass | untested |
| 15 | Do not disrupt native macOS behaviour | n/a | untested |
