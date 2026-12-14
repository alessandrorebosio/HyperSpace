import Foundation

// The rule lists of the Keyboard and Mouse pages (remaps, button mappings): rows recorded in
// two parts, saved once complete. Everything they do alike is here, once.

/// The part of a rule being recorded: its first (the key to remap, the mouse button), then
/// its second (what the key becomes, the button's action).
enum RulePart: Equatable {
    case first(UUID)
    case second(UUID)

    var ruleID: UUID {
        switch self {
        case .first(let id), .second(let id): return id
        }
    }
}

/// A row of the Keyboard or Mouse page: recorded in parts, saved once complete.
protocol RecordedRule: Identifiable, Equatable where ID == UUID {
    var id: UUID { get set }
    /// A new rule, nothing recorded yet.
    init()
    /// Every part recorded: only complete rules are in the file.
    var isComplete: Bool { get }
    /// The second part is recorded (a new rule goes on to it once its first is).
    var hasSecondPart: Bool { get }
    /// What the rule is, to keep its id across reloads.
    var key: [String] { get }
    /// Whether `other` fires on the same input: of two such rules only one can work.
    func sameTrigger(as other: Self) -> Bool
}

/// The rules read from the file, with the ids of the same rules shown before (their rows keep
/// their identity), followed by the rules of `current` being recorded (not in the file yet).
func reloaded<Rule: RecordedRule>(_ loaded: [Rule], replacing current: [Rule]) -> [Rule] {
    var loaded = loaded
    let ids = reusedIDs(for: loaded.map(\.key), from: current.map { ($0.key, $0.id) })
    for index in loaded.indices { loaded[index].id = ids[index] }
    return loaded + current.filter { !$0.isComplete && !ids.contains($0.id) }
}

/// A settings model with a list of recorded rules: the Keyboard page's remaps, the Mouse
/// page's buttons. A model gives its rules, the entries of the file it cannot show and how
/// it records each part (`startCapture`); adding, removing, recording one part after the
/// other, the duplicate warning and loading are the same for both (the extension below).
protocol RuleListModel: FileBackedModel, CaptureModel where Field == RulePart {
    associatedtype Rule: RecordedRule
    /// Changed only through the methods below and `load`.
    var rules: [Rule] { get set }
    /// Entries of the file's list the page cannot show (a part missing, written by hand):
    /// written back as they are, after the others, not dropped by the next change.
    var unshownEntries: [[String: Any]] { get set }
    /// The warning of a rule that `sameTrigger` another one.
    static var duplicateWarning: String { get }
}

extension RuleListModel {
    /// For `capture.onEnd`: a capture that ends with nothing recorded removes the rules left
    /// incomplete (they were never saved), except the one whose other part is recorded `next`.
    func captureEnded(next: RulePart?) {
        rules.removeAll { !$0.isComplete && $0.id != next?.ruleID }
        applyDeferredReload()
    }

    /// A new rule records its first part, then its second.
    func addRule() {
        let rule = Rule()
        rules.append(rule)
        startCapture(.first(rule.id))
    }

    func remove(_ id: UUID) {
        if capturing?.ruleID == id { capture.end() }
        edit { rules.removeAll { $0.id == id } }
    }

    /// A second part picked from a menu: it ends the recording of that part.
    func setSecondPart(of id: UUID, _ change: (inout Rule) -> Void) {
        if capturing == .second(id) { capture.end() }
        edit { rules.update(id: id, change) }
    }

    /// What was recorded goes into the part being recorded (`change` is told which). A new
    /// rule goes straight on to its second part.
    func finishCapture(_ change: (inout Rule, RulePart) -> Void) {
        guard let part = capturing else { return }
        capture.end()
        edit { rules.update(id: part.ruleID) { change(&$0, part) } }
        if case .first(let id) = part, rules.first(where: { $0.id == id })?.hasSecondPart == false {
            startCapture(.second(id))
        }
    }

    /// Explains why a rule will not do what it seems to, if anything.
    func warning(for rule: Rule) -> String? {
        Self.isDuplicate(rule, in: rules) ? Self.duplicateWarning : nil
    }

    /// Whether another complete rule fires on the same input as `rule`.
    static func isDuplicate(_ rule: Rule, in rules: [Rule]) -> Bool {
        rule.isComplete && rules.contains { $0.id != rule.id && $0.isComplete && $0.sameTrigger(as: rule) }
    }

    /// Shows the file's list `entries`: those `shows` accepts become the rules (`makeRules`,
    /// in the file's order), the others are kept to be written back. A rule being recorded is
    /// not in the file yet: it stays.
    func loadRules(_ entries: [[String: Any]], shows: ([String: Any]) -> Bool, _ makeRules: ([[String: Any]]) -> [Rule]) {
        unshownEntries = entries.filter { !shows($0) }
        assignIfChanged(reloaded(makeRules(entries.filter(shows)), replacing: rules), to: &rules)
    }

    /// The complete rules as the file holds them (`entry`), then the entries the page does not show.
    func ruleEntries(_ entry: (Rule) -> [String: Any]) -> [[String: Any]] {
        rules.filter(\.isComplete).map(entry) + unshownEntries
    }
}

/// A non-empty string under `key`: how a list entry's required text parts are checked.
func hasText(_ entry: [String: Any], _ key: String) -> Bool {
    !((entry[key] as? String) ?? "").isEmpty
}
