import CoreGraphics
import Foundation
import Testing
@testable import HyperSpace

/// A workspace of the Workspaces page.
private func workspace(_ name: String, switchKeys: String = "", display: String = "") -> TilingModel.Workspace {
    TilingModel.Workspace(name: name, switchKeys: switchKeys, moveKeys: "", display: display)
}

// The pure functions behind the Settings pages: static, so no page model (which saves to the
// real config) is ever created.

@Suite struct TilingBindingsTests {
    private func pairs(_ bindings: [[String: Any]]) -> [String] {
        bindings.map { "\($0["keys"] as? String ?? "")=\($0["action"] as? String ?? "")" }
    }

    /// The last binding of an action is edited in place; the others stay as they are.
    @Test func editsTheLastBindingOfAnAction() {
        let bindings: [[String: Any]] = [
            ["keys": "hyper+h", "action": "focus left"],
            ["keys": "hyper+t", "action": "launch Terminal"],
            ["keys": "hyper+y", "action": "focus left"],
        ]
        let merged = TilingModel.mergedBindings(bindings, desired: [("focus left", "hyper+j")], since: nil)
        #expect(pairs(merged) == ["hyper+h=focus left", "hyper+t=launch Terminal", "hyper+j=focus left"])
    }

    /// Empty keys remove the action's last binding; a new action is added at the end.
    @Test func clearsAndAdds() {
        let bindings: [[String: Any]] = [["keys": "hyper+f", "action": "float"], ["keys": "hyper+r", "action": "retile"]]
        let merged = TilingModel.mergedBindings(bindings, desired: [("float", ""), ("accordion", "hyper+a"), ("swap up", "")],
                                                since: nil)
        #expect(pairs(merged) == ["hyper+r=retile", "hyper+a=accordion"])
    }

    /// An app taken off the scratchpad list loses every binding it had.
    @Test func dropsRemovedScratchpadApps() {
        let bindings: [[String: Any]] = [
            ["keys": "hyper+1", "action": "scratchpad com.apple.Notes"],
            ["keys": "hyper+2", "action": "move-to-scratchpad com.apple.Notes"],
            ["keys": "hyper+3", "action": "scratchpad com.apple.Terminal"],
        ]
        let loaded = [("scratchpad com.apple.Notes", "hyper+1"), ("move-to-scratchpad com.apple.Notes", "hyper+2"),
                      ("scratchpad com.apple.Terminal", "hyper+3")]
        let merged = TilingModel.mergedBindings(bindings, desired: [("scratchpad com.apple.Terminal", "hyper+3")], since: loaded)
        #expect(pairs(merged) == ["hyper+3=scratchpad com.apple.Terminal"])
    }

    /// Only a shortcut changed on the pages since the load is written: one the file changed
    /// meanwhile, and the scratchpad bindings of an app the pages never showed, stay as the
    /// file has them.
    @Test func mergesOnlyWhatChangedSinceTheLoad() {
        let loaded = [("focus left", "hyper+h"), ("float", "hyper+f"), ("accordion", "")]
        // The file since then: "focus left" has other keys, an app got a scratchpad shortcut.
        let bindings: [[String: Any]] = [
            ["keys": "hyper+y", "action": "focus left"],
            ["keys": "hyper+f", "action": "float"],
            ["keys": "hyper+n", "action": "scratchpad com.apple.Notes"],
        ]
        let untouched = TilingModel.mergedBindings(bindings, desired: loaded, since: loaded)
        #expect(pairs(untouched) == pairs(bindings))
        let desired = [("focus left", "hyper+h"), ("float", ""), ("accordion", "hyper+a")]
        let merged = TilingModel.mergedBindings(bindings, desired: desired, since: loaded)
        #expect(pairs(merged) == ["hyper+y=focus left", "hyper+n=scratchpad com.apple.Notes", "hyper+a=accordion"])
    }

    /// A scratchpad app added on the page (not among the loaded ones) gets its binding.
    @Test func addsAScratchpadAppNotLoaded() {
        let merged = TilingModel.mergedBindings([], desired: [("scratchpad com.apple.Notes", "hyper+n"), ("move-to-scratchpad com.apple.Notes", "")],
                                                since: [("float", "")])
        #expect(pairs(merged) == ["hyper+n=scratchpad com.apple.Notes"])
    }

