# What macOS allows, and how Cascade deals with it

The specification (section 13) asks for the limits of controlling other applications'
windows to be investigated before the product is built, for workarounds to be
documented, and for hard limits to come with the closest reliable alternative. This is
that document.

One caveat up front: these findings come from how the macOS APIs are documented and
known to behave, not from experiments on a Mac, because none was available while this
was written. Points that should be confirmed on a real machine are marked **confirm on
device**. Settings › Diagnostics › Run With Move Test checks the most important ones.


## 1. Permission

| | |
|---|---|
| **Limit** | Moving, resizing or raising another application's window is only possible through the Accessibility API, and only after the user has allowed the application under Privacy & Security › Accessibility. There is no notification when access is granted or withdrawn. |
| **Handling** | Cascade asks once, explains where the switch is, and re-reads the permission on a slow timer (2 s while waiting, 15 s afterwards). While access is missing no window is touched and the menu says why. |
| **Consequences** | The application cannot be sandboxed and therefore cannot be distributed through the Mac App Store. With an ad-hoc signature the permission is tied to the exact build and has to be granted again after every rebuild; a Developer ID or development certificate avoids that. |


## 2. Reading and changing window geometry

| | |
|---|---|
| **Limit** | Position and size are attributes the *owning application* applies. It may refuse (fixed-size windows), clamp (minimum and maximum sizes), round (Terminal resizes in character cells) or apply the change a moment later. Some applications only honour a move on the second attempt after a resize. Applications in "enhanced user interface" mode (switched on by some assistive tools) animate every change. |
| **Handling** | Every request is followed by reading the frame back; the organizer works with what the window actually did. Size is set, then position, then size again. A move that did not take is retried once. If the frame read back still shows the old position, the window is given 0.3 s before that counts against it, because some applications carry out a move a moment after acknowledging it; the same request is not repeated in the meantime. Enhanced-interface mode is switched off for the duration of a request and restored afterwards. A window that answers a size request with another size is not asked again, and is shifted so that its exposed edge still sits where the layout wants it (this matters for right and bottom organizers, because windows are positioned by their top-left corner). |
| **When it does not work** | A request rejected with an error is repeated on the next passes; after three failures the window is taken out of the layout, left where it is, and listed as a problem (it is tried again after 30 s). A window whose application keeps moving it back, or accepts requests without acting on them, is taken out after three attempts. A window that something keeps dragging away gets a 20 s cool-down. Cascade never reports a window as organized when it is not. |


## 3. Activating a window

| | |
|---|---|
| **Limit** | Since macOS 14 activation is cooperative: `NSRunningApplication.activate` is a request that is ignored unless the caller is the active application. |
| **Handling** | The main interaction needs no activation call at all: clicking an exposed edge is an ordinary click on an ordinary window, and macOS activates it. For keyboard shortcuts and the menu, Cascade marks the window as main, raises it, and then tries in turn (a) the Process Manager call that brings one window of an application forward, (b) asking the application through Accessibility to make itself frontmost, (c) `NSRunningApplication.activate`. |
| **Notes** | (a) is deprecated but still present; it is looked up at run time, so its removal would not break the application. (b) brings *all* windows of that application forward; in the default window order that is harmless. **Confirm on device** which path is taken (the diagnostics report says whether (a) is available). |


## 4. Stacking order

| | |
|---|---|
| **Limit** | There is no public API to place another application's window at a chosen depth, or to send it to the back. The only operation is "bring to front". (yabai gets real ordering by injecting code into the Dock, which requires System Integrity Protection to be partly disabled. That is not an option for a product.) |
| **Why it matters** | For every inactive window's edge to be visible, the window with the edge closest to the active window has to be in front of the ones further out. The layout is only correct if the stacking order matches it. |
| **Handling** | The default order, "most recent first", is defined as the order macOS maintains anyway: the window you used last is right behind the active one. Positions are derived from the real stacking order on every pass, so the layout and the stacking order cannot disagree, and switching needs **no** re-stacking at all, including when an application brings all its windows forward at once. |
| **Closest alternative for the other orders** | "Most recent last" and "manual" are produced by raising windows back to front after a switch. `ZOrderPlanner` computes the smallest set of raises. Each raised window is briefly drawn over the active window, so a flicker is possible. If three attempts in a row do not produce the order, Cascade stops trying for a moment instead of looping. **Confirm on device** how visible this is. |


## 5. Identifying windows

