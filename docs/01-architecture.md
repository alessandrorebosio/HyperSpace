# 1. Overview and architecture

## Source layout

```
Sources/HyperSpace/
├── main.swift          entry point: NSApplication + AppDelegate (or the `--render-settings` screenshots, no AppDelegate)
├── App/                AppDelegate, StatusMenu (menu bar), MainMenu (app menu), WorkspaceOverview, DPIIndicator, HUDPanel
├── Core/               config, actions, event tap and its decisions (TapState), key codes, permissions
├── Keyboard/           HID remaps, keyboard lock, caps lock, synthetic keys, layout
├── Mouse/              DragController (bridge between tap and window manager), EdgeSliders + EdgeSliderTracker/CornerTapTracker (trackpad edges and corners), MouseDPI + HIDPP (DPI presets)
├── Settings/           SwiftUI settings window (models + views, FileSync)
└── Tiling/             WindowManager, layouts, workspaces, AX, scratchpad
Tests/HyperSpaceTests/  Swift Testing tests, one file per subject, shared helpers in TestHelpers.swift
Resources/              Info.plist, AppIcon.icns (drawn by scripts/make-icon.py)
.github/                CI: build, test and settings screenshots on macOS
```

### `App/`
- **`AppDelegate`** wires everything: owns `ConfigStore`, `KeyboardRemapper`, `WindowManager`, `ActionRunner`, `EventTap` (with its
  `DragController`), `EdgeSliders`, `MouseDPI`, `WorkspaceOverview`, `SettingsWindowController`, `StatusMenu`. Requests Accessibility at launch, applies configs, builds the *Copy Debug Info* report, and on quit
  resets the keyboards, gives the mice their DPI button back, stops the trackpad sliders, saves state and brings parked windows back. It detects a login launch (`launchedAtLogin`) so apps macOS reopens by itself
  do not make you jump between workspaces.