    /// Scratchpad bindings are told by what the action means, as the config reads it, not by
    /// how it is spelled; the general "move-to-scratchpad" (no app) is not an app's.
    @Test func readsScratchpadAppsHoweverSpelled() {
        #expect(TilingModel.scratchpadTarget(of: "Scratchpad  com.apple.Notes")?.bundleID == "com.apple.Notes")
        #expect(TilingModel.scratchpadTarget(of: "Scratchpad  com.apple.Notes")?.toggle == true)
        #expect(TilingModel.scratchpadTarget(of: "MOVE-TO-SCRATCHPAD com.apple.Notes")?.toggle == false)
        #expect(TilingModel.scratchpadTarget(of: "move-to-scratchpad") == nil)
        #expect(TilingModel.scratchpadTarget(of: "scratchpad") == nil)
        #expect(TilingModel.scratchpadTarget(of: "focus left") == nil)
        let bindings: [[String: Any]] = [
            ["keys": "hyper+m", "action": "Scratchpad com.apple.Notes"],
            ["keys": "hyper+n", "action": "move-to-scratchpad  com.apple.Notes"],
            ["keys": "hyper+s", "action": "move-to-scratchpad"],
        ]
        let pads = TilingModel.scratchpadApps(from: bindings)
        #expect(pads.map(\.bundleID) == ["com.apple.Notes"])
        #expect(pads.first?.toggleKeys == "hyper+m" && pads.first?.tileKeys == "hyper+n")
        // Both are on the Window Rules page, the third on Shortcuts: none is an "other" binding.
        #expect(TilingModel.otherBindingKeys(bindings).isEmpty)
        // The app taken off the list: its bindings go, however they are spelled.
        let loaded = [("scratchpad com.apple.Notes", "hyper+m"), ("move-to-scratchpad com.apple.Notes", "hyper+n")]
        #expect(pairs(TilingModel.mergedBindings(bindings, desired: [], since: loaded)) == ["hyper+s=move-to-scratchpad"])
    }

    /// Scratchpad apps in order of first appearance, the last binding of each action winning.
    @Test func readsScratchpadApps() {
        let bindings: [[String: Any]] = [
            ["keys": "hyper+n", "action": "move-to-scratchpad com.apple.Notes"],
            ["keys": "hyper+t", "action": "scratchpad com.apple.Terminal"],
            ["keys": "hyper+m", "action": "scratchpad com.apple.Notes"],
            ["keys": "hyper+o", "action": "scratchpad com.apple.Notes"],
            ["keys": "hyper+x", "action": "focus left"],
        ]
        let pads = TilingModel.scratchpadApps(from: bindings)
        #expect(pads.map(\.bundleID) == ["com.apple.Notes", "com.apple.Terminal"])
        #expect(pads[0].toggleKeys == "hyper+o" && pads[0].tileKeys == "hyper+n")
        #expect(pads[1].toggleKeys == "hyper+t" && pads[1].tileKeys == "")
    }
}

/// App rules follow their workspace by identity; names are only saved when valid.
@Suite struct WorkspaceIdentityTests {
    @Test func rulesResolveByNameOrNumber() {
        let spaces = [workspace("web"), workspace("code")]
        let rules = TilingModel.assignments(from: [
            ["app": "a", "workspace": "code"], ["app": "b", "workspace": "1"], ["app": "c", "workspace": "nope"],
        ], workspaces: spaces)
        #expect(rules.map(\.workspace) == [spaces[1].id, spaces[0].id, nil])
    }

    @Test func numbersAndUnknownNamesAreWrittenBackAsTheyWere() {
        let spaces = [workspace("web"), workspace("code")]
        let rules = TilingModel.assignments(from: [
            ["app": "b", "workspace": "1"], ["app": "c", "workspace": "nope"],
        ], workspaces: spaces)
        let written = TilingModel.assignEntries(rules, workspaces: spaces)
        #expect(written.map { $0["workspace"] as? String } == ["1", "nope"])
    }

    @Test func renamingKeepsTheRuleOnItsWorkspace() {
        var spaces = [workspace("web"), workspace("we")]
        let rules = TilingModel.assignments(from: [["app": "safari", "workspace": "web"]], workspaces: spaces)
        // "we" is renamed to "web2" through "web": the rule stays on the first workspace.
        spaces[1].name = "web2"
        spaces[0].name = "browser"
        let written = TilingModel.assignEntries(rules, workspaces: spaces)
        #expect(written.first?["workspace"] as? String == "browser")
    }

