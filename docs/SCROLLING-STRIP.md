# Scrolling Strip preview, 0.2.0

Choose **Settings → Scrolling Strip → Global layout** or select a layout for a single monitor under **Displays**. Existing preferences default to Edge Organizer. Open three ordinary windows on a Strip display, hold Option, and scroll sideways. Releasing the gesture selects a column. A mouse wheel uses Option and the wheel. Accessibility permission is required to move windows. The Diagnostics pane reports whether the scroll event tap is active.

The viewport midpoint is the landing anchor. The estimate uses recent movement, projects up to half a viewport in either direction, and picks the closest column center, favoring the earlier column for an exact tie. System scroll momentum is discarded for a captured gesture. The default half-width fits two columns and their inner gap. Each display's menu offers width, stack, tab, grid, float, transfer and navigation commands. Use Settings → Shortcuts to change bindings. Option-Tab cycles individual windows.

**Emergency Restore** uses the saved user frames and pauses management. Ordinary pause leaves windows where they are. The mini-map is optional. Session resume defaults off and matches window ID, process, application, process launch date and title. Renamed or ambiguous windows can start fresh.

## Verification

| Check | Result |
| --- | --- |
| Baseline | 79 existing XCTest cases passed before modifications. |
| Updated suite | 85 XCTest cases passed on an arm64 Mac running macOS 27.3. |
| Strip layout simulation | Insertion beside focus, independent widths, full-row clamping, stable order, landing, tabs, floating and grid restoration passed. |
| Mixed displays and recovery simulation | Moving a strip left the Edge display stationary. Emergency Restore recovered the simulated frames and stayed paused past the timer. Parking chose an open edge in the tested side-by-side layout. |
| Simulated input at 5, 15 and 30 windows | Multiple deltas coalesced into one pass. Hold, reversal, focus selection between windows of one application, and avoiding resize requests on pure motion passed. |
| Packaging | Existing build script targets macOS 13 and produces arm64 and x86_64 slices. This preview uses ad hoc app signing and an unsigned installer. |
| Physical input and displays | Finger tracking, immediate typing into the landing app, exact accepted parking frames, display unplugging, Spaces, mixed scaling, and Magic Mouse behavior require hands-on verification. |
| Optional gestures and performance | Global delivery of three- and four-finger gestures depends on macOS and its gesture settings. Physical gesture recognition, input-to-display latency, idle CPU, and non-US keyboard labels have not been verified. |

The parked frames use logical display ownership and try an alternative edge when the default would place a window across a neighboring display. Some applications or screen arrangements may prevent the requested frame. Window enumeration across Spaces and session recovery are best effort. This preview does not identify native tab groups when an application exposes insufficient identity information.
