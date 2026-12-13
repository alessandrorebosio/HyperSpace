import CoreGraphics
import Foundation

struct ConfigError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// The JSON file as written by the user.
struct RawConfig: Decodable {
    struct Keyboard: Decodable {
        var hyperKey: String?
        var remap: [Remap]?
        var bindings: [Binding]?
    }
    struct Remap: Decodable {
        var from: String
        var to: String
        /// "all" (default), "builtin", "external" or part of a keyboard's product name.
        var keyboard: String?
    }
    struct Binding: Decodable {
        var keys: String
        var action: String
    }
    struct Mouse: Decodable {
        var reverseScroll: Bool?
        var dragModifier: String?
        var buttons: [Button]?
        /// DPI presets for Logitech mice (see `MouseDPI`), cycled by the `dpi` action.
        var dpi: [Int]?
    }
    /// Sliders along the edges of the trackpad, and actions on its corners.
    struct Trackpad: Decodable {
        var edgeSliders: Bool?
        var leftEdge: String?
        var rightEdge: String?
        var topEdge: String?
        var bottomEdge: String?
        /// Corner name (`topLeft`, …) → action, run by a double tap there.
        var corners: [String: String]?
    }
    struct Button: Decodable {
        var button: Int
        var modifiers: String?
        var action: String
    }
    struct Tiling: Decodable {
        var enabled: Bool?
        var layout: String?
        var gap: Double?
        var padding: Double?
        var masterRatio: Double?
        var floating: [String]?
        var floatingWindows: [FloatingWindow]?
        var workspaces: [Workspace]?
        var assign: [Assignment]?
        var mouseFollowsFocus: Bool?
        var scratchpad: Scratchpad?
        var accordionPadding: Double?
    }
    /// Size of scratchpad windows, as fractions of the display.
    struct Scratchpad: Decodable {
        var width: Double?
        var height: Double?
    }
    /// Windows whose title contains `title`, of `app` (bundle id) or of any app.
    struct FloatingWindow: Decodable {
        var app: String?
        var title: String
    }
    /// Windows of `app` (bundle id) open in workspace `workspace` (name or number).
    struct Assignment: Decodable {
        var app: String
        var workspace: String
    }
    struct Workspace: Decodable {
        var name: String?
        /// Shortcut that shows the workspace.
        var switchKeys: String?
        /// Shortcut that moves the focused window there.
        var move: String?
        /// The display the workspace is pinned to: "main", a number (1 = main display, then
        /// left to right), or the monitor's name or UUID.
        var display: String?

        enum CodingKeys: String, CodingKey {
            case name, move, display
            case switchKeys = "switch"
        }
    }

    var keyboard: Keyboard?
    var mouse: Mouse?
    var trackpad: Trackpad?
    var tiling: Tiling?
}

/// Lookup tables consumed by the event tap. Indexed by `slot(code, mods)`,
/// so matching an event is a single array read with no hashing or allocation.
struct TapConfig: Equatable {
    static let defaultReverseScroll = false
    /// Virtual key codes are below 128, mouse button numbers below 32.
    static let keyCodeCount = 128
    static let buttonCount = 32
    /// `Modifiers` fits in 4 bits: a slot is the code shifted left by them, plus the modifiers.
    private static let modifierBits = 4
    static let keySlots = keyCodeCount << modifierBits
    static let buttonSlots = buttonCount << modifierBits

    var keyTable = [Int16](repeating: -1, count: keySlots)
    var buttonTable = [Int16](repeating: -1, count: buttonSlots)
    var actions: [Action] = []
    /// Carrier key code → index in `carriers` (-1 when the key is not a carrier).
    var carrierTable = [Int8](repeating: -1, count: keyCodeCount)
    var carriers: [Carrier] = []
    var reverseScroll = TapConfig.defaultReverseScroll
    var dragModifier: Modifiers?
    /// Caps lock is remapped: keep the caps lock state off (see `CapsLock`).
    var suppressCapsLock = false
    /// The trackpad edge sliders or corners are on: pointer moves are watched, to hold the
    /// pointer still while a slider or a corner tap is in progress (`EventTap.setPointerHeld`).
    var holdsPointer = false
    /// A trackpad corner has an action: clicks are watched, to drop the ones a tap there
    /// makes with tap to click (`EventTap.setCornerClicksHeld`).
    var holdsCornerClicks = false

