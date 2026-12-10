# Cascade

A native macOS window manager that keeps one window in front of you and every other
window one click away. The active window fills the screen; all other windows sit behind
it, each showing one edge. Click an edge and that window comes forward, and the one you
were using takes its place among the edges.

```
┌─┬─┬──────────────────────────────────────────┐
│ │ │                                          │
│ │ │                                          │
│A│B│            active window                 │
│ │ │                                          │
│ │ │                                          │
└─┴─┴──────────────────────────────────────────┘
 ▲ ▲
 │ └─ the window you used before this one
 └─── the one before that
```

The edges are the real windows, not pictures of them. Nothing is minimized, hidden or
replaced by thumbnails; the windows are only moved, and they get their own size and
position back when Cascade quits.

"Cascade" is a working name. It is one variable in `build.sh`.


## Build and install

You need a Mac with macOS 13 or later and either Xcode or the Xcode Command Line Tools
(`xcode-select --install`). Nothing else: no Xcode project, no package manager.

```sh
cd Cascade
bash build.sh --install
```

This compiles a universal app (Apple silicon and Intel), signs it for use on this Mac,
copies it to `/Applications`, starts it, and leaves two installers in `dist/`:

| File | What it is |
|---|---|
| `dist/Cascade-0.1.3.dmg` | Disk image: open it and drag Cascade to Applications |
| `dist/Cascade-0.1.3.pkg` | Installer package: double-click to install into `/Applications` |

Use `bash build.sh --pkg-only` for a standalone installer with Accessibility setup instructions. Without `--install` the script only builds. `bash build.sh --help` lists the options.
The same build can run on a GitHub-hosted Mac: `.github/workflows/build.yml` is included
for that, but has not been exercised yet.

**If the build stops with compiler errors**, send back `build/compile-arm64.log`
(or `compile-x86_64.log`). See "What has and has not been verified" below for why that
can happen.


## First start

1. macOS asks for **Accessibility access**. Open System Settings › Privacy & Security ›
   Accessibility and switch Cascade on. This is the only permission it needs; without it
   no application can move another application's windows.
2. Cascade explains what it is about to do and offers **Arrange My Windows** or
   **Start Paused**.
3. Your windows are arranged. Cascade lives in the menu bar (stacked-rectangles icon).

If nothing happens after you grant access, quit Cascade and open it again.


## Using it

- **Click an exposed edge** to switch windows. The selected window and its neighbours slide into place over about 120 ms. Unfocused managed windows have a thin border tinted from the app’s icon. The window with keyboard focus has no tinted border. Settings › Organizer lets you choose Instant or switch off the borders. macOS Reduce Motion also makes switches instant.
- The menu-bar icon lists every window by name, and has Pause, Focus Mode, the organizer
  position (left, right, top, bottom), and Settings.
- Keyboard shortcuts (all changeable in Settings › Shortcuts):

| Action | Shortcut |
|---|---|
| Next window | ⌥⇥ |
| Previous window | ⌥⇧⇥ |
| Toggle Focus mode | ⌃⌥⌘F |
| Pause organization | ⌃⌥⌘P |
| Reorganize windows | ⌃⌥⌘R |
| Show or hide the organizer | ⌃⌥⌘O |
| **Emergency bypass**: restore every window and pause | ⌃⌥⌘⎋ |

The last four window-management shortcuts differ from the specification, which proposed
⌥⌘F, ⌥⌘P, ⌥⌘R and ⌥⌘O. Those combinations are already in everyday use (Find and Replace,
Finder's path bar, Safari's reload-from-origin), and a global shortcut takes a key away
from every application. Settings › Shortcuts has a button that switches to the
specification's bindings if you prefer them.


## If something goes wrong

- **⌃⌥⌘⎋** puts every window back where it was and pauses Cascade. So does
  "Restore Original Layout and Pause" in the menu.
- **Quitting** Cascade (menu, `kill`, or logging out) also puts every window back.
- **Settings › Diagnostics › Run With Move Test** produces a report of what macOS lets
  Cascade see and do with each window. If something misbehaves, that report and the log
  (`~/Library/Logs/Cascade/Cascade.log`, "Show Log File" in the same tab) are what is
  needed to fix it.
- **Cascade keeps asking for Accessibility access although it is switched on.** This
  happens after every rebuild of an ad-hoc-signed copy: macOS ties the permission to the
  exact build. Remove Cascade from the Accessibility list and add it again, or run
  `tccutil reset Accessibility com.example.Cascade` and grant access once more. Signing
  with a real certificate (below) makes the permission survive rebuilds.
