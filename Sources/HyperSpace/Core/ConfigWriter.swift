import Foundation
import os

/// Edits `config.json` in place for the settings UI: only the touched keys
/// change, and the file stays hand-readable (stable key order, one line per
/// binding/remap). The ConfigStore watcher picks the write up and applies it.
enum ConfigWriter {
    /// The file, `[:]` when it is missing or blank, or nil when it does not parse (the settings
    /// keep what they show).
    static func readIfValid() -> [String: Any]? {
        parseFile(ConfigStore.url).root
    }

    /// The file's bytes and what they hold: `[:]` when it is missing or blank, nil when it is
    /// not a JSON object or cannot be read (no permission, say: taking it for an empty one
    /// would replace everything in it with the next change). The one place the file is read
    /// and parsed for the settings.
    static func parseFile(_ url: URL) -> (data: Data?, root: [String: Any]?) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return (nil, isMissingFile(error) ? [:] : nil)
        }
        if isBlank(data) { return (data, [:]) }
        if let root = lastParsed.withLock({ $0?.data == data ? $0?.root : nil }) { return (data, root) }
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let root { remember(data, root) }
        return (data, root)
    }

    /// The bytes last parsed or written, and what they hold: the same bytes are not parsed
    /// twice. A settings edit reads the file before its change and again to write it, and the
    /// reload that follows the write reads what was just written: one parse for the three.
    private static let lastParsed = OSAllocatedUnfairLock<(data: Data, root: [String: Any])?>(initialState: nil)

    private static func remember(_ data: Data, _ root: [String: Any]) {
        lastParsed.withLock { $0 = (data, root) }
    }

    /// Whether a file's bytes are only white space: an empty config, for `Config.load` too.
    static func isBlank(_ data: Data) -> Bool {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether reading failed because nothing is there, rather than something unreadable.
    static func isMissingFile(_ error: Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError)
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
    }

    /// One top-level object of `root` ("keyboard", "mouse"…), empty when missing.
    static func section(_ key: String, of root: [String: Any]) -> [String: Any] {
        root[key] as? [String: Any] ?? [:]
    }

    /// Edits one top-level object of `root` in place: the one way the settings and the menu bar
    /// change a section. A section that is missing and still empty after `change` stays out of
    /// the file, so a save that finds nothing to write leaves the file as it is.
    static func edit(_ root: inout [String: Any], section key: String, _ change: (inout [String: Any]) -> Void) {
        var section = self.section(key, of: root)
        change(&section)
        if !section.isEmpty || root[key] != nil { root[key] = section }
    }

    /// `save` for a change to a single top-level object.
    static func save(section key: String, _ change: (inout [String: Any]) -> Void) -> String? {
        save { edit(&$0, section: key, change) }
    }

    /// Refusal to edit a file that exists but is not a JSON object: starting from an empty
    /// one would replace everything the user wrote with the one change.
    struct SyntaxError: LocalizedError {
        static let message = "The config file has a syntax error: fix it before changing settings"
        var errorDescription: String? { Self.message }
    }

    /// Refusal to edit a file that is there but cannot be read, for the same reason.
    struct UnreadableError: LocalizedError {
        var errorDescription: String? { "The config file cannot be read: check its permissions before changing settings" }
    }

    /// Refusal to write over a file that is no longer as the caller read it (`ifCurrent`).
    struct StaleError: Error {}

    /// Reads `url`, applies `change` and writes the result, unless nothing changed.
    /// Throws `SyntaxError` or `UnreadableError`, without writing, when the file is there but
    /// does not parse or cannot be read, and `StaleError` when `isCurrent` says the file just
    /// read is not the one the caller knows (its change was made for another).
    static func update(_ url: URL = ConfigStore.url, ifCurrent isCurrent: (([String: Any]) -> Bool)? = nil,
                       _ change: (inout [String: Any]) -> Void) throws {
        let url = ConfigLocation.writeTarget(for: url)
        // Read once: parsed to edit, and compared with what would be written.
        let (current, parsed) = parseFile(url)
        guard var root = parsed else {
            if current == nil { throw UnreadableError() }
            throw SyntaxError()
        }
        if let isCurrent, !isCurrent(root) { throw StaleError() }
        change(&root)
        let text = text(for: root)
        // Nothing changed: no write, so no reload of the whole config.
        if let current, String(data: current, encoding: .utf8) == text { return }
        try text.write(to: url, atomically: true, encoding: .utf8)
        remember(Data(text.utf8), root)
    }

    /// The file's text for `root` (apart from the write, what `update` saves).
    static func text(for root: [String: Any]) -> String {
        format(root, schema: .file, depth: 0) + "\n"
    }

    /// `update` for the settings pages: the error message, or nil when saved.
    static func save(_ change: (inout [String: Any]) -> Void) -> String? {
        do {
            try update(ConfigStore.url, change)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Where a key goes among its siblings: in the order of `ConfigKeys`, then the keys it does
    /// not know, alphabetically.
    private static func rank(_ key: String, in schema: ConfigKeys?, depth: Int) -> Int {
        // Inside a remap rule "keyboard" is the target and reads best last, after unknown keys too.
        if key == "keyboard" && depth > 0 { return 999 }
        return schema?.keys.firstIndex(of: key) ?? 500
    }

    private static func sortedKeys(_ dict: [String: Any], schema: ConfigKeys?, depth: Int) -> [String] {
        dict.keys.sorted { (rank($0, in: schema, depth: depth), $0) < (rank($1, in: schema, depth: depth), $1) }
    }

    private static func isScalar(_ value: Any) -> Bool {
        !(value is [Any]) && !(value is [String: Any])
    }

    /// `schema`: what `value` is in the file; nil under a key `ConfigKeys` does not know.
    private static func format(_ value: Any, schema: ConfigKeys?, depth: Int, inArray: Bool = false) -> String {
        let pad = String(repeating: "  ", count: depth)
        let inner = String(repeating: "  ", count: depth + 1)

        if let dict = value as? [String: Any] {
            if dict.isEmpty { return "{}" }
            let keys = sortedKeys(dict, schema: schema, depth: depth)
            // Flat objects (a binding, a remap rule) stay on one line.
            if inArray, dict.values.allSatisfy(isScalar) {
                return "{ " + keys.map { "\(scalar($0)): \(scalar(dict[$0]!))" }.joined(separator: ", ") + " }"
            }
            let body = keys.map { "\(inner)\(scalar($0)): \(format(dict[$0]!, schema: schema?.child($0), depth: depth + 1))" }
            return "{\n" + body.joined(separator: ",\n") + "\n\(pad)}"
        }
        if let array = value as? [Any] {
            if array.isEmpty { return "[]" }
            var element: ConfigKeys?
            if case .list(let entry) = schema { element = entry }
            let body = array.map { "\(inner)\(format($0, schema: element, depth: depth + 1, inArray: true))" }
            return "[\n" + body.joined(separator: ",\n") + "\n\(pad)]"
        }
        return scalar(value)
    }

    private static func scalar(_ value: Any) -> String {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        if let string = value as? String,
           let data = try? JSONSerialization.data(withJSONObject: [string], options: [.withoutEscapingSlashes]),
           let json = String(data: data, encoding: .utf8) {
            return String(json.dropFirst().dropLast())
        }
        return "null"
    }
}