    static func slot(_ code: Int, _ mods: Modifiers) -> Int {
        code << modifierBits | Int(mods.rawValue)
    }

    mutating func bindKey(_ combo: KeyCombo, _ action: Action) {
        Self.bind(action, in: &keyTable, at: Self.slot(Int(combo.keyCode), combo.modifiers), actions: &actions)
    }

    /// What `combo` runs, if it is bound.
    func action(for combo: KeyCombo) -> Action? {
        let index = keyTable[Self.slot(Int(combo.keyCode), combo.modifiers)]
        return index >= 0 ? actions[Int(index)] : nil
    }

    mutating func bindButton(_ button: Int, _ mods: Modifiers, _ action: Action) {
        Self.bind(action, in: &buttonTable, at: Self.slot(button, mods), actions: &actions)
    }

    /// Puts `action` in a table slot. A slot already taken keeps its place in `actions` and
    /// gets the new action (the last binding wins) instead of leaving an action nobody reaches.
    private static func bind(_ action: Action, in table: inout [Int16], at slot: Int, actions: inout [Action]) {
        if table[slot] >= 0 {
            actions[Int(table[slot])] = action
        } else {
            actions.append(action)
            table[slot] = Int16(actions.count - 1)
        }
    }

    /// A key remapped (in HID) onto `keyCode` that the tap turns into a combination.
    struct Carrier: Equatable {
        let modifiers: Modifiers
        /// Pressed together with the modifiers; nil for modifier-only combinations (held instead).
        let keyCode: UInt16?
    }

    /// The same config with the key of every combination typed on the key `layout` gives it
    /// (a symbol such as "-" sits elsewhere on other layouts).
    func translated(_ layout: (UInt16) -> UInt16) -> TapConfig {
        var copy = self
        copy.carriers = carriers.map { Carrier(modifiers: $0.modifiers, keyCode: $0.keyCode.map(layout)) }
        return copy
    }

    mutating func addCarrier(keyCode: UInt16, _ carrier: Carrier) {
        carriers.append(carrier)
        carrierTable[Int(keyCode)] = Int8(carriers.count - 1)
    }

    /// Only subscribe to the event types that are actually used: an unused
    /// feature costs nothing, and with an empty config no tap is installed at all.
    var eventMask: CGEventMask {
        var mask: CGEventMask = 0
        func add(_ type: CGEventType) { mask |= CGEventMask(1) << type.rawValue }
        if !carriers.isEmpty || suppressCapsLock || keyTable.contains(where: { $0 >= 0 }) {
            add(.keyDown); add(.keyUp)
        }
        if suppressCapsLock {
            add(.flagsChanged)
        }
        if carriers.contains(where: { $0.keyCode == nil }) {
            // Held combination modifiers also apply to clicks (e.g. ⌃⌥⇧-click), to the drag
            // between a press and its release, and to the wheel.
            add(.leftMouseDown); add(.leftMouseUp); add(.rightMouseDown); add(.rightMouseUp)
            add(.otherMouseDown); add(.otherMouseUp)
            add(.leftMouseDragged); add(.rightMouseDragged); add(.otherMouseDragged)
            add(.scrollWheel)
        }
        if buttonTable.contains(where: { $0 >= 0 }) {
            add(.otherMouseDown); add(.otherMouseDragged); add(.otherMouseUp)
        }
        if reverseScroll {
            add(.scrollWheel)
        }
        if holdsPointer {
            add(.mouseMoved)
        }
        if holdsCornerClicks {
            add(.leftMouseDown); add(.leftMouseUp); add(.rightMouseDown); add(.rightMouseUp)
        }
        if dragModifier != nil {
            add(.leftMouseDown); add(.leftMouseDragged); add(.leftMouseUp)
            add(.rightMouseDown); add(.rightMouseDragged); add(.rightMouseUp)
        }
        return mask
    }
}

