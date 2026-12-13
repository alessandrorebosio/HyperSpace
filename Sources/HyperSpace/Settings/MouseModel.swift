import AppKit
import Combine

/// State of the mouse settings. Every change is written to the config file at once (a DPI
/// preset shortly after its last step); the config watcher then applies it to the event tap.
final class MouseModel: ObservableObject, RuleListModel {
    struct Rule: RecordedRule {
        var id = UUID()
        /// CGEvent button number: 2 = middle, 3 = back, 4 = forward, …
        var button: Int?
        var modifiers: Modifiers
        /// An action string: "key cmd+left_bracket", "none", or anything from the config.
        var action: String
        /// Modifiers as written in the file when they do not parse: written back as they were,
        /// not dropped (which would make the rule fire without them), until the button is recorded again.
        var invalidModifiers: String?

        init(button: Int?, modifiers: Modifiers, action: String, invalidModifiers: String? = nil) {
            self.button = button
            self.modifiers = modifiers
            self.action = action
            self.invalidModifiers = invalidModifiers
        }

        init() {
            self.init(button: nil, modifiers: [], action: "")
        }

        var isComplete: Bool { button != nil && !action.isEmpty }
        var hasSecondPart: Bool { !action.isEmpty }

        /// What the rule is, to keep its id across reloads.
        var key: [String] { [button.map(String.init) ?? "", String(modifiers.rawValue), invalidModifiers ?? "", action] }

        /// Whether `other` fires on the same click: same button, same modifiers (or the same
        /// unparsed text, which the config rejects alike).
        func sameTrigger(as other: Rule) -> Bool {
            button == other.button && modifiers == other.modifiers && invalidModifiers == other.invalidModifiers
        }
    }

    /// `.first`: the mouse button; `.second`: its action.
    typealias Field = RulePart

    /// A DPI preset: its own id, so a row keeps meaning the same preset while presets are
    /// added, removed or reloaded.
    struct DPIPreset: Identifiable, Equatable {
        var id = UUID()
        var value: Int
    }

    /// Set through `RuleListModel` and `load` only.
    @Published var rules: [Rule] = []
    @Published private(set) var reverseScroll = TapConfig.defaultReverseScroll
    /// `mouse.dpi`, in the file's order.
    @Published private(set) var dpiPresets: [DPIPreset] = []
    /// The mice whose DPI can be set (Logitech, over HID++), and the preset in use (`MouseDPI`).
    @Published private(set) var dpiMice: [MouseDPI.Mouse] = []
    @Published private(set) var activeDPIPreset = 0
    private var dpiObserver: NotificationObserver?
    /// A preset's new value is saved shortly after the last step: one write, one reload of
    /// the config and one change of the mouse's DPI, not one per step.
    private let dpiSave = Debouncer(delay: 0.6)
    /// The values stepped to and not saved yet, and the preset stepped last (it becomes the one
    /// in use once saved).
    private var adjustedDPI: [UUID: Int] = [:]
    private var lastAdjustedDPI: UUID?
    /// The cap being recorded: its own object, so starting or ending a capture redraws the
    /// rows, not the page.
    let capture: FieldCapture<Field>
    private let mouseDPI: MouseDPI

    /// What the page writes, as loaded: each part is written only once it differs.
    struct Snapshot {
        var reverseScroll: Bool
        var dpi: [Int]
        /// The complete mappings, in the file's form.
        var buttons: [[String: Any]]
    }

    var sync = FileSync<Snapshot>(SyncedSlice(sections: "mouse"))
    /// Mappings of the file the page cannot show (no button or no action, written by hand).
    var unshownEntries: [[String: Any]] = []
    static let duplicateWarning = "Another mapping uses the same button and modifiers"

    /// `config`: the file as `ConfigWriter.readIfValid()` returns it.
    init(eventTap: EventTap, mouseDPI: MouseDPI, config: [String: Any]) {
        self.mouseDPI = mouseDPI
        capture = FieldCapture(recorder: ShortcutRecorder(eventTap: eventTap))
        // A capture that ends with nothing recorded: a mapping left incomplete goes (it was
        // never saved), except the one whose action is recorded next.
        capture.onEnd = { [weak self] next in self?.captureEnded(next: next) }
        load(config)
        refreshDPI()
        dpiObserver = NotificationObserver(MouseDPI.didChange) { [weak self] _ in
            self?.refreshDPI()
        }
    }