    @Test func rulesOfARemovedWorkspaceGo() {
        let spaces = [workspace("web"), workspace("code")]
        let rules = TilingModel.assignments(from: [["app": "a", "workspace": "code"]], workspaces: spaces)
        #expect(TilingModel.assignEntries(rules, workspaces: [spaces[0]]).isEmpty)
    }

    @Test func emptyAndTakenNamesAreNotSaved() {
        #expect(!TilingModel.isValidName("", others: ["web"]))
        #expect(!TilingModel.isValidName("  ", others: []))
        #expect(!TilingModel.isValidName("web", others: ["web"]))
        #expect(TilingModel.isValidName("web2", others: ["web"]))
    }
}

/// Settings compares shortcuts and actions by meaning, as the config does.
@Suite struct MeaningTests {
    @Test func shortcutsCompareByKeyAndModifiers() {
        #expect(TilingModel.comboKey("hyper+h") == TilingModel.comboKey("cmd+alt+ctrl+shift+h"))
        #expect(TilingModel.comboKey("esc") == TilingModel.comboKey("escape"))
        #expect(TilingModel.comboKey("hyper+h") != TilingModel.comboKey("hyper+j"))
    }

    @Test func actionsCompareByMeaning() {
        #expect(TilingModel.sameAction("Focus Left", "focus left"))
        #expect(TilingModel.sameAction("resize width 50", "resize width +50"))
        #expect(!TilingModel.sameAction("focus left", "swap left"))
        #expect(!TilingModel.sameAction("not an action", "focus left"))
    }

    @Test func aHandWrittenSpellingIsEditedInPlace() {
        let bindings: [[String: Any]] = [["keys": "hyper+h", "action": "Focus Left"]]
        let merged = TilingModel.mergedBindings(bindings, desired: [("focus left", "hyper+j")], since: [("focus left", "hyper+h")])
        #expect(merged.count == 1)
        #expect(merged.first?["keys"] as? String == "hyper+j")
    }
}

@Suite struct DisplayOptionTests {
    private let screens = [makeScreen(1, name: "Built-in Retina Display"), makeScreen(2, x: 1000, name: "LG UltraFine")]

    @Test func positionsThenMonitors() {
        let options = TilingModel.displayOptions(pin: "", screens: screens)
        #expect(options.map(\.value) == ["", "main", "2", "3", "Built-in Retina Display", "LG UltraFine"])
        #expect(options.map(\.label) == ["Any display", "Main display", "Second display", "Third display",
                                         "Built-in Retina Display", "LG UltraFine"])
        #expect(options.filter(\.startsGroup).map(\.value) == ["Built-in Retina Display"])
    }

    @Test func twinMonitorsAreToldApartByPlace() {
        let twins = [makeScreen(1, name: "Built-in Retina Display"), makeScreen(2, x: 1000, name: "DELL U2720Q"),
                     makeScreen(3, x: 2000, name: "DELL U2720Q")]
        let labels = TilingModel.displayOptions(pin: "", screens: twins).map(\.label).suffix(3)
        #expect(Array(labels) == ["Built-in Retina Display", "DELL U2720Q (2)", "DELL U2720Q (3)"])
    }

    @Test func onePositionPerDisplayBeyondThree() {
        let four = (1...4).map { makeScreen(CGDirectDisplayID($0), x: CGFloat($0) * 1000, name: "D\($0)") }
        #expect(TilingModel.displayOptions(pin: "", screens: four).map(\.value).prefix(5) == ["", "main", "2", "3", "4"])
    }

    @Test func pinsNotListedStillShow() {
        #expect(TilingModel.displayOptions(pin: "5", screens: screens).last?.label == "Display 5")
        #expect(TilingModel.displayOptions(pin: "1", screens: screens).last?.label == "Main display")
        #expect(TilingModel.displayOptions(pin: "Dell", screens: screens).last?.label == "Dell (not connected)")
        // A pin already offered is not repeated.
        #expect(TilingModel.displayOptions(pin: "2", screens: screens).filter { $0.value == "2" }.count == 1)
    }
}