- **Stage Manager** rearranges windows itself and fights with Cascade. Turn it off in
  System Settings › Desktop & Dock.


## What has and has not been verified

This matters, so plainly:

**Verified.** All window-management logic (which window is primary, where every window
goes, what stays exposed, how switching, ordering, small windows, multiple displays,
user drags, failures and restoration are handled) lives in `Sources/CascadeCore`, which
has no dependency on macOS. It was compiled with Swift 6.1 and is covered by 78 unit
tests that run it against a simulated window server, including a stress test of random
user sessions that checks after every step that each inactive window's edge is really
clickable, that the organizer comes to rest, and that every window can be put back. The
stress test was run with 1,200 sessions (300,000 simulated actions); `swift test` runs a
30-session version, and `CASCADE_STRESS_SESSIONS=600 swift test` repeats the long one.

**Type-checked only.** The macOS layer (`Sources/Cascade`: Accessibility calls, window
discovery, displays, shortcuts, menu, settings window) was written without access to a
Mac. It was type-checked on Linux against hand-written stand-ins for the Apple
frameworks (`Tools/linux-typecheck`), which catches mistakes in the code itself but
cannot catch a wrong assumption about an Apple API.

**Not done at all.** The application has never been compiled with Apple's compiler and
SDK, and it has never run against real windows. The first build on your Mac is that
first compile, and the first launch is the feasibility test the specification asks for
in Phase 1. Run the diagnostics with the move test before judging anything else.


## Settings

General, Organizer (position, edge size, spacing, maximum size, window order), Focus
mode, Windows (small windows, which kinds of windows are organized, excluded
applications), Shortcuts, Displays (per-display on/off and organizer settings) and
Diagnostics. Every setting takes effect immediately.

Two defaults worth knowing:

- **Window order: most recent first.** The window you just left sits next to the active
  one. This is the stacking order macOS keeps by itself, so switching never needs
  windows to be re-stacked. The other two orders (most recent last, manual) work, but
  macOS has no way to place another application's window at a chosen depth, so they are
  produced by raising windows one after another, which can flicker for an instant.
- **Small windows keep their size.** A window narrower than 720 pt or lower than 520 pt
  (Calculator, a small Terminal) comes forward at its own size instead of being
  stretched. Both the threshold and the behaviour are in Settings › Windows.


## Distributing it to other Macs

The default build is signed ad hoc, which is fine on the Mac that built it. A copy that
is downloaded or AirDropped to another Mac is blocked by Gatekeeper until its user
allows it in System Settings › Privacy & Security ("Open Anyway").

For an installer that opens without that step you need an Apple Developer ID:

```sh
BUNDLE_ID="com.yourcompany.cascade" \
SIGN_IDENTITY="Developer ID Application: Your Company (TEAMID)" \
INSTALLER_IDENTITY="Developer ID Installer: Your Company (TEAMID)" \
NOTARY_PROFILE="your-notarytool-profile" \
bash build.sh
```

Set `BUNDLE_ID` before you distribute anything: preferences and the Accessibility
permission are tied to it. An application that controls other applications' windows
cannot be sandboxed, so it cannot go on the Mac App Store.


## Project layout

```
Sources/CascadeCore/     window-management logic, no macOS dependency
  WindowArrangementEngine.swift   organizer geometry for all four edges
  OrganizerController.swift       the coordinator: events in, window frames out
  WindowStateManager.swift        per-window record: original, user and current geometry
  ZOrderPlanner.swift             minimal raise sequences for non-natural orders
  Settings.swift, KeyCombo.swift, WindowModel.swift, Geometry.swift, CascadeLog.swift
Sources/Cascade/         the macOS application
  WindowDiscoveryService.swift    event-driven discovery (workspace + Accessibility observers)
  AccessibilityWindowDriver.swift moves, resizes, reads back; implements the driver protocol
  WindowFocusController.swift     activating individual windows
  DisplayManager.swift, AccessibilityPermissionManager.swift, KeyboardShortcutManager.swift
  AppDelegate.swift, StatusMenuController.swift, Settings*.swift, DiagnosticsService.swift
Tests/CascadeCoreTests/  unit and stress tests with a simulated desktop
Tools/linux-typecheck/   API stand-ins used to type-check the macOS layer without a Mac
docs/                    macOS constraints and specification coverage
build.sh                 builds the app, the .dmg and the .pkg
Package.swift            for `swift test` and for opening the project in Xcode
```

`docs/MACOS-CONSTRAINTS.md` describes what macOS does and does not allow and how each
limit is handled. `docs/SPEC-COVERAGE.md` goes through the specification point by point.
