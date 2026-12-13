import SwiftUI

/// The Keyboard page: the keyboard lock and the key remaps.
struct KeyboardView: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        SettingsPage(page: .keyboard, status: model.saveStatus,
                     permissionDetail: "Remapping one key to another already works. Combinations (the hyper key, ⌃⌥⇧…) and the keyboard lock need HyperSpace to be allowed in \(Wording.accessibilityPane).") {
            if !model.refusedKeyboards.isEmpty {
                Section {
                    NoticeRow(symbol: Wording.warningSymbol, color: .orange, title: "Remaps not applied",
                              detail: "macOS did not accept them for: \(model.refusedKeyboards.joined(separator: ", ")). Reconnecting the keyboard may help.",
                              button: "Try Again", action: model.retryRemaps)
                }
            }
            Section {
                KeyboardLockRow(model: model, countdown: model.unlockCountdown)
                SettingRow(title: "Unlock automatically", detail: "When nobody unlocks it with the mouse first.") {
                    SettingPicker("Unlock automatically", selection: model.lockMinutes,
                                  choices: KeyboardLock.choices.map { PickerChoice(label: KeyboardLock.label(minutes: $0), value: $0) },
                                  set: model.setLockMinutes)
                }
                .disabled(model.isKeyboardLocked)
            } header: {
                Text("Keyboard Lock")
            } footer: {
                SectionFooter("While locked every key is ignored, media keys included. Unlock with the mouse, here or from the menu bar. Quitting HyperSpace unlocks it too.")
            }

            Section {
                if model.rules.isEmpty {
                    EmptyRow(symbol: "keyboard", text: "No remaps: every key types what it shows")
                }
                ForEach(model.rules) { rule in
                    RuleRow(model: model, capture: model.capture, rule: rule, warning: model.warning(for: rule),
                            keyboards: model.keyboardOptions(for: rule))
                }
            } header: {
                SectionHeader(title: "Remaps") {
                    AddButton(title: "Add Remap") { model.addRule() }
                }
            } footer: {
                SectionFooter("Click a key cap and press the key: a new remap then goes on to what it becomes. For a combination, hold the keys together and release them. Every key is recorded, Esc too: click the cap again to cancel. Only while a new remap waits for what it becomes does Esc cancel it (Escape is in the ▾ menu).")
            }
        }
    }
}

/// The lock's state, with the one button that changes it.
private struct KeyboardLockRow: View {
    @ObservedObject var model: KeyboardModel
    @ObservedObject var countdown: UnlockCountdown
    @Environment(\.permissionMissing) private var permissionMissing

    var body: some View {
        HStack(spacing: Metrics.rowGap) {
            PageIcon(symbol: model.isKeyboardLocked ? "lock.fill" : "lock.open.fill",
                     color: model.isKeyboardLocked ? .orange : .gray, size: 28)
            RowLabel(model.isKeyboardLocked ? "Keyboard locked" : "Keyboard active", detail: detail)
                .monospacedDigit()
            Spacer(minLength: Metrics.rowGap)
            if model.isKeyboardLocked {
                Button(Wording.unlockKeyboard) { model.setKeyboardLocked(false) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button(Wording.lockKeyboard) { model.setKeyboardLocked(true) }
                    // Without the event tap a lock would only claim to be on.
                    .disabled(permissionMissing || model.isTapUnavailable)
            }
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        guard model.isKeyboardLocked else { return "Lock it to clean it without typing anything." }
        if let left = countdown.text { return "Unlocks by itself in \(left)." }
        return "Click Unlock Keyboard to type again."
    }
}

/// One remap: physical key → what it becomes, on which keyboards. On one line when it fits,
/// otherwise the keys on the first line and the keyboard under them. It observes the capture,
/// not the model: a key press while recording redraws the rows, and the page hands each row
/// its rule.
private struct RuleRow: View {
    let model: KeyboardModel
    @ObservedObject var capture: FieldCapture<KeyboardModel.Field>
    let rule: KeyboardModel.Rule
    /// What the row shows of the other rules and of the keyboards connected, handed in as
    /// values: a change of either redraws the row.
    let warning: String?
    let keyboards: [String]

    var body: some View {
        RuleRowLayout(secondAtEnd: true, secondLabel: "On") {
            keys
        } second: {
            keyboardPicker
        } trailing: {
            trailing
        }
    }

    private var keys: some View {
        HStack(spacing: Metrics.ruleSpacing) {
            KeyCap(label: "Key to remap", text: sourceText, minWidth: Metrics.keyCapWidth, placeholder: rule.from.isEmpty,
                   active: capture.field == .first(rule.id)) {
                model.toggleCapture(.first(rule.id))
            }
            RuleArrow()
            KeyCap(label: "\(name) becomes", text: targetText, minWidth: Metrics.keyCapWidth, placeholder: rule.to.isEmpty,
                   active: capture.field == .second(rule.id), holdsMenu: true) {
                model.toggleCapture(.second(rule.id))
            }
            .overlay(alignment: .trailing) {
                GroupedChoiceMenu(id: rule.id, help: "Choose from all keys", label: "Choose what \(name) becomes", groups: Self.keyGroups) { model.setTarget($0, for: rule.id) }
                    .equatable()
            }
        }
    }

    private var keyboardPicker: some View {
        SettingPicker("Keyboards for the remap of \(name)", selection: rule.keyboard,
                      choices: keyboards.map { PickerChoice(label: KeyboardModel.keyboardLabel($0), value: $0) }) {
            model.setKeyboard($0, for: rule.id)
        }
        .help("Which keyboards this remap applies to")
    }

    private var trailing: some View {
        RuleTrailing(warning: warning, what: "the remap of \(name)") { model.remove(rule.id) }
    }

    /// The remapped key's name, for VoiceOver.
    private var name: String {
        rule.from.isEmpty ? "the new key" : KeyInfo.label(for: rule.from)
    }

    private var sourceText: String {
        if capture.field == .first(rule.id) { return Wording.pressKey }
        return rule.from.isEmpty ? "Key" : KeyInfo.label(for: rule.from)
    }

    private var targetText: String {
        if capture.field == .second(rule.id) {
            return capture.preview.isEmpty ? Wording.pressKeys : "\(capture.preview) …"
        }
        return rule.to.isEmpty ? "Becomes" : RemapTarget.label(rule.to)
    }
}

extension RuleRow {
    /// Every named key, grouped, to pick a remap's target from: about 130 items, built once.
    static let keyGroups = KeyCodes.groups.map { group in
        ChoiceGroup(title: group.title, items: group.keys.map { (label: $0.label, value: $0.name) })
    }
}
