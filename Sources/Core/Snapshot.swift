import Foundation

public struct Message: Identifiable, Sendable {
    public var id: String
    public var date: Date
    public var text: String?      // nil: replies logged before any typed prompt
    public var cost = 0.0
    public var replies = 0
    public var context = 0        // largest main-conversation prompt while answering
    public var models: Set<String> = []
    public var worked: TimeInterval = 0 // time between its log entries, pauses over 10 minutes left out
}

public struct Session: Identifiable, Sendable {
    public var id: String
    public var title: String
    public var project: String
    public var start: Date
    public var end: Date
    public var cost: Double
    public var context: Int       // size of the latest main-conversation prompt
    public var cacheExpires: Date? // when the main conversation's prompt cache runs out
    public var waitingSince: Date?
    public var asking = false     // the stop is a question or plan, not a finished answer
    public var runningTool: String?
    public var costByModel: [String: Double]
    public var messages: [Message]
    public var toolbox: Toolbox
    public var startContext = 0   // prompt size of the first main-conversation reply
    public var loaded: [String: [String: Int]] = [:] // see FileData.context
    public var calls: [Call]?     // nil: the log was gone before tool calls were collected
}

extension Session {
    public enum State: String, Sendable { case working = "working", waiting = "waiting for you", idle = "idle" }

    /// nil once the session has been quiet for an hour. Judged like `Snapshot.isWorking`, from log writes.
    public func state(now: Date) -> State? {
        guard now.timeIntervalSince(max(end, waitingSince ?? end)) < 3600 else { return nil }
        if waitingSince != nil { return .waiting }
        return now.timeIntervalSince(end) < 600 ? .working : .idle
    }

    static let stuckAfter: TimeInterval = 300

    /// How long a tool has run with nothing new in the log, once that is long enough to look wrong; a permission prompt looks the same.
    public func stuckFor(now: Date) -> TimeInterval? {
        guard runningTool != nil, waitingSince == nil, state(now: now) != nil else { return nil }
        let quiet = now.timeIntervalSince(end)
        return quiet >= Self.stuckAfter ? quiet : nil
    }

    /// "Running Bash", or the same with how long it has been quiet; nil when no tool is running.
    public func runningLine(now: Date) -> String? {
        guard let tool = runningTool, waitingSince == nil, state(now: now) != nil else { return nil }
        let name = tool.components(separatedBy: "__").last ?? tool   // connector tools are mcp__<server>__<tool>
        if let quiet = stuckFor(now: now) { return "\(name): no progress for \(Format.duration(quiet)), stuck or waiting for approval" }
        return state(now: now) == .working ? "Running \(name)" : nil
    }

    /// Text to paste into a fresh session. Built from the stored prompt previews only; nothing is sent anywhere.
    public var handoff: String {
        let asked = messages.compactMap(\.text).suffix(15).map { "- \($0)" }.joined(separator: "\n")
        return """
        Continue the work of an earlier session, "\(title)", in \(project).
        My latest requests there, oldest first (each may be cut short):
        \(asked.isEmpty ? "- none recorded" : asked)

        Before changing anything, read the project instructions and check the git status and recent commits, then tell me where things stand.
        """
    }

