import Foundation

/// One billed model response (or one advisor call inside it).
public struct Reply: Codable, Sendable {
    public var key: String
    public var date: Date
    public var model: String
    public var tokens: Tokens
    public var fast: Bool
    public var sidechain: Bool
    public var cost: Double? { Pricing.cost(model: model, tokens: tokens, fast: fast) }
}

public struct Prompt: Codable, Sendable {
    public var key: String
    public var date: Date
    public var text: String
}

/// One tool call. `target` is the file for edits, the skill or the subagent type; nil otherwise.
public struct Call: Codable, Sendable {
    public var id: String
    public var date: Date
    public var name: String
    public var target: String?
}

/// Everything extracted from one .jsonl file, plus how far it has been read.
public struct FileData: Codable, Sendable {
    public var size: UInt64 = 0
    public var modified: Date = .distantPast
    public var offset: UInt64 = 0
    public var sessionID = ""
    public var cwd = ""
    public var customTitle: String?
    public var aiTitle: String?
    public var replies: [Reply] = []
    public var prompts: [Prompt] = []
    public var weeklyResets: [Date] = []
    /// When the main conversation last stopped for the user; nil while Claude is working.
    public var waitingSince: Date?
    /// Set (to the same date) when that stop is a question or plan rather than a finished answer.
    public var askedSince: Date?
    /// The tool the main conversation called last and has no result from yet.
    public var runningTool: String?
    public var toolbox = Toolbox()
    /// What was loaded into the context besides the conversation: group, then item, then characters.
    /// nil only in an index written before this was collected.
    public var context: [String: [String: Int]]?
    /// nil like `context`: written by an earlier version, so the store reads the file again.
    public var calls: [Call]?
    /// Skill descriptions found while reading; the store moves them into one shared map.
    public var descriptions: [String: String] = [:]
    public init() {}
}

public enum TranscriptParser {
    private static let markers = ["\"type\":\"assistant\"", "\"type\":\"user\"", "\"type\":\"custom-title\"", "\"type\":\"ai-title\""]
        .map { Data($0.utf8) }
    private static let toolResult = Data("\"type\":\"tool_result\"".utf8)
    private static let mainLine = Data("\"isSidechain\":false".utf8)
    // Only these attachments are decoded; others carry full tool schemas and are large and frequent.
    private static let attachments = ["skill_listing", "deferred_tools_delta", "mcp_instructions_delta",
                                      "agent_listing_delta", "instructions", "prompt_snapshot"]
        .map { Data("\"attachment\":{\"type\":\"\($0)\"".utf8) }
    private static let requestShape = Data("{\"type\":\"api-request-shape\"".utf8)

    private static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso = ISO8601DateFormatter()
    public static func date(_ s: String) -> Date? { isoFraction.date(from: s) ?? iso.date(from: s) }