struct TilingConfig: Equatable {
    /// The defaults of every option, shared by the config parser and the settings pages.
    static let defaultEnabled = true
    static let defaultLayout = LayoutKind.columns
    static let defaultGap: CGFloat = 8
    static let defaultPadding: CGFloat = 8
    static let defaultMasterRatio: CGFloat = 0.55
    /// What the config accepts (and the settings sliders offer) for the gap and the padding.
    static let spacingRange: ClosedRange<CGFloat> = 0...64
    /// The share of the screen the master area takes.
    static let ratioRange: ClosedRange<CGFloat> = 0.1...0.9
    static let defaultMouseFollowsFocus = true
    static let defaultScratchpadSize = CGSize(width: 0.6, height: 0.7)
    static let defaultAccordionPadding: CGFloat = 30
    static let accordionPaddingRange: ClosedRange<CGFloat> = 0...200
    /// Scratchpad windows' width and height, as fractions of the display.
    static let scratchpadRange: ClosedRange<CGFloat> = 0.2...1

    var enabled = TilingConfig.defaultEnabled
    var layout = TilingConfig.defaultLayout
    var gap = TilingConfig.defaultGap
    var padding = TilingConfig.defaultPadding
    var masterRatio = TilingConfig.defaultMasterRatio
    var floating: Set<String> = []
    var floatingWindows: [FloatingWindowRule] = []
    /// Workspace names. The window manager adds unnamed ones so that every display has one:
    /// empty means one implicit workspace per display.
    var workspaces: [String] = []
    /// Bundle id → workspace index for windows to open in.
    var assignments: [String: Int] = [:]
    /// Workspace index → the display it is pinned to (see `ScreenInfo.pinned`).
    var pins: [Int: String] = [:]
    /// Moving the focus to another display brings the pointer along.
    var mouseFollowsFocus = TilingConfig.defaultMouseFollowsFocus
    /// Scratchpad windows' size, as fractions of the display's visible area.
    var scratchpadSize = TilingConfig.defaultScratchpadSize
    /// Accordion layout: how much of the windows behind the focused one shows on each side.
    var accordionPadding = TilingConfig.defaultAccordionPadding
    /// Workspace index → the shortcut that shows it, as written in the config (the last one wins).
    var switchKeys: [Int: String] = [:]
}

/// Windows that float by title (a dialog, an app's own settings), of one app or any.
struct FloatingWindowRule: Hashable {
    var app: String?
    /// Case-insensitive substring of the window title.
    var title: String

    func matches(app bundleID: String?, title windowTitle: String?) -> Bool {
        guard app == nil || app == bundleID, let windowTitle, !title.isEmpty else { return false }
        return windowTitle.range(of: title, options: .caseInsensitive) != nil
    }
}

extension TilingConfig {
    /// A number option as written in the file (or read by Settings): limited to `range`, the
    /// default when missing.
    static func value(_ value: Double?, _ range: ClosedRange<CGFloat>, _ fallback: CGFloat) -> CGFloat {
        value.map { CGFloat($0).clamped(to: range) } ?? fallback
    }

    /// A title rule as written in the file or typed in Settings: dropped when its title is
    /// empty; an empty app means any app.
    static func floatingRule(app: String?, title: String) -> FloatingWindowRule? {
        guard !title.isEmpty else { return nil }
        return FloatingWindowRule(app: app?.nilIfEmpty, title: title)
    }

