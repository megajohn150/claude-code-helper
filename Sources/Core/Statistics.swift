import Foundation

/// The numbers of the Statistics page, for everything recorded or for one session.
public struct Statistics: Sendable {
    public struct ModelSpend: Sendable { public var model: String; public var cost = 0.0; public var tokens = Tokens() }
    /// Spending in a period and in the period of the same length before it.
    public struct Trend: Sendable { public var now = 0.0; public var before = 0.0 }
    public struct Window: Sendable {
        public var start: Date
        public var total = 0.0           // all sessions
        public var cost = 0.0            // the chosen scope
        public var models: [String: Double] = [:]
        public var sessions: [String: Double] = [:]
    }
    public struct Bucket: Sendable { public var label: String; public var messages = 0; public var cost = 0.0 }
    /// Plugins, skills, connectors or tools: how often each was used, and what was offered but never used.
    public struct Usage: Sendable {
        public var title: String
        public var available: Int
        public var used: [(name: String, count: Int)] // count 0: marked as used, calls not recorded
        public var unused: [String]
    }
    public struct File: Sendable { public var path: String; public var cost = 0.0; public var edits = 0 }
    public struct Edited: Sendable { public var session: Session; public var files: Int; public var cost: Double }

    public var cost = 0.0
    public var models: [ModelSpend] = []
    public var subagentCost = 0.0
    public var advisorCost = 0.0
    public var messages = 0
    public var dearest: [(session: Session, message: Message)] = []
    public var worked: TimeInterval = 0
    public var sessions = 0
    public var days = 0
    public var projects = 0
    public var startContext = 0          // average over sessions
    public var averageContext = 0        // average over main-conversation replies
    public var peakContext = 0
    public var buckets: [Bucket] = []
    public var week = Trend(), allWeek = Trend()
    public var month = Trend(), allMonth = Trend()
    public var previousMonth = 0.0       // the whole of it
    public var windows: [Window] = []    // newest first, only those the scope touched
    public var opusCost = 0.0, opusOnSonnet = 0.0, opusOnHaiku = 0.0
    public var weekMap = Array(repeating: Array(repeating: 0.0, count: 24), count: 7) // [Monday first][hour]
    public var usage: [Usage] = []
    public var files: [File] = []        // dearest first
    public var edited: [Edited] = []     // sessions that changed files, dearest first
    public var missingCalls = 0          // sessions whose tool calls were never read

    public var hours: [Double] { (0..<24).map { hour in weekMap.reduce(0) { $0 + $1[hour] } } }
}

extension Tokens {
    public mutating func add(_ t: Tokens) {
        input += t.input; output += t.output; cacheRead += t.cacheRead
        write5m += t.write5m; write1h += t.write1h; webSearches += t.webSearches
    }
}