    /// A button is being recorded or a preset stepped: a reload now would undo it.
    var isEditing: Bool { capture.field != nil || dpiSave.isPending }

    /// The window closes: recording ends, a preset just stepped is saved.
    func close() {
        stopCapture()
        commitDPIPresets()
    }

    // MARK: - DPI

    private func refreshDPI() {
        assignIfChanged(mouseDPI.mice, to: &dpiMice)
        assignIfChanged(mouseDPI.active, to: &activeDPIPreset)
    }

    /// What the presets step by: the first mouse's step, else 50.
    var dpiStep: Int { dpiMice.first?.range.step ?? 50 }

    /// The DPI the presets can take: the first mouse's, else what the config accepts.
    var dpiBounds: ClosedRange<Int> {
        guard let range = dpiMice.first?.range else { return Config.dpiRange }
        return range.minimum...range.maximum
    }

    var canAddDPIPreset: Bool { dpiPresets.count < Config.maxDPIPresets }

    func addDPIPreset() {
        guard canAddDPIPreset else { return }
        commitDPIPresets()
        // Counted again inside the edit: a reload that comes first may have added some.
        edit {
            guard canAddDPIPreset else { return }
            dpiPresets.append(DPIPreset(value: Self.newPreset(after: dpiPresets.map(\.value), bounds: dpiBounds)))
        }
    }

    /// A step of a preset's stepper: shown at once, saved shortly after the last step; the
    /// preset then becomes the one in use, so the mouse takes the value saved.
    func setDPIPreset(_ value: Int, for id: UUID) {
        guard let index = dpiPresets.firstIndex(where: { $0.id == id }), dpiPresets[index].value != value else { return }
        dpiPresets[index].value = value
        adjustedDPI[id] = value
        lastAdjustedDPI = id
        dpiSave.schedule { [weak self] in self?.commitDPIPresets() }
    }

    /// Saves the presets stepped (also before another change, and when the window closes).
    func commitDPIPresets() {
        dpiSave.cancel()
        guard !adjustedDPI.isEmpty else { return }
        let adjusted = adjustedDPI, used = lastAdjustedDPI
        adjustedDPI = [:]
        lastAdjustedDPI = nil
        // After a reload that waited for the stepper, the presets still there get the values
        // stepped to; one the file removed meanwhile stays removed.
        let saved = edit {
            for (id, value) in adjusted { dpiPresets.update(id: id) { $0.value = value } }
        }
        if saved, let used, let index = dpiPresets.firstIndex(where: { $0.id == used }) {
            mouseDPI.select(index, of: dpiPresets.map(\.value))
        }
    }

    /// Removes a preset; the one in use stays in use (when it is the one removed, its
    /// neighbour takes over: the next one, else the one before).
    func removeDPIPreset(_ id: UUID) {
        commitDPIPresets()
        let active = activeDPIPreset
        var newActive: Int?
        // The preset is looked for inside the edit: a reload that comes first may have moved it.
        let saved = edit {
            guard let index = dpiPresets.firstIndex(where: { $0.id == id }) else { return }
            dpiPresets.remove(at: index)
            newActive = Self.activeAfterRemoving(index, active: active, remaining: dpiPresets.count)
        }
        if saved, let newActive, newActive != active { mouseDPI.select(newActive, of: dpiPresets.map(\.value)) }
    }

    /// Makes preset `index` the one in use now (it is not part of the file).
    func useDPIPreset(_ index: Int) {
        mouseDPI.select(index)
    }

    /// A new preset: 800 for the first, then twice the last one, within `bounds`.
    static func newPreset(after presets: [Int], bounds: ClosedRange<Int>) -> Int {
        let value = presets.last.map { $0 * 2 } ?? 800
        return min(max(value, bounds.lowerBound), bounds.upperBound)
    }

    /// The index of the preset in use once preset `removed` goes, `remaining` being left: the
    /// same preset when another one goes, else the next one, or the one before for the last.
    static func activeAfterRemoving(_ removed: Int, active: Int, remaining: Int) -> Int {
        if removed < active { return active - 1 }
        return max(0, min(active, remaining - 1))
    }