/// Removing a workspace, and what the confirmation lists.
@Suite struct WorkspaceRemovalTests {
    /// Its app rules go off the page too, not only out of the file; rules naming no workspace stay.
    @Test func itsRulesGoWithIt() {
        let spaces = [workspace("web"), workspace("code")]
        let rules = TilingModel.assignments(from: [
            ["app": "a", "workspace": "code"], ["app": "b", "workspace": "web"], ["app": "c", "workspace": "nope"],
        ], workspaces: spaces)
        let (left, kept) = TilingModel.removing(spaces[1].id, from: spaces, assignments: rules)
        #expect(left.map(\.name) == ["web"])
        #expect(kept.map(\.app) == ["b", "c"])
    }

    @Test func lossesListShortcutsRulesAndPin() {
        let space = workspace("web", switchKeys: "hyper+1", display: "main")
        let rules = TilingModel.assignments(from: [["app": "Safari", "workspace": "web"]], workspaces: [space])
        let losses = TilingModel.removalLosses(of: space, assignments: rules, appName: { $0 })
        #expect(losses.count == 3)
        #expect(losses[0].hasPrefix("Its shortcut "))
        #expect(losses[1] == "The app rule of Safari")
        #expect(losses[2] == "Its display pin")
    }

    /// An empty workspace goes without asking.
    @Test func nothingToLose() {
        #expect(TilingModel.removalLosses(of: workspace("web"), assignments: [], appName: { $0 }).isEmpty)
    }

    @Test func typedNameWarnings() {
        #expect(TilingModel.nameWarning(typed: "web", saved: "web", others: []) == nil)
        #expect(TilingModel.nameWarning(typed: "web2", saved: "web", others: ["code"]) == nil)
        #expect(TilingModel.nameWarning(typed: " ", saved: "web", others: [])?.hasPrefix("A workspace needs a name") == true)
        #expect(TilingModel.nameWarning(typed: "code", saved: "web", others: ["code"])?.hasPrefix("Another workspace") == true)
    }
}

/// Duplicate warnings and the rules the pages refuse to add twice.
@Suite struct SettingsDuplicateTests {
    /// Keys used by bindings no page shows count as duplicates too.
    @Test func otherBindingsCount() {
        let bindings: [[String: Any]] = [
            ["keys": "hyper+t", "action": "launch Terminal"],
            ["keys": "hyper+h", "action": "focus left"],
            ["keys": "hyper+y", "action": "focus left"],
            ["keys": "hyper+n", "action": "scratchpad com.apple.Notes"],
        ]
        // The last "focus left" and the scratchpad binding are on the pages; the others are not.
        #expect(TilingModel.otherBindingKeys(bindings) == ["hyper+t", "hyper+h"])
        let duplicates = TilingModel.duplicates(["hyper+y", "hyper+n"] + TilingModel.otherBindingKeys(bindings) + ["cmd+alt+ctrl+shift+t"])
        #expect(duplicates == [TilingModel.comboKey("hyper+t")])
    }

    /// Unparsed modifiers are not the same as none.
    @Test func mouseRulesWithInvalidModifiers() {
        let plain = MouseModel.Rule(button: 3, modifiers: [], action: "navigate back")
        let invalid = MouseModel.Rule(button: 3, modifiers: [], action: "navigate forward", invalidModifiers: "bogus")
        #expect(!MouseModel.isDuplicate(plain, in: [plain, invalid]))
        #expect(!MouseModel.isDuplicate(invalid, in: [plain, invalid]))
        let again = MouseModel.Rule(button: 3, modifiers: [], action: "key cmd+c")
        #expect(MouseModel.isDuplicate(plain, in: [plain, invalid, again]))
    }

