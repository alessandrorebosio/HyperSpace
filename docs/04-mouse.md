# 4. Mouse

Three features handled by the event tap (they need Accessibility; see [Architecture](01-architecture.md)), and DPI presets for Logitech mice:

```json
"mouse": {
  "reverseScroll": true,
  "dragModifier": "ctrl+alt",
  "dpi": [800, 1600, 3200],
  "buttons": [
    { "button": 3, "action": "navigate back" },
    { "button": 4, "action": "navigate forward" },
    { "button": 2, "modifiers": "cmd", "action": "key cmd+w" }
  ]
}
```

## Reverse scroll (`reverseScroll`)

- Flips the sign of both axes (integer, point and fixed-point deltas) **only for discrete wheels**: events with `scrollWheelEventIsContinuous == 0`.
  Trackpad and Magic Mouse (continuous scroll) keep the system's natural direction.
- The tap subscribes to scroll events only if the option is on. Default `false`. In Settings: *Mouse → Scrolling → Reverse scroll wheel*.

## Buttons (`buttons`)

- `button` is the CGEvent button number: **2 = middle, 3 = back, 4 = forward**, then 5, 6, … up to **31**. Left (0) and right (1) cannot be mapped
  (error `mouse button must be between 2 and 31`), otherwise the mouse would become unusable. Settings label buttons above 4 as "Button N+1".
- `modifiers` (optional): modifiers only (`cmd`, `alt`, `ctrl`, `shift`, `hyper`, `meh`). The mapping fires only with **exactly** those modifiers.
- `action`: any [action](05-actions.md). `none` disables the button (the click is swallowed and does nothing).
- When a button is mapped, both press and release are swallowed; the action fires on press.
- Two rows with the same button and modifiers: the last wins (Settings shows a warning).
- Modifiers held by a modifier-only carrier (e.g. caps lock → ⌃⌥⇧) also count for buttons.
- Settings lists the rules in the order of the file and saves them in that order: with two rules for the same button and modifiers the last one wins, so reordering would change which one applies.

### Ready-made actions in Settings

*Settings → Mouse → Buttons → Add Button*: click the mouse button over the window (hold modifiers to include them), then press the key combination to send, pick a ready-made action from the menu,
or choose **Disable Button**. Mappings are suspended during capture so the button reaches the window.

| Group | Entries → action |
|---|---|
| **Navigation** | Back → `navigate back`, Forward → `navigate forward` |
| **Browser** | Open Link in New Tab → `click cmd`; Reload → `key cmd+r`; New Tab → `key cmd+t`; Close Tab → `key cmd+w`; Reopen Closed Tab → `key shift+cmd+t`; Next Tab → `key ctrl+tab`; Previous Tab → `key ctrl+shift+tab` |
| **Edit** | Copy/Paste/Cut/Undo → `key cmd+c/v/x/z`; Redo → `key shift+cmd+z`; Zoom In/Out → `key cmd+=` / `key cmd+-` |
| **System** | Mission Control, App Windows, Show Desktop → `system …`; Spotlight → `key cmd+space`; Screenshot → `key shift+cmd+5`; Toggle Full Screen → `key ctrl+cmd+f`; Lock Screen → `key ctrl+cmd+q` |
| **Media** | Play/Pause, Next/Previous Track, Volume Up/Down, Mute, Brightness Up/Down → `media …` |

### `navigate back|forward`

Universal Back/Forward, independent of language and layout (`Navigation` in `SystemActions.swift`):

1. **Xcode** (`com.apple.dt.Xcode`): sends ⌃⌘← / ⌃⌘→.
2. Otherwise it presses, through Accessibility, the frontmost app's **Back/Forward menu item**. The item is recognised by identifier (`Back`, `goBack:`, `GoBack`, …), or by unlocalised
   shortcut (⌘[ / ⌘] or ⌃- / ⌃⇧-), or by title in several languages (English, Italian "indietro"/"vai indietro"/"avanti"/"vai avanti", German, French, Spanish, Dutch, Swedish; only items that have a shortcut qualify).
   The menu bar is searched to depth 2 first, then up to 5 (to avoid descending straight into history/bookmark submenus). The item is pressed and, if the press went through, cached per app (cache pruned every 5 minutes of apps no longer running); a cached item that fails (the app rebuilt its menus) is looked up again. A press that fails falls through to step 3.
3. If the app has no such item: sends a real back/forward mouse button (button 3/4), which Chrome, Firefox, Electron and JetBrains apps handle themselves.

### `click <modifiers>`

A left click at the pointer position with those modifiers held (e.g. `click cmd` = ⌘-click, opens a link in a new tab).

## DPI presets (`dpi`)

