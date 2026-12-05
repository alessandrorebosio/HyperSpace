# 2. Configuration

## File, creation and reload

- **Path**: chosen by each user (`ConfigLocation`, read once at launch into `ConfigStore.url`):
  1. The path chosen in **Settings → General**: *Move…* moves the file there (replacing one already there, once the panel has asked), *Use Another File…* reads an existing file as it is and leaves the current one where it is. The choice is the `configPath` user default, so it can also be set from Terminal: `defaults write com.alessandrorebosio.HyperSpace configPath ~/dotfiles/hyperspace.json` (a folder means its `config.json`; `~` is your home folder and `~name/…` that user's), then quit and reopen HyperSpace. `defaults delete com.alessandrorebosio.HyperSpace configPath` goes back to the default.
  2. Otherwise `~/.config/hyperspace/config.json` if it exists;
  3. otherwise `~/.hyperspace/config.json` (where earlier versions kept it) if it exists;
  4. otherwise `~/.config/hyperspace/config.json`, written with the defaults.
  - A chosen file that does not exist is written there with the defaults. Moving away from `~/.hyperspace` removes that folder once empty; no other folder is ever removed. A symbolic link (a config kept in a dotfiles repository) is moved as the link.
- **Creation**: on first launch (or from *Edit Config…*) if the file is missing, the default config (`DefaultConfig.json`) is written. When the path is a symbolic link whose file is missing, the defaults are written where the link points: the link stays a link.
- **Automatic reload**: the file is watched with a kqueue `DispatchSource` (`write`, `extend`, `delete`, `rename`), at zero cost while untouched. Several events per save
  are coalesced with a 0.15 s delay. If the editor saves by atomic rename the watcher re-attaches itself; if the file is missing it looks again after 1 s, then less and less often (up to every 30 s), and loads the file as soon as it is back. A config that is a symbolic link is watched as a link too: pointing it at another file reloads the config from that one.
- **Manual reload**: the [`reload`](05-actions.md) action (`hyper+escape` in the default config).
- What a reload applies: HID remaps always; tap and tiling only with the Accessibility permission (see [Architecture](01-architecture.md)).
- **Edits from the UI**: the Settings window rewrites the file with `ConfigWriter` (only touched keys change, stable key order, one line per binding/remap);
  the watcher then applies it like a manual edit. Nothing is written when the new text is identical to the file, so a no-op edit causes no reload. A file that is there but cannot be read (its permissions) is never written over: the change is refused (`The config file cannot be read: check its permissions before changing settings`), as for a file with a syntax error. The file gets reformatted. **Unknown keys are preserved at section level only**: a key Settings does not know, in `keyboard`, `mouse`, `trackpad`, `tiling` or at the top, stays; but the lists Settings edits (`keyboard.remap`, `mouse.buttons`, `tiling.workspaces`, `tiling.assign`) are rebuilt from what the pages show, so an unknown key inside one of their entries is lost when that list is saved (`keyboard.bindings` is edited entry by entry and keeps them). A list that becomes empty is left out of the file. JSON has no comments.

## Errors

- Invalid JSON → `invalid JSON: …`; a wrong type or a missing required key names the place and what was expected (`Config.describe`): `keyboard.bindings[1].keys: expected text`, `keyboard.bindings[0]: missing "action"`.
- A blank file (empty, or only spaces and newlines) is an empty config, not an error: every default applies.
- Semantic errors (unknown action, key or layout, rule for a missing workspace, two workspaces with the same name, too many combinations…) → a `ConfigError` message.
- On error the menu bar icon becomes ⚠︎ (and is shown even when tiling is off), the top of the menu shows `Config error: …` (click: opens the file) and **the last valid
  config stays active**. The error clears on the next successful load.
- **An unknown key is an error**, wherever it is, so that a typo does not leave the default in place without a word: `unknown key 'keybaord'` at the top, `tiling: unknown key 'gaps'`, `keyboard.bindings[2]: unknown key 'acton'`. The keys known are those of [Full structure](#full-structure) (`ConfigKeys`, which also gives the order Settings writes them in); a trackpad corner other than the four is reported by its own message (below). A key set to `null` is known, and a value of the wrong kind gets the decoder's message (`keyboard: expected an object`). Settings keeps an unknown key it finds in a section (see *Edits from the UI*), so the error stays until the key is fixed or removed.
- A repeated binding (same key and modifiers) is not an error: **the last one wins**. Compile order: `keyboard.bindings` in order first, then workspace shortcuts (`switch`, `move`),
  which therefore win over an identical binding.

## Full structure

```json
{
  "keyboard": {
    "hyperKey": "caps_lock",
    "remap":    [ { "from": "...", "to": "...", "keyboard": "all" } ],
    "bindings": [ { "keys": "...", "action": "..." } ]
  },
  "mouse": {
    "reverseScroll": false,
    "dragModifier": "ctrl+alt",
    "dpi": [ 800, 1600, 3200 ],
    "buttons": [ { "button": 3, "modifiers": "", "action": "navigate back" } ]
  },
  "trackpad": {
    "edgeSliders": true,
    "leftEdge": "brightness",
    "rightEdge": "volume",
    "topEdge": "none",
    "bottomEdge": "seek",
    "corners": { "topRight": "media mute" }
  },
  "tiling": {
    "enabled": true,
    "layout": "columns",
    "gap": 8,
    "padding": 8,
    "masterRatio": 0.55,
    "accordionPadding": 30,
    "mouseFollowsFocus": true,
    "scratchpad": { "width": 0.6, "height": 0.7 },
    "floating": [ "com.apple.calculator" ],
    "floatingWindows": [ { "app": "com.autodesk.fusion360", "title": "Preferences" } ],
    "workspaces": [ { "name": "1", "switch": "meh+1", "move": "hyper+1", "display": "main" } ],
    "assign": [ { "app": "com.spotify.client", "workspace": "music" } ]
  }
}
```

Every section and key is optional.

### `keyboard`

| Key | Type | Default | Notes |
|---|---|---|---|
| `hyperKey` | string | — | Shorthand for `{ "from": <key>, "to": "hyper" }` on every keyboard, inserted first among the remaps. Saving from Settings converts it into a normal remap. |
| `remap[].from` | string | required | Physical key name ([key names](03-keyboard.md#key-names)). |
| `remap[].to` | string | required | A key, `none`, or a combination `mod+mod[+key]`. |
| `remap[].keyboard` | string | `all` | `all`, `builtin` (aliases `built-in`, `internal`), `external`, or part of the product name (case-insensitive). |
| `bindings[].keys` | string | required | `mod+mod+key`, the last token is the key. |
| `bindings[].action` | string | required | See [Actions](05-actions.md). |

### `mouse`

| Key | Type | Default | Notes |
|---|---|---|---|
| `reverseScroll` | bool | `false` | Reverses only notched wheels (not trackpad/Magic Mouse). |
| `dragModifier` | string | absent (off) | Modifiers only, e.g. `ctrl+alt`. Empty string = off. |
| `dpi` | int list | absent (off) | Up to 5 DPI presets (50–32000) for Logitech mice, cycled by the `dpi` action. See [Mouse](04-mouse.md#dpi-presets-dpi). |
| `buttons[].button` | int | required | **2 to 31** (0 and 1 are left/right click: error). 2 = middle, 3 = back, 4 = forward. |
| `buttons[].modifiers` | string | `""` | Modifiers only; the mapping applies only with exactly those. |
| `buttons[].action` | string | required | See [Actions](05-actions.md). |

### `trackpad`

| Key | Type | Default | Notes |
|---|---|---|---|
| `edgeSliders` | bool | `false` | One finger slid along an edge of the trackpad: up and down on the left and right edges, sideways on the top and bottom ones ([details](04-mouse.md#trackpad-edge-sliders-trackpad)). |
| `leftEdge` | string | `brightness` | `volume`, `brightness`, `seek` (the arrow keys) or `none`; anything else is a config error. |
| `rightEdge` | string | `volume` | The same. |
| `topEdge`, `bottomEdge` | string | `none` | The same, slid sideways. |
| `corners` | object | none | `topLeft`, `topRight`, `bottomLeft`, `bottomRight` → [action](05-actions.md), run by a double tap there ([details](04-mouse.md#trackpad-corners)); `none` or `""` leaves a corner out, another key is a config error. Independent of `edgeSliders`. |

### `tiling`

| Key | Type | Default | Validation |
|---|---|---|---|
| `enabled` | bool | `true` | — |
| `layout` | string | `columns` | `tall`, `wide`, `columns`, `monocle`, `accordion` (case-insensitive); anything else → error |
| `gap` | number | `8` | clamped to 0…64 |
| `padding` | number | `8` | clamped to 0…64 |
| `masterRatio` | number | `0.55` | clamped to 0.1…0.9 |
| `mouseFollowsFocus` | bool | `true` | The pointer follows the focus to another display, and goes to the middle of the display on a workspace switch. |
| `accordionPadding` | number | `30` | accordion layout: points of the windows behind the focused one visible on each side; clamped to 0…200 (the Settings slider has the same range). Settings writes it only once it is changed there (left out while never set) |
| `scratchpad.width` / `.height` | number | `0.6` / `0.7` | fractions of the display's visible area, clamped to 0.2…1 |
| `floating` | `[string]` | `[]` | Bundle ids that are never tiled |
| `floatingWindows[]` | `{ app?, title }` | `[]` | `title` required and non-empty (entries with an empty title are dropped); `app` absent or empty = any app |
| `workspaces[]` | `{ name?, switch?, move?, display? }` | `[]` | missing/empty `name` = 1-based position; two workspaces with the same name are an error; empty `switch`/`move` = no shortcut; `display` pins the workspace to a display: `"main"`, a number, a monitor name or UUID (see [Workspaces](07-workspaces-and-displays.md#pinned-workspaces)) |
| `assign[]` | `{ app, workspace }` | `[]` | `workspace` is a name or a 1-based number; if it does not exist → error |

The UI moves gap and padding in steps of 2; both are limited to 0–64 in the file as well (a larger or smaller value is clamped).

Workspace notes: with `workspaces` empty there are still `max(1, number of displays)` workspaces, with no shortcuts. If fewer workspaces are configured than displays there is still one per display;
those past the last configured are named by their number. See [Workspaces and displays](07-workspaces-and-displays.md).

## Default config

Written on first launch (`DefaultConfig.swift`):

```json
{
  "keyboard": {
    "remap": [ { "from": "caps_lock", "to": "hyper" } ],
    "bindings": [
      { "keys": "hyper+h", "action": "focus left" },
      { "keys": "hyper+j", "action": "focus down" },
      { "keys": "hyper+k", "action": "focus up" },
      { "keys": "hyper+l", "action": "focus right" },
      { "keys": "hyper+left",  "action": "swap left" },
      { "keys": "hyper+down",  "action": "swap down" },
      { "keys": "hyper+up",    "action": "swap up" },
      { "keys": "hyper+right", "action": "swap right" },
      { "keys": "hyper+return", "action": "swap master" },
      { "keys": "hyper+f", "action": "float" },
      { "keys": "hyper+a", "action": "accordion" },
      { "keys": "hyper+minus", "action": "ratio -0.05" },
      { "keys": "hyper+equal", "action": "ratio +0.05" },
      { "keys": "hyper+r", "action": "retile" },
      { "keys": "hyper+t", "action": "launch Terminal" },
      { "keys": "hyper+escape", "action": "reload" }
    ]
  },
  "mouse": {
    "reverseScroll": false,
    "dragModifier": "ctrl+alt",
    "buttons": [
      { "button": 3, "action": "navigate back" },
      { "button": 4, "action": "navigate forward" }
    ]
  },
  "tiling": {
    "enabled": true, "layout": "columns", "gap": 8, "padding": 8, "masterRatio": 0.55,
    "floating": [ "com.apple.systempreferences", "com.apple.calculator", "com.apple.ActivityMonitor" ]
  }
}
```

The default config defines **no** workspaces and no workspace/display shortcuts.

## Example

Three workspaces, assigned apps, a scratchpad and a few remaps:

```json
{
  "keyboard": {
    "remap": [
      { "from": "caps_lock", "to": "hyper" },
      { "from": "right_option", "to": "escape" },
      { "from": "left_command", "to": "left_option", "keyboard": "external" },
      { "from": "left_option",  "to": "left_command", "keyboard": "external" }
    ],
    "bindings": [
      { "keys": "hyper+h", "action": "focus left" },
      { "keys": "hyper+l", "action": "focus right" },
      { "keys": "hyper+tab", "action": "move-workspace-to-display" },
      { "keys": "hyper+x", "action": "move-to-scratchpad" },
      { "keys": "meh+x", "action": "scratchpad com.anthropic.claudefordesktop" },
      { "keys": "hyper+return", "action": "launch Terminal" }
    ]
  },
  "tiling": {
    "workspaces": [
      { "name": "1",     "switch": "meh+1", "move": "hyper+1" },
      { "name": "music", "switch": "meh+2", "move": "hyper+2" },
      { "name": "cad",   "switch": "meh+3", "move": "hyper+3" }
    ],
    "assign": [
      { "app": "com.spotify.client", "workspace": "music" },
      { "app": "com.autodesk.fusion360", "workspace": "cad" }
    ],
    "floatingWindows": [ { "title": "Picture-in-Picture" } ],
    "scratchpad": { "width": 0.6, "height": 0.7 }
  }
}
```

## What is not in the config

- **DPI preset in use**: a Mac preference (`UserDefaults`, key `mouseDPIPreset`): which of `mouse.dpi` is active, kept across launches.
- **Keyboard lock duration**: a Mac preference (`UserDefaults`, key `keyboardLockMinutes`; choices 1/3/5/10 minutes or never; default 3).
- **Workspace state**: `~/Library/Application Support/HyperSpace/workspaces.json` ([page 7](07-workspaces-and-displays.md#saved-state-and-restore)).
- **Per-display layout and master ratio**: changed by actions (`layout …`, `ratio …`); they are **not written** to the file but are kept per display UUID in `workspaces.json`, so they survive a restart and unplugging the monitor.
  A reload that changes `layout`/`masterRatio` clears the per-display values.
- **Tiling on/off**: the menu bar's *Tiling* item, the Settings switch and the `tiling` action all write `tiling.enabled`, so the choice lasts. Only when the file cannot be written (a syntax error) does the action toggle tiling until the next reload.
- **Settings window frame**: saved by AppKit (`HyperSpaceSettings`).
- **Launch at login**: handled by `SMAppService.mainApp`.