    /// The name of a workspace: the one given, or its 1-based position when none (or empty).
    static func workspaceName(_ name: String?, at index: Int) -> String {
        name?.nilIfEmpty ?? "\(index + 1)"
    }

    /// The workspace an app rule points at among `names`: by name, else by 1-based number.
    static func workspaceIndex(_ text: String, names: [String]) -> Int? {
        names.firstIndex(of: text) ?? Int(text).map { $0 - 1 }.flatMap { names.indices.contains($0) ? $0 : nil }
    }

    /// Whether a window floats: its app is floating, or a title rule matches it.
    func floats(app bundleID: String?, title: String?) -> Bool {
        if let bundleID, floating.contains(bundleID) { return true }
        return floatingWindows.contains { $0.matches(app: bundleID, title: title) }
    }
}

/// What sliding a finger along an edge of the trackpad changes.
enum EdgeAction: String, CaseIterable, ConfigNamed {
    case volume
    case brightness
    /// The right and left arrow keys: seeks a video forward or back, moves an editor's playhead.
    case seek
    case none
}

/// A corner of the trackpad, as written in the config.
enum TrackpadCorner: String, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// The edge sliders of the trackpad (one finger slid along an edge: left, right, top or bottom)
/// and its corners (an action run by a double tap with one finger).
struct TrackpadConfig: Equatable {
    static let defaultEdgeSliders = false
    static let defaultLeftEdge = EdgeAction.brightness
    static let defaultRightEdge = EdgeAction.volume
    static let defaultTopEdge = EdgeAction.none
    static let defaultBottomEdge = EdgeAction.none

    var edgeSliders = TrackpadConfig.defaultEdgeSliders
    var leftEdge = TrackpadConfig.defaultLeftEdge
    var rightEdge = TrackpadConfig.defaultRightEdge
    var topEdge = TrackpadConfig.defaultTopEdge
    var bottomEdge = TrackpadConfig.defaultBottomEdge
    /// Only corners with an action (`none` leaves a corner out).
    var corners: [TrackpadCorner: Action] = [:]

    /// Whether any edge does something.
    var slidersActive: Bool { edgeSliders && [leftEdge, rightEdge, topEdge, bottomEdge].contains { $0 != .none } }
    /// Whether the sliders or a corner do something: with nothing to do the trackpads are not watched.
    var isActive: Bool { slidersActive || !corners.isEmpty }

    /// An edge as written in the file: `fallback` when missing or empty, nil when unknown.
    static func edge(_ text: String?, default fallback: EdgeAction) -> EdgeAction? {
        guard let text, !text.isEmpty else { return fallback }
        return EdgeAction(configText: text)
    }
}

extension RawConfig.Remap {
    /// The remap rules with `hyperKey` first, as the remap to "hyper" on every keyboard it is
    /// shorthand for (the config and the Keyboard page read it the same way).
    static func withHyperKey(_ remaps: [RawConfig.Remap], hyperKey: String?) -> [RawConfig.Remap] {
        guard let hyperKey, !hyperKey.isEmpty else { return remaps }
        return [RawConfig.Remap(from: hyperKey, to: "hyper", keyboard: nil)] + remaps
    }
}

/// Validated, compiled configuration.
struct Config {
    var remaps: [RemapRule] = []
    var tap = TapConfig()
    var tiling = TilingConfig()
    var trackpad = TrackpadConfig()
    /// `mouse.dpi`: none leaves the mice alone.
    var dpiPresets: [Int] = []

    static let maxDPIPresets = 5
    static let dpiRange = 50...32000

    static func load(from url: URL) throws -> Config {
        try parse(Data(contentsOf: url))
    }

