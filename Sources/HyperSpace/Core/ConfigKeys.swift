/// Every key of the config file, where it may be, in the order the settings write them: the one
/// list `Config.load` checks a file against (a misspelt key is an error, not a default) and
/// `ConfigWriter` orders keys by. A key added to `RawConfig` goes here too (`ConfigKeysTests`).
indirect enum ConfigKeys {
    /// A value, or a list of values: nothing inside is a key.
    case value
    /// An object with these keys, in this order.
    case object([(key: String, value: ConfigKeys)])
    /// A list of entries described by its element.
    case list(ConfigKeys)
    /// An object whose keys the parser checks itself, with a better message (`trackpad.corners`).
    case open([String])

    static let file = ConfigKeys.object([
        ("keyboard", .object([
            ("hyperKey", .value),
            // "keyboard" reads best last in a rule: it says where the rest applies.
            ("remap", .list(.object([("from", .value), ("to", .value), ("keyboard", .value)]))),
            ("bindings", .list(.object([("keys", .value), ("action", .value)]))),
        ])),
        ("mouse", .object([
            ("reverseScroll", .value),
            ("dragModifier", .value),
            ("dpi", .value),
            ("buttons", .list(.object([("button", .value), ("modifiers", .value), ("action", .value)]))),
        ])),
        ("trackpad", .object([
            ("edgeSliders", .value),
            ("leftEdge", .value),
            ("rightEdge", .value),
            ("topEdge", .value),
            ("bottomEdge", .value),
            ("corners", .open(TrackpadCorner.allCases.map(\.rawValue))),
        ])),
        ("tiling", .object([
            ("enabled", .value),
            ("layout", .value),
            ("gap", .value),
            ("padding", .value),
            ("masterRatio", .value),
            ("accordionPadding", .value),
            ("mouseFollowsFocus", .value),
            ("scratchpad", .object([("width", .value), ("height", .value)])),
            ("floating", .value),
            ("floatingWindows", .list(.object([("app", .value), ("title", .value)]))),
            ("workspaces", .list(.object([("name", .value), ("switch", .value), ("move", .value), ("display", .value)]))),
            ("assign", .list(.object([("app", .value), ("workspace", .value)]))),
        ])),
    ])

    /// The keys of an object, in order; empty for anything else.
    var keys: [String] {
        switch self {
        case .object(let fields): return fields.map(\.key)
        case .open(let keys): return keys
        case .value, .list: return []
        }
    }

    /// What the key `key` of this object holds; nil when it has no such key.
    func child(_ key: String) -> ConfigKeys? {
        switch self {
        case .object(let fields): return fields.first { $0.key == key }?.value
        case .open(let keys): return keys.contains(key) ? .value : nil
        case .value, .list: return nil
        }
    }

    /// The first key of `json` (as `JSONSerialization` reads the file) that is not one of these,
    /// as an error naming where it is ("keyboard.bindings[2]: unknown key 'acton'"). A value of
    /// the wrong kind is left to the decoder, which says what it expected.
    func unknownKey(in json: Any, at path: String = "") -> ConfigError? {
        switch self {
        case .object:
            guard let object = json as? [String: Any] else { return nil }
            // Sorted, so that the same file always names the same key first.
            for key in object.keys.sorted() {
                guard let child = child(key) else {
                    return ConfigError("\(path.isEmpty ? "" : path + ": ")unknown key '\(key)'")
                }
                if let error = child.unknownKey(in: object[key]!, at: path.isEmpty ? key : path + "." + key) { return error }
            }
            return nil
        case .list(let element):
            guard let list = json as? [Any] else { return nil }
            for (index, entry) in list.enumerated() {
                if let error = element.unknownKey(in: entry, at: "\(path)[\(index)]") { return error }
            }
            return nil
        case .value, .open:
            return nil
        }
    }
}