    /// The presets of the file (`values`), keeping the ids of the rows shown for the same
    /// values. A row is matched by the value the file had for it (`loaded`, the presets as
    /// last loaded or saved, when they line up with the rows), so a preset stepped and not
    /// saved yet keeps its row.
    static func presets(_ values: [Int], replacing current: [DPIPreset], loaded: [Int]?) -> [DPIPreset] {
        let keys = loaded.flatMap { $0.count == current.count ? $0 : nil } ?? current.map(\.value)
        let ids = reusedIDs(for: values, from: zip(keys, current).map { ($0, $1.id) })
        return zip(values, ids).map { DPIPreset(id: $1, value: $0) }
    }

    // MARK: - Editing

    /// Ready-made actions for mouse buttons, grouped for the menu.
    static let presets: [(group: String, items: [(name: String, action: String)])] = [
        ("Navigation", [
            ("Back", "navigate back"),
            ("Forward", "navigate forward"),
        ]),
        ("Browser", [
            ("Open Link in New Tab", "click cmd"),
            ("Reload Page", "key cmd+r"),
            ("New Tab", "key cmd+t"),
            ("Close Tab", "key cmd+w"),
            ("Reopen Closed Tab", "key shift+cmd+t"),
            ("Next Tab", "key ctrl+tab"),
            ("Previous Tab", "key ctrl+shift+tab"),
        ]),
        ("Edit", [
            ("Copy", "key cmd+c"),
            ("Paste", "key cmd+v"),
            ("Cut", "key cmd+x"),
            ("Undo", "key cmd+z"),
            ("Redo", "key shift+cmd+z"),
            ("Zoom In", "key cmd+="),
            ("Zoom Out", "key cmd+-"),
        ]),
        ("System", [
            ("Mission Control", "system mission_control"),
            ("App Windows", "system app_windows"),
            ("Show Desktop", "system show_desktop"),
            ("Spotlight", "key cmd+space"),
            ("Screenshot", "key shift+cmd+5"),
            ("Toggle Full Screen", "key ctrl+cmd+f"),
            ("Lock Screen", "key ctrl+cmd+q"),
        ]),
        ("Pointer Speed", dpiActions.map { (name: $0.title, action: $0.action) }),
        ("Media", [
            ("Play / Pause", "media play_pause"),
            ("Next Track", "media next"),
            ("Previous Track", "media previous"),
            ("Volume Up", "media volume_up"),
            ("Volume Down", "media volume_down"),
            ("Mute", "media mute"),
            ("Brightness Up", "media brightness_up"),
            ("Brightness Down", "media brightness_down"),
        ]),
    ]

    /// The DPI actions: ready-made actions of the buttons, and the shortcuts of the DPI section
    /// (bindings of `keyboard.bindings`, written by `TilingModel` like the window shortcuts).
    static let dpiActions: [(title: String, action: String)] = [
        (Wording.nextDPIPreset, "dpi next"),
        (Wording.previousDPIPreset, "dpi previous"),
    ]

    /// The ready-made actions, grouped for a menu (a mouse button's, a trackpad corner's), built once.
    static let presetGroups = presets.map { group in
        ChoiceGroup(title: group.group, items: group.items.map { (label: $0.name, value: $0.action) })
    }

    /// Preset names by action text, and of the key presets by parsed shortcut, built once.
    private static let presetNames: (byAction: [String: String], byCombo: [(combo: KeyCombo, name: String)]) = {
        var byAction: [String: String] = [:]
        var byCombo: [(combo: KeyCombo, name: String)] = []
        for (_, items) in presets {
            for item in items {
                if byAction[item.action] == nil { byAction[item.action] = item.name }
                if let combo = keyCombo(of: item.action) {
                    byCombo.append((combo, item.name))
                }
            }
        }
        return (byAction, byCombo)
    }()

    /// The shortcut a "key …" action sends, as written.
    static func keys(of action: String) -> String? {
        action.hasPrefix("key ") ? String(action.dropFirst(4)) : nil
    }

    /// The shortcut a "key …" action sends, parsed.
    static func keyCombo(of action: String) -> KeyCombo? {
        keys(of: action).flatMap { try? KeyCombo.parse($0) }
    }

    /// The preset name for an action, matching key shortcuts by meaning ("cmd+[" == "cmd+left_bracket").
    private static func presetName(_ action: String) -> String? {
        if let name = presetNames.byAction[action] { return name }
        guard let combo = keyCombo(of: action) else { return nil }
        return presetNames.byCombo.first { $0.combo == combo }?.name
    }

    func setReverseScroll(_ on: Bool) {
        guard reverseScroll != on else { return }
        edit { reverseScroll = on }
    }

