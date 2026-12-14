import Foundation
import Testing
@testable import HyperSpace

/// The keys of the config file (`ConfigKeys`): misspelt ones are errors, the writer orders by
/// them, and they stay those `RawConfig` decodes.
@Suite struct ConfigKeysTests {
    @Test func unknownKeysAreErrorsWhereverTheyAre() {
        let cases: [(String, String)] = [
            (#"{ "keybaord": {} }"#, "unknown key 'keybaord'"),
            (#"{ "keyboard": { "bindigns": [] } }"#, "keyboard: unknown key 'bindigns'"),
            (#"{ "keyboard": { "bindings": [ { "keys": "hyper+h", "action": "retile" }, { "keys": "hyper+j", "acton": "retile" } ] } }"#,
             "keyboard.bindings[1]: unknown key 'acton'"),
            (#"{ "keyboard": { "remap": [ { "from": "f5", "to": "escape", "keybaord": "all" } ] } }"#,
             "keyboard.remap[0]: unknown key 'keybaord'"),
            (#"{ "mouse": { "reverseScrol": true } }"#, "mouse: unknown key 'reverseScrol'"),
            (#"{ "mouse": { "buttons": [ { "button": 3, "action": "retile", "modifier": "cmd" } ] } }"#,
             "mouse.buttons[0]: unknown key 'modifier'"),
            (#"{ "trackpad": { "edgeSlider": true } }"#, "trackpad: unknown key 'edgeSlider'"),
            (#"{ "tiling": { "gaps": 4 } }"#, "tiling: unknown key 'gaps'"),
            (#"{ "tiling": { "scratchpad": { "width": 0.5, "heigth": 0.5 } } }"#, "tiling.scratchpad: unknown key 'heigth'"),
            (#"{ "tiling": { "workspaces": [ { "name": "a", "swtich": "meh+1" } ] } }"#, "tiling.workspaces[0]: unknown key 'swtich'"),
            (#"{ "tiling": { "assign": [ { "app": "a", "workspace": "1", "x": 1 } ], "workspaces": [ {} ] } }"#,
             "tiling.assign[0]: unknown key 'x'"),
            (#"{ "tiling": { "floatingWindows": [ { "title": "a", "ap": "b" } ] } }"#, "tiling.floatingWindows[0]: unknown key 'ap'"),
        ]
        for (json, message) in cases {
            #expect(configErrorMessage { try config(json) } == message, "\(json)")
        }
    }

    /// The corners keep the parser's message, which lists the names it takes.
    @Test func anUnknownCornerKeepsItsOwnMessage() {
        #expect(configErrorMessage { try config(#"{ "trackpad": { "corners": { "top": "retile" } } }"#) }
                == "unknown trackpad corner 'top' (topLeft, topRight, bottomLeft or bottomRight)")
    }

    /// A value of the wrong kind is the decoder's to report, with what it expected; null is
    /// no unknown key.
    @Test func wrongKindsAndNullsAreNotUnknownKeys() {
        #expect(configErrorMessage { try config(#"{ "keyboard": [] }"#) } == "keyboard: expected an object")
        #expect(configErrorMessage { try config(#"{ "tiling": { "gap": null } }"#) } == nil)
    }

    @Test func aFileWithAnUnknownKeyIsNotLoaded() throws {
        try withTemporaryDirectory { dir in
            let url = dir.appendingPathComponent("config.json")
            try #"{ "tiling": { "gap": 4, "paddin": 2 } }"#.write(to: url, atomically: true, encoding: .utf8)
            #expect(configErrorMessage { try Config.load(from: url) } == "tiling: unknown key 'paddin'")
        }
    }

    /// The writer puts keys in the same order: the scratchpad's width before its height, a
    /// workspace's name first.
    @Test func theWriterFollowsTheKeys() {
        let scratchpad = ConfigWriter.text(for: ["tiling": ["scratchpad": ["height": 0.5, "width": 0.4]]])
        #expect(scratchpad.range(of: "\"width\"")!.lowerBound < scratchpad.range(of: "\"height\"")!.lowerBound)
        let workspace = ConfigWriter.text(for: ["tiling": ["workspaces": [["display": "main", "move": "hyper+1", "switch": "meh+1", "name": "a"]]]])
        #expect(workspace.contains(#"{ "name": "a", "switch": "meh+1", "move": "hyper+1", "display": "main" }"#))
        let corners = ConfigWriter.text(for: ["trackpad": ["corners": ["bottomRight": "retile", "topLeft": "retile"]]])
        #expect(corners.range(of: "\"topLeft\"")!.lowerBound < corners.range(of: "\"bottomRight\"")!.lowerBound)
    }

    /// Every property of `RawConfig` has its key in `ConfigKeys`, and every key there is
    /// decoded: a key added to one and not the other fails here.
    @Test func theKeysAreThoseRawConfigDecodes() throws {
        let types: [(path: [String], instance: Any)] = [
            ([], RawConfig()),
            (["keyboard"], RawConfig.Keyboard()),
            (["keyboard", "remap", "[]"], RawConfig.Remap(from: "", to: "")),
            (["keyboard", "bindings", "[]"], RawConfig.Binding(keys: "", action: "")),
            (["mouse"], RawConfig.Mouse()),
            (["mouse", "buttons", "[]"], RawConfig.Button(button: 0, action: "")),
            (["trackpad"], RawConfig.Trackpad()),
            (["tiling"], RawConfig.Tiling()),
            (["tiling", "scratchpad"], RawConfig.Scratchpad()),
            (["tiling", "floatingWindows", "[]"], RawConfig.FloatingWindow(title: "")),
            (["tiling", "workspaces", "[]"], RawConfig.Workspace()),
            (["tiling", "assign", "[]"], RawConfig.Assignment(app: "", workspace: "")),
        ]
        // Properties named otherwise than their key in the file (`CodingKeys`).
        let renamed = ["switchKeys": "switch"]
        for (path, instance) in types {
            var node = ConfigKeys.file
            for step in path {
                if step == "[]" {
                    guard case .list(let element) = node else { Issue.record("\(path) is no list"); return }
                    node = element
                } else {
                    node = try #require(node.child(step), "\(path)")
                }
            }
            let properties = Mirror(reflecting: instance).children.compactMap(\.label).map { renamed[$0] ?? $0 }
            #expect(properties.sorted() == node.keys.sorted(), "\(path.joined(separator: "."))")
        }
    }

    /// The template written on a first launch states the defaults the code has: users read it
    /// as documentation.
    @Test func theDefaultConfigStatesTheCodeDefaults() throws {
        let loaded = try config(DefaultConfig.json)
        let root = try #require(JSONSerialization.jsonObject(with: Data(DefaultConfig.json.utf8)) as? [String: Any])
        let tiling = ConfigWriter.section("tiling", of: root), mouse = ConfigWriter.section("mouse", of: root)
        for key in ["enabled", "layout", "gap", "padding", "masterRatio"] { #expect(tiling[key] != nil, "tiling.\(key)") }
        #expect(mouse["reverseScroll"] != nil)
        #expect(loaded.tiling.enabled == TilingConfig.defaultEnabled)
        #expect(loaded.tiling.layout == TilingConfig.defaultLayout)
        #expect(loaded.tiling.gap == TilingConfig.defaultGap)
        #expect(loaded.tiling.padding == TilingConfig.defaultPadding)
        #expect(loaded.tiling.masterRatio == TilingConfig.defaultMasterRatio)
        #expect(loaded.tap.reverseScroll == TapConfig.defaultReverseScroll)
    }

    /// Every JSON example in the docs and the README uses known keys only, and a whole file
    /// loads unless it holds placeholders ("..."). A fragment (`"mouse": { … }`, a list of
    /// bindings) is put where it belongs in a file first; it may name what another example
    /// defines (a workspace), so only its keys are checked.
    @Test func theExamplesInTheDocsLoad() throws {
        let docs = try FileManager.default.contentsOfDirectory(atPath: repositoryRoot.appendingPathComponent("docs").path)
            .filter { $0.hasSuffix(".md") }.map { "docs/" + $0 } + ["README.md"]
        var count = 0
        for file in docs {
            let text = try String(contentsOf: repositoryRoot.appendingPathComponent(file), encoding: .utf8)
            for block in text.components(separatedBy: "```json\n").dropFirst() {
                let json = block.components(separatedBy: "```")[0]
                let root = try #require(Self.asFile(json), "\(file): a JSON example that is no config:\n\(json)")
                let data = try JSONSerialization.data(withJSONObject: root)
                #expect(ConfigKeys.file.unknownKey(in: root) == nil, "\(file):\n\(json)")
                let whole = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) is [String: Any]
                if whole, !json.contains("...") {
                    #expect(configErrorMessage { try Config.parse(data) } == nil, "\(file):\n\(json)")
                }
                count += 1
            }
        }
        #expect(count >= 10)
    }

    /// `json` as a whole config file: as it is, or a fragment put in its section.
    private static func asFile(_ json: String) -> [String: Any]? {
        func parse(_ text: String) -> Any? { try? JSONSerialization.jsonObject(with: Data(text.utf8)) }
        if let root = parse(json) as? [String: Any] { return root }
        if let entries = parse("[\(json)]") as? [[String: Any]], entries.allSatisfy({ $0["keys"] != nil }) {
            return ["keyboard": ["bindings": entries]]
        }
        guard let fragment = parse("{\(json)}") as? [String: Any] else { return nil }
        var root: [String: Any] = [:]
        for (key, value) in fragment {
            if ConfigKeys.file.child(key) != nil {
                root[key] = value
            } else if let section = ConfigKeys.file.keys.first(where: { ConfigKeys.file.child($0)?.child(key) != nil }) {
                var object = root[section] as? [String: Any] ?? [:]
                object[key] = value
                root[section] = object
            } else {
                return nil
            }
        }
        return root
    }
}