| | |
|---|---|
| **Limit** | The Accessibility API and the window server use different handles for the same window. The stacking order and the list of windows on the current Space come from the window server; moving comes from Accessibility. The only link between the two is `_AXUIElementGetWindow`, which is not in the public headers. |
| **Handling** | Cascade uses that function, as every macOS window manager does, but looks it up at run time. If it is missing, windows are matched by owner and frame instead; windows that cannot be matched are still organized but treated as backmost. The diagnostics report states which mode is active. |
| **Consequence** | This one symbol is another reason (besides the sandbox) why App Store distribution is out. |


## 6. Window levels, panels, dialogs, popovers

| | |
|---|---|
| **Limit** | Floating panels, inspectors, video-call controls and similar windows live on higher window levels and are always drawn above ordinary windows; they cannot take part in a stack. Dialogs and sheets belong to another window. Popovers and menus are transient. |
| **Handling** | Only windows that describe themselves as standard windows on the ordinary level are organized. Dialogs, floating and utility windows, and windows with no or an unknown subrole are left alone by default (three switches in Settings › Windows); anything above the ordinary level, anything smaller than 100 × 60 pt, and any window whose position cannot be set is always left alone. Unmanaged windows are never moved and never counted as the active window. |


## 7. Native full screen, Spaces, Mission Control

| | |
|---|---|
| **Limit** | A full-screen window lives in its own Space. There is no public API to list Spaces, to tell which Space a window is on, or to move a window between Spaces. |
| **Handling** | Focus mode never uses native full screen; it only sets the window's frame. A window that the user puts into native full screen is left alone until it comes back. Cascade organizes the windows of the Space that is currently visible on each display and re-reads the situation when the active Space changes; each Space keeps its own arrangement. Windows on other Spaces keep their record (including their original geometry) and are never moved from one Space to another. |
| **Caveat** | The primary window is "the frontmost organized window on the display's current Space", so a window assigned to all Spaces takes part everywhere. |


## 8. Minimized and hidden windows

Minimized windows and the windows of hidden applications are left exactly as they are
and drop out of the organizer; the remaining edges close the gap. When they return they
rejoin, normally as the active window, because macOS brings them to the front.


## 9. Applications with incomplete Accessibility support

| | |
|---|---|
| **Limit** | Some applications do not post window notifications, do not accept an observer at all, or answer slowly. An Accessibility call blocks until the other application answers. |
| **Handling** | The messaging timeout is lowered to one second. An application that fails to answer is left in peace for three seconds instead of being asked again by every following call. Applications without an observer are re-scanned whenever they become active (workspace notifications always arrive). The window server's own list, which needs no cooperation from the application, is used to notice moves and resizes even when no notification arrives. |


## 10. Protected windows

System dialogs, windows of processes owned by another user or by root, and some security
prompts refuse Accessibility requests. They are detected as "not movable" or fail the
first request, and are then left alone and reported.


## 11. Things that follow from using real windows

These are not defects of the implementation; they are what "the organizer consists of
the actual windows" means in practice.

- **The exposed edge is live.** With a left organizer the edge includes the window's
  close, minimize and zoom buttons at the top. Clicking them does what they say.
- **A click on an edge is delivered to the window.** macOS brings a clicked background
  window forward on mouse-down. Cascade waits for the button to be released before it
  moves anything, so a click never turns into an accidental drag inside the window.
- **Dragging by the exposed title bar** moves the window; on release it becomes the
  active window. In manual order, dropping it on the organizer moves it to that place
  instead and the previous window stays active.
- **Native window tabs.** Each tab is a separate window to macOS and only the selected
  one is on screen. The tab group moves as one, but a tab that is selected later is seen
  as a new window, so "restore original size" is unreliable for tabbed windows.
- **A window that cannot shrink** to the size of its workspace hangs over the edge of
  its display. With "Displays have separate Spaces" on (the default) macOS clips it.
- **Stage Manager** arranges windows itself and has to be switched off.


## 12. Animation

Cascade interpolates positions over 120 ms on a focus switch and requests the final size once.
Each move uses Accessibility and is read back. Slow applications can display fewer frames.
Instant transitions and macOS Reduce Motion skip intermediate moves.


## 13. Performance model

- No polling of windows. Work happens when a notification arrives, in one coalesced
  layout pass; a second pass 0.4 s later verifies the result.
- A pass costs one window-server call (stacking order and bounds of all windows), one or
  two Accessibility calls for the focused window, and four to six Accessibility calls
  per window that actually has to move. A plain switch between two expanded windows
  moves two windows and resizes none.
- Safety valves: a request that was answered with a different frame is not repeated;
  more than 24 changing passes within two seconds pause the organizer for two seconds.
- CPU and memory use have not been measured (**confirm on device**).