    /// Remaps are duplicates by what the config reads: a key under another of its names, a
    /// generic keyboard however it is spelled.
    @Test func remapsCompareByMeaning() {
        typealias Rule = KeyboardModel.Rule
        #expect(KeyboardModel.keyboardOption(nil) == KeyboardTarget.allText)
        #expect(KeyboardModel.keyboardOption("") == KeyboardTarget.allText)
        #expect(KeyboardModel.keyboardOption("ALL") == KeyboardTarget.allText)
        #expect(KeyboardModel.keyboardOption("Built-in") == KeyboardTarget.builtInText)
        #expect(KeyboardModel.keyboardOption("internal") == KeyboardTarget.builtInText)
        #expect(KeyboardModel.keyboardOption("External") == KeyboardTarget.externalText)
        #expect(KeyboardModel.keyboardOption("Magic Keyboard") == "Magic Keyboard")

        let escape = Rule(from: "escape", to: "caps_lock", keyboard: KeyboardModel.keyboardOption("all"))
        let esc = Rule(from: "Esc", to: "f1", keyboard: KeyboardModel.keyboardOption("ALL"))
        let builtIn = Rule(from: "esc", to: "f2", keyboard: KeyboardModel.keyboardOption("Built-in"))
        let incomplete = Rule(from: "escape", to: "", keyboard: KeyboardTarget.allText)
        #expect(KeyboardModel.isDuplicate(escape, in: [escape, esc]))
        #expect(KeyboardModel.isDuplicate(esc, in: [escape, esc]))
        #expect(!KeyboardModel.isDuplicate(escape, in: [escape, builtIn, incomplete]))
        #expect(!KeyboardModel.isDuplicate(incomplete, in: [escape, incomplete]))
        // A name the config does not know compares as text.
        let unknown = Rule(from: "bogus", to: "f1", keyboard: KeyboardTarget.allText)
        let unknownAgain = Rule(from: "bogus", to: "f2", keyboard: KeyboardTarget.allText)
        #expect(KeyboardModel.isDuplicate(unknown, in: [unknown, unknownAgain, escape]))
    }

    @Test func floatingRuleThatExists() {
        let rule = TilingConfig.floatingRule(app: "com.apple.Notes", title: "Settings")!
        #expect(TilingModel.floatingRuleExists(app: "com.apple.Notes", title: " Settings ", in: [rule]))
        #expect(!TilingModel.floatingRuleExists(app: nil, title: "Settings", in: [rule]))
        // No title, no rule: nothing to find.
        #expect(!TilingModel.floatingRuleExists(app: "com.apple.Notes", title: " ", in: [rule]))
    }

    /// A scratchpad app with shortcuts asks before it goes; one waiting for its first does not.
    @Test func scratchpadRemovalLosses() {
        var pad = TilingModel.ScratchpadApp(bundleID: "com.apple.Notes")
        #expect(TilingModel.removalLosses(of: pad).isEmpty)
        pad.toggleKeys = "hyper+n"
        #expect(TilingModel.removalLosses(of: pad) == ["Its show / hide shortcut " + RemapTarget.label("hyper+n")])
        pad.tileKeys = "hyper+m"
        #expect(TilingModel.removalLosses(of: pad).count == 2)
    }

    /// The display menu's groups start where the options say.
    @Test func displayGroups() {
        let options = TilingModel.displayOptions(pin: "", screens: [])
        let groups = TilingModel.displayGroups(options)
        #expect(groups.flatMap(\.choices).map(\.value) == options.map(\.value))
        #expect(groups.count == 1 + options.filter(\.startsGroup).count)
    }

    @Test func candidatesLeaveOutTakenApps() {
        let apps = [(name: "Notes", bundleID: "com.apple.Notes"), (name: "Safari", bundleID: "com.apple.Safari")]
        #expect(TilingModel.candidates(apps, excluding: ["com.apple.Notes"]).map(\.bundleID) == ["com.apple.Safari"])
    }
}

/// The helpers every settings model shares.
@Suite struct SettingsHelperTests {
    /// Rows keep their ids across a reload while they mean the same; each old id is used once.
    @Test func idsAreReused() {
        let a = UUID(), b = UUID(), c = UUID()
        let ids = reusedIDs(for: ["x", "y", "x", "z"], from: [("x", a), ("y", b), ("z", c)])
        #expect(ids[0] == a && ids[1] == b && ids[3] == c)
        #expect(![a, b, c].contains(ids[2]))
    }

    /// A reload keeps the ids of the rules it finds again and the rule being recorded.
    @Test func reloadedRulesKeepIdsAndTheOneBeingRecorded() {
        typealias Rule = KeyboardModel.Rule
        let shown = Rule(from: "caps_lock", to: "escape", keyboard: KeyboardTarget.allText)
        let recording = Rule(from: "f5", to: "", keyboard: KeyboardTarget.allText)
        let fromFile = [Rule(from: "caps_lock", to: "escape", keyboard: KeyboardTarget.allText),
                        Rule(from: "f1", to: "f2", keyboard: KeyboardTarget.allText)]
        let rules = reloaded(fromFile, replacing: [shown, recording])
        #expect(rules.map(\.id).first == shown.id)
        #expect(rules.map(\.from) == ["caps_lock", "f1", "f5"])
        #expect(rules.last?.id == recording.id)
    }

