import Foundation

/// Switches one plugin or skill in the user's settings.json. Only that value changes; the rest of the file keeps its bytes.
public enum PluginSettings {
    public enum Failure: Error, Equatable {
        case unreadable, changedMeanwhile
        public var message: String {
            switch self {
            case .unreadable: "settings.json could not be read as expected, so nothing was changed."
            case .changedMeanwhile: "settings.json changed while saving, so nothing was changed. Try again."
            }
        }
    }

    /// A top-level object of settings.json that maps names to switch values.
    enum Block: String, Sendable { case plugins = "enabledPlugins", skills = "skillOverrides" }
    enum Value: Sendable, Equatable {
        case flag(Bool), word(String)
        var json: Any { switch self { case .flag(let b): b; case .word(let w): w } }
        var literal: String { switch self { case .flag(let b): "\(b)"; case .word(let w): "\"\(w)\"" } }
    }
    public struct Change: Sendable {
        public var id: String
        var block: Block
        var was: Value
        var before: Data?
        var after: Data
    }

    /// `was` is the state shown before the click; undo returns to it.
    /// nil when the file already says so; nothing is written then.
    @discardableResult
    public static func set(_ id: String, enabled: Bool, was: Bool, config: URL, backups: URL) throws -> Change? {
        try set(.plugins, id, .flag(enabled), was: .flag(was), config: config, backups: backups)
    }

    /// Turns a skill fully on or off. `was` is its current mode, "on" when settings.json does not name it.
    @discardableResult
    public static func setSkill(_ name: String, on: Bool, was: String, config: URL, backups: URL) throws -> Change? {
        // Plugin skills ignore this setting; a switch would lose any mode between on and off.
        // A space means the name was cut from an old listing and is not the skill's real one.
        guard !name.contains(":"), !name.contains(" "), ["on", "off"].contains(was) else { throw Failure.unreadable }
        return try set(.skills, name, .word(on ? "on" : "off"), was: .word(was), config: config, backups: backups)
    }

    private static func set(_ block: Block, _ id: String, _ value: Value, was: Value, config: URL, backups: URL) throws -> Change? {
        let file = try target(config)
        let before = try read(file)
        let after = try edited(before, block: block, id: id, value: value)
        if after == before { return nil }
        try write(after, to: file, replacing: before, backups: backups)
        return Change(id: id, block: block, was: was, before: before, after: after)
    }

    /// Puts the old bytes back if nobody has touched the file since; otherwise only flips the one value.
    public static func undo(_ change: Change, config: URL, backups: URL) throws {
        let file = try target(config)
        let current = try read(file)
        if let before = change.before, current == change.after {
            try write(before, to: file, replacing: current, backups: backups)
        } else {
            try write(edited(current, block: change.block, id: change.id, value: change.was), to: file, replacing: current, backups: backups)
        }
    }

    // A symlinked settings file (dotfiles) must stay a link.
    private static func target(_ config: URL) throws -> URL {
        let file = config.appendingPathComponent("settings.json").resolvingSymlinksInPath()
        // Still a link after resolving: its target is missing, and writing would replace the link with a file.
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil { throw Failure.unreadable }
        return file
    }