    /// Reads only complete lines appended since `data.offset`; a half-written last line is left for next time.
    public static func read(_ url: URL, into data: inout FileData) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: data.offset)
        data.context = data.context ?? [:]
        data.calls = data.calls ?? []
        let subagent = url.path.contains("/subagents/")
        var index = Dictionary(data.replies.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
        try forEachLine(handle) { bytes in
            if !bytes.starts(with: requestShape) { line(bytes, into: &data, index: &index) }
            else if !subagent { shape(bytes, into: &data) }
            data.offset += UInt64(bytes.count + 1)
        }
    }

    private static func forEachLine(_ handle: FileHandle, _ body: (Data) -> Void) throws {
        var buffer = Data()
        var more = true
        while more {
            try autoreleasepool {
                let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
                more = !chunk.isEmpty
                // Search only the new bytes for the first newline so very long lines stay linear.
                var searchFrom = buffer.count
                buffer.append(chunk)
                var lineStart = 0
                while let newline = buffer[searchFrom...].firstIndex(of: 10) {
                    body(buffer[lineStart..<newline])
                    lineStart = newline + 1
                    searchFrom = lineStart
                }
                if lineStart > 0 { buffer = Data(buffer[lineStart...]) }
            }
        }
    }

    /// The first place `query` appears in what was typed or answered in one transcript, by session id.
    /// Tool calls, tool output and injected text are not searched.
    public static func search(_ url: URL, for query: String) -> (session: String, snippet: String)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var found: (String, String)?
        // shortcut: reads the rest of a file after a hit; stop early if searching gets slow.
        try? forEachLine(handle) { bytes in
            guard found == nil, markers.prefix(2).contains(where: { bytes.range(of: $0) != nil }),
                  bytes.range(of: toolResult) == nil,
                  let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  json["isMeta"] as? Bool != true, json["isCompactSummary"] as? Bool != true,
                  let session = json["sessionId"] as? String,
                  let content = (json["message"] as? [String: Any])?["content"] else { return }
            let texts = (content as? String).map { [$0] }
                ?? (content as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
            for text in texts where !(text.hasPrefix("<") && !text.hasPrefix("<pasted_content")) {
                guard let hit = text.range(of: query, options: .caseInsensitive) else { continue }
                let from = text.index(hit.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
                let to = text.index(hit.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
                found = (session, text[from..<to].replacingOccurrences(of: "\n", with: " "))
                return
            }
        }
        return found
    }

    private static func line(_ bytes: Data, into data: inout FileData, index: inout [String: Int]) {
        // Cheap skip of huge request dumps and tool output before paying for JSON decoding.
        if attachments.contains(where: { bytes.range(of: $0) != nil }) { return attachment(bytes, into: &data) }
        if bytes.range(of: toolResult) != nil, bytes.range(of: mainLine) != nil { (data.waitingSince, data.runningTool) = (nil, nil) }
        guard markers.contains(where: { bytes.range(of: $0) != nil }), bytes.range(of: toolResult) == nil,
              let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let type = json["type"] as? String else { return }

        if type == "custom-title" { data.customTitle = json["customTitle"] as? String; return }
        if type == "ai-title" { data.aiTitle = json["aiTitle"] as? String; return }
        guard type == "assistant" || type == "user",
              let message = json["message"] as? [String: Any],
              let date = (json["timestamp"] as? String).flatMap(date) else { return }
        if data.sessionID.isEmpty { data.sessionID = json["sessionId"] as? String ?? "" }
        if data.cwd.isEmpty { data.cwd = json["cwd"] as? String ?? "" }
        let sidechain = json["isSidechain"] as? Bool ?? false

        if type == "user" {
            if !sidechain && json["isMeta"] as? Bool != true { (data.waitingSince, data.runningTool) = (nil, nil) }
            guard !sidechain, json["isMeta"] as? Bool != true, json["isCompactSummary"] as? Bool != true,
                  let text = promptText(message["content"]) else { return }
            data.prompts.append(Prompt(key: json["uuid"] as? String ?? "\(date.timeIntervalSince1970)", date: date, text: text))
            return
        }

        if !sidechain {
            // A finished turn ends in text; a question or a plan waits inside an unfinished one.
            let blocks = message["content"] as? [[String: Any]] ?? []
            let asks = blocks.contains { ["AskUserQuestion", "ExitPlanMode"].contains($0["name"] as? String) }
            let done = message["stop_reason"] as? String == "end_turn" && blocks.contains { $0["type"] as? String == "text" }
            data.waitingSince = asks || done ? date : nil
            data.askedSince = asks ? date : nil
            // shortcut: with parallel calls the first result clears it; a call awaiting permission looks running too.
            if let tool = blocks.last(where: { $0["type"] as? String == "tool_use" })?["name"] as? String { data.runningTool = tool }
            else if done { data.runningTool = nil }
        }
        // Each content block is written once, so ids repeat only in copied history; the snapshot drops those.
        for block in message["content"] as? [[String: Any]] ?? [] where ["tool_use", "server_tool_use"].contains(block["type"] as? String) {
            guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
            let input = block["input"] as? [String: Any]
            let key = ["Edit": "file_path", "Write": "file_path", "MultiEdit": "file_path", "NotebookEdit": "notebook_path",
                       "Skill": "skill", "Agent": "subagent_type", "Task": "subagent_type"][name]
            data.calls?.append(Call(id: id, date: date, name: name, target: key.flatMap { input?[$0] as? String }))
        }
        if let skill = json["attributionSkill"] as? String { data.toolbox.usedSkills.insert(skill) }
        if let server = json["attributionMcpServer"] as? String {
            var box = Toolbox()
            box.servers[Server.key(server)] = Server(name: server, used: true)
            data.toolbox.merge(box)
        }
        if let quota = json["quotaLimits"] as? [String: Any], quota["rateLimitType"] as? String == "seven_day",
           let reset = quota["resetsAt"] as? Double {
            data.weeklyResets.append(Date(timeIntervalSince1970: reset))
        }
        guard let usage = message["usage"] as? [String: Any], let model = message["model"] as? String,
              model != "<synthetic>" else { return }
        let key = "\(message["id"] as? String ?? json["uuid"] as? String ?? "")|\(json["requestId"] as? String ?? "")"

        func add(_ reply: Reply) {
            // The same response is written once per content block; keep the largest usage seen.
            if let i = index[reply.key] {
                if reply.tokens.total > data.replies[i].tokens.total { data.replies[i].tokens = reply.tokens }
            } else {
                index[reply.key] = data.replies.count
                data.replies.append(reply)
            }
        }
        add(Reply(key: key, date: date, model: model, tokens: tokens(usage), fast: usage["speed"] as? String == "fast", sidechain: sidechain))
        // Advisor calls are billed separately and are not part of the top-level usage.
        for (n, step) in (usage["iterations"] as? [[String: Any]] ?? []).enumerated() {
            guard step["type"] as? String == "advisor_message", let advisor = step["model"] as? String else { continue }
            add(Reply(key: "\(key)|advisor\(n)", date: date, model: advisor, tokens: tokens(step), fast: false, sidechain: true))
        }
    }

    private static func attachment(_ bytes: Data, into data: inout FileData) {
        guard let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              json["isSidechain"] as? Bool != true,   // subagents get their own, different sets
              let a = json["attachment"] as? [String: Any] else { return }
        if data.sessionID.isEmpty { data.sessionID = json["sessionId"] as? String ?? "" }
        if data.cwd.isEmpty { data.cwd = json["cwd"] as? String ?? "" }

        let type = a["type"] as? String ?? ""
        func pairs(_ names: String, _ texts: String) -> Zip2Sequence<[String], [String]> {
            zip(a[names] as? [String] ?? [], a[texts] as? [String] ?? [])
        }
        switch type {
        case "agent_listing_delta":
            for (name, text) in pairs("addedTypes", "addedLines") { count("Agents", name, text.count, &data) }
        case "mcp_instructions_delta":
            for (name, text) in pairs("addedNames", "addedBlocks") { count("Connector instructions", name, text.count, &data) }
        case "deferred_tools_delta":
            for (name, text) in pairs("addedNames", "addedLines") { count("Tool names, loaded on demand", name, text.count, &data) }
        case "instructions":
            for file in a["files"] as? [[String: Any]] ?? [] {
                if let path = file["path"] as? String, let text = file["content"] as? String {
                    count("Instruction and memory files", path, text.count, &data)
                }
            }
        case "prompt_snapshot":
            let blocks = a["systemPrompt"] as? [String] ?? []
            count("System prompt", "System prompt", blocks.reduce(0) { $0 + $1.count }, &data)
        default: break
        }
        if ["agent_listing_delta", "instructions", "prompt_snapshot"].contains(type) { return }

        if type == "skill_listing" {
            // Later listings only add skills, so the session set is the union.
            for (name, description) in skills(listing: a["content"] as? String ?? "", names: a["names"] as? [String]) {
                data.toolbox.skills.insert(name)
                if let description { data.descriptions[name] = description }
            }
            // Sized from the text itself: stored descriptions are cut short.
            let listing = a["content"] as? String ?? ""
            for (name, description) in skills(listing: listing, names: a["names"] as? [String], limit: .max) {
                count("Skill list", name, name.count + (description?.count ?? 0) + 4, &data)
            }
            return
        }
        var box = Toolbox()
        func add(_ name: String, _ status: Server.Status) {
            let key = Server.key(name)
            var server = box.servers[key] ?? Server(name: name)
            server.status = status
            if name.contains(":") { server.name = name }
            box.servers[key] = server
        }
        for tool in a["addedNames"] as? [String] ?? [] {
            if a["type"] as? String == "mcp_instructions_delta" { add(tool, .available); continue }
            let parts = tool.components(separatedBy: "__")
            if parts.count > 2 && parts[0] == "mcp" { add(parts[1], .available) }
        }
        for name in a["needsAuthMcpServers"] as? [String] ?? [] { add(name, .needsAuth) }
        for server in a["failedMcpServers"] as? [[String: Any]] ?? [] {
            if let name = server["name"] as? String { add(name, .failed) }
        }
        data.toolbox.merge(box)
    }

    private static func count(_ group: String, _ item: String, _ characters: Int, _ data: inout FileData) {
        // Listings are repeated after compaction, so keep the largest size instead of adding up.
        let old = data.context?[group]?[item] ?? 0
        if characters > old { data.context?[group, default: [:]][item] = characters }
    }

    /// The tool definitions actually sent with a request.
    private static func shape(_ bytes: Data, into data: inout FileData) {
        guard let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let shape = json["shape"] as? [String: Any] else { return }
        for tool in shape["tools"] as? [[String: Any]] ?? [] {
            guard let name = tool["name"] as? String, let raw = try? JSONSerialization.data(withJSONObject: tool) else { continue }
            count("Tool definitions", name, String(decoding: raw, as: UTF8.self).count, &data)
        }
    }

    /// "- name: description" entries. Descriptions may span lines, so entries are cut at the next known name.
    static func skills(listing: String, names: [String]?, limit: Int = 600) -> [(String, String?)] {
        let names = names ?? listing.components(separatedBy: "\n").filter { $0.hasPrefix("- ") }
            .map { line in
                let rest = line.dropFirst(2)
                return String(rest.range(of: ": ").map { rest[..<$0.lowerBound] } ?? rest)
            }
        let text = "\n" + listing + "\n"
        let starts = names.map { name in
            text.range(of: "\n- \(name): ") ?? text.range(of: "\n- \(name)\n")
        }
        let bounds = starts.compactMap { $0?.lowerBound }.sorted()
        return zip(names, starts).map { name, start in
            guard let start, text[start].hasSuffix(": ") else { return (name, nil) }
            let end = bounds.first { $0 > start.lowerBound } ?? text.endIndex
            let description = text[start.upperBound..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            return (name, description.isEmpty ? nil : String(description.prefix(limit)))
        }
    }

    private static func tokens(_ u: [String: Any]) -> Tokens {
        func int(_ d: [String: Any]?, _ k: String) -> Int { d?[k] as? Int ?? 0 }
        let split = u["cache_creation"] as? [String: Any]
        var t = Tokens(input: int(u, "input_tokens"), output: int(u, "output_tokens"), cacheRead: int(u, "cache_read_input_tokens"),
                       write5m: int(split, "ephemeral_5m_input_tokens"), write1h: int(split, "ephemeral_1h_input_tokens"),
                       webSearches: int(u["server_tool_use"] as? [String: Any], "web_search_requests"))
        // The 5m/1h split can be partial or missing; Claude Code prices the remainder at the 1-hour rate.
        t.write1h += max(0, int(u, "cache_creation_input_tokens") - t.write5m - t.write1h)
        return t
    }

    /// The text a person typed, or nil for tool output and harness-injected messages.
    static func promptText(_ content: Any?) -> String? {
        var text = content as? String
        if text == nil, let blocks = content as? [[String: Any]] {
            text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                .first { !$0.hasPrefix("<") }
        }
        guard var t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if t.hasPrefix("<command-name>") || t.hasPrefix("<command-message>") {
            guard let name = t.range(of: "(?<=<command-name>)[^<]+", options: .regularExpression) else { return nil }
            t = String(t[name])
        } else if t.hasPrefix("<") && !t.hasPrefix("<pasted_content") {
            return nil
        }
        return String(t.prefix(160)).replacingOccurrences(of: "\n", with: " ")
    }
}