    @Test func recordedShortcutInput() {
        #expect(ShortcutRecorder.input(key: "escape", modifiers: []) == .cancel)
        #expect(ShortcutRecorder.input(key: "delete", modifiers: []) == .clear)
        #expect(ShortcutRecorder.input(key: "escape", modifiers: .shift) == .keys(Modifiers.shift.text(key: "escape")))
        #expect(ShortcutRecorder.input(key: "k", modifiers: [.cmd, .shift]) == .keys(([.cmd, .shift] as Modifiers).text(key: "k")))
    }
}

/// Only what changed since the load is written.
@Suite struct WriteIfChangedTests {
    @Test func anOptionIsWrittenOnceItDiffers() {
        var section: [String: Any] = ["gap": 7.5]
        section.write("gap", 7, since: 7)
        #expect(section["gap"] as? Double == 7.5)
        section.write("gap", 8, since: 7)
        #expect(section["gap"] as? Int == 8)
        // Never loaded: written.
        section.write("enabled", true, since: nil)
        #expect(section["enabled"] as? Bool == true)
    }

    @Test func aListIsWrittenOnceItDiffers() {
        let entries: [[String: Any]] = [["name": "1"], ["name": "web", "switch": "hyper+2"]]
        // The file's own form (a workspace with no name) stays while the list is as loaded.
        var section: [String: Any] = ["workspaces": [[String: Any](), ["name": "web", "switch": "hyper+2"]]]
        section.writeList("workspaces", entries, since: entries)
        #expect((section["workspaces"] as? [[String: Any]])?.first?.isEmpty == true)
        let renamed: [[String: Any]] = [["name": "mail"], ["name": "web", "switch": "hyper+2"]]
        section.writeList("workspaces", renamed, since: entries)
        #expect((section["workspaces"] as? [[String: Any]])?.first?["name"] as? String == "mail")
        // An empty list is left out of the file.
        section.writeList("workspaces", [], since: renamed)
        #expect(section["workspaces"] == nil)
    }

    /// A save with nothing to write does not add an empty section to the file.
    @Test func anUntouchedMissingSectionStaysOut() {
        var root: [String: Any] = ["tiling": ["gap": 8]]
        ConfigWriter.edit(&root, section: "mouse") { _ in }
        #expect(root["mouse"] == nil)
        ConfigWriter.edit(&root, section: "mouse") { $0["reverseScroll"] = true }
        #expect((root["mouse"] as? [String: Any])?["reverseScroll"] as? Bool == true)
        // A section the file has stays, even emptied.
        ConfigWriter.edit(&root, section: "tiling") { $0["gap"] = nil }
        #expect((root["tiling"] as? [String: Any])?.isEmpty == true)
    }

    @Test func workspacesAsTheFileHoldsThem() {
        let spaces = [
            TilingModel.Workspace(name: "web", switchKeys: "hyper+1", moveKeys: "", display: "main"),
            TilingModel.Workspace(name: "2", switchKeys: "", moveKeys: "hyper+shift+2"),
        ]
        let entries = TilingModel.workspaceEntries(spaces)
        #expect(entries[0] as NSDictionary == ["name": "web", "switch": "hyper+1", "display": "main"] as NSDictionary)
        #expect(entries[1] as NSDictionary == ["name": "2", "move": "hyper+shift+2"] as NSDictionary)
    }
}

/// What the recorders accept.
@Suite struct RecordingRulesTests {
    /// A key that types cannot be a global shortcut on its own, or with Shift alone.
    @Test func typingKeysNeedAModifier() {
        for key in ["a", "7", "space", "return", "tab", "comma", "keypad_5"] {
            #expect(ShortcutRecorder.typesText(key: key, modifiers: []), "\(key)")
            #expect(ShortcutRecorder.typesText(key: key, modifiers: .shift), "shift+\(key)")
            #expect(!ShortcutRecorder.typesText(key: key, modifiers: .cmd), "cmd+\(key)")
            #expect(!ShortcutRecorder.typesText(key: key, modifiers: [.alt, .shift]), "alt+shift+\(key)")
        }
    }

    @Test func functionAndNavigationKeysStayAllowed() {
        for key in ["f5", "f13", "left", "page_down", "home", "forward_delete", "keypad_clear", "escape"] {
            #expect(!ShortcutRecorder.typesText(key: key, modifiers: []), "\(key)")
        }
    }