    static func buttonLabel(_ rule: Rule) -> String {
        guard let button = rule.button else { return "" }
        let name: String
        switch button {
        case 2: name = "Middle Button"
        case 3: name = "Back Button"
        case 4: name = "Forward Button"
        default: name = "Button \(button + 1)"
        }
        return rule.modifiers.isEmpty ? name : "\(rule.modifiers.symbols) \(name)"
    }

    static func actionLabel(_ action: String) -> String {
        if action == "none" { return "Disabled" }
        if let name = presetName(action) { return name }
        if let keys = keys(of: action) { return RemapTarget.label(keys) }
        return action
    }

    // MARK: - Capture

    /// Button: click it over the settings window (hold modifiers to include them);
    /// mappings are suspended meanwhile so the button reaches the window.
    /// Action: press the keys it should send, e.g. ⌘ and [ together.
    func startCapture(_ field: Field) {
        capture.begin(field)
        switch field {
        case .first:
            capture.recorder.start([.otherMouseDown, .keyDown], pausing: .buttons) { [weak self] event in
                guard let self else { return false }
                if event.type == .keyDown {
                    // Escape alone cancels, as for the action; other keys go on as usual.
                    let key = KeyCodes.name(forKeyCode: event.keyCode)
                    guard key.map({ ShortcutRecorder.input(key: $0, modifiers: Modifiers(event.modifierFlags)) }) == .cancel else { return false }
                    stopCapture()
                    return true
                }
                guard event.buttonNumber >= 2, event.buttonNumber < 32 else { return false }
                let modifiers = Modifiers(event.modifierFlags)
                finishCapture { rule, _ in rule.button = event.buttonNumber; rule.modifiers = modifiers; rule.invalidModifiers = nil }
                return true
            }
        case .second:
            // As on the Shortcuts page, Escape alone cancels and Delete alone clears (the
            // button then does nothing).
            capture.recorder.startShortcut { [weak self] input in
                switch input {
                case .cancel: self?.stopCapture()
                case .clear: self?.finishCapture { rule, _ in rule.action = "none" }
                case .keys(let keys): self?.finishCapture { rule, _ in rule.action = "key \(keys)" }
                }
            }
        }
    }

    /// An action picked from the menu: it ends the recording of that action.
    func setAction(_ action: String, for id: UUID) {
        setSecondPart(of: id) { $0.action = action }
    }

    // MARK: - Persistence

    func load(_ config: [String: Any]) {
        let mouse = ConfigWriter.section("mouse", of: config)
        let reverse = mouse["reverseScroll"] as? Bool ?? TapConfig.defaultReverseScroll
        assignIfChanged(reverse, to: &reverseScroll)
        assignIfChanged(Self.presets(mouse["dpi"] as? [Int] ?? [], replacing: dpiPresets, loaded: sync.loaded?.dpi), to: &dpiPresets)
        // In the order of the file: when two rules share a button, the last one wins.
        loadRules(mouse["buttons"] as? [[String: Any]] ?? [], shows: { $0["button"] is Int && hasText($0, "action") }) { entries in
            entries.map {
                let text = $0["modifiers"] as? String ?? ""
                let modifiers = try? Modifiers.parse(text)
                return Rule(button: $0["button"] as? Int, modifiers: modifiers ?? [],
                            action: $0["action"] as? String ?? "", invalidModifiers: modifiers == nil ? text : nil)
            }
        }
        sync.didLoad(config, snapshot)
    }

    private var snapshot: Snapshot {
        Snapshot(reverseScroll: reverseScroll, dpi: dpiPresets.map(\.value), buttons: ruleEntries { rule in
            var entry: [String: Any] = ["button": rule.button ?? 0, "action": rule.action]
            if let invalid = rule.invalidModifiers {
                entry["modifiers"] = invalid
            } else if !rule.modifiers.isEmpty {
                entry["modifiers"] = rule.modifiers.configText
            }
            return entry
        })
    }

    /// Writes what changed since the load: the scroll setting (left out until changed, like
    /// every option the user never set) and the mappings.
    func save() {
        let current = snapshot
        let old = sync.loaded
        sync.save(current) { root in
            ConfigWriter.edit(&root, section: "mouse") { mouse in
                mouse.write("reverseScroll", current.reverseScroll, since: old?.reverseScroll)
                mouse.writeList("dpi", current.dpi, since: old?.dpi)
                mouse.writeList("buttons", current.buttons, since: old?.buttons)
            }
        }
    }
}