    /// nil only when there is no file; any other read error must not look like an empty one.
    private static func read(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    static func edited(_ data: Data?, id: String, enabled: Bool) throws -> Data {
        try edited(data, block: .plugins, id: id, value: .flag(enabled))
    }

    static func edited(_ data: Data?, block: Block, id: String, value: Value) throws -> Data {
        let source = data ?? Data("{}\n".utf8)
        func object(_ d: Data) throws -> [String: Any] {
            guard !d.contains(0), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Failure.unreadable }
            return o
        }
        var expected = try object(source)
        let name = block.rawValue
        guard expected[name] == nil || expected[name] is [String: Any] else { throw Failure.unreadable }
        var entries = expected[name] as? [String: Any] ?? [:]
        entries[id] = value.json
        expected[name] = entries

        var bytes = [UInt8](source)
        guard let root = bytes.firstIndex(of: UInt8(ascii: "{")),
              let quoted = try? JSONSerialization.data(withJSONObject: id, options: [.fragmentsAllowed, .withoutEscapingSlashes]),
              let key = String(data: quoted, encoding: .utf8) else { throw Failure.unreadable }
        func insert(_ member: String, after brace: Int, indent: String, empty: Bool) {
            let text = "\n\(indent)\(member)" + (empty ? "\n\(indent.dropLast(2))" : ",")
            bytes.insert(contentsOf: Array(text.utf8), at: brace + 1)
        }
        let top = members(bytes, root)
        let blocks = top.filter { $0.key == name }
        // With the key written twice, the parser and Claude Code may not read the same one.
        guard blocks.count <= 1 else { throw Failure.unreadable }
        if let found = blocks.first {
            let inner = members(bytes, found.value.lowerBound)
            if let entry = inner.last(where: { $0.key == id }) {
                bytes.replaceSubrange(entry.value, with: Array(value.literal.utf8))
            } else {
                // An empty block may hold white space; drop it so the new line closes neatly.
                if inner.isEmpty { bytes.removeSubrange(found.value.lowerBound + 1 ..< found.value.upperBound - 1) }
                insert("\(key): \(value.literal)", after: found.value.lowerBound, indent: "    ", empty: inner.isEmpty)
            }
        } else {
            insert("\"\(name)\": {\n    \(key): \(value.literal)\n  }", after: root, indent: "  ", empty: top.isEmpty)
        }
        let result = Data(bytes)
        // The safety net: the new file must mean exactly the old one plus this change.
        guard NSDictionary(dictionary: try object(result)).isEqual(to: expected) else { throw Failure.unreadable }
        return result
    }

    /// Keys and value positions of the object opening at `start`. The text is already known to be valid JSON.
    private static func members(_ b: [UInt8], _ start: Int) -> [(key: String, value: Range<Int>)] {
        var i = start + 1
        var found: [(String, Range<Int>)] = []
        func at(_ c: Character) -> Bool { i < b.count && b[i] == c.asciiValue }
        func space() { while i < b.count && [9, 10, 13, 32].contains(b[i]) { i += 1 } }
        func string() {
            i += 1
            while i < b.count && !at("\"") { i += at("\\") ? 2 : 1 }
            i += 1
        }
        func value() {
            if at("\"") { return string() }
            var depth = 0
            while i < b.count {
                if at("\"") { string(); continue }
                if at("{") || at("[") { depth += 1 }
                else if at("}") || at("]") { if depth == 0 { return }; depth -= 1; if depth == 0 { i += 1; return } }
                else if depth == 0 && (at(",") || [9, 10, 13, 32].contains(b[i])) { return }
                i += 1
            }
        }
        while true {
            space()
            guard at("\"") else { return found }
            let from = i
            string()
            guard i <= b.count,
                  let key = try? JSONSerialization.jsonObject(with: Data(b[from..<i]), options: .fragmentsAllowed) as? String else { return found }
            space(); i += 1; space() // the colon
            let valueStart = i
            value()
            guard valueStart < i, i <= b.count else { return found }
            found.append((key, valueStart..<i))
            space()
            guard at(",") else { return found }
            i += 1
        }
    }

    private static func write(_ data: Data, to file: URL, replacing old: Data?, backups: URL) throws {
        let manager = FileManager.default
        if let old {
            // Settings can hold secrets, so backups are private to this user.
            try manager.createDirectory(at: backups, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            let copy = backups.appendingPathComponent("settings-\(stamp)-\(UUID().uuidString.prefix(4)).json")
            guard manager.createFile(atPath: copy.path, contents: old, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let all = try manager.contentsOfDirectory(atPath: backups.path).filter { $0.hasPrefix("settings-") }.sorted()
            for name in all.dropLast(20) { try? manager.removeItem(at: backups.appendingPathComponent(name)) }
        }
        let mode = (try? manager.attributesOfItem(atPath: file.path))?[.posixPermissions]
        // shortcut: no lock; a write by Claude Code in the instant between this check and the rename would be lost.
        guard try read(file) == old else { throw Failure.changedMeanwhile }
        try data.write(to: file, options: .atomic)
        if let mode { try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) }
    }
}
