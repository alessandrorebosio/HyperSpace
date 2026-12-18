# Changelog

All notable changes, per release. Dates are those of the release tag. The commit history has the full detail.

## [0.2.0] - 2026-12-14

### Added
- **Mouse DPI presets** for Logitech mice over HID++, switched with the `dpi` action, from the mouse's own DPI button, or by clicking a preset row in Settings. A reconnect re-sets a known mouse.
- Status menu: **Restart HyperSpace**, which quits as Quit does and opens the bundle again.
- Config: unknown keys are reported.
- Shell action: a command that fails is logged, with the end of what it wrote to stderr.
- MIT license.

### Changed
- Settings: a title bar that follows the page, with the page's name at its left edge; one way to edit a section and one parse per edit; shared rule list and page frame.
- Floating and non-resizable windows open in the middle of their display.
- Keyboard: refused remaps are tried again and shown in Settings.
- Menu bar and docs updated for DPI, unknown keys and shell failures.

### Fixed
- Event tap: no stray button release, no stuck button; a tap the system will not switch back on is made again.
- Trackpad: a resting finger no longer freezes the pointer.
- Tiling and workspaces: parked windows come back on a display, tiling off saves, resizes match the layout; a window is saved in one workspace's columns; a click selects its display's workspace, with no stray switch on the other.
- Device watcher notices an unplugged device.
- Status menu: the lock item does what it says and counts down while open; the DPI indicator stays when shown again while fading out.
- Memory is given back when Settings closes.

## [0.1.1] - 2026-12-01

### Fixed
- A series of window-manager, event-tap, trackpad and Settings bugs found by a codebase audit; late windows return to their saved columns; Settings no longer loses a change or drops an entry silently.
- AX notifications are registered on the app's AX queue, not the main thread.
- The app icon is built with `iconutil` so the 16 and 32 px sizes draw correctly.

### Changed
- Fewer Settings redraws, consistent labels and building blocks, less duplicated and dead code; the display check polls only with two or more displays.

## [0.1.0] - 2026-12-01

First release: keyboard mapper, mouse and trackpad actions, and a tiling window manager with virtual workspaces, displays and a scratchpad, in a single menu bar app. Requires the Accessibility permission only.

[0.2.0]: https://github.com/alessandrorebosio/HyperSpace/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/alessandrorebosio/HyperSpace/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/alessandrorebosio/HyperSpace/releases/tag/v0.1.0