extension Snapshot {
    /// `session` or `project` (a folder path) narrow the numbers to one, `since` to the replies from then on (sessions
    /// that ended before it are left out; their tool and file numbers cover the whole session); all nil means everything.
    /// shortcut: computed on every redraw; cache per snapshot if the page ever feels slow.
    public func statistics(session: String? = nil, project: String? = nil, since: Date? = nil, now: Date = Date(), calendar: Calendar = .current) -> Statistics {
        var s = Statistics()
        let scope = sessions.filter { (session == nil || $0.id == session) && (project == nil || $0.project == project) && (since == nil || $0.end >= since!) }
        let narrowed = session != nil || project != nil || since != nil
        let inScope = Set(scope.map(\.id))
        s.sessions = scope.count
        s.projects = Set(scope.map(\.project)).count

        let weekStart = now - Limits.weekLength
        let monthStart = calendar.dateInterval(of: .month, for: now)!.start
        let lastMonthStart = calendar.date(byAdding: .month, value: -1, to: monthStart)!
        // The same part of the previous month, so a month that has just begun is not compared with a whole one.
        let lastMonthSoFar = min(calendar.date(byAdding: .month, value: -1, to: now)!, monthStart)

        var models: [String: Statistics.ModelSpend] = [:]
        var days: Set<Date> = []
        var windows: [Statistics.Window] = []
        var contexts = 0, contextReplies = 0
        // Calendar calls are slow, so ask once per quarter hour (every time zone's hours start on one).
        var clock: [Int: (day: Date, weekday: Int, hour: Int)] = [:]
        for entry in timeline {
            let mine = (!narrowed || inScope.contains(entry.session)) && (since == nil || entry.date >= since!)
            if windows.isEmpty || entry.date >= windows[windows.count - 1].start + Limits.session {
                windows.append(Statistics.Window(start: entry.date))
            }
            let w = windows.count - 1
            windows[w].total += entry.cost

            func trend(_ t: inout Statistics.Trend, _ start: Date, _ before: Date, _ end: Date) {
                if entry.date >= start { t.now += entry.cost } else if entry.date >= before && entry.date < end { t.before += entry.cost }
            }
            trend(&s.allWeek, weekStart, weekStart - Limits.weekLength, weekStart)
            trend(&s.allMonth, monthStart, lastMonthStart, lastMonthSoFar)
            guard mine else { continue }
            trend(&s.week, weekStart, weekStart - Limits.weekLength, weekStart)
            trend(&s.month, monthStart, lastMonthStart, lastMonthSoFar)
            if entry.date >= lastMonthStart && entry.date < monthStart { s.previousMonth += entry.cost }

            s.cost += entry.cost
            models[entry.model, default: .init(model: entry.model)].cost += entry.cost
            models[entry.model]!.tokens.add(entry.tokens)
            if entry.advisor { s.advisorCost += entry.cost } else if entry.sidechain { s.subagentCost += entry.cost }
            if !entry.sidechain {
                contexts += entry.tokens.context
                contextReplies += 1
                s.peakContext = max(s.peakContext, entry.tokens.context)
            }
            if entry.model.hasPrefix("claude-opus") {
                s.opusCost += entry.cost
                s.opusOnSonnet += entry.onSonnet
                s.opusOnHaiku += min(entry.cost, Pricing.cost(model: "claude-haiku-5-5", tokens: entry.tokens) ?? entry.cost)
            }
            let quarter = Int(entry.date.timeIntervalSince1970 / 900)
            let at: (day: Date, weekday: Int, hour: Int)
            if let known = clock[quarter] { at = known } else {
                let parts = calendar.dateComponents([.weekday, .hour], from: entry.date)
                at = (calendar.startOfDay(for: entry.date), (parts.weekday! + 5) % 7, parts.hour!)
                clock[quarter] = at
            }
            s.weekMap[at.weekday][at.hour] += entry.cost
            days.insert(at.day)
            windows[w].cost += entry.cost
            windows[w].models[entry.model, default: 0] += entry.cost
            windows[w].sessions[entry.session, default: 0] += entry.cost
        }
        s.models = models.values.sorted { $0.cost > $1.cost }
        s.days = days.count
        s.windows = windows.reversed().filter { $0.cost > 0 }
        s.averageContext = contextReplies > 0 ? contexts / contextReplies : 0
        let starts = scope.map(\.startContext).filter { $0 > 0 }
        s.startContext = starts.isEmpty ? 0 : starts.reduce(0, +) / starts.count

        let limits = [50_000, 100_000, 200_000, 400_000, Int.max]
        s.buckets = ["under 50k", "50k to 100k", "100k to 200k", "200k to 400k", "400k and more"].map { .init(label: $0) }
        var dearest: [(session: Session, message: Message)] = []
        for item in scope {
            s.messages += item.messages.count
            for message in item.messages {
                s.worked += message.worked
                dearest.append((item, message))
                guard message.context > 0 else { continue }
                let i = limits.firstIndex { message.context < $0 }!
                s.buckets[i].messages += 1
                s.buckets[i].cost += message.cost
            }
        }
        s.dearest = Array(dearest.sorted { $0.message.cost > $1.message.cost }.prefix(5))
        s.usage = usage(scope)
        changes(scope, into: &s)
        return s
    }

