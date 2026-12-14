# 5. Actions

Actions are `verb [argument]` strings used in `keyboard.bindings[].action`, `mouse.buttons[].action` and `trackpad.corners`. They are parsed **once at config load** (`Action.parse`):
an unknown action or bad arguments is a config error. The verb is case-insensitive; leading/trailing spaces are ignored. Actions run on the **main thread** (`ActionRunner`).

Window-manager commands only work while tiling is on (`running`), otherwise they do nothing.

**Holding a shortcut**: an action runs once per press. Only the ones that move in steps repeat with the key's autorepeat: `focus`, `swap`, `resize`, `ratio`, `key` and, of `media`, the volume and the brightness (`Action.repeats`; play/pause, next/previous and mute would flap or run through the tracks). The repeats keep the action of the press even if a modifier is released meanwhile ([Keyboard](03-keyboard.md#shortcuts-bindings)).

**Names**: config keys are camelCase (`reverseScroll`), key names and arguments snake_case (`caps_lock`, `mission_control`, `play_pause`), verbs kebab-case (`move-to-workspace`). `media next` / `previous` also accept the key names `next_track` / `previous_track`.

## Windows and layout

| Action | Arguments | Effect |
|---|---|---|
| `focus` | `left` \| `right` \| `up` \| `down` | Focus the nearest window in that direction among all visible ones (other displays and floating windows included). Windows overlapping on the perpendicular axis are preferred. |
| `swap` | `left` \| `right` \| `up` \| `down` | Move the focused window. In `columns` it stacks/unstacks/reorders (see [Tiling](06-tiling.md#columns-layout)); in other layouts it swaps place, weight and workspace with the neighbouring window (across displays too). Ignored for floating windows. |
| `swap master` | — | Swap the focused window with the first (master) window of its workspace. |
| `layout` | `tall` \| `wide` \| `columns` \| `monocle` \| `accordion` | Change the layout of the focused display (not saved to the file; remembered per display in `workspaces.json`). |
| `ratio` | signed number, e.g. `+0.05`, `-0.05` | Change the focused display's master ratio; clamped to 0.1…0.9. |
| `float` | — | Toggle the focused window between floating and tiled. From then on the user's choice beats config rules (`userOverride`). |
| `resize` | `width` \| `height` and points, e.g. `resize width +50` | Grow/shrink the focused window. Floating (tiling on): resized directly (minimum 160×100). Tiled: moves the master/column split or changes the window's share of the stack/column (see [Tiling](06-tiling.md#resize)). |
| `tiling` | — | Turn tiling on/off, written to `tiling.enabled` like the menu bar's switch (only at runtime when the file cannot be written). |
| `accordion` | — | Stack the focused workspace's windows as an accordion, or unstack them, on top of the current layout (see [Tiling](06-tiling.md#accordion-on-any-layout)). |
| `retile` | — | Recompute the layout now. |

## Workspaces and displays

| Action | Arguments | Effect |
|---|---|---|
| `workspace` | `<n>` (from 1) \| `back-and-forth` | Show workspace n on *its* display and focus it; `back-and-forth` returns to the last focused workspace. |
| `workspace-overview` | (none) | While the shortcut's key is held, a panel shows every workspace with its apps and the shortcut that shows it; releasing the key closes it. Bound to a mouse button, it opens and closes on each press. A click anywhere, HyperSpace's own windows included, closes it too. |
| `move-to-workspace` | `<n>` (from 1) | Move the focused window (only it) to workspace n. |
| `focus-display` | — | Focus the window of the workspace shown on the next display (wraps around). Needs more than one display. |
| `move-workspace-to-display` | — | Move the whole focused workspace (windows and arrangement) to the next display, where it is now "at home". Needs more than one display. |

Workspace numbers are 1-based; out-of-range values are ignored at runtime. The same commands are available as each workspace's `switch`/`move` (`workspaces[]`), which compile to `workspace n` and
`move-to-workspace n`. Details in [Workspaces and displays](07-workspaces-and-displays.md).

## Scratchpad

| Action | Arguments | Effect |
|---|---|---|
| `scratchpad` | `<App name or bundle id>` | Show/hide the app's scratchpad window, opening the app if needed. |
| `scratchpad` | (none) | Show/hide the windows sent to the scratchpad. |
| `move-to-scratchpad` | (none) | Send the focused window to the scratchpad, or from there back into the tiling of the current workspace. |
| `move-to-scratchpad` | `<App name or bundle id>` | Same for that app's window (opens the app if it is not running). This is the form Settings writes (*To tiling and back*). |

Details in [Scratchpad](08-scratchpad.md).

## Apps, commands, keys

| Action | Arguments | Effect |
|---|---|---|
| `launch` | `<App name or bundle id>` | Open or bring the app forward. The name resolves as for `scratchpad`: a bundle id, else a running app showing that name, else an `.app` of that name in `/Applications`, `/System/Applications`, `/System/Applications/Utilities`, `/Applications/Utilities`, `~/Applications`. If it is not found, or macOS cannot open it, an error is logged. |
| `shell` | `<command>` | Run the command with `/bin/sh -c`; stdout discarded; a command that fails (non-zero exit or a signal) is logged as an error with the end of its stderr; the process is tracked until it ends. Requires an argument. |
| `key` | `<combo>`, e.g. `key cmd+shift+4` | Send a synthetic key combination. Symbols are translated to the active layout ([Keyboard](03-keyboard.md#keyboard-layouts-and-symbols)). |
| `reload` | — | Reload `config.json`. |
| `none` | — | Does nothing: disables the key or button it is bound to. |

## Mouse, system and media

| Action | Arguments | Effect |
|---|---|---|
| `navigate` | `back` \| `forward` | Back/forward using the frontmost app's menu item ([Mouse](04-mouse.md#navigate-backforward)). |
| `system` | `mission_control` \| `app_windows` \| `show_desktop` | Mission Control, app windows, show desktop, via `CoreDockSendNotification` (works even when the system shortcuts are disabled or changed). |
| `media` | `play_pause` \| `next` \| `previous` \| `volume_up` \| `volume_down` \| `mute` \| `brightness_up` \| `brightness_down` | Media keys as `NX_SYSDEFINED` events (key down + key up). |
| `click` | modifiers, e.g. `click cmd` | Left click under the pointer with those modifiers. Empty argument = no modifiers; unknown modifier = error. |
| `dpi` | `next` \| `previous` \| `<n>` (1–5) | Switch the Logitech mouse to the next, previous or n-th preset of `mouse.dpi` (wraps around), with a short indicator on screen ([Mouse](04-mouse.md#dpi-presets-dpi)). Nothing when there are no presets or no such mouse is connected. |

## Typical error messages

| Message | Cause |
|---|---|
| `unknown action '…'` | verb not recognised |
| `expected left/right/up/down in '…'` | `focus`/`swap` without a valid direction |
| `unknown layout in '…'` | `layout` with a wrong name |
| `expected a number in '…'` | `ratio` without a number, or with one that is not finite (`inf`, `nan`) |
| `expected a workspace number in '…'` | `workspace`/`move-to-workspace` without a number ≥ 1 |
| `expected 'resize width\|height <points>' in '…'` | malformed `resize`, or points that are not finite |
| `missing argument in '…'` | `launch`/`shell`/`key` without an argument |
| `expected back/forward in '…'` | `navigate` |
| `unknown system action in '…'` / `unknown media key in '…'` | unknown argument |
| `expected next, previous or a preset number from 1 to 5 in '…'` | `dpi` |

## Removed actions

`display` (move the window to the next display) and `layout next` (next layout) were removed (commit `97e0738`): a config using them gets `unknown action 'display'` / `unknown layout in 'layout next'`.
To bring a window to another display use the **Move window here** shortcut of the workspace that lives on that display (`move-to-workspace n`); pick the layout from Settings or with the `layout …` action.
`focus-display` and `move-workspace-to-display` still exist.
