import SwiftUI

/// The Window Rules page: windows kept out of the tiling, and the scratchpad apps.
struct WindowRulesView: View {
    /// What the window pages share: the save status, the shortcut caps' recording and duplicates.
    let store: TilingModel
    @ObservedObject var model: WindowRulesModel
    /// The cap being recorded and the shortcuts used twice: a change of either redraws the caps.
    @ObservedObject var capture: FieldCapture<TilingModel.Field>
    @ObservedObject var conflicts: ShortcutConflicts
    /// The apps running, for the app menus (observed by them, not by the page).
    let apps: RunningApps

    var body: some View {
        SettingsPage(page: .windowRules, status: store.saveStatus, tiling: store.options) {
            Section {
                if model.floating.isEmpty && model.floatingWindows.isEmpty {
                    EmptyRow(symbol: "macwindow", text: "No floating rules: every window is tiled")
                }
                ForEach(model.floating, id: \.self) { bundleID in
                    AppRuleRow(app: bundleID, remove: { model.removeFloating(bundleID) }) {
                        Text("All windows").foregroundStyle(.secondary)
                    }
                }
                ForEach(model.floatingWindows, id: \.self) { rule in
                    AppRuleRow(app: rule.app, remove: { model.removeFloatingWindow(rule) }) {
                        Text("Title contains “\(rule.title)”").foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                NewTitleRule(model: model, draft: model.floatingDraft, apps: apps,
                             floatingWindows: model.floatingWindows)
            } header: {
                SectionHeader(title: "Floating") {
                    AddAppMenu(apps: apps, taken: model.floating, add: model.addFloating)
                    .help("Float every window of an app")
                }
            } footer: {
                SectionFooter("Floating windows keep their own size and position. Add an app to float all its windows, or write a title in the last row to float only the windows whose title contains it, such as an app's settings.")
            }

            Section {
                if model.scratchpadApps.isEmpty {
                    EmptyRow(symbol: "rectangle.on.rectangle", text: "No scratchpad apps: every app shows and hides as usual")
                } else {
                    ShortcutGrid(columns: ["Show / hide", "To tiling and back"], leading: "App", trailing: RemoveButton.width) {
                        ForEach(model.scratchpadApps) { pad in
                            let name = AppLauncher.name(pad.bundleID)
                            GridRow {
                                AppLabel(bundleID: pad.bundleID)
                                    .frame(minWidth: Metrics.appColumnWidth, alignment: .leading)
                                ShortcutCap(store: store, name: "Show or hide \(name)", keys: pad.toggleKeys,
                                            field: .shortcut(pad.toggleAction))
                                    .equatable()
                                ShortcutCap(store: store, name: "Move \(name) to the tiling and back", keys: pad.tileKeys,
                                            field: .shortcut(pad.tileAction))
                                    .equatable()
                                Spacer(minLength: 0)
                                RemoveButton(what: "\(name) from the scratchpad apps") { model.askToRemoveScratchpadApp(pad.bundleID) }
                            }
                        }
                    }
                }
            } header: {
                SectionHeader(title: "Scratchpad Apps") {
                    AddAppMenu(apps: apps, taken: model.scratchpadApps.map(\.bundleID), add: model.addScratchpadApp)
                    .help("Show and hide an app with a shortcut")
                }
            } footer: {
                SectionFooter("Show / hide puts the app centered above the other windows, and hides it again. To tiling and back moves its window into the current workspace, and back into the scratchpad. " + ShortcutRecorder.hint)
            }
        }
        .modifier(RemovalConfirmation(removal: model.removal, title: { "Remove “\($0.name)” from the scratchpad apps?" },
                                      button: "Remove App", confirm: model.confirmRemoval, cancel: model.cancelRemoval))
    }
}

/// The last row of the floating rules: the title rule being written, for an app or for any.
/// It observes the draft alone, so a keystroke in the title redraws this row, not the page.
/// A rule already listed cannot be added again, and says so.
private struct NewTitleRule: View {
    let model: WindowRulesModel
    @ObservedObject var draft: FloatingRuleDraft
    /// Observed by the app menu, not by this row.
    let apps: RunningApps
    let floatingWindows: [FloatingWindowRule]

    var body: some View {
        let exists = TilingModel.floatingRuleExists(app: draft.app, title: draft.title, in: floatingWindows)
        HStack(spacing: Metrics.ruleSpacing) {
            TitleRuleAppMenu(app: draft.app, apps: apps) { draft.app = $0 }
                .equatable()
            TextField("Title", text: $draft.title, prompt: Text("Title contains…"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.addFloatingRule() }
            WarningBadge(text: exists ? "This rule is already in the list" : nil)
            AddButton(title: "Add") { model.addFloatingRule() }
                .disabled(!draft.canAdd || exists)
                .help("Float the windows whose title contains this text")
        }
    }
}

/// The app of the title rule being written: any app, a running one, or any other installed
/// one (*Other App…*): `AddAppMenu` with *Any app* first, showing its choice by name, so an
/// app that quits meanwhile stays chosen. Built again only when the choice changes (`==`), not
/// on every keystroke in the title; the menu itself follows the running apps.
private struct TitleRuleAppMenu: View, Equatable {
    let app: String?
    let apps: RunningApps
    let choose: (String?) -> Void

    static func == (a: Self, b: Self) -> Bool { a.app == b.app && a.apps === b.apps }

    var body: some View {
        AddAppMenu(apps: apps, title: app.map(AppLauncher.name) ?? Wording.anyApp,
                   leading: (title: Wording.anyApp, action: { choose(nil) }), prompt: "Choose") { choose($0) }
        .help("The app whose windows the title rule floats")
        .accessibilityLabel("App of the title rule: \(app.map(AppLauncher.name) ?? Wording.anyApp)")
    }
}