Up to **5** DPI values (each 50–32000). With presets, HyperSpace sets the active one on every Logitech mouse it finds over **HID++ 2.0** (feature `0x2201`, *Adjustable DPI*): behind a Unifying, Bolt or Lightspeed receiver (device indexes 1–6) or paired directly (Bluetooth, cable). The mice are looked for from launch (IOKit tells when a receiver or a mouse appears; nothing is polled) and only asked what they are; with no presets (the default) none is ever written to.
- **Only with a mouse found**: Settings shows the presets and *Add Preset* only while a mouse that takes them is connected (otherwise a line saying no mouse with adjustable DPI was found), and the `dpi` action does nothing (no indicator) without one.

- **Switching**: the [`dpi` action](05-actions.md#mouse-system-and-media) — `dpi next`, `dpi previous`, `dpi <n>` — bound to a mouse button (*Pointer Speed* in the ready-made actions), a shortcut (written in the file: `keyboard.bindings`) or a trackpad corner. A small panel shows the DPI and which preset it is for a second.
- **The active preset** is not in the file: it is remembered in the app's defaults (`mouseDPIPreset`), so it survives restarts; Settings shows it with a check in front of it; a click on another preset's circle or title makes that one the active preset, and so does changing a preset's value (the mouse takes it at once).
- **The mouse's DPI button** (control `0x00FD` of feature `0x1B04`, under the wheel on the Lift) cycles the mouse's own DPI levels without telling the Mac. With presets, HyperSpace diverts it: its press comes to HyperSpace, which moves to the next preset (indicator, check in Settings) like `dpi next`. Diverting is not kept by the mouse, so it is done again with the DPI whenever the mouse connects; with no presets, and when HyperSpace quits, the button goes back to the mouse. Quitting waits for that 2 s at most: probes still queued are dropped and mice known to be asleep skipped, so a logout never stalls on a mouse. After a crash or a Force Quit the button stays diverted (and does nothing) until the mouse reconnects.
- **A press moving one preset**: only the press counts (the button going down while it was not held), and only while the button is diverted.
- **An overlapping move**: a `dpi` switch while the indicator fades out brings it back and keeps it up.
- **Values the mouse cannot take** are rounded to the nearest it can (the Logitech Lift: 400–4000 in steps of 100), as its `getSensorDpiList` reports.
- **Mice without onboard memory** (most of the MX and Lift range) keep only the DPI they were last given, and may lose it when switched off: the preset is set again when the receiver reports the mouse connected (HID++ notice `0x41`), when a receiver or a Bluetooth mouse appears, and 3 s after the Mac wakes.
  The mice send `0x41` at every wake from idle, so a mouse already found is not asked again what it is: it only gets its button diverted and the DPI set (nothing at all with no presets). A mouse not found yet (asleep at launch), another mouse at that index (another wireless id in the notice, or a refused request), or one paired again after an unpairing notice (`0x40`) is looked at from the start. HyperSpace switches these notices on when it finds the receiver (the wireless flag of its register `0x00`; its other flags stay). A receiver's *not connected* (`0x04`) or *unreachable* (`0x09`) answer means the mouse is asleep (a Bolt receiver may say the latter of an index with nothing paired too): it is waited for, not reported as a failure; *unknown device* (`0x08`) means nothing is paired at that index, which gets no further request. The mouse's own errors (HID++ 2.0) use the same numbers for other things, so they are told apart (`HIDPP.Failure`); a busy device is asked again twice.
- Logi Options+ sets the DPI too: with both, the last one to write wins.
- The I/O (`MouseDPI`) runs on a queue of its own, one request at a time with a 1.5 s timeout: a sleeping mouse never holds up the app. The protocol parts are pure (`HIDPP`, `DPIRange`) and tested. A request the mouse refuses, or that cannot be sent, is logged as an error (kept by the unified log); a mouse asleep only at info level. *Copy Debug Info* lists the presets and the mice found (`Mouse DPI: …`, see [page 10](10-permissions-troubleshooting-build.md#copy-debug-info)).
- Settings: *Mouse → Pointer Speed (DPI)*: the mice found with their range, then (with a mouse found) the presets (a stepper each, by the mouse's step), *Add Preset* (up to 5).

## Modifier + drag (`dragModifier`)

- Sets the modifiers (e.g. `ctrl+alt`). With **exactly** those modifiers held: **left drag = move the window**, **right drag = resize**. The click never reaches the window (it and its drag and release are swallowed).
  An empty value (or no key) turns it off; a value that names no modifier (`"+"`) is a config error, since every plain click would become a drag.
- The drag belongs to the button that started it: only that button's release ends it. Pressing the other button (left or right) meanwhile neither restarts nor ends it, and the app sees neither that press nor its release, even when it comes after the drag.
- On press, HyperSpace finds the window under the pointer (`AXUIElementCopyElementAtPosition`), focuses it and remembers its position and size. During the drag it moves/resizes through AX
  on the app's `AXQueues` queue (focus first, then the moves, in order), one write at a time with only the newest point waiting; only the latest position travels from the tap to the main thread. Resize has a 160×100 minimum.
- No retile happens while dragging (`drag != nil`).
- It works on windows of any app, even with tiling off (then it just moves/resizes).

On release, for a window **in the tiling** (not floating, tiling on):

| Gesture | Effect |
|---|---|
| Move and drop **on another tiled window** | the two windows swap places (and columns, if in the same workspace); if they were in different workspaces the window joins the other one's workspace |
| Move and drop **on another display** (not on a window) | the window joins the workspace shown on that display |
| Move and drop elsewhere | it returns to its place |
| Resize (`tall`/`wide` layout) | moves the master/stack split: the ratio changes by `Δ / display width` (or height), in the right direction for the master or a stack window |
| Resize (`columns`/`monocle`/`accordion` layout) | no effect on the layout: the window returns to its place |

A **floating window** stays where you leave it. See also [Tiling](06-tiling.md#drag-and-drop-and-snap-back).

## Trackpad edge sliders (`trackpad`)

Off by default. When on, **one finger slid along an edge** of a trackpad (up and down on the left and right edges, sideways on the top and bottom ones) changes what that edge is set to: `volume`, `brightness` (the display's, through the system brightness keys: the built-in display and Apple displays, not other monitors), `seek` or `none`. The defaults are brightness on the left, volume on the right, nothing on the top and bottom.

- **`seek`** posts the right arrow (up, or right) and the left arrow (down, or left): video players jump forward and back (YouTube, VLC, IINA, QuickTime), editors move the playhead. Scrolling a timeline needs no edge: two fingers already scroll sideways.
- The bands are 5% of the trackpad's width (left and right) or height (top and bottom): the finger must start right on the edge. A finger put down there is a slider from the start; every 12% of the height it moves along a side (9% of the width along the top or bottom: about the same distance) is one notch (a key press, with the system's volume or brightness indicator), so the full height is about 8 notches. In a corner, where two bands with an action meet, the direction that reaches a notch first picks the edge.
- **The pointer is held still** while the finger slides in the band: the event tap drops the pointer moves and, should the pointer move anyway, puts it back where the slide started. With the sliders on the tap therefore listens to pointer moves, letting them all through untouched except during a slide. The pointer may move a pixel or two before the touch is recognised. Moving across the edge by more than 5% before the first notch makes it an ordinary pointer move: the hold lifts and the finger is ignored until lifted. The hold stops a mouse's pointer too (an event does not say which device moved it), so it lifts once the finger has rested for 0.5 s (moved less than 1%: a palm on the edge, a pause) and comes back when it slides on. The hold needs the Accessibility permission (the event tap does). A hold ends by itself after 0.5 s unless the trackpad keeps sending frames (it is renewed every 0.1 s during a slide): a trackpad switched off or unplugged with a finger on it does not leave the pointer stuck.
- A second finger (a scroll, a two-finger click) or pressing the trackpad (a click-drag) ends the slider until every finger is lifted; a finger that starts outside the bands, or on an edge set to `none`, is never a slider. Clicks and taps are not affected.
- Built-in trackpads and Magic Trackpads are used; the Magic Mouse (whose surface is also a multitouch device) is not. Trackpads connected later are picked up when macOS reports them and after waking.
- The touches come from Apple's private **MultitouchSupport** framework (as in BetterTouchTool or MiddleClick), loaded at run time the first time a slider or a corner is on (never while they are off): the recognition is in `EdgeSliderTracker` (pure, tested), the framework glue in `EdgeSliders`. If the framework is missing or changes, the sliders do nothing and *Copy Debug Info* says so; a trackpad that does not start is logged and left out of the count.
- Settings: the **Trackpad** page: the *Edge sliders* switch and a menu per edge.

## Trackpad corners

`trackpad.corners` gives each corner of the trackpad an [action](05-actions.md), run by a **double tap with one finger** there: for example `"topRight": "media mute"`. Independent of the edge sliders' switch; the trackpads are watched while a slider or a corner is on.

- Each corner is 12% of the trackpad's width by 18% of its height. A tap is a finger put down there and lifted within 0.3 s having moved less than 3%; the second tap must touch down within 0.4 s of the first one's lift, in the same corner. A tap elsewhere, a second finger, a press, a longer touch or a move starts over.
- While a finger is down in a corner with an action the pointer is held still, and **clicks are dropped**, then for 0.4 s after the lift: with tap to click, a tap makes a click (a double tap, a double click) at the pointer, which would land on whatever is under it. So a tap or a click in such a corner does nothing else. The click hold too ends by itself after 0.5 s if the trackpad stops sending frames (a tap is much shorter). Dropping clicks needs the Accessibility permission (the event tap does), and with a corner on the tap listens to left and right clicks, letting them through untouched otherwise.
- The recognition is in `CornerTapTracker` (pure, tested, next to `EdgeSliderTracker`).
- Settings: the **Trackpad** page, *Corners*: a menu per corner with the mouse buttons' ready-made actions, or *Nothing*. Any other action can be written in the file; the page shows it as written.