    private func usage(_ scope: [Session]) -> [Statistics.Usage] {
        var skills: Set<String> = [], tools: Set<String> = [], plugins: Set<String> = []
        var servers: [String: String] = [:] // key to display name
        var used = (plugins: [String: Int](), skills: [String: Int](), servers: [String: Int](), tools: [String: Int]())
        for session in scope {
            skills.formUnion(session.toolbox.skills)
            for (key, server) in session.toolbox.servers {
                if servers[key] == nil || server.name.contains(" ") { servers[key] = server.name }
                if server.used { used.servers[key, default: 0] += 0 }
            }
            for skill in session.toolbox.usedSkills { used.skills[skill, default: 0] += 0 }
            for group in ["Tool definitions", "Tool names, loaded on demand"] {
                tools.formUnion((session.loaded[group] ?? [:]).keys.filter { !$0.hasPrefix("mcp__") })
            }
            plugins.formUnion((session.loaded["Agents"] ?? [:]).keys.compactMap(Self.plugin(of:)))
        }
        plugins.formUnion(skills.compactMap(Self.plugin(of:)))
        plugins.formUnion(servers.values.compactMap { name in
            name.hasPrefix("plugin:") ? name.split(separator: ":").dropFirst().first.map(String.init) : nil
        })

        var connectorNames: [String: String] = [:] // looked up once per session and server
        for session in scope {
            connectorNames = [:]
            for call in session.calls ?? [] {
                let parts = call.name.components(separatedBy: "__")
                if parts.count > 2 && parts[0] == "mcp" {
                    let raw = parts[1]
                    let name = connectorNames[raw] ?? (installed.connectors[session.id]?[raw]
                        ?? installed.connectors.values.lazy.compactMap { $0[raw] }.first).map { "claude.ai \($0)" } ?? raw
                    connectorNames[raw] = name
                    let key = Server.key(name)
                    if servers[key] == nil { servers[key] = name }
                    used.servers[key, default: 0] += 1
                    if raw.hasPrefix("plugin_") {
                        let rest = raw.dropFirst("plugin_".count)
                        let plugin = plugins.first { rest.hasPrefix($0 + "_") } ?? String(rest.prefix { $0 != "_" })
                        used.plugins[plugin, default: 0] += 1
                    }
                    continue
                }
                used.tools[call.name, default: 0] += 1
                guard let target = call.target, ["Skill", "Agent", "Task"].contains(call.name) else { continue }
                if call.name == "Skill" { used.skills[target, default: 0] += 1 }
                if let plugin = Self.plugin(of: target) { used.plugins[plugin, default: 0] += 1 }
            }
            // A command the user typed runs the skill without a Skill call.
            for text in session.messages.compactMap(\.text) where text.hasPrefix("/") {
                let name = String(text.dropFirst().prefix { !$0.isWhitespace })
                guard skills.contains(name) else { continue }
                used.skills[name, default: 0] += 1
                if let plugin = Self.plugin(of: name) { used.plugins[plugin, default: 0] += 1 }
            }
        }
        for skill in used.skills.keys { if let plugin = Self.plugin(of: skill) { used.plugins[plugin, default: 0] += 0 } }

        func group(_ title: String, _ offered: Set<String>, _ counts: [String: Int], name: (String) -> String = { $0 }) -> Statistics.Usage {
            Statistics.Usage(title: title, available: offered.union(counts.keys).count,
                             used: counts.map { (name($0.key), $0.value) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) },
                             unused: offered.subtracting(counts.keys).map(name).sorted())
        }
        return [group("Plugins", plugins, used.plugins), group("Skills", skills, used.skills),
                group("Connectors", Set(servers.keys), used.servers) { servers[$0] ?? $0 }, group("Tools", tools, used.tools)]
    }

    /// "data:analyze" belongs to the plugin "data".
    private static func plugin(of name: String) -> String? {
        name.firstIndex(of: ":").map { String(name[..<$0]) }
    }

    /// A message's cost is split evenly between the files it changed.
    private func changes(_ scope: [Session], into s: inout Statistics) {
        var files: [String: Statistics.File] = [:]
        for session in scope {
            guard let calls = session.calls else { s.missingCalls += 1; continue }
            var byMessage: [Int: Set<String>] = [:]
            var own: Set<String> = []
            // Subagent calls come after the main ones, so order by time before walking the messages.
            var i = 0
            for call in calls.sorted(by: { $0.date < $1.date }) {
                guard ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(call.name), let path = call.target,
                      !session.messages.isEmpty else { continue }
                while i + 1 < session.messages.count && session.messages[i + 1].date <= call.date { i += 1 }
                byMessage[i, default: []].insert(path)
                own.insert(path)
                files[path, default: .init(path: path)].edits += 1
            }
            guard !own.isEmpty else { continue }
            var cost = 0.0
            for (index, paths) in byMessage {
                cost += session.messages[index].cost
                for path in paths { files[path]!.cost += session.messages[index].cost / Double(paths.count) }
            }
            s.edited.append(.init(session: session, files: own.count, cost: cost))
        }
        s.files = files.values.sorted { ($0.cost, $1.path) > ($1.cost, $0.path) }
        s.edited.sort { $0.cost > $1.cost }
    }
}
