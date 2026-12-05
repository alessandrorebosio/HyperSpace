import AppKit

struct Modifiers: OptionSet, Hashable {
    let rawValue: UInt8

    static let cmd = Modifiers(rawValue: 1 << 0)
    static let alt = Modifiers(rawValue: 1 << 1)
    static let ctrl = Modifiers(rawValue: 1 << 2)
    static let shift = Modifiers(rawValue: 1 << 3)
    static let hyper: Modifiers = [.cmd, .alt, .ctrl, .shift]
    static let meh: Modifiers = [.alt, .ctrl, .shift]

    init(rawValue: UInt8) { self.rawValue = rawValue }

    /// Each modifier with its flag in a CGEvent and in an NSEvent: the one table both conversions read.
    private static let flagTable: [(modifier: Modifiers, cg: CGEventFlags, ns: NSEvent.ModifierFlags)] = [
        (.cmd, .maskCommand, .command),
        (.alt, .maskAlternate, .option),
        (.ctrl, .maskControl, .control),
        (.shift, .maskShift, .shift),
    ]

    init(_ flags: CGEventFlags) {
        var mods: Modifiers = []
        for entry in Modifiers.flagTable where flags.contains(entry.cg) { mods.insert(entry.modifier) }
        self = mods
    }

    init(_ flags: NSEvent.ModifierFlags) {
        var mods: Modifiers = []
        for entry in Modifiers.flagTable where flags.contains(entry.ns) { mods.insert(entry.modifier) }
        self = mods
    }

    var cgFlags: CGEventFlags {
        var flags: CGEventFlags = []
        for entry in Modifiers.flagTable where contains(entry.modifier) { flags.insert(entry.cg) }
        return flags
    }

    private static func token(_ token: String) -> Modifiers? {
        switch token.lowercased() {
        case "cmd", "command", "⌘": return .cmd
        case "alt", "opt", "option", "⌥": return .alt
        case "ctrl", "control", "⌃": return .ctrl
        case "shift", "⇧": return .shift
        case "hyper": return .hyper
        case "meh": return .meh
        default: return nil
        }
    }

    /// The modifier a physical modifier key produces ("left_shift" → .shift), by any of its names.
    static func modifierKey(_ name: String) -> Modifiers? {
        KeyCodes.lookup(name)?.keyCode.flatMap { KeyCodes.modifierKeyCodes[$0] }
    }

    /// What a token of a combination stands for: a modifier ("cmd", "hyper") and, with `keys`,
    /// a physical modifier key too ("left_shift").
    static func named(_ token: String, keys: Bool = false) -> Modifiers? {
        Modifiers.token(token) ?? (keys ? modifierKey(token) : nil)
    }

    /// The union of the modifiers `tokens` (taken from `text`) name. The first that is none is
    /// an error, in the same words for every parser: a missing modifier when it is empty, else
    /// an unknown one, followed by `text` when `quoting` (a shortcut, whose key is not the token).
    static func parse<Tokens: Sequence>(tokens: Tokens, of text: String, quoting: Bool) throws -> Modifiers
        where Tokens.Element == String {
        var mods: Modifiers = []
        for token in tokens {
            guard let mod = named(token) else {
                if token.isEmpty { throw ConfigError("a modifier is missing in '\(text)'") }
                throw ConfigError("unknown modifier '\(token)'" + (quoting ? " in '\(text)'" : ""))
            }
            mods.formUnion(mod)
        }
        return mods
    }

    /// Config text, e.g. "ctrl+alt".
    var configText: String {
        [(Modifiers.ctrl, "ctrl"), (.alt, "alt"), (.shift, "shift"), (.cmd, "cmd")]
            .filter { contains($0.0) }.map(\.1).joined(separator: "+")
    }

    /// Config text for these modifiers plus an optional key: "hyper", "meh+1",
    /// "ctrl+alt+left", "cmd+space".
    func text(key: String?) -> String {
        let prefix = self == .hyper ? "hyper" : self == .meh ? "meh" : configText
        guard let key else { return prefix }
        return prefix.isEmpty ? key : "\(prefix)+\(key)"
    }

    /// ⌃⌥⇧⌘ in macOS menu order.
    var symbols: String {
        (contains(.ctrl) ? "⌃" : "") + (contains(.alt) ? "⌥" : "") + (contains(.shift) ? "⇧" : "") + (contains(.cmd) ? "⌘" : "")
    }

    /// The names of a combination ("ctrl + alt+h" → ctrl, alt, h), trimmed. Empty names are
    /// kept ("ctrl++alt"), for the parsers to refuse.
    static func tokens(_ text: String) -> [String] {
        text.split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Parses a modifier-only list such as "ctrl+alt". Empty string means no modifiers; an
    /// empty name in a list ("ctrl++alt", "+") is an error, as in `KeyCombo` and `RemapTarget`.
    static func parse(_ text: String) throws -> Modifiers {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let tokens = tokens(text)
        return try parse(tokens: tokens, of: text, quoting: false)
    }
}

struct KeyCombo: Equatable {
    let keyCode: UInt16
    let modifiers: Modifiers

    /// Parses "hyper+h", "cmd+shift+return", "cmd+-" (the last token is the key).
    static func parse(_ text: String) throws -> KeyCombo {
        let tokens = Modifiers.tokens(text)
        guard let name = tokens.last, !name.isEmpty, let key = KeyCodes.lookup(name) else {
            throw ConfigError("unknown key in '\(text)'")
        }
        guard let keyCode = key.keyCode else {
            throw ConfigError("'\(name)' can be remapped but not used in a shortcut")
        }
        // A modifier key never comes as a key press: such a shortcut would load and never fire.
        guard !KeyCodes.flagKeyCodes.contains(keyCode) else { throw modifierKeyError(name, in: text, of: "a shortcut") }
        let mods = try Modifiers.parse(tokens: tokens.dropLast(), of: text, quoting: true)
        return KeyCombo(keyCode: keyCode, modifiers: mods)
    }

    /// The refusal of a modifier key, caps lock or fn as the key of a shortcut or a combination.
    static func modifierKeyError(_ name: String, in text: String, of what: String) -> ConfigError {
        ConfigError("'\(name)' is a modifier key: it cannot be the key of \(what) ('\(text)')")
    }
}
