import SwiftUI

/// The Mouse page: scroll direction, the DPI presets with their shortcuts, and the actions of
/// the extra buttons.
struct MouseView: View {
    @ObservedObject var model: MouseModel
    /// The writer of the bindings, for the DPI shortcuts (as on the window pages).
    let store: TilingModel
    /// The shortcut cap being recorded and the shortcuts used twice: a change of either
    /// redraws the DPI shortcuts.
    @ObservedObject var capture: FieldCapture<TilingModel.Field>
    @ObservedObject var conflicts: ShortcutConflicts
    /// The DPI shortcuts' values live in the store's page model.
    @ObservedObject var shortcuts: ShortcutsModel

    init(model: MouseModel, store: TilingModel) {
        self.model = model
        self.store = store
        capture = store.capture
        conflicts = store.conflicts
        shortcuts = store.shortcuts
    }

    var body: some View {
        SettingsPage(page: .mouse, status: model.saveStatus, otherStatus: store.saveStatus) {
            Section {
                SwitchRow(title: "Reverse scroll wheel", detail: "Wheel mice only: trackpads keep the system direction.",
                          isOn: model.reverseScroll, set: model.setReverseScroll)
            } header: {
                Text("Scrolling")
            }

            Section {
                DPIDevicesRow(mice: model.dpiMice)
                // Presets and their shortcuts only for a mouse that takes them.
                if !model.dpiMice.isEmpty {
                    if model.dpiPresets.isEmpty {
                        EmptyRow(symbol: "dial.low", text: "No presets: the mouse keeps its own DPI")
                    }
                    ForEach(Array(model.dpiPresets.enumerated()), id: \.element.id) { index, preset in
                        DPIPresetRow(model: model, index: index, preset: preset, active: index == model.activeDPIPreset)
                    }
                    ForEach(MouseModel.dpiActions, id: \.action) { item in
                        ShortcutRow(title: item.title, cap: ShortcutCap(store: store, name: item.title, action: item.action))
                    }
                }
            } header: {
                SectionHeader(title: "Pointer Speed (DPI)") {
                    if !model.dpiMice.isEmpty {
                        AddButton(title: "Add Preset") { model.addDPIPreset() }
                            .disabled(!model.canAddDPIPreset)
                    }
                }
            } footer: {
                SectionFooter(model.dpiMice.isEmpty
                    ? "The presets show once a mouse whose DPI can be set connects."
                    : "Up to \(Config.maxDPIPresets) presets; the mouse gets the one in use again when it reconnects. \(Wording.nextDPIPreset) and \(Wording.previousDPIPreset) switch while you work, from their shortcuts or a button below. " + ShortcutRecorder.hint)
            }

            Section {
                if model.rules.isEmpty {
                    EmptyRow(symbol: "computermouse", text: "No buttons mapped: each does what the app makes of it")
                }
                ForEach(model.rules) { rule in
                    MouseRuleRow(model: model, capture: model.capture, rule: rule, warning: model.warning(for: rule))
                }
            } header: {
                SectionHeader(title: "Buttons") {
                    AddButton(title: "Add Button") { model.addRule() }
                }
            } footer: {
                SectionFooter("Click the mouse button over this window (hold modifiers to include them), then press the keys it should send or pick an action from the menu. Esc cancels, Delete disables the button.")
            }
        }
    }
}

/// One mapping: button (with modifiers) → action. On one line when it fits, otherwise the
/// button on the first line and its action under it.
private struct MouseRuleRow: View {
    let model: MouseModel
    @ObservedObject var capture: FieldCapture<MouseModel.Field>
    let rule: MouseModel.Rule
    /// The duplicate warning depends on the other rules: handed in as a value, so a change
    /// of theirs redraws the row.
    let warning: String?

    var body: some View {
        RuleRowLayout {
            buttonCap
        } second: {
            RuleArrow()
            actionCap
        } trailing: {
            trailing
        }
    }

    private var buttonCap: some View {
        KeyCap(label: "Mouse button", text: buttonText, symbol: "computermouse", minWidth: Metrics.buttonCapWidth,
               placeholder: rule.button == nil, active: capture.field == .first(rule.id)) {
            model.toggleCapture(.first(rule.id))
        }
    }

    private var actionCap: some View {
        HStack(spacing: Metrics.ruleSpacing) {
            KeyCap(label: "Action of \(name)", text: actionText, minWidth: Metrics.actionCapWidth, placeholder: rule.action.isEmpty,
                   active: capture.field == .second(rule.id)) {
                model.toggleCapture(.second(rule.id))
            }
            GroupedChoiceMenu(id: rule.id, help: "Choose an action", label: "Choose the action of \(name)", groups: MouseModel.presetGroups,
                              last: (label: "Disable Button", value: "none")) { model.setAction($0, for: rule.id) }
                .equatable()
        }
    }

    private var trailing: some View {
        RuleTrailing(warning: warning, what: "the mapping of \(name)") { model.remove(rule.id) }
    }

    /// The button's name, for VoiceOver.
    private var name: String {
        rule.button == nil ? "the new button" : MouseModel.buttonLabel(rule)
    }

    private var buttonText: String {
        if capture.field == .first(rule.id) { return "Click a button here…" }
        return rule.button == nil ? "Button" : MouseModel.buttonLabel(rule)
    }

    private var actionText: String {
        if capture.field == .second(rule.id) { return Wording.pressKeys }
        return rule.action.isEmpty ? "Action" : MouseModel.actionLabel(rule.action)
    }
}


/// The mice the presets apply to, or that there is none.
private struct DPIDevicesRow: View {
    let mice: [MouseDPI.Mouse]

    var body: some View {
        if mice.isEmpty {
            EmptyRow(symbol: "computermouse", text: "No mouse with adjustable DPI: the system's pointer speed applies")
        } else {
            // By position: the presets' rows have ids of another type, so the two never mix.
            ForEach(mice.indices, id: \.self) { index in
                let mouse = mice[index]
                SettingRow(title: mouse.name, detail: mouse.range.summary) {
                    Image(systemName: "computermouse").foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// One preset: whether it is in use (a round selector, like a radio button: a click on it or
/// on the row's title makes it the one in use), its DPI with a stepper, and its remove button.
private struct DPIPresetRow: View {
    let model: MouseModel
    let index: Int
    let preset: MouseModel.DPIPreset
    let active: Bool

    var body: some View {
        HStack(spacing: Metrics.rowGap) {
            Button {
                model.useDPIPreset(index)
            } label: {
                HStack(spacing: Metrics.ruleSpacing) {
                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                        .frame(width: RemoveButton.width, height: RemoveButton.width)
                    Text("Preset \(index + 1)").foregroundStyle(Color.primary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(active ? "In use" : "Use this preset")
            .accessibilityLabel("Preset \(index + 1), \(preset.value) DPI")
            .accessibilityValue(active ? "in use" : "")
            .accessibilityAddTraits(active ? .isSelected : [])
            Text(verbatim: "\(preset.value) DPI").monospacedDigit()
            // Shown at once; saved shortly after the last step, and then the preset in use.
            Stepper("Preset \(index + 1)", value: Binding(get: { preset.value }, set: { model.setDPIPreset($0, for: preset.id) }),
                    in: model.dpiBounds, step: model.dpiStep)
                .labelsHidden()
                .accessibilityValue("\(preset.value) DPI")
            RemoveButton(what: "preset \(index + 1)") { model.removeDPIPreset(preset.id) }
        }
    }
}