- **`StatusMenu`**: menu bar icon and menu (rebuilt only when opened).
- **`MainMenu`**: the app's menu bar while the Settings window is open (⌘W, ⌘Q, ⌘, copy/paste).
- **`WorkspaceOverview`**: the panel of every workspace with its apps and shortcut, shown while `workspace-overview` is held.
- **`DPIIndicator`**: the short on-screen note of the DPI preset just picked.
- **`HUDPanel`**: the floating, click-through panel both of them are shown in (placement on the pointer's display, fades that a new show cancels).

### `Core/`
- **`Config.swift`**: `RawConfig` (the JSON as written; every key it knows is listed once in **`ConfigKeys.swift`**, which reports unknown keys and gives the order `ConfigWriter` writes them in) → `Config` (validated and compiled: `remaps`, `TapConfig`, `TilingConfig`). `TapConfig` holds the lookup tables used by the event tap.
- **`DefaultConfig.swift`**, **`ConfigLocation.swift`** (where the config file is: the path each user chose, the standard one, the legacy one; moving it), **`ConfigStore.swift`** (load, watch, reload), **`ConfigWriter.swift`** (rewrites the file for the settings UI).
- **`Action.swift`** (text → `Action`), **`ActionRunner.swift`** (runs on the main thread), **`SystemActions.swift`** (`Navigation`, `SystemAction`, `MediaKey`), **`Pointer.swift`** (pointer location, warp, synthetic clicks), **`AppLauncher.swift`**, **`Peripherals.swift`** (battery of wireless keyboards, mice, trackpads).
- **`Log.swift`** (`log`, `AppInfo`), **`Extensions.swift`** (`nilIfEmpty`, `clamped`, `abbreviatedPath`, `linkTarget`, the `ConfigNamed` protocol), **`Scheduling.swift`** (`asyncAfter(delays:)`, `Debouncer` for "last one wins after a pause", `Coalescer` for "one run per burst").
- **`EventTap.swift`**: the single active `CGEventTap`, shared by keyboard and mouse. **`TapDiagnostics.swift`**: what the tap saw and ran lately, for the logs and *Copy Debug Info*.
- **`TapState.swift`**: what the tap decides about each key, button and click event (pass, swallow, run an action, show or hide the overview, post a carrier's combination), the modifiers held, the swallowed key-ups and button-ups, the modifier-drag in progress, and suspension while Settings records. A pure value owned by the tap thread, so every decision is tested without a tap.
- **`KeyCodes.swift`**: key table (name ↔ virtual keycode ↔ HID usage; the modifier key codes come from it). **`Modifiers.swift`**: `Modifiers` and `KeyCombo` with the one parser for modifier lists (also used by `RemapTarget`), and the conversions from `CGEventFlags` and `NSEvent.ModifierFlags`.
- **`RemapTarget.swift`**: remap destination (single key or combination), `KeyboardTarget` and `RemapRule` (which keyboards a rule is for), and `CarrierPool`.
- **`Permissions.swift`**: Accessibility check, opening the settings pane, and the words for a missing permission.
- **`DeviceWatcher.swift`**: IOKit notifications for keyboards and trackpads plugged in and unplugged, and for the Mac waking.

### `Keyboard/`
`KeyboardRemapper` (writes `UserKeyMapping` per keyboard via IOKit; a burst of device changes is debounced into one pair of re-syncs), `KeyEmitter` (synthetic key events), `KeyboardLayout` (maps symbols to the active layout),
`CapsLock` (turns caps lock off), `KeyboardLock` (lock duration, stored in `UserDefaults`).

### `Mouse/`
`DragController`: carries modifier+drag from the tap thread to the main thread, keeping only the latest position.
`EdgeSliders`: the trackpad edge sliders and corners, from MultitouchSupport's frames (on its own thread) through `EdgeSliderTracker` (a slide along the left, right, top or bottom edge) to volume and brightness keys or seek arrows posted on the main thread, and through `CornerTapTracker` (a double tap in a corner) to the corner's action ([details](04-mouse.md#trackpad-edge-sliders-trackpad)).
`MouseDPI`: the DPI presets, set over HID++ 2.0 (`HIDPP`: reports, features, replies) on the mice that take them, on its own serial queue; the mouse's own DPI button is diverted to step through the presets ([details](04-mouse.md#dpi-presets-dpi)).

### `Tiling/`
- **`WindowManager`** (class, stored state, command scope, lifecycle, layout) with its extensions in separate files: **`WindowManager+Workspaces`** (switching, moving a window to a workspace, menu summaries), **`+Displays`** (the display each workspace lives on, which workspace each display shows, displays coming and going, per-display layout), **`+Focus`** (the focused window as the apps report it, giving the focus to a window or an empty display, following it to a workspace), **`+Parking`** (hiding the windows of workspaces not shown and bringing them back), **`+Commands`** (focus, swap, resize, float, accordion, displays), **`+Tracking`** (finding, adopting and forgetting windows), **`+MouseDrag`** (modifier-drag to move and resize), **`+Scratchpad`**, **`+SavedState`**, **`+Debug`** (the report). **`WindowManagerState.swift`** holds the manager's state grouped by concern (`FocusState`, `DragState`, `RestoreSession`, `DiscoveryState`). **`ManagedWindow`** holds `ManagedWindow`; **`WorkspaceSummary`** holds `WorkspaceSummary` (with its per-app list) and `WorkspaceBar`.
- **`Layout`** (layout math for `tall`/`wide`/`columns`/`monocle`/`accordion`, neighbour search, `CGRect.centered`), **`ScreenInfo`** (a display's frames, UUID, relocating and centering), **`ColumnLayout`** (i3-style columns).
- **`WindowList`** (the window server's list, `CGWindowListCopyWindowInfo`, read in one place and never with titles), **`AppWatcher`** (one `AXObserver` per app), **`AXQueues`** (per-app serial queues), **`AX`** (Accessibility API helpers; `AX.probe` and `AX.frame` read their attributes in one round trip).
- **`DisplayMonitor`** (displays asleep / on another input left out after 60 s), **`FocusAnchor`** (clicks the desktop of an empty workspace's display, so the Finder becomes the active app there and that display the active one).
- **`WorkspaceState`** (saved state and `WorkspaceRestorer`), **`LaunchTracker`** (which workspace an app was opened from).

### `Settings/`
SwiftUI window with a sidebar: `SettingsWindowController`, one model per area (`KeyboardModel`, `MouseModel`, `TrackpadModel`, `TilingModel`, `GeneralModel`, each in its own file; `TilingModel` is the store the four window pages share, each page having its own model: `TilingOptionsModel`, `WorkspacesModel`, `WindowRulesModel`, `ShortcutsModel`, with their rules as pure functions in `TilingModel+Rules.swift`), one view file per page (`KeyboardView`, `MouseView`, `TrackpadView`, `TilingView`, `WorkspacesView`, `WindowRulesView`, `ShortcutsView`, `GeneralView`), the shared components in `Components.swift` and `ShortcutComponents.swift`, shared words and sizes in `Wording.swift`, the open and save panels in `SettingsPanels.swift`, the key and button capture in `ShortcutRecorder.swift`. The models hold the state, record keys and buttons and save; the views only call them. The config file is read once for all of them when the window opens; after that each model follows it (`ConfigStore.didLoad`, `SyncedSlice` in `FileSync.swift`): when its part of the file changed elsewhere it reloads, and it writes only the keys that changed. A `@Published` assignment redraws every view observing the model, equal value or not, so setters assign only changes, and state that changes often (the unlock countdown, the floating rule being typed) lives in its own small `ObservableObject`; shortcut caps take values and are `Equatable`. `SettingsSnapshot` draws the pages to PNG files for `--render-settings`, without starting anything else. See [page 9](09-settings-and-menu.md).

## Threads and queues

| Thread / queue | What it does |
|---|---|
| **Event tap thread** (`HyperSpace.EventTap`, QoS `userInteractive`) | Runs the single `CGEventTap`. Owns all tap state. The hot path reads plain arrays (`TapState`) and takes no locks of its own; it allocates only the `CGEvent` a carrier posts and the block that hands an action to the main thread (`DragController` does take a short lock to hand over the drag point). |
| **MultitouchSupport thread** (only with the edge sliders or a corner on) | Trackpad frames: `EdgeSliderTracker` and `CornerTapTracker` run there behind a lock; only notches, corner actions and the start or end of a hold go to the main thread (the holds go straight to the tap thread). |
| **Main thread** | Everything else: window state, actions, `NSWorkspace`/AX notifications, UI. AX calls that wait for an app run on the queues below. |
| **`AXQueues` queues** (one per app, `HyperSpace.AX.<pid>`, QoS `userInteractive`) | AX writes (move, resize, park, focus), the batched reads that tracking windows needs (`AX.probe` of every window of an app) and the registration of the app's and its windows' notifications. A slow app only makes itself wait. |
| **`HyperSpace.navigate` queue** (QoS `userInitiated`) | The `navigate` action's search of the front app's menus (AX reads). |
| **`HyperSpace.dragLookup` queue** (QoS `userInteractive`) | Which window is under the pointer when a modifier drag starts. |
| **`HyperSpace.dpi` and `HyperSpace.dpi.reports` queues** | `MouseDPI`: every HID++ request (the first) and the reports the mice send (the second) (a sleeping mouse can take up to its 1.5 s timeout); on quit the release is waited for at most 2 s. |
| **`HyperSpace.state` queue** (QoS `utility`) | Writes `workspaces.json` off the main thread (the state, titles included, is built on the main thread from the titles cached on the windows). |

Communication rules:

- **Config → tap**: `EventTap.apply(_:)` hands the new `TapConfig` to the tap thread with `CFRunLoopPerformBlock`, unless it equals the one the tap already has. On the way, on the main thread, the keys of combinations are translated to the active keyboard layout (`TapConfig.translated`, see [Keyboard](03-keyboard.md#keyboard-layouts-and-symbols)); the tap thread never asks the input sources.
- **Tap → actions**: an action triggered by the tap runs with `DispatchQueue.main.async`.
- **Tap → drag**: `DragController` keeps only the latest point behind an `OSAllocatedUnfairLock` and schedules at most one pending main-thread update: no backlog even with a 1000 Hz mouse.
- **Main → apps**: AX writes go through `AXQueues.perform(pid)`; window discovery reads, and the registration of the AX notifications (`AppWatcher.register`, `watch`), go through `AXQueues.read(pid, …)` and `perform(pid)`; a result comes back to the main thread. State stays on the main thread, as do the few reads a command needs at once. Modifier + drag writes (focus, move, resize) go through the same queues, one write in flight with only the newest point waiting.
- AX timeout is 0.5 s (on the system-wide element and on every `AppWatcher`) instead of the 6 s default.

## Data flow: from config to features

```
config.json ──(ConfigStore: kqueue, 0.15 s debounce)──▶ Config.load
      │                                                   │ error → StatusMenu.problem (previous config stays)
      ▼ success
AppDelegate.apply
  ├─ KeyboardRemapper.apply(config.remaps)      always (no permission needed)
  ├─ CapsLock.turnOff()                          if caps lock is remapped
  └─ if Accessibility granted → applyTrusted:
        ├─ EventTap.apply(config.tap)            binding/button tables, carriers, scroll, drag (skipped when unchanged)
        ├─ EdgeSliders.apply(config.trackpad)    trackpad edges and corners (their holds are the tap's)
        └─ WindowManager.apply(config.tiling)    layout, gaps, rules, workspaces, scratchpad (floating rules re-checked against the titles kept from title notifications)
```

- **Shortcuts** (`keyboard.bindings`, workspace `switch`/`move`, mouse buttons) are compiled into `[Int16]` tables indexed by `keyCode << 4 | modifiers` (and `button << 4 | modifiers`); each entry is an index into `TapConfig.actions`.
- `ConfigWriter` writes the file only when the text really changes, so a no-op edit in Settings does not reload the config.
- A **combination** as a remap target (`caps_lock → hyper`) becomes a *carrier* (see [Keyboard](03-keyboard.md)).
- The tap **subscribes only to the events in use** (`TapConfig.eventMask`): with an empty config no tap is installed at all.
- Without Accessibility `applyTrusted` is not called: only HID remaps are active. A 1 s timer polls until the permission arrives, then applies the already-loaded config.
- A tap disabled by the system (`tapDisabledByTimeout`/`ByUserInput`) is re-enabled in the callback. Events were missed meanwhile, so what was held is reset: the keys and combination modifiers held, the button-ups still owed to a swallowed press, the clicks dropped for a corner tap, a modifier-drag in progress.
- A tap that cannot be created (the grant withdrawn, say) is tried again every 5 s and reported while it fails (`EventTap.tapAvailabilityDidChange`, shown as the menu bar's *Event tap unavailable* problem); a keyboard lock is refused or lifted meanwhile.
- Events HyperSpace generates (synthetic keys, the `click` and `navigate` actions, the click on an empty display's desktop) are stamped with `EventTap.syntheticMarker` (`0x48595045`) in `eventSourceUserData` and posted by `CGEvent.postAsOurs()`; the tap lets them through untouched (`isOurs`).

## Events the tap subscribes to

| Event | When |
|---|---|
| `keyDown`/`keyUp` | there are carriers, caps lock is remapped, or at least one key binding exists |
| `flagsChanged` | caps lock is remapped |
| left/right/other mouse clicks and drags, `scrollWheel` | a modifier-only carrier exists (held modifiers also apply to clicks, to the drag between a press and its release, and to the wheel) |
| `otherMouseDown/Dragged/Up` | at least one button is mapped (a drag with a swallowed button held goes on as a plain move) |
| `scrollWheel` | `reverseScroll` is on |
| `left/rightMouseDown/Dragged/Up` | `dragModifier` is set |
| `left/rightMouseDown/Up` | a trackpad corner has an action (to drop the click a tap there makes) |
| all keys + `NX_SYSDEFINED` | only while the keyboard is locked |

Mouse movement is intercepted only with the trackpad edge sliders or corners on: every move is let through untouched except while a slider or a corner tap holds the pointer. A hold lasts 0.5 s unless renewed: `EdgeSliders` renews the pointer's every 0.1 s while a slide goes on, so a trackpad that goes away mid-slide does not leave the pointer stuck.

## Window manager: how it reacts

- **Event-driven**: one `AXObserver` per app (`windowCreated`, `windowMiniaturized`/`Deminiaturized`, `focusedWindowChanged`, and per window `UIElementDestroyed`, `moved`, `resized`, `titleChanged`) plus `NSWorkspace` notifications (launch, terminate, activate, hide/unhide, Space change) and screen-parameter changes. The only steady polling is `DisplayMonitor` (every 5 s while tiling runs with two or more displays; none with a single display); the other timers run only while something is pending (the permission poll before Accessibility is granted, the keyboard lock's unlock and countdown).
- Bursts of events are coalesced into one retile (30 ms delay).
- Visibility and position of windows come from `CGWindowListCopyWindowInfo` without titles (so no Screen Recording). **A command reads the window list, the displays (`NSScreen`) and the focused window (as the app's notifications reported it, then checked again off the main thread) once**: the first read is kept for the whole command (`WindowManager.scoped {}` or, for a body that returns a value, `scopedValue {}`; nested scopes share it) and every function it calls reuses it, so a workspace switch costs one `CGWindowList` call and one display read, and no AX read on the main thread. Outside a command the window list and the focused window are read afresh each time, while the displays read last are reused for up to 1 s (`WindowManager.Delay.screensLifetime`: a burst of focus changes reads them once) and dropped at once on any display change; a newly tracked window drops the cached window list.
- A window is moved only if its position really differs from the target (1 pt tolerance).
- See [Tiling](06-tiling.md), [Workspaces and displays](07-workspaces-and-displays.md) and [Scratchpad](08-scratchpad.md).

## Startup and quit

1. `applicationWillFinishLaunching`: reads from the Apple Event whether the app was launched at login.
2. `applicationDidFinishLaunching`: menus, status item, observers; requests Accessibility (with prompt); `ConfigStore.start()` (writes the default config if missing, loads it, watches it).
3. After a login launch, `revealAfter` (90 s) stops apps with a rule from taking you to their workspace.
4. On quit (`applicationWillTerminate`): `remapper.reset()` (removes HID remaps), `MouseDPI.releaseButtons()` (the DPI buttons back to the mice), `edgeSliders.stop()` (stops the trackpad frames), `windowManager.saveState()`, `restoreHiddenWindows()`. `SIGTERM` and `SIGINT` (`killall`, `pkill`, a logout script) quit the same way: they are turned into `NSApp.terminate`, which is what `make run` and `make install` rely on to quit a running copy.

Double-clicking the already-running app opens the settings (`applicationShouldHandleReopen`).