    /// The config a file's bytes hold. A key the file does not know is an error too: a typo
    /// (`"gaps"`) would otherwise leave the default in place without a word.
    static func parse(_ data: Data) throws -> Config {
        // A blank file is an empty config, as it is for the settings (`ConfigWriter.parseFile`).
        if ConfigWriter.isBlank(data) { return try Config(RawConfig()) }
        // The keys first: a misspelt required key ("acton") is better named than missing.
        // Invalid JSON is left to the decoder, which says where.
        if let json = try? JSONSerialization.jsonObject(with: data), let error = ConfigKeys.file.unknownKey(in: json) {
            throw error
        }
        let raw: RawConfig
        do {
            raw = try JSONDecoder().decode(RawConfig.self, from: data)
        } catch let error as DecodingError {
            throw ConfigError(Self.describe(error))
        }
        return try Config(raw)
    }

    /// A decoding error in the words of the file: where, and what was expected
    /// ("keyboard.bindings[3].keys: expected text").
    static func describe(_ error: DecodingError) -> String {
        func path(_ codingPath: [CodingKey]) -> String {
            codingPath.reduce("") { text, key in
                if let index = key.intValue { return text + "[\(index)]" }
                return text.isEmpty ? key.stringValue : text + "." + key.stringValue
            }
        }
        func expected(_ type: Any.Type) -> String {
            switch type {
            case is String.Type: return "text"
            case is Bool.Type: return "true or false"
            case is Int.Type, is Double.Type, is CGFloat.Type: return "a number"
            case is [Any].Type: return "a list"
            default:
                let name = "\(type)"
                return name.hasPrefix("Array") ? "a list" : "an object"
            }
        }
        func at(_ context: DecodingError.Context) -> String {
            let where_ = path(context.codingPath)
            return where_.isEmpty ? "" : where_ + ": "
        }
        switch error {
        case .dataCorrupted(let context):
            if context.codingPath.isEmpty {
                return "invalid JSON: \(context.underlyingError?.localizedDescription ?? context.debugDescription)"
            }
            return "\(at(context))\(context.debugDescription)"
        case .typeMismatch(let type, let context):
            return "\(at(context))expected \(expected(type))"
        case .valueNotFound(let type, let context):
            return "\(at(context))expected \(expected(type)), found null"
        case .keyNotFound(let key, let context):
            let parent = path(context.codingPath)
            return "\(parent.isEmpty ? "" : parent + ": ")missing \"\(key.stringValue)\""
        @unknown default:
            return "invalid config: \(error)"
        }
    }