    /// On the Keyboard page Esc is a key like any other, except as the target of a remap that has none yet.
    @Test func escapeCancelsOnlyANewRemapsTarget() {
        typealias Rule = KeyboardModel.Rule
        let new = Rule(from: "caps_lock", to: "", keyboard: KeyboardTarget.allText)
        let saved = Rule(from: "caps_lock", to: "hyper", keyboard: KeyboardTarget.allText)
        let empty = Rule(from: "", to: "", keyboard: KeyboardTarget.allText)
        #expect(KeyboardModel.escapeCancels(key: "escape", modifiers: [], field: .second(new.id), rule: new))
        // A remap that has a target is being edited: Esc is recorded, as it always was.
        #expect(!KeyboardModel.escapeCancels(key: "escape", modifiers: [], field: .second(saved.id), rule: saved))
        // As the key to remap, Esc is recorded too.
        #expect(!KeyboardModel.escapeCancels(key: "escape", modifiers: [], field: .first(empty.id), rule: empty))
        #expect(!KeyboardModel.escapeCancels(key: "escape", modifiers: .shift, field: .second(new.id), rule: new))
        #expect(!KeyboardModel.escapeCancels(key: "a", modifiers: [], field: .second(new.id), rule: new))
        #expect(!KeyboardModel.escapeCancels(key: "escape", modifiers: [], field: .second(new.id), rule: nil))
    }

    private func code(_ name: String) -> UInt16 { KeyCodes.lookup(name)!.keyCode! }

    /// One modifier key pressed and released alone: that physical key.
    @Test func aLoneModifierKeyIsThatKey() {
        var chord = ModifierChord()
        #expect(chord.press(keyCode: code("right_option"), held: .alt) == Modifiers.alt.symbols)
        #expect(chord.release(held: []) == "right_option")
    }

    /// Several held together, then released: the modifiers held at the peak, whatever the order.
    @Test func modifiersTogetherAreModifiersOnly() {
        var chord = ModifierChord()
        _ = chord.press(keyCode: code("left_control"), held: .ctrl)
        _ = chord.press(keyCode: code("left_option"), held: [.ctrl, .alt])
        #expect(chord.press(keyCode: code("left_shift"), held: [.ctrl, .alt, .shift]) == ([.ctrl, .alt, .shift] as Modifiers).symbols)
        // Still some held: nothing yet.
        #expect(chord.release(held: [.ctrl, .alt]) == nil)
        #expect(chord.release(held: .ctrl) == nil)
        #expect(chord.release(held: []) == ([.ctrl, .alt, .shift] as Modifiers).text(key: nil))
        #expect(chord.peak == [.ctrl, .alt, .shift])
    }

    /// The same key pressed twice is not a lone key any more; nothing pressed, nothing recorded.
    @Test func aSecondPressIsNotALoneKey() {
        var chord = ModifierChord()
        #expect(chord.release(held: []) == nil)
        _ = chord.press(keyCode: code("left_command"), held: .cmd)
        #expect(chord.release(held: .cmd) == nil)
        _ = chord.press(keyCode: code("left_command"), held: .cmd)
        #expect(chord.release(held: []) == Modifiers.cmd.text(key: nil))
    }

    /// The rules of both pages go on to their second part once the first is recorded.
    @Test func rulesKnowTheirSecondPart() {
        #expect(!KeyboardModel.Rule().hasSecondPart && !MouseModel.Rule().hasSecondPart)
        #expect(KeyboardModel.Rule(from: "a", to: "b", keyboard: KeyboardTarget.allText).hasSecondPart)
        #expect(MouseModel.Rule(button: 3, modifiers: [], action: "none").hasSecondPart)
        #expect(RulePart.second(UUID()) != RulePart.first(UUID()))
    }
}

/// Names, pins and lists the window pages clean up.
@Suite struct SettingsCleanupTests {
    /// "web " would look like "web": names are compared and saved without the spaces around them.
    @Test func workspaceNamesAreTrimmed() {
        #expect(TilingModel.trimmedName("  web ") == "web")
        #expect(!TilingModel.isValidName(" web ", others: ["web"]))
        #expect(TilingModel.isValidName(" mail ", others: ["web"]))
        // Spaces typed around the saved name are not a change, so nothing to warn about.
        #expect(TilingModel.nameWarning(typed: "web ", saved: "web", others: []) == nil)
        #expect(TilingModel.nameWarning(typed: " code", saved: "web", others: ["code"])?.hasPrefix("Another workspace") == true)
    }

