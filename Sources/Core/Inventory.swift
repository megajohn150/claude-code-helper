import Foundation

/// Skills and MCP servers one transcript says were offered and used.
public struct Toolbox: Codable, Sendable, Equatable {
    public var skills: Set<String> = []
    public var usedSkills: Set<String> = []
    public var servers: [String: Server] = [:]   // keyed by Server.key
    public init() {}

    public var isEmpty: Bool { skills.isEmpty && servers.isEmpty }

    public mutating func merge(_ other: Toolbox) {
        skills.formUnion(other.skills)
        usedSkills.formUnion(other.usedSkills)
        for (key, server) in other.servers {
            guard var mine = servers[key] else { servers[key] = server; continue }
            mine.used = mine.used || server.used
            if server.status != .unknown { mine.status = server.status }
            if server.name.contains(":") || server.name.contains(" ") { mine.name = server.name }
            servers[key] = mine
        }
    }
}

public struct Server: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case unknown, available, needsAuth, failed }
    public enum Kind: String, Sendable { case claudeAI = "claude.ai connector", plugin = "Plugin server", local = "Built-in or local" }

    public var name: String
    public var status = Status.unknown
    public var used = false

    public init(name: String, status: Status = .unknown, used: Bool = false) {
        (self.name, self.status, self.used) = (name, status, used)
    }

    /// Tool names flatten "plugin:data:x" and "Claude Browser" to underscores; use one spelling as the identity.
    public static func key(_ name: String) -> String {
        String(name.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }

    public var kind: Kind {
        if name.hasPrefix("plugin:") || name.hasPrefix("plugin_") { return .plugin }
        if UUID(uuidString: name) != nil || name.hasPrefix("claude.ai ") || name.hasPrefix("claude_ai_") { return .claudeAI }
        return .local
    }
}

public struct Plugin: Sendable, Equatable {
    public var version: String
    public var enabled: Bool
}

/// One row of the plugin manager.
public struct ManagedPlugin: Sendable, Equatable, Identifiable {
    public var id: String        // name@marketplace, or name@synced for claude.ai account plugins
    public var enabled: Bool
    public var version: String
    /// Why it has no switch, or nil.
    public var locked: String?
    public var name: String { String(id.prefix { $0 != "@" }) }
}

/// What is installed on disk under the Claude config folder, plus connector names from the desktop app.
/// Project folders are deliberately not read: that would trigger macOS folder permission prompts.
public struct Installed: Sendable, Equatable {
    public var plugins: [String: Plugin] = [:]
    public var managed: [ManagedPlugin] = []
    /// `skillOverrides` of the user settings: skill name to mode.
    public var skillModes: [String: String] = [:]
    public var descriptions: [String: String] = [:]
    /// transcript session id -> connector uuid -> display name
    public var connectors: [String: [String: String]] = [:]
    public init() {}

    public init(config: URL) {
        func json(_ path: String) -> [String: Any] {
            (try? Data(contentsOf: config.appendingPathComponent(path)))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        addSkills(in: config.appendingPathComponent("skills"), prefix: "")
        skillModes = (json("settings.json")["skillOverrides"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        // Read value by value: one odd entry must not hide the others.
        let enabled = (json("settings.json")["enabledPlugins"] as? [String: Any] ?? [:]).compactMapValues { $0 as? Bool }
        for (id, value) in json("plugins/installed_plugins.json")["plugins"] as? [String: Any] ?? [:] {
            guard let entry = (value as? [[String: Any]])?.last else { continue }
            let name = String(id.prefix { $0 != "@" })
            let version = entry["version"] as? String ?? ""
            plugins[name] = Plugin(version: version, enabled: enabled[id] ?? false)
            // A plugin installed only for single projects would be switched on everywhere by a user-level value.
            let everywhere = enabled[id] == true || (value as? [[String: Any]])?.contains { $0["scope"] as? String == "user" } == true
            managed.append(ManagedPlugin(id: id, enabled: enabled[id] ?? false, version: version,
                                         locked: everywhere ? nil : "Installed for single projects; change it in those projects."))
            if let path = entry["installPath"] as? String {
                addSkills(in: URL(fileURLWithPath: path).appendingPathComponent("skills"), prefix: "\(name):")
            }
        }
        // Plugins added on claude.ai are downloaded per account. The desktop app loads them even with
        // "name@synced": false in the user settings (seen 29 Nov 2026), so they get no switch.
        let synced = config.appendingPathComponent("plugins/synced")
        for account in (try? FileManager.default.contentsOfDirectory(atPath: synced.path))?.sorted() ?? [] {
            for entry in json("plugins/synced/\(account)/manifest.json")["plugins"] as? [[String: Any]] ?? [] {
                guard let folder = entry["name"] as? String else { continue }
                let path = "plugins/synced/\(account)/\(folder)"
                guard let name = json("\(path)/.claude-plugin/plugin.json")["name"] as? String,
                      !managed.contains(where: { $0.id == "\(name)@synced" }) else { continue }
                let id = "\(name)@synced", version = entry["version"] as? String ?? ""
                managed.append(ManagedPlugin(id: id, enabled: true, version: version,
                                             locked: "From your claude.ai account. Turn it off in the Claude app; a local setting does not."))
                if plugins[name] == nil { plugins[name] = Plugin(version: version, enabled: true) }
                addSkills(in: config.appendingPathComponent("\(path)/skills"), prefix: "\(name):")
            }
        }
        managed.sort { $0.id < $1.id }
    }

    private mutating func addSkills(in folder: URL, prefix: String) {
        for skill in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            guard let text = try? String(contentsOf: folder.appendingPathComponent("\(skill)/SKILL.md"), encoding: .utf8),
                  let description = Self.frontmatterDescription(text) else { continue }
            descriptions[prefix + skill] = description
        }
    }

    /// The `description:` value of a SKILL.md header, including folded multi-line values.
    static func frontmatterDescription(_ text: String) -> String? {
        let lines = text.components(separatedBy: .newlines)
        guard lines.first == "---", let start = lines.dropFirst().prefix(while: { $0 != "---" })
            .firstIndex(where: { $0.hasPrefix("description:") }) else { return nil }
        var parts = [String(lines[start].dropFirst("description:".count)).trimmingCharacters(in: .whitespaces)]
        if [">", "|", ">-", "|-"].contains(parts[0]) { parts = [] }
        for line in lines[(start + 1)...].prefix(while: { $0.hasPrefix(" ") }) { parts.append(line.trimmingCharacters(in: .whitespaces)) }
        let joined = parts.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        return joined.isEmpty ? nil : String(joined.prefix(600))
    }
}

/// Reads only connector ids and names from the desktop app's session files, re-parsing a file when it changes.
public struct DesktopConnectors {
    private var cache: [String: (modified: Date, session: String, names: [String: String])] = [:]
    public init() {}

    public mutating func read(_ root: URL) -> [String: [String: String]] {
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey])
        while let url = walker?.nextObject() as? URL {
            guard url.lastPathComponent.hasPrefix("local_"), url.pathExtension == "json",
                  let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  cache[url.path]?.modified != modified else { continue }
            autoreleasepool {
                guard let data = try? Data(contentsOf: url),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                var names: [String: String] = [:]
                for server in json["remoteMcpServersConfig"] as? [[String: Any]] ?? [] {
                    if let id = server["uuid"] as? String, let name = server["name"] as? String { names[id] = name }
                }
                cache[url.path] = (modified, json["cliSessionId"] as? String ?? "", names)
            }
        }
        return Dictionary(cache.values.map { ($0.session, $0.names) }, uniquingKeysWith: { $0.merging($1) { a, _ in a } })
    }
}