    init(_ raw: RawConfig) throws {
        let keyboard = raw.keyboard

        // Shortcuts first: carrier keys for combinations must avoid every key they use.
        var boundKeyCodes = Set<UInt16>()
        func bind(_ keys: String, _ action: Action) throws {
            let combo = try KeyCombo.parse(keys)
            boundKeyCodes.insert(combo.keyCode)
            tap.bindKey(combo, action)
            if case .workspace(let index) = action { tiling.switchKeys[index] = keys }
        }
        for binding in keyboard?.bindings ?? [] {
            try bind(binding.keys, try Action.parse(binding.action))
        }
        if let tiling = raw.tiling {
            for (keys, action) in try parseTiling(tiling) { try bind(keys, action) }
        }
        // The last binding on the same keys wins: the overview shows a workspace's shortcut
        // only while it still switches to it.
        tiling.switchKeys = tiling.switchKeys.filter { index, keys in
            (try? KeyCombo.parse(keys)).flatMap { tap.action(for: $0) } == .workspace(index)
        }
        if let mouse = raw.mouse {
            try parseMouse(mouse)
        }
        if let trackpad = raw.trackpad {
            try parseTrackpad(trackpad)
        }
        tap.holdsPointer = self.trackpad.isActive
        tap.holdsCornerClicks = !self.trackpad.corners.isEmpty

        let rawRemaps = RawConfig.Remap.withHyperKey(keyboard?.remap ?? [], hyperKey: keyboard?.hyperKey)
        let parsed = try rawRemaps.map { remap -> (from: KeyInfo, to: RemapTarget, target: KeyboardTarget) in
            guard let from = KeyCodes.lookup(remap.from) else { throw ConfigError("unknown key '\(remap.from)' in remap") }
            return (from, try RemapTarget.parse(remap.to), KeyboardTarget(remap.keyboard))
        }

        // A carrier must not share its HID usage or its key code with any key the config
        // uses: the tap tells keys apart by key code, and some keys share one (`print_screen`
        // and F13, `scroll_lock` and F14, `pause` and F15).
        var usedHID = Set<UInt64>()
        var usedCodes = boundKeyCodes
        for item in parsed {
            usedHID.insert(item.from.hidUsage)
            // A hex source ("0x46") has no key code of its own: the one of the key with its usage.
            if let code = item.from.keyCode ?? KeyCodes.keyCode(forHID: item.from.hidUsage) { usedCodes.insert(code) }
            if case .key(let hid) = item.to {
                usedHID.insert(hid)
                if let code = KeyCodes.keyCode(forHID: hid) { usedCodes.insert(code) }
            }
        }
        var pool = CarrierPool(excludingHID: usedHID, keyCodes: usedCodes)
        for item in parsed {
            switch item.to {
            case .key(let hid):
                remaps.append(RemapRule(from: item.from.hidUsage, to: hid, target: item.target))
            case .combination(let mods, let keyCode, _):
                let (carrier, carrierCode, isNew) = try pool.carrier(for: "\(mods.rawValue)-\(keyCode.map(String.init) ?? "")")
                if isNew { tap.addCarrier(keyCode: carrierCode, .init(modifiers: mods, keyCode: keyCode)) }
                remaps.append(RemapRule(from: item.from.hidUsage, to: carrier.hidUsage, target: item.target))
            }
        }
        let capsLock = KeyCodes.lookup("caps_lock")?.hidUsage
        tap.suppressCapsLock = remaps.contains { $0.from == capsLock }
    }

    private mutating func parseTrackpad(_ raw: RawConfig.Trackpad) throws {
        func edge(_ text: String?, _ fallback: EdgeAction, _ key: String) throws -> EdgeAction {
            guard let action = TrackpadConfig.edge(text, default: fallback) else {
                throw ConfigError("\(key) must be volume, brightness, seek or none (got '\(text ?? "")')")
            }
            return action
        }
        trackpad.edgeSliders = raw.edgeSliders ?? TrackpadConfig.defaultEdgeSliders
        trackpad.leftEdge = try edge(raw.leftEdge, TrackpadConfig.defaultLeftEdge, "leftEdge")
        trackpad.rightEdge = try edge(raw.rightEdge, TrackpadConfig.defaultRightEdge, "rightEdge")
        trackpad.topEdge = try edge(raw.topEdge, TrackpadConfig.defaultTopEdge, "topEdge")
        trackpad.bottomEdge = try edge(raw.bottomEdge, TrackpadConfig.defaultBottomEdge, "bottomEdge")
        for (name, text) in raw.corners ?? [:] {
            guard let corner = TrackpadCorner(rawValue: name) else {
                throw ConfigError("unknown trackpad corner '\(name)' (topLeft, topRight, bottomLeft or bottomRight)")
            }
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let action = try Action.parse(text)
            if action != .none { trackpad.corners[corner] = action }
        }
    }

    private mutating func parseMouse(_ mouse: RawConfig.Mouse) throws {
        tap.reverseScroll = mouse.reverseScroll ?? TapConfig.defaultReverseScroll
        if let drag = mouse.dragModifier, !drag.isEmpty {
            let modifiers = try Modifiers.parse(drag)
            // Only spaces parse to no modifier at all ("+" is refused by the parser): that would
            // make every plain click a window drag.
            guard !modifiers.isEmpty else { throw ConfigError("dragModifier names no modifier (got '\(drag)')") }
            tap.dragModifier = modifiers
        }
        for button in mouse.buttons ?? [] {
            // 0 and 1 are left/right click: remapping them would make the mouse unusable.
            guard (2..<TapConfig.buttonCount).contains(button.button) else {
                throw ConfigError("mouse button must be between 2 and \(TapConfig.buttonCount - 1) (got \(button.button))")
            }
            tap.bindButton(button.button, try Modifiers.parse(button.modifiers ?? ""), try Action.parse(button.action))
        }
        dpiPresets = try Self.dpiPresets(mouse.dpi ?? [])
    }