    /// A pin is one of the display menu's choices however the file writes it.
    @Test func displayPinsAreNormalised() {
        #expect(TilingModel.pin(" 2 ") == "2")
        #expect(TilingModel.pin("Main") == "main")
        #expect(TilingModel.pin("DELL U2720Q") == "DELL U2720Q")
        #expect(TilingModel.pin("") == "")
        let options = TilingModel.displayOptions(pin: TilingModel.pin("Main"), screens: [])
        #expect(options.filter { $0.label == "Main display" }.count == 1)
    }

    /// An app running twice is one entry of the app menus.
    @Test func runningAppsAreListedOnce() {
        let apps = [(name: "Notes", bundleID: "com.apple.Notes"), (name: "Safari", bundleID: "com.apple.Safari"),
                    (name: "Notes", bundleID: "com.apple.Notes")]
        #expect(TilingModel.uniqueApps(apps).map(\.bundleID) == ["com.apple.Notes", "com.apple.Safari"])
    }

    @Test func everyLayoutHasAName() {
        #expect(LayoutKind.allCases.map(\.displayName) == ["Tall", "Wide", "Columns", "Monocle", "Accordion"])
    }

    /// The remaps, like every list, are written only once they differ from the ones loaded.
    @Test func aListChangesOnlyWhenItDiffers() {
        let remaps: [[String: Any]] = [["from": "caps_lock", "to": "hyper"]]
        #expect(!listChanged(remaps, since: [["from": "caps_lock", "to": "hyper"]]))
        #expect(listChanged(remaps, since: []))
        #expect(listChanged([], since: nil))
    }
}

/// What the pages offer and read: the presets, the trackpad corners, the status line.
@Suite struct SettingsPresetTests {
    @Test func presetsParse() {
        for item in MouseModel.presets.flatMap(\.items) { #expect((try? Action.parse(item.action)) != nil, "\(item.action)") }
        for action in TilingModel.shortcutActions { #expect((try? Action.parse(action)) != nil, "\(action)") }
        #expect(MouseModel.actionLabel("navigate back") == "Back")
        #expect(MouseModel.actionLabel("key cmd+left_bracket") == MouseModel.actionLabel("key cmd+["))
    }

    @Test func settingsReadTheCorners() {
        let section: [String: Any] = ["corners": ["topRight": "media mute", "topLeft": "none", "nowhere": "media next", "bottomLeft": 3]]
        #expect(TrackpadModel.corners(in: section) == [.topRight: "media mute"])
    }
}

/// The status Settings shows: the permission first, then a config error.
@Suite struct SettingsHealthTests {
    /// Each state with its words. A login item error is not part of it.
    @Test(arguments: [
        (false, true, GeneralModel.Health.permissionMissing, Permissions.missingShort),
        (true, true, .configProblem, "Needs attention"),
        (true, false, .running, "Running"),
    ])
    func health(granted: Bool, configProblem: Bool, expected: GeneralModel.Health, words: String) {
        let health = GeneralModel.health(accessibilityGranted: granted, configProblem: configProblem)
        #expect(health == expected)
        #expect(health.text == words)
    }
}

/// What the settings' title bar shows as the page scrolls under it (32 pt high here).
@Suite struct PageScrollTests {
    private func state(heroY: CGFloat) -> [Bool] {
        let state = PageScroll.state(hero: CGRect(x: 230, y: heroY, width: 640, height: 44), barHeight: 32)
        return [state.underBar, state.heroHidden]
    }

    @Test func theBarFollowsTheHero() {
        #expect(state(heroY: 68) == [false, false]) // at the top: the card starts 20 pt below the bar
        #expect(state(heroY: 38) == [true, false])  // the card is under it, the title still in sight
        #expect(state(heroY: -60) == [true, true])
    }

    @Test func nothingShowsUntilTheHeroTellsItsPlace() {
        let scroll = PageScroll()
        scroll.barHeight = 32
        #expect(!scroll.isUnderBar && !scroll.hidesHero)
        scroll.heroMoved(to: CGRect(x: 230, y: -60, width: 640, height: 44))
        #expect(scroll.isUnderBar && scroll.hidesHero && scroll.leading == 230)
        // Another page, at its top.
        scroll.heroMoved(to: CGRect(x: 230, y: 68, width: 640, height: 44))
        #expect(!scroll.isUnderBar && !scroll.hidesHero)
    }
}
