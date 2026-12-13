import CoreGraphics

/// Words the settings pages and the menu bar share: one feature reads the same wherever it shows.
enum Wording {
    /// Where the Accessibility permission is granted, as System Settings names it.
    static let accessibilityPane = "Privacy & Security → Accessibility"
    static let openSystemSettings = "Open System Settings…"
    static let editConfig = "Edit Config…"
    static let otherApp = "Other App…"
    /// A key cap that is recording.
    static let pressKeys = "Press keys…"
    /// A key cap recording a single key (the key a remap takes).
    static let pressKey = "Press a key…"
    static let anyApp = "Any app"
    /// No action: a trackpad edge or corner that does nothing.
    static let nothing = "Nothing"
    /// The app's state when the config has an error: the sidebar, General, the menu bar.
    static let needsAttention = "Needs attention"
    static let copyDebugInfo = "Copy Debug Info"
    /// The menu bar icon's tooltip while tiling is off ("HyperSpace — tiling is off").
    static let tilingIsOff = "tiling is off"
    /// The `dpi next` / `dpi previous` actions: ready-made actions of the buttons and corners,
    /// named by the Mouse page's footer too.
    static let nextDPIPreset = "Next DPI Preset"
    static let previousDPIPreset = "Previous DPI Preset"
    static let lockKeyboard = "Lock Keyboard"
    static let unlockKeyboard = "Unlock Keyboard"
    static let settings = "Settings…"
    static let quit = "Quit HyperSpace"
    static let restart = "Restart HyperSpace"

    /// What tiling does, on and off: the menu bar's Tiling item and the Tiling page.
    static let tilingOn = "Windows are arranged on each display"
    static let tilingOff = "Windows stay where you put them"

    /// The symbol of every warning and error.
    static let warningSymbol = "exclamationmark.triangle.fill"
}

/// The widths and gaps the settings pages repeat.
enum Metrics {
    /// Between a row's label and its control, and the least gap a `Spacer` keeps there.
    static let rowGap: CGFloat = 12
    /// Between the parts of a rule row (caps, arrow).
    static let ruleSpacing: CGFloat = 8
    static let keyCapHeight: CGFloat = 24
    /// The least width of a remap's key caps.
    static let keyCapWidth: CGFloat = 96
    /// The least width of a mouse button's cap, and of its action's.
    static let buttonCapWidth: CGFloat = 140
    static let actionCapWidth: CGFloat = 110
    /// The fixed width of a shortcut cap, so the columns of a `ShortcutGrid` line up.
    static let shortcutCapWidth: CGFloat = 112
    /// A workspace's name field in the grid, and the most it gets on its own line.
    static let nameWidth: CGFloat = 120
    static let nameMaxWidth: CGFloat = 160
    /// The most a workspace's display menu gets: a long name is truncated.
    static let displayMenuWidth: CGFloat = 160
    /// The least width of the app column of the scratchpad grid.
    static let appColumnWidth: CGFloat = 100
}

extension LayoutKind {
    /// The layout's name on the Tiling page.
    var displayName: String {
        switch self {
        case .tall: return "Tall"
        case .wide: return "Wide"
        case .columns: return "Columns"
        case .monocle: return "Monocle"
        case .accordion: return "Accordion"
        }
    }
}