    /// The DPI presets as written, checked: at most `maxDPIPresets`, each in `dpiRange`.
    static func dpiPresets(_ values: [Int]) throws -> [Int] {
        guard values.count <= maxDPIPresets else {
            throw ConfigError("mouse.dpi has at most \(maxDPIPresets) presets (got \(values.count))")
        }
        if let wrong = values.first(where: { !dpiRange.contains($0) }) {
            throw ConfigError("mouse.dpi presets must be between \(dpiRange.lowerBound) and \(dpiRange.upperBound) (got \(wrong))")
        }
        return values
    }

    /// Fills `tiling` and returns the workspace shortcuts to bind.
    private mutating func parseTiling(_ raw: RawConfig.Tiling) throws -> [(String, Action)] {
        var shortcuts: [(String, Action)] = []
        typealias Defaults = TilingConfig
        let clamped = TilingConfig.value
        tiling.enabled = raw.enabled ?? Defaults.defaultEnabled
        if let layout = raw.layout {
            guard let kind = LayoutKind(configText: layout) else { throw ConfigError("unknown layout '\(layout)'") }
            tiling.layout = kind
        }
        tiling.gap = clamped(raw.gap, Defaults.spacingRange, Defaults.defaultGap)
        tiling.padding = clamped(raw.padding, Defaults.spacingRange, Defaults.defaultPadding)
        tiling.masterRatio = clamped(raw.masterRatio, Defaults.ratioRange, Defaults.defaultMasterRatio)
        tiling.floating = Set(raw.floating ?? [])
        tiling.floatingWindows = (raw.floatingWindows ?? []).compactMap { TilingConfig.floatingRule(app: $0.app, title: $0.title) }
        tiling.mouseFollowsFocus = raw.mouseFollowsFocus ?? Defaults.defaultMouseFollowsFocus
        tiling.accordionPadding = clamped(raw.accordionPadding, Defaults.accordionPaddingRange, Defaults.defaultAccordionPadding)
        tiling.scratchpadSize = CGSize(width: clamped(raw.scratchpad?.width, Defaults.scratchpadRange, Defaults.defaultScratchpadSize.width),
                                       height: clamped(raw.scratchpad?.height, Defaults.scratchpadRange, Defaults.defaultScratchpadSize.height))
        for (index, workspace) in (raw.workspaces ?? []).enumerated() {
            tiling.workspaces.append(TilingConfig.workspaceName(workspace.name, at: index))
            if let keys = workspace.switchKeys, !keys.isEmpty { shortcuts.append((keys, .workspace(index))) }
            if let keys = workspace.move, !keys.isEmpty { shortcuts.append((keys, .moveToWorkspace(index))) }
            if let display = workspace.display?.trimmingCharacters(in: .whitespaces), !display.isEmpty {
                tiling.pins[index] = display
            }
        }
        let names = tiling.workspaces
        if let twice = names.enumerated().first(where: { names.firstIndex(of: $0.element) != $0.offset }) {
            throw ConfigError("two workspaces are named '\(twice.element)'")
        }
        for rule in raw.assign ?? [] {
            guard let index = TilingConfig.workspaceIndex(rule.workspace, names: names) else {
                throw ConfigError("app rule for \(rule.app): no workspace named '\(rule.workspace)'")
            }
            tiling.assignments[rule.app] = index
        }
        return shortcuts
    }
}
