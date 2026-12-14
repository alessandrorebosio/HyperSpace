import Foundation

/// What a remapped key produces.
///
/// - A single key is remapped 1:1 in the HID layer.
/// - A combination ("shift+ctrl+alt", "hyper", "cmd+space") cannot be expressed in HID,
///   so the source key is remapped to an unused carrier key (F13–F20) and the event tap
///   turns the carrier into the combination: modifiers are held while it is down, and
///   a key, if any, is pressed together with them.
enum RemapTarget: Equatable {
    case key(UInt64)
    case combination(Modifiers, keyCode: UInt16?, keyName: String?)

    static func parse(_ text: String) throws -> RemapTarget {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { throw ConfigError("empty remap target") }
        // Empty names are kept, to be refused ("ctrl++alt"), as in `KeyCombo` and `Modifiers`.
        let tokens = Modifiers.tokens(text).map { $0.lowercased() }
        guard !tokens.contains(where: \.isEmpty) else { throw ConfigError("a key is missing in remap target '\(text)'") }

        if tokens.count == 1, let hid = KeyCodes.lookup(tokens[0])?.hidUsage {
            return .key(hid)
        }
        var mods: Modifiers = []
        var keyCode: UInt16?
        var keyName: String?
        for token in tokens {
            if let mod = Modifiers.named(token, keys: true) {
                mods.formUnion(mod)
                continue
            }
            guard keyCode == nil else { throw ConfigError("'\(text)': a combination can contain only one non-modifier key") }
            guard let key = KeyCodes.lookup(token) else { throw ConfigError("unknown key '\(token)' in '\(text)'") }
            guard let code = key.keyCode else { throw ConfigError("'\(token)' cannot be part of a combination") }
            // Caps lock and fn are no modifier of a combination, and the tap could only post them
            // as a key press, which macOS never sends for them (`KeyCombo.parse` refuses them too).
            guard !KeyCodes.flagKeyCodes.contains(code) else { throw KeyCombo.modifierKeyError(token, in: text, of: "a combination") }
            keyCode = code
            keyName = token
        }
        // A lone generic modifier ("shift") is just the left modifier key, done in HID.
        if keyCode == nil, let single = singleModifierKey(mods), let hid = KeyCodes.lookup(single)?.hidUsage {
            return .key(hid)
        }
        return .combination(mods, keyCode: keyCode, keyName: keyName)
    }

    /// The left key of a single generic modifier; nil for none or several.
    static func singleModifierKey(_ mods: Modifiers) -> String? {
        switch mods {
        case .cmd: return "left_command"
        case .alt: return "left_option"
        case .ctrl: return "left_control"
        case .shift: return "left_shift"
        default: return nil
        }
    }

    /// Human label for a key, combination or shortcut: "Escape", "Hyper  ⌃⌥⇧⌘", "⌃⌥⇧ 1", "⌘ Space".
    static func label(_ text: String) -> String {
        switch try? parse(text) {
        case .combination(let mods, _, let keyName):
            let keyLabel = keyName.map { KeyInfo.label(for: $0) }
            if keyLabel == nil && mods == .hyper { return "Hyper  ⌃⌥⇧⌘" }
            if keyLabel == nil && mods == .meh { return "Meh  ⌃⌥⇧" }
            return [mods.symbols, keyLabel ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        default:
            return KeyInfo.label(for: text)
        }
    }
}

/// Which keyboards a remap rule applies to.
enum KeyboardTarget: Equatable {
    case all
    case builtIn
    case external
    /// Case-insensitive substring of the keyboard's product name ("Magic Keyboard", "USB Receiver").
    case product(String)

    /// The config texts of the generic targets.
    static let allText = "all"
    static let builtInText = "builtin"
    static let externalText = "external"

    init(_ text: String?) {
        guard let text else { self = .all; return }
        switch text.lowercased() {
        case "", Self.allText: self = .all
        case Self.builtInText, "built-in", "internal": self = .builtIn
        case Self.externalText: self = .external
        default: self = .product(text)
        }
    }

    /// When several rules remap the same key on a keyboard, the most specific one wins.
    var specificity: Int {
        switch self {
        case .all: return 0
        case .builtIn, .external: return 1
        case .product: return 2
        }
    }

    func matches(product: String, builtIn: Bool) -> Bool {
        switch self {
        case .all: return true
        case .builtIn: return builtIn
        case .external: return !builtIn
        case .product(let name): return product.range(of: name, options: .caseInsensitive) != nil
        }
    }
}

/// A key remapped in HID on the keyboards `target` names (`KeyboardRemapper`).
struct RemapRule: Equatable {
    let from: UInt64
    let to: UInt64
    let target: KeyboardTarget
}

/// Hands out carrier keys for combinations, skipping any key the config uses itself: by HID
/// usage and by key code (`print_screen`/`scroll_lock`/`pause` share the key code of
/// F13/F14/F15, and the tap tells keys apart by key code only).
struct CarrierPool {
    private static let candidates = ["f20", "f19", "f18", "f17", "f16", "f15", "f14", "f13"]
    private typealias Key = (info: KeyInfo, keyCode: UInt16)
    private var free: [Key]
    private var assigned: [String: Key] = [:]

    init(excludingHID usedHID: Set<UInt64>, keyCodes usedCodes: Set<UInt16>) {
        free = Self.candidates.compactMap { name -> Key? in
            guard let key = KeyCodes.lookup(name), let code = key.keyCode else { return nil }
            return (key, code)
        }.filter { !usedHID.contains($0.info.hidUsage) && !usedCodes.contains($0.keyCode) }
    }

    /// The same combination always shares one carrier.
    mutating func carrier(for id: String) throws -> (key: KeyInfo, keyCode: UInt16, isNew: Bool) {
        if let key = assigned[id] { return (key.info, key.keyCode, false) }
        guard !free.isEmpty else { throw ConfigError("too many different combinations (at most \(Self.candidates.count))") }
        let key = free.removeFirst()
        assigned[id] = key
        return (key.info, key.keyCode, true)
    }
}