    /// Title, project or any stored prompt preview.
    public func matches(_ query: String) -> Bool {
        query.isEmpty || ([title, project] + messages.compactMap(\.text)).contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

public struct Project: Identifiable, Sendable {
    public var id: String         // working directory
    public var cost: Double
    public var sessions: Int
    public var last: Date
    public var name: String { id.isEmpty ? "?" : (id as NSString).lastPathComponent }
}

/// One priced reply. `onSonnet` is the price of the same tokens on Sonnet, never above `cost`.
public struct Entry: Sendable {
    public var date: Date
    public var cost: Double
    public var model: String
    public var onSonnet: Double
    public var session: String
    public var tokens: Tokens
    public var sidechain: Bool
    public var advisor: Bool
}

/// All derived numbers, computed once per data change.
public struct Snapshot: Sendable {
    public var sessions: [Session] = []
    public var projects: [Project] = []
    /// Every priced reply, oldest first.
    public var timeline: [Entry] = []
    public var unpricedModels: Set<String> = []
    public var weeklyReset: Date?
    public var installed = Installed()

    public init() {}

    /// Skills and servers a project (or everything, for nil) has now, with "used" taken from all its sessions.
    public func toolbox(project: String?) -> Toolbox {
        let scope = sessions.filter { project == nil || $0.project == project }
        var current = Toolbox()
        // `sessions` is newest first: take the latest session of each project that recorded anything.
        var done: Set<String> = []
        for session in scope where !session.toolbox.skills.isEmpty && done.insert(session.project).inserted {
            current.merge(session.toolbox)
        }
        for box in scope.map(\.toolbox) {
            current.usedSkills.formUnion(box.usedSkills)
            for (key, server) in box.servers where server.used { current.servers[key, default: server].used = true }
        }
        return current
    }

    /// Characters a plugin's lists took in the newest session that had any, and whether anything of it was ever used.
    public func pluginUsage(_ name: String) -> (characters: Int, used: Bool) {
        let prefixes = ["\(name):", "plugin:\(name):", "mcp__plugin_\(name)_"]
        let characters = sessions.lazy.map { session in
            session.loaded.values.flatMap { $0 }.filter { item in prefixes.contains { item.key.hasPrefix($0) } }
                .reduce(0) { $0 + $1.value }
        }.first { $0 > 0 } ?? 0
        let used = sessions.contains { session in
            session.toolbox.usedSkills.contains { $0.hasPrefix("\(name):") }
                || session.toolbox.servers.contains { $0.value.used && $0.key.hasPrefix("plugin_\(name)_") }
        }
        return (characters, used)
    }

    /// Enabled plugins you can switch off that were never used and put at least `minTokens` into every session, biggest first.
    public func unusedPlugins(minTokens: Int = 3000, limit: Int = 3) -> [(name: String, tokens: Int)] {
        installed.managed.filter { $0.enabled && $0.locked == nil }.compactMap { plugin in
            let usage = pluginUsage(plugin.name)
            return usage.used || usage.characters / 4 < minTokens ? nil : (plugin.name, usage.characters / 4)
        }.sorted { $0.tokens > $1.tokens }.prefix(limit).map { $0 }
    }

    public init(files: [String: FileData], installed: Installed = Installed()) {
        self.installed = installed
        var bySession: [String: [FileData]] = [:]
        // Main transcripts first, so a reply copied into a resumed session or subagent file is counted once.
        for (_, file) in files.sorted(by: { ($0.key.contains("/subagents/") ? 1 : 0, $0.key) < ($1.key.contains("/subagents/") ? 1 : 0, $1.key) })
        where !file.sessionID.isEmpty {
            bySession[file.sessionID, default: []].append(file)
        }
        var seen: Set<String> = []
        var seenCalls: Set<String> = []
        let ordered = bySession.sorted { a, b in
            let first = { (f: [FileData]) in f.compactMap { $0.replies.first?.date }.min() ?? .distantFuture }
            return (first(a.value), a.key) < (first(b.value), b.key)
        }
        for (id, parts) in ordered {
            let replies = parts.flatMap(\.replies).filter { seen.insert($0.key).inserted }.sorted { $0.date < $1.date }
            guard let firstReply = replies.first, let lastReply = replies.last else { continue }
            var promptKeys: Set<String> = []
            let prompts = parts.flatMap(\.prompts).filter { promptKeys.insert($0.key).inserted }.sorted { $0.date < $1.date }

            var messages: [Message] = []
            var next = 0
            var costByModel: [String: Double] = [:]
            var last = Date.distantPast
            for reply in replies {
                var current: Prompt?
                while next < prompts.count && prompts[next].date <= reply.date { next += 1 }
                if next > 0 { current = prompts[next - 1] }
                let key = current?.key ?? "start-\(id)"
                if messages.last?.id != key {
                    messages.append(Message(id: key, date: current?.date ?? reply.date, text: current?.text))
                    last = messages[messages.count - 1].date
                }
                let i = messages.count - 1
                let gap = reply.date.timeIntervalSince(last)
                if gap <= 600 { messages[i].worked += max(0, gap) }
                last = reply.date
                if let cost = reply.cost {
                    messages[i].cost += cost
                    costByModel[reply.model, default: 0] += cost
                    let sonnet = Pricing.cost(model: "claude-sonnet-5-5", tokens: reply.tokens) ?? cost
                    timeline.append(Entry(date: reply.date, cost: cost, model: reply.model, onSonnet: min(cost, sonnet), session: id,
                                          tokens: reply.tokens, sidechain: reply.sidechain, advisor: reply.key.contains("|advisor")))
                } else {
                    unpricedModels.insert(reply.model)
                }
                messages[i].replies += 1
                messages[i].models.insert(reply.model)
                if !reply.sidechain { messages[i].context = max(messages[i].context, reply.tokens.context) }
            }

            let main = parts.first
            let title = parts.compactMap(\.customTitle).last ?? parts.compactMap(\.aiTitle).last
                ?? prompts.first?.text ?? String(id.prefix(8))
            var toolbox = Toolbox()
            var loaded: [String: [String: Int]] = [:]
            for part in parts {
                toolbox.merge(part.toolbox)
                loaded.merge(part.context ?? [:]) { $0.merging($1, uniquingKeysWith: max) }
            }
            // Replace connector ids with the names the desktop app knows, preferring this session's own file.
            for (key, server) in Array(toolbox.servers) where UUID(uuidString: server.name) != nil {
                guard let name = installed.connectors[id]?[server.name]
                    ?? installed.connectors.values.lazy.compactMap({ $0[server.name] }).first else { continue }
                // Re-key so it merges with the same connector seen through its tool prefix (claude_ai_<name>).
                var renamed = server
                renamed.name = "claude.ai \(name)"
                toolbox.servers[key] = nil
                var box = Toolbox()
                box.servers[Server.key(renamed.name)] = renamed
                toolbox.merge(box)
            }
            // A read refreshes the cache for the lifetime it was written with.
            let mainReplies = replies.filter { !$0.sidechain }
            let lifetime = mainReplies.last { $0.tokens.write5m + $0.tokens.write1h > 0 }.map { $0.tokens.write1h > 0 ? 3600.0 : 300 }
            // The file with the newest main-conversation reply; subagent files have none.
            func spoke(_ part: FileData) -> Date { part.replies.last { !$0.sidechain }?.date ?? .distantPast }
            let runningTool = parts.max { spoke($0) < spoke($1) }?.runningTool
            let calls = parts.contains { $0.calls != nil }
                ? parts.flatMap { $0.calls ?? [] }.filter { seenCalls.insert($0.id).inserted } : nil
            sessions.append(Session(
                id: id, title: title, project: main?.cwd ?? "", start: firstReply.date, end: lastReply.date,
                cost: costByModel.values.reduce(0, +),
                context: mainReplies.last?.tokens.context ?? 0,
                cacheExpires: lifetime.flatMap { life in mainReplies.last.map { $0.date + life } },
                waitingSince: parts.compactMap(\.waitingSince).max(),
                asking: parts.contains { $0.askedSince != nil && $0.askedSince == $0.waitingSince }, runningTool: runningTool,
                costByModel: costByModel, messages: messages, toolbox: toolbox,
                startContext: mainReplies.first?.tokens.context ?? 0, loaded: loaded, calls: calls))
        }
        sessions.sort { $0.end > $1.end }
        timeline.sort { $0.date < $1.date }
        projects = Dictionary(grouping: sessions, by: \.project).map { cwd, s in
            Project(id: cwd, cost: s.reduce(0) { $0 + $1.cost }, sessions: s.count, last: s.map(\.end).max() ?? .distantPast)
        }.sorted { $0.cost > $1.cost }
        weeklyReset = files.values.flatMap(\.weeklyResets).max()
    }

    /// shortcut: judged by log writes, so a single step running silently for over 10 minutes looks idle.
    public func isWorking(now: Date) -> Bool {
        sessions.contains { $0.waitingSince == nil && now.timeIntervalSince($0.end) < 600 }
    }

    public func cost(since date: Date) -> Double {
        timeline.reversed().prefix { $0.date >= date }.reduce(0) { $0 + $1.cost }
    }

    /// Cost of replies from `from` up to, not including, `to`.
    public func cost(from: Date, to: Date) -> Double {
        timeline.reversed().drop { $0.date >= to }.prefix { $0.date >= from }.reduce(0) { $0 + $1.cost }
    }

    public var totalCost: Double { timeline.reduce(0) { $0 + $1.cost } }

    public func dailyCost(days: Int, now: Date = Date(), calendar: Calendar = .current) -> [(day: Date, cost: Double)] {
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: 1 - days, to: today)!
        var sums: [Date: Double] = [:]
        for entry in timeline.reversed().prefix(while: { $0.date >= first }) {
            sums[calendar.startOfDay(for: entry.date), default: 0] += entry.cost
        }
        return (0..<days).map { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: first)!
            return (day, sums[day] ?? 0)
        }
    }
}
