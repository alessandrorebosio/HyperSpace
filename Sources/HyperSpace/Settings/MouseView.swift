import SwiftUI

/// The Mouse page: scroll direction and the actions of the extra buttons.
struct MouseView: View {
    @ObservedObject var model: MouseModel

    var body: some View {
        Form {
            PageHero(page: .mouse)
            PermissionNotice()
            SaveErrorNotice(status: model.saveStatus)

            Section {
                SwitchRow(title: "Reverse scroll wheel", detail: "Wheel mice only: trackpads keep the system direction.",
                          isOn: model.reverseScroll, set: model.setReverseScroll)
            } header: {
                Text("Scrolling")
            }

            Section {
                DPIDevicesRow(mice: model.dpiMice)
                // Presets only for a mouse that takes them.
                if !model.dpiMice.isEmpty {
                    if model.dpiPresets.isEmpty {
                        EmptyRow(symbol: "dial.low", text: "No presets: the mouse keeps its own DPI")
                    }
                    // Ids of their own: the mice share the section, and the same ids would mix the rows up.
                    ForEach(model.dpiPresets.indices.map(DPIRowID.preset), id: \.self) { id in
                        DPIPresetRow(model: model, index: id.index, value: model.dpiPresets[id.index],
                                     active: id.index == model.activeDPIPreset)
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
                    ? "For Logitech mice (HID++): the presets show once one connects."
                    : "Up to \(Config.maxDPIPresets) presets. Bind Next DPI Preset to a button below or to a shortcut to switch while you work; the mouse gets the preset again when it reconnects.")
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
        .formStyle(.grouped)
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
               placeholder: rule.button == nil, active: capture.field == .button(rule.id)) {
            model.toggleCapture(.button(rule.id))
        }
    }

    private var actionCap: some View {
        HStack(spacing: Metrics.ruleSpacing) {
            KeyCap(label: "Action of \(name)", text: actionText, minWidth: Metrics.actionCapWidth, placeholder: rule.action.isEmpty,
                   active: capture.field == .action(rule.id)) {
                model.toggleCapture(.action(rule.id))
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
        if capture.field == .button(rule.id) { return "Click a button here…" }
        return rule.button == nil ? "Button" : MouseModel.buttonLabel(rule)
    }

    private var actionText: String {
        if capture.field == .action(rule.id) { return Wording.pressKeys }
        return rule.action.isEmpty ? "Action" : MouseModel.actionLabel(rule.action)
    }
}

extension MouseModel {
    /// The ready-made actions, grouped for a menu (a mouse button's, a trackpad corner's), built once.
    static let presetGroups = presets.map { group in
        ChoiceGroup(title: group.group, items: group.items.map { (label: $0.name, value: $0.action) })
    }
}

/// The rows of the DPI section, the mice's and the presets': ids that never collide (plain
/// indexes would, and SwiftUI would then draw one row for another).
private enum DPIRowID: Hashable {
    case mouse(Int)
    case preset(Int)

    var index: Int {
        switch self {
        case .mouse(let index), .preset(let index): return index
        }
    }
}

/// The mice the presets apply to, or that there is none.
private struct DPIDevicesRow: View {
    let mice: [MouseDPI.Mouse]

    var body: some View {
        if mice.isEmpty {
            EmptyRow(symbol: "computermouse", text: "No Logitech mouse found")
        } else {
            ForEach(mice.indices.map(DPIRowID.mouse), id: \.self) { id in
                let mouse = mice[id.index]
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
    let value: Int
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
            .accessibilityLabel("Preset \(index + 1), \(value) DPI")
            .accessibilityValue(active ? "in use" : "")
            .accessibilityAddTraits(active ? .isSelected : [])
            Text(verbatim: "\(value) DPI").monospacedDigit()
            // A new value makes the preset the one in use: the mouse takes it at once.
            Stepper("Preset \(index + 1)", value: Binding(get: { value }, set: { model.setDPIPreset($0, at: index, use: true) }),
                    in: model.dpiBounds, step: model.dpiStep)
                .labelsHidden()
                .accessibilityValue("\(value) DPI")
            RemoveButton(what: "preset \(index + 1)") { model.removeDPIPreset(at: index) }
        }
    }
}
